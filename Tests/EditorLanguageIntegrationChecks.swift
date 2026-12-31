import AppKit
import SwiftUI
import LineEnding
@testable import TypeNBash

/// A real editor and Xcode's SourceKit-LSP. The optional Xcode check reads this checkout.
@main struct EditorLanguageIntegrationChecks {
    @MainActor static func main() {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        AppDefaults.register()
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) }
            catch { fatalError("\(error)") }
        }
        NSApp.run()
    }

    @MainActor static func wait(_ message: String, attempts: Int = 180, until condition: () -> Bool) async {
        for _ in 0..<attempts {
            if condition() { print("PASS: \(message)"); return }
            try? await Task.sleep(for: .milliseconds(60))
        }
        fatalError("FAIL: \(message)")
    }

    @MainActor static func run() async throws {
        let root = URL(filePath: "/private/tmp").appending(path: "TypeNBash-LSP-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "main.swift")
        let original = "let names = [\"Ada\", \"Lin\"]\r\nprint(names)\r\n"
        try original.write(to: file, atomically: true, encoding: .utf8)
        let model = FileBrowserModel()
        let session = EditorSession()
        let language = session.language
        model.openSearchText(at: file, text: original)
        precondition(model.languageRoot == nil && language.trustedRoot == nil)
        model.tree.navigationRoot = root
        precondition(model.languageRoot == root)
        let host = NSHostingView(rootView: FileViewer(model: model, session: session))
        // Background test apps cannot reliably claim activation on macOS.
        final class FixtureWindow: NSWindow {
            override var isKeyWindow: Bool { true }
        }
        let window = FixtureWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 480),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        await wait("Editor mounted") { session.textView != nil }
        let view = session.textView!
        window.makeFirstResponder(view)
        let scanner = (view.layoutManager as! LayoutManager).lineEndingScanner
        let use = (original as NSString).range(of: "names", options: .backwards)
        precondition(scanner.position(use.location) == LSPPosition(1, 6))
        precondition(scanner.range(LSPRange(LSPPosition(1, 6), LSPPosition(1, 11))) == use)
        precondition(scanner.range(LSPRange(LSPPosition(0, 999), LSPPosition(1, 2))) == nil)
        precondition(LSPServerConfig.forExtension("tsx")?.languageID == "typescriptreact")
        precondition(LSPServerConfig.forExtension("tsx")?.command == LSPServerConfig.forExtension("js")?.command)
        let suite = "EditorTrust-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProjectStore(defaults: defaults)
        let saved = store.save(store.makeProject(directoryPath: root.path))!
        let firstWindow = EditorLanguageService()
        firstWindow.restoreTrust(for: saved, at: root, in: store)
        precondition(firstWindow.trustedRoot == nil)
        firstWindow.setTrust(true, at: root)
        let reopened = ProjectStore(defaults: defaults)
        language.restoreTrust(for: reopened.projects.first, at: root, in: reopened)
        await wait("Saved project trust starts SourceKit in a new editor") { language.opened }
        view.setSelectedRange(NSRange(location: use.location + 1, length: 0))
        try await Task.sleep(for: .milliseconds(100))
        language.definition(at: use.location + 1)
        await wait("Go to Definition selects the declaration") { view.selectedRange().location == 4 }
        try await Task.sleep(for: .milliseconds(300))
        var ticks = 0
        await wait("Hover shows inferred type") {
            // A native key-window or selection transition can dismiss a pending hover.
            if ticks.isMultiple(of: 25) { language.hover(at: use.location + 1) }
            ticks += 1
            let label = view.languageInfo
            return label?.stringValue.contains("String") == true
        }
        language.cancelHover()
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: use.upperBound, length: 0))
        view.insertText(".", replacementRange: view.selectedRange())
        await wait("Semantic dot completion in unsaved CRLF draft") {
            language.overlay.isVisible && language.overlay.filteredItems.contains { $0.label.hasPrefix("append(") }
        }
        let overlay = language.overlay
        let index = overlay.filteredItems.firstIndex { $0.label.hasPrefix("append(newElement:") }!
        overlay.moveSelection(delta: index + 1)
        precondition(overlay.acceptSelected())
        precondition(view.string.contains("names.append()") && model.hasUnsavedChanges, "Unexpected insertion \(view.string), \(overlay.filteredItems[index])")
        await wait("Live diagnostics for invalid call") { !language.diagnostics.isEmpty }
        let layer = view.issueOverlay!
        await wait("A trailing issue control appears") { layer.subviews.contains { $0 is NSButton } }
        let badge = layer.subviews.compactMap { $0 as? NSButton }.first!
        let current = view.selectedRange(), size = view.frame.size
        let clip = view.enclosingScrollView!.contentView
        let scroll = clip.bounds.origin
        precondition(abs(layer.bounds.maxX - badge.frame.maxX - 3) < 1)
        let center = NSPoint(x: badge.frame.midX, y: badge.frame.midY)
        precondition(layer.hitTest(layer.convert(center, to: layer.superview)) === badge)
        language.hover(at: language.diagnostics[0].range.location)
        try await Task.sleep(for: .milliseconds(550))
        precondition(view.languageInfo == nil)
        badge.performClick(nil)
        await wait("Click expands the issue in the editor") { layer.expandedLine == badge.tag }
        let details = layer.subviews.compactMap { $0 as? NSScrollView }.first!
        let label = details.documentView as! NSTextField
        precondition(label.stringValue.contains(language.diagnostics.first { $0.line == badge.tag }!.message))
        precondition(details.window === window && window.firstResponder === view)
        precondition(view.selectedRange() == current && view.frame.size == size && clip.bounds.origin == scroll)
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/tnb-live-issue.png"))
        }
        badge.performClick(nil)
        precondition(layer.expandedLine == nil)
        badge.performClick(nil)
        view.cancelOperation(nil)
        precondition(layer.expandedLine == nil && window.firstResponder === view)
        let updated = "let names = [\"🧑‍🚀\"]\r\nprint(names.count)\r\n"
        view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
        view.insertText(updated, replacementRange: view.selectedRange())
        precondition(view.selectedRange().location == scanner.length)
        try await Task.sleep(for: .seconds(1))
        precondition(language.diagnostics.isEmpty && layer.subviews.isEmpty)
        precondition(scanner.position((updated as NSString).range(of: "]").location) == LSPPosition(0, 20))
        let count = (view.string as NSString).range(of: "count")
        view.setSelectedRange(count)
        view.insertText("app", replacementRange: count)
        await wait("Incremental sync survives emoji and full replacement") {
            overlay.isVisible && overlay.filteredItems.contains { $0.label.hasPrefix("append(") }
        }
        view.complete(nil)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(400))
        precondition(!overlay.isVisible)
        language.setTrust(false, at: root)
        precondition(!ProjectStore(defaults: defaults).projects[0].trustsLanguageServers(at: root))
        try await Task.sleep(for: .milliseconds(300))
        precondition(language.diagnostics.isEmpty && view.languageService === language)
        let disk = try String(contentsOf: file, encoding: .utf8)
        precondition(disk == original && model.searchText == view.string)
        if ProcessInfo.processInfo.environment["TNB_TEST_TYPESCRIPT"] == "1" {
            let source = root.appending(path: "index.ts")
            let dependency = root.appending(path: "values.ts")
            let ts = "import { fruit } from './values'\nconsole.log(fruit)\n"
            try ts.write(to: source, atomically: true, encoding: .utf8)
            try "export const fruit = 'pear'\n".write(to: dependency, atomically: true, encoding: .utf8)
            try "{}".write(to: root.appending(path: "tsconfig.json"), atomically: true, encoding: .utf8)
            model.openSearchText(at: source, text: ts)
            language.setTrust(true, at: root)
            await wait("TypeScript attached to a new document") {
                language.opened && session.textView !== view && session.textView?.string == ts
            }
            let tsView = session.textView!
            window.makeFirstResponder(tsView)
            let ref = (ts as NSString).range(of: "fruit", options: .backwards)
            tsView.setSelectedRange(NSRange(location: ref.upperBound, length: 0))
            tsView.insertText(".", replacementRange: tsView.selectedRange())
            await wait("TypeScript infers imported string members") {
                overlay.isVisible && overlay.filteredItems.contains { $0.label == "toUpperCase" }
            }
            language.definition(at: ref.location)
            await wait("Go to Definition protects unsaved drafts") {
                language.status.contains("Save before") && model.selectedFile == source
            }
            tsView.deleteBackward(nil)
            await wait("TypeScript restored the original document") { !model.hasUnsavedChanges }
            try await Task.sleep(for: .milliseconds(250))
            language.definition(at: ref.location)
            await wait("Cross-file navigation opens and selects the declaration") {
                model.selectedFile == dependency && session.textView?.selectedRange().location == 13
            }
            language.setTrust(false, at: root)
        }
        window.orderOut(nil)
        try await checkBuildDiscovery(root)
        if let path = ProcessInfo.processInfo.environment["TNB_TEST_XCODE_ROOT"] {
            try await checkXcodeTarget(URL(filePath: path, directoryHint: .isDirectory),
                                       relativePath: "TypeNBash/App/AppContentView.swift", symbol: "FilePathBar")
        }
        if ProcessInfo.processInfo.environment["TNB_TEST_DOWNLOADS"] == "1" {
            try await checkDownloads(root)
        }
        print("Editor language checks passed")
    }

    @MainActor static func checkDownloads(_ root: URL) async throws {
        let directory = root.appending(path: "Managed Servers")
        let store = LanguageServerStore(directory: directory)
        let extensions = ["ts", "py", "html", "css", "json", "sh", "yml"]
        let configurations = extensions.compactMap(LSPServerConfig.forExtension)
        for item in LanguageServerPackage.catalog {
            store.change(item)
            await wait("Installer completed for \(item.title)", attempts: 1500) { store.active == nil }
            precondition(store.managed.contains(item.id), store.failure ?? "Installation failed")
            for command in item.commands {
                let executable = LanguageServerPackage.executable(command, in: directory)
                precondition(executable != command)
                let config = configurations.first { $0.command.first == command }!
                var ready = false
                let client = LSPClientSession { _, event in
                    switch event {
                    case .ready: ready = true
                    case .failed(let reason): fatalError(reason)
                    default: break
                    }
                }
                client.start(root: root, config: LSPServerConfig(languageID: config.languageID,
                                                               command: [executable] + config.command.dropFirst()))
                await wait("Installed and initialized \(command)") { ready }
                client.stop()
            }
            store.change(item)
            await wait("Removed managed copy of \(item.title)") { store.active == nil }
            precondition(!store.managed.contains(item.id) && LanguageServerPackage.executable(item.id, in: directory) == item.id)
        }
    }

    static func checkBuildDiscovery(_ root: URL) async throws {
        let project = root.appending(path: "My Project.xcodeproj")
        let group = root.appending(path: "My Views")
        let manager = FileManager.default
        for dir in [project, group] { try manager.createDirectory(at: dir, withIntermediateDirectories: true) }
        let pbx = """
        { rootObject = project; objects = {
            project = { mainGroup = root; targets = (app); };
            root = { children = (views, main); };
            main = { path = main.swift; };
            views = { path = "My Views"; exceptions = (exclude); };
            exclude = { target = app; membershipExceptions = (Other.swift); };
            app = { isa = PBXNativeTarget; name = Demo; fileSystemSynchronizedGroups = (views); buildPhases = (sources); };
            sources = { isa = PBXSourcesBuildPhase; files = (ref); };
            ref = { fileRef = main; };
        }; }
        """
        try pbx.write(to: project.appending(path: "project.pbxproj"), atomically: true, encoding: .utf8)
        let file = group.appending(path: "My View.swift")
        try "struct MyView {}".write(to: file, atomically: true, encoding: .utf8)
        try Data().write(to: group.appending(path: "Other.swift"))
        let build = try await XcodeSwiftBuild(root: root)
        precondition(build?.files == [file.path, root.appending(path: "main.swift").path], "\(String(describing: build?.files))")
        try "let view = MyView()".write(to: root.appending(path: "main.swift"), atomically: true, encoding: .utf8)
        try await checkXcodeTarget(root, relativePath: "main.swift", symbol: "MyView")
        try "[]".write(to: root.appending(path: "compile_commands.json"), atomically: true, encoding: .utf8)
        let explicit = try await XcodeSwiftBuild(root: root)
        precondition(explicit == nil)
        print("PASS: Fresh Xcode project, explicit and synchronized sources, exclusions and compilation database precedence")
    }

    @MainActor static func checkXcodeTarget(_ root: URL, relativePath: String, symbol: String) async throws {
        let file = root.appending(path: relativePath)
        let source = try String(contentsOf: file, encoding: .utf8)
        let typo = source.replacing(symbol + "(", with: "Missing" + symbol + "(")
        precondition(typo != source)
        var capabilities: LSPCapabilities?
        var report: [String]?
        let client = LSPClientSession { _, event in
            switch event {
            case .ready(let caps):
                precondition(caps.xcodeSources?.contains(file.path) == true)
                capabilities = caps
            case .diagnostics(let url, _, let issues) where url == file:
                report = issues.map(\.message)
            case .failed(let reason): fatalError(reason)
            default: break
            }
        }
        client.start(root: root, config: LSPServerConfig.forExtension("swift")!)
        defer { client.stop() }
        await wait("Xcode target includes \(file.lastPathComponent)", attempts: 9000) { capabilities != nil }
        client.open(file, language: "swift", version: 1, text: source)
        for (index, text) in [source, typo, source].enumerated() {
            let version = index + 1
            if version > 1 { client.change(file, version: version, range: nil, text: text) }
            if capabilities?.pullDiagnostics == true {
                client.query("diagnostic", url: file, position: nil, token: version)
            }
            await wait("Received Swift project diagnostics v\(version)") { report != nil }
            let messages = report!
            report = nil
            print("\(file.lastPathComponent) v\(version): \(messages)")
            precondition(text == source ? messages.isEmpty : messages.count == 1 && messages[0].contains("Missing" + symbol))
        }
    }
}
