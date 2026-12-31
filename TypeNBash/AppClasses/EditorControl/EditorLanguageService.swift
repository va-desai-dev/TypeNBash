import AppKit
import LineEnding
import StringUtils
import ValueRange

extension FileBrowserModel {
    var languageRoot: URL? {
        #if DIRECT_DISTRIBUTION && !APP_STORE
        guard fileSystem is LocalWorkspaceFileSystem, !isPreviewTruncated, !isUntitled,
              let root = tree.navigationRoot, let selectedFile, selectedFile.isFileURL,
              selectedFile.standardizedFileURL.pathComponents.starts(with: root.standardizedFileURL.pathComponents)
        else { return nil }
        return root
        #else
        return nil
        #endif
    }
}

extension LineEndingScanner {
    // During willProcessEditing the cached breaks still describe the old text.
    // The storage's current length, however, already reflects the replacement.
    func position(_ offset: Int) -> LSPPosition {
        let line = lineEndings.partitioningIndex { $0.upperBound > offset }
        return LSPPosition(line, offset - (line == 0 ? 0 : lineEndings[line - 1].upperBound))
    }

    func range(_ span: LSPRange) -> NSRange? {
        func offset(_ p: LSPPosition) -> Int? {
            guard p.line >= 0, p.line <= lineEndings.count, p.character >= 0 else { return nil }
            let start = p.line == 0 ? 0 : lineEndings[p.line - 1].upperBound
            let end = p.line == lineEndings.count ? length : lineEndings[p.line].lowerBound
            guard p.character <= end - start else { return nil }
            return start + p.character
        }
        guard let start = offset(span.start), let end = offset(span.end), start <= end else { return nil }
        return NSRange(start..<end)
    }
}

struct EditorDiagnostic: Equatable {
    let range: NSRange
    let line: Int
    let message: String
    let severity: Int

    var color: NSColor { severity == 1 ? .systemRed : severity == 2 ? .systemOrange : .systemBlue }
    var kind: String { severity == 1 ? "Error" : severity == 2 ? "Warning" : severity == 4 ? "Hint" : "Note" }
}

/// Window-owned. Only the mounted editor has a live document. Server processes
/// survive file switches within the same project and never share drafts across windows.
@MainActor @Observable final class EditorLanguageService {
    private(set) var trustedRoot: URL? {
        didSet { if oldValue != trustedRoot { shutdown() } }
    }
    @ObservationIgnored private var project: (id: Project.ID, store: ProjectStore)?
    var dismissedTrustPrompt = false

    func restoreTrust(for saved: Project?, at root: URL, in store: ProjectStore) {
        project = saved.map { ($0.id, store) }
        trustedRoot = saved?.trustsLanguageServers(at: root) == true ? root : nil
    }

    func setTrust(_ enabled: Bool, at root: URL) {
        if let project {
            project.store.setLanguageServerTrust(enabled, for: project.id, at: root)
        }
        dismissedTrustPrompt = true
        trustedRoot = enabled ? root : nil
    }

    private(set) var status = ""
    private(set) var missingXcodeTarget = false
    private(set) var diagnostics: [EditorDiagnostic] = []
    @ObservationIgnored private weak var view: EditorTextView?
    @ObservationIgnored private weak var editor: EditorSession?
    @ObservationIgnored private weak var browser: FileBrowserModel?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var servers: [[String]: LSPClientSession] = [:]
    @ObservationIgnored private var capabilities: [ObjectIdentifier: LSPCapabilities] = [:]
    @ObservationIgnored private var client: LSPClientSession?
    @ObservationIgnored private var config: LSPServerConfig?
    @ObservationIgnored private(set) var opened = false
    @ObservationIgnored private(set) var version = 0
    @ObservationIgnored private var saveRevision = 0
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var diagnosticTask: Task<Void, Never>?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var canRestart = true
    @ObservationIgnored private var openedAt = ContinuousClock.now
    @ObservationIgnored private var completionToken = 0
    @ObservationIgnored private var completionRange = NSRange()
    @ObservationIgnored private var hoverToken = 0
    @ObservationIgnored private var hoverOffset = 0
    @ObservationIgnored private var definitionToken = 0
    @ObservationIgnored private var termination: NSObjectProtocol?
    @ObservationIgnored lazy var overlay = CompletionOverlay()

    private var scanner: LineEndingScanner? { (view?.layoutManager as? LayoutManager)?.lineEndingScanner }
    private var caps: LSPCapabilities? { client.flatMap { capabilities[ObjectIdentifier($0)] } }

    isolated deinit {
        if let termination { NotificationCenter.default.removeObserver(termination) }
        servers.values.forEach { $0.stop() }
    }

    func attach(_ view: EditorTextView, editor: EditorSession, url: URL?, browser: FileBrowserModel?,
                root: URL?, saveRevision: Int) {
        if self.view === view, self.url == url, self.root == root {
            if self.saveRevision != saveRevision, opened, let url, caps?.save == true {
                flush()
                client?.save(url, text: caps?.includeText == true ? browser?.savedPreviewText : nil)
            }
            self.saveRevision = saveRevision
            return
        }
        if let old = self.view { detach(old) }
        self.view = view
        self.editor = editor
        self.browser = browser
        self.url = url
        self.root = root
        self.saveRevision = saveRevision
        view.languageService = self
        version &+= 1
        guard let root, root == trustedRoot, let url, browser?.selectedFile == url, browser?.languageRoot == root,
              let config = LSPServerConfig.forExtension(url.pathExtension) else { return }
        self.config = config
        if termination == nil {
            termination = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.shutdown() }
            }
        }
        canRestart = true
        connect(config, root: root)
    }

    private func connect(_ config: LSPServerConfig, root: URL) {
        if let server = servers[config.command] {
            client = server
            if caps != nil { open() }
        } else {
            let server = LSPClientSession { [weak self] in self?.receive($0, event: $1) }
            servers[config.command] = server
            client = server
            server.start(root: root, config: config)
        }
        if !opened { setStatus(config.languageID == "swift" ? "Preparing Swift project…" : "Starting language server…") }
    }

    func restart(package: LanguageServerPackage? = nil) {
        for (command, server) in servers where package?.commands.contains(command[0]) ?? true {
            servers.removeValue(forKey: command)
            capabilities.removeValue(forKey: ObjectIdentifier(server))
            server.stop()
        }
        guard let view, let editor, let config, let url, let browser, let root,
              package?.commands.contains(config.command[0]) ?? true else { return }
        detach(view)
        attach(view, editor: editor, url: url, browser: browser, root: root, saveRevision: saveRevision)
    }

    func detach(_ old: EditorTextView) {
        guard view === old else { return }
        if opened, let url { client?.close(url) }
        opened = false
        syncTask?.cancel()
        syncTask = nil
        diagnosticTask?.cancel()
        dismiss()
        clearDiagnostics()
        old.languageService = nil
        view = nil
        url = nil
        root = nil
        client = nil
        config = nil
        setStatus("")
    }

    private func shutdown() {
        if let view { detach(view) }
        servers.values.forEach { $0.stop() }
        servers.removeAll()
        capabilities.removeAll()
    }

    private func setStatus(_ text: String) {
        // Mount and teardown may run inside a SwiftUI update.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.status = text
            self.missingXcodeTarget = self.url.map { self.caps?.xcodeSources?.contains($0.standardized.path) == false } ?? false
        }
    }

    private func open() {
        guard let view, let url, let config else { return }
        client?.open(url, language: config.languageID, version: version, text: view.string.immutable)
        openedAt = .now
        opened = true
        setStatus("")
        pullDiagnostics()
    }

    func edited(_ source: EditorTextView, range: NSRange, delta: Int) {
        guard source === view else { return }
        version &+= 1
        dismiss()
        // TextKit still has the previous glyph/selection coordinates in
        // willProcessEditing. Remove decorations once layout has consumed the edit.
        if !diagnostics.isEmpty {
            DispatchQueue.main.async { [weak self, version] in
                guard let self, self.version == version else { return }
                self.clearDiagnostics()
            }
        }
        guard opened, let url, let scanner else { return }
        if caps?.incremental == true {
            let span = LSPRange(scanner.position(range.location), scanner.position(range.upperBound - delta))
            let inserted = (source.string as NSString).substring(with: range)
            client?.change(url, version: version, range: span, text: inserted)
        } else {
            syncTask?.cancel()
            syncTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                self?.flush()
            }
        }
        pullDiagnostics()
    }

    private func flush() {
        guard syncTask != nil, let view, let url else { return }
        syncTask?.cancel()
        syncTask = nil
        client?.change(url, version: version, range: nil, text: view.string.immutable)
    }

    private func pullDiagnostics() {
        guard caps?.pullDiagnostics == true, let url else { return }
        diagnosticTask?.cancel()
        diagnosticTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            self.flush()
            self.client?.query("diagnostic", url: url, position: nil, token: self.version)
        }
    }

    func dismiss() {
        completionToken &+= 1
        definitionToken &+= 1
        if overlay.isVisible { overlay.hide() }
        cancelHover()
        view?.issueOverlay?.collapse()
    }

    func complete(manual: Bool, retry: Bool = false) {
        guard let view, !view.hasMarkedText(), !view.hasMultipleInsertions, view.selectedRange().length == 0,
              manual || view.isAutomaticCompletionEnabled, let scanner else { return }
        let cursor = view.selectedRange().location
        guard cursor <= scanner.length else { return }
        let text = view.string as NSString
        let search = NSRange(max(0, cursor - 256)..<cursor)
        let separator = text.rangeOfCharacter(from: CharacterSet.alphanumerics.union(.init(charactersIn: "_")).inverted,
                                               options: .backwards, range: search)
        let start = separator.location == NSNotFound ? search.location : separator.upperBound
        completionRange = NSRange(start..<cursor)
        let prefix = text.substring(with: completionRange)
        let previous = separator.location == NSNotFound ? "" : text.substring(with: separator)
        let trigger = prefix.isEmpty && caps?.triggers.contains(previous) == true ? previous : nil
        guard manual || trigger != nil || !prefix.isEmpty else { return }
        completionToken &+= 1
        if opened, let url, caps?.completion == true {
            flush()
            client?.query("completion", url: url, position: scanner.position(cursor), token: completionToken,
                          trigger: trigger, prefix: prefix,
                          retryIfEmpty: !retry && trigger != nil && openedAt.duration(to: .now) < .seconds(2))
        } else if !prefix.isEmpty {
            var index = 0
            let words = view.completions(forPartialWordRange: completionRange, indexOfSelectedItem: &index) ?? []
            show(words.map { CompletionItem(label: $0, insertText: $0, detail: nil, symbolName: "textformat") })
        }
    }

    private func show(_ items: [CompletionItem]) {
        guard let view, view.window?.firstResponder === view, !view.hasMarkedText() else { return }
        overlay.show(items: items, range: completionRange, in: view)
    }

    func cancelHover() {
        hoverToken &+= 1
        hoverTask?.cancel()
        view?.hideLanguageInfo()
    }

    func hover(at offset: Int) {
        cancelHover()
        guard opened, caps?.hover == true, let url, let scanner, offset < scanner.length,
              view?.issueOverlay?.expandedLine == nil,
              view?.issueOverlay?.hasIssues(on: scanner.position(offset).line) != true else { return }
        hoverOffset = offset
        hoverTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard let self, !self.overlay.isVisible, let scanner = self.scanner else { return }
            self.flush()
            self.client?.query("hover", url: url, position: scanner.position(offset), token: self.hoverToken)
        }
    }

    func definition(at offset: Int) {
        guard opened, let url, let scanner, offset <= scanner.length, caps?.definition == true else {
            setStatus("Definition unavailable")
            return
        }
        dismiss()
        setStatus("")
        flush()
        client?.query("definition", url: url, position: scanner.position(offset), token: definitionToken)
    }

    private func receive(_ server: LSPClientSession, event: LSPEvent) {
        guard servers.values.contains(where: { $0 === server }) else { return }
        switch event {
        case .ready(let capabilities):
            self.capabilities[ObjectIdentifier(server)] = capabilities
            if client === server { open() }
        case .failed(let name):
            servers = servers.filter { $0.value !== server }
            capabilities.removeValue(forKey: ObjectIdentifier(server))
            if client === server {
                let restart = opened && canRestart
                client = nil
                opened = false
                dismiss()
                clearDiagnostics()
                syncTask?.cancel()
                syncTask = nil
                diagnosticTask?.cancel()
                if restart, let config, let root, trustedRoot == root {
                    canRestart = false
                    connect(config, root: root)
                } else {
                    setStatus("Unavailable · \(name)")
                }
            }
        default:
            guard client === server, opened else { return }
            switch event {
            case .completion(let token, let items, let retry) where token == completionToken:
                // TypeScript can return an empty list while it loads the first project.
                if retry && items.isEmpty {
                    Task { [weak self] in
                        do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                        guard let self, self.completionToken == token else { return }
                        self.complete(manual: true, retry: true)
                    }
                } else { show(items) }
            case .hover(let token, let text) where token == hoverToken:
                if let text { view?.showLanguageInfo(text, at: hoverOffset) }
            case .definition(let token, let target, let range) where token == definitionToken:
                guard let target, let range else { setStatus("No definition found"); return }
                navigate(to: target, span: range, token: token)
            case .diagnostics(let target, let revision, let issues) where target == url && (revision == nil || version == revision):
                apply(issues)
            default: break
            }
        }
    }

    private func navigate(to target: URL, span: LSPRange, token: Int) {
        guard let root, let browser, let editor, target.isFileURL,
              target.host == nil || target.host == "" || target.host == "localhost" else { return }
        if target == url {
            if let range = scanner?.range(span) { editor.select(range) }
            return
        }
        guard !browser.hasUnsavedChanges, !browser.isSaving else {
            setStatus("Save before opening another file")
            return
        }
        Task { [weak self] in
            do {
                let data = try await ProjectSearchFileAccess.readFile(at: target, root: root, limit: ProjectSearchEngine.byteLimit)
                guard let self, self.definitionToken == token, browser.selectedFile == self.url,
                      browser.languageRoot == root, !browser.hasUnsavedChanges, !browser.isSaving,
                      let text = String(data: data, encoding: .utf8) else { return }
                let index = LineEndingScanner(textStorage: NSTextStorage(string: text), lineEnding: .lf)
                guard let range = index.range(span) else { return }
                browser.openSearchText(at: target, text: text)
                editor.revealSource(at: target, text: text, range: range)
            } catch {
                guard self?.definitionToken == token else { return }
                self?.setStatus("Cannot open definition in this project")
            }
        }
    }

    private func clearDiagnostics() {
        guard !diagnostics.isEmpty else { return }
        if let view, let layout = view.layoutManager, let storage = view.textStorage {
            let all = NSRange(location: 0, length: storage.length)
            layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: all)
            layout.removeTemporaryAttribute(.underlineColor, forCharacterRange: all)
        }
        diagnostics = []
        view?.issueOverlay?.update([])
    }

    private func apply(_ issues: [LSPDiagnostic]) {
        guard let layout = view?.layoutManager, let scanner else { return }
        let mapped = issues.compactMap { issue -> EditorDiagnostic? in
            guard let range = scanner.range(issue.range) else { return nil }
            return EditorDiagnostic(range: range, line: issue.range.start.line, message: issue.message, severity: issue.severity)
        }.sorted { $0.severity < $1.severity }
        guard mapped != diagnostics else { return }
        cancelHover()
        clearDiagnostics()
        diagnostics = mapped
        for issue in mapped.reversed() where scanner.length > 0 {
            var range = issue.range
            if range.isEmpty { range = NSRange(location: min(range.location, scanner.length - 1), length: 1) }
            layout.addTemporaryAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                           .underlineColor: issue.color], forCharacterRange: range)
        }
        view?.issueOverlay?.update(mapped)
    }
}
