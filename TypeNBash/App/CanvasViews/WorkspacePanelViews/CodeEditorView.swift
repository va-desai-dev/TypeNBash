//
//  CodeEditor.swift
//
//  TypeNBash
//
//  A SwiftUI wrapper hosting CotEditor's `EditorTextView` (ported under
//  Editor/) in a scroll view with a line-number ruler, theme, and the
//  find panel. The heavy lifting — native selection, multi-cursor, invisibles,
//  find/replace, IME, accessibility — all comes from the ported text view.
//

import AppKit
import ColorCode
import LineEnding
import Invisible
import SyntaxFormat
import SwiftUI

/// The source editor behind the file preview pane.
struct CodeEditorTextView: NSViewRepresentable {

    @Binding var text: String
    var fileURL: URL?
    var options: EditorOptions
    var session: EditorSession
    var model: FileBrowserModel
    var savedText: String? = nil
    var comparesWithGit = true
    var sourceNavigationID: UUID? = nil

    @Environment(\.colorScheme) private var colorScheme

    /// The app palette's editor colors for the current appearance.
    private var theme: Theme {
        AppTheme.shared.editorTheme(colorScheme)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, session: session)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textStorage = NSTextStorage(string: text)
        let lineEnding = text.lineEndingRanges().majorValue() ?? .lf
        let scanner = LineEndingScanner(textStorage: textStorage, lineEnding: lineEnding)
        let textView = EditorTextView(textStorage: textStorage, lineEndingScanner: scanner)

        textView.delegate = context.coordinator
        textView.lineEnding = lineEnding
        textView.usesRuler = true
        textView.font = Self.editorFont
        textView.tabWidth = 4
        textView.isAutomaticTabExpansionEnabled = true
        textView.isAutomaticIndentEnabled = true
        textView.isAutomaticSymbolBalancingEnabled = true
        textView.highlightsCurrentLines = true
        textView.highlightsBraces = true
        textView.isEditable = true
        textView.shownInvisibles = Set(Invisible.allCases)
        textView.completionWordTypes = [.document, .syntax]
        textView.indentsWithTabKey = true
        textView.commentsOutAfterIndent = true
        textView.appendsCommentSpacer = true
        textView.highlightsSelectionInstance = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.writingToolsBehavior = .none
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false

        let scrollView = PathBarScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        scrollView.borderType = .noBorder
        // `PathBarScrollView` owns the top inset (toolbar + bar) and applies it
        // in the same pass that places the bar; AppKit's automatic insets
        // would update on their own schedule and briefly disagree with it.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = textView
        let ruler = LineNumberView(
            textView: textView,
            scrollView: scrollView,
            orientation: .verticalRuler
        )
        ruler.diffColors = AppTheme.shared.diffColors
        scrollView.verticalRulerView = ruler
        scrollView.autoresizingMask = [.width, .height]
        scrollView.backgroundColor = NSColor(AppTheme.shared.card)


        // The bar reports its own height from SwiftUI. `.fixedSize` measures
        // the content at its ideal height rather than whatever frame the host
        // currently has, so a squeezed frame can never feed back into the
        // measurement. This fires on every change — find bar shown, Replace
        // row toggled, results — and on the first render of a fresh editor,
        // which `.id(model.selectedFile)` builds on every file switch.
        let pathBarHost = NSHostingView(
            rootView: FilePathBar(model: model, session: session)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak scrollView] height in
                    scrollView?.barContentHeight = height
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(AppTheme.shared.card)
        )
        pathBarHost.wantsLayer = true
        pathBarHost.layer?.backgroundColor = NSColor(AppTheme.shared.card).cgColor

        // Minimum height until SwiftUI has measured the bar.
        let pathBarHeight: CGFloat = 28
        pathBarHost.sizingOptions = []
        pathBarHost.safeAreaRegions = []


        scrollView.pathBarHeight = pathBarHeight
        scrollView.pathBarHost = pathBarHost
        scrollView.addSubview(pathBarHost)
        scrollView.contentInsets.top = pathBarHeight

        if let layoutManager = textView.layoutManager as? LayoutManager {
            ruler.foldableRanges = FoldScanner.scanBraces(in: textView.string)
            ruler.onToggleFold = { [weak ruler, weak textView, weak layoutManager] range in
                guard let ruler, let textView, let layoutManager else { return }

                if let index = layoutManager.foldedRanges.firstIndex(of: range) {
                    layoutManager.foldedRanges.remove(at: index)
                } else {
                    // Process outer folds first so they hide any nested ellipses.
                    layoutManager.foldedRanges.append(range)
                    layoutManager.foldedRanges.sort { $0.location < $1.location }
                }

                layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
                layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
                textView.needsDisplay = true
                ruler.needsDisplay = true
            }
        }


        // Set the theme only after the text view is inside the scroll view:
        // `applyTheme()` asserts on `enclosingScrollView`.
        textView.theme = theme

        options.apply(to: textView)
        context.coordinator.textView = textView
        session.markdownFinder?.detach()
        session.textView = textView
        textStorage.delegate = context.coordinator
        context.coordinator.configureSyntax(for: fileURL, textStorage: textStorage, theme: textView.theme)
        context.coordinator.updateSelection()
        context.coordinator.updateChanges(savedText: savedText ?? text, fileURL: comparesWithGit ? fileURL : nil)
        session.applySourceNavigation(to: textView, fileURL: fileURL)

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? EditorTextView else { return }

        context.coordinator.text = $text
        options.apply(to: textView)

        // Push external text changes in without disrupting local editing.
        if textView.string != text {
            let selection = textView.selectedRange()
            (textView.layoutManager as? LayoutManager)?.foldedRanges.removeAll()
            textView.string = text
            (scrollView.verticalRulerView as? LineNumberView)?.foldableRanges = FoldScanner.scanBraces(in: text)
            let length = (text as NSString).length
            let location = min(selection.location, length)
            textView.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
            textView.undoManager?.removeAllActions()
            let lineEnding = text.lineEndingRanges().majorValue() ?? .lf
            textView.lineEnding = lineEnding
            (textView.layoutManager as? LayoutManager)?.lineEndingScanner.baseLineEnding = lineEnding
            context.coordinator.syntaxController?.parseIfNeeded()
            context.coordinator.updateSelection()
        }

        let theme = self.theme
        if textView.theme != theme {
            textView.theme = theme
            context.coordinator.updateTheme(theme)
        }
        // The change bars share the diff pane's colors.
        (scrollView.verticalRulerView as? LineNumberView)?.diffColors = AppTheme.shared.diffColors

        // Follow the file's language if it changed.
        context.coordinator.configureSyntax(for: fileURL, textStorage: textView.textStorage, theme: theme)
        context.coordinator.updateChanges(savedText: savedText ?? context.coordinator.savedText,
                                          fileURL: comparesWithGit ? fileURL : nil)
        session.applySourceNavigation(to: textView, fileURL: fileURL)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.syntaxController?.cancel()
        coordinator.stopChanges()
        coordinator.textView?.delegate = nil
        coordinator.textView?.textStorage?.delegate = nil
        coordinator.releaseSession()
    }

    /// SF Mono when available, falling back to the standard monospaced system face.
    ///
    /// Shared with the diff surface, which is this same text view read-only and
    /// has no business picking a face of its own.
    static let editorFont: NSFont = NSFont(name: "SFMono-Regular", size: 12)
        ?? .monospacedSystemFont(ofSize: 12, weight: .regular)


    // MARK: Coordinator

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {

        var text: Binding<String>
        private let session: EditorSession
        weak var textView: EditorTextView?
        var pathBarTopConstraint: NSLayoutConstraint?
        var pathBarHost: NSHostingView<FilePathBar>?


        private(set) var syntaxController: SyntaxController?
        private var syntaxName: String?
        var theme: Theme?
        private let changeService = EditorChangeService()
        private var changeTask: Task<Void, Never>?
        private var changeFileURL: URL?
        private(set) var savedText = ""
        private var comparedText: String?

        init(text: Binding<String>, session: EditorSession) {
            self.text = text
            self.session = session
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(refreshChanges),
                                                   name: NSApplication.didBecomeActiveNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(refreshChanges),
                                                   name: .editorGitBaselineDidChange, object: nil)
        }

        func updateChanges(savedText: String, fileURL: URL?) {
            guard self.savedText != savedText || changeFileURL != fileURL || comparedText != textView?.string else { return }
            self.savedText = savedText
            changeFileURL = fileURL
            refreshChanges()
        }

        @objc private func refreshChanges() {
            changeTask?.cancel()
            guard let textView else { return }
            let contents = textView.string
            comparedText = contents
            let baseline = savedText, url = changeFileURL
            changeTask = Task { [weak self, changeService] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                let changes = await changeService.changes(text: contents, savedText: baseline, fileURL: url)
                guard !Task.isCancelled, let self, self.ownsSession else { return }
                (self.textView?.enclosingScrollView?.verticalRulerView as? LineNumberView)?.lineChanges = changes
            }
        }

        func stopChanges() {
            changeTask?.cancel()
            NotificationCenter.default.removeObserver(self)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            updateSelection()
        }

        func updateSelection() {
            guard let textView, let scanner = (textView.layoutManager as? LayoutManager)?.lineEndingScanner else { return }
            let location = min(textView.selectedRange().location, scanner.length)
            let start = scanner.lineStartIndex(at: location)
            let column = (textView.string as NSString).substring(with: NSRange(start..<location)).count + 1
            let status = "Ln \(scanner.lineNumber(at: location)), Col \(column) · \(textView.lineEnding.label)"
            // AppKit can notify while SwiftUI is updating the representable.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.ownsSession else { return }
                self.session.position = status
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            self.text.wrappedValue = textView.string
            self.syntaxController?.parseIfNeeded()
            refreshChanges()
            refreshFolding(in: textView)
            updateSelection()
        }

        private func refreshFolding(in textView: NSTextView) {
            guard
                let rulerView = textView.enclosingScrollView?.verticalRulerView as? LineNumberView,
                let layoutManager = textView.layoutManager as? LayoutManager
            else { return }

            let updatedRanges = FoldScanner.scanBraces(in: textView.string)
            rulerView.foldableRanges = updatedRanges

            // Edits that move a brace invalidate the corresponding fold.
            guard !layoutManager.foldedRanges.isEmpty else { return }
            let validRanges = Set(updatedRanges.values)
            let previousCount = layoutManager.foldedRanges.count
            layoutManager.foldedRanges.removeAll { !validRanges.contains($0) }
            guard layoutManager.foldedRanges.count != previousCount else { return }

            let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
            layoutManager.invalidateGlyphs(forCharacterRange: fullRange, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
            textView.needsDisplay = true
        }

        // MARK: Syntax highlighting

        /// Re-applies the theme colors to the existing highlights.
        func updateTheme(_ theme: Theme) {
            self.theme = theme
            guard let controller = self.syntaxController else { return }
            controller.theme = theme
            controller.parseAll()
        }

        /// (Re)builds the syntax controller when the file's language changes.
        func configureSyntax(for fileURL: URL?, textStorage: NSTextStorage?, theme: Theme?) {
            self.theme = theme
            guard let textStorage else { return }

            let desiredName = fileURL.flatMap(SyntaxDefinition.syntaxName(for:))
            guard desiredName != self.syntaxName else { return }

            self.syntaxController?.cancel()
            self.syntaxName = desiredName
            textStorage.apply(highlights: [], theme: nil, in: NSRange(location: 0, length: textStorage.length))
            self.textView?.applySyntax(Syntax())

            guard let (syntax, name) = SyntaxDefinition.load(for: fileURL) else {
                self.syntaxController = nil
                publishSyntaxController()
                return
            }

            self.textView?.applySyntax(syntax)
            let controller = SyntaxController(textStorage: textStorage, syntax: syntax, name: name)
            controller.theme = theme
            controller.setupParser()
            self.syntaxController = controller
            publishSyntaxController()
        }

        /// Hands the shared session back when this editor goes away, so the
        /// header and footer stop reporting a text view that no longer exists.
        ///
        /// Deferred for the same reason as the other session writes — dismantle
        /// runs inside a SwiftUI update. Because switching files tears the old
        /// editor down and stands a new one up in the same pass, the deferred
        /// block can land after the replacement has already claimed the
        /// session; the identity check is what keeps it from clearing it.
        func releaseSession() {
            let retired = self.textView
            DispatchQueue.main.async { [session] in
                guard session.textView === retired else { return }
                session.textView = nil
                session.syntaxController = nil
                session.position = "Ln 1, Col 1"
            }
        }

        private func publishSyntaxController() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.ownsSession else { return }
                self.session.syntaxController = self.syntaxController
            }
        }

        /// False once a newer editor has claimed the shared session, which is
        /// how the deferred writes above avoid reporting a retired editor's
        /// state over the live one's.
        private var ownsSession: Bool {
            self.session.textView === self.textView
        }

        // MARK: NSTextStorageDelegate

        func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
            guard editedMask.contains(.editedCharacters) else { return }
            self.syntaxController?.invalidate(in: editedRange, changeInLength: delta)
        }
    }
}

enum FoldScanner {
    static func scanBraces(in string: String) -> [Int: NSRange] {
        let nsString = string as NSString
        var result: [Int: NSRange] = [:]
        var stack: [(line: Int, charIndex: Int)] = []
        var currentLine = 1

        for i in 0..<nsString.length {
            let ch = nsString.character(at: i)
            if ch == 10 { // '\n'
                currentLine += 1
            } else if ch == 123 { // '{'
                stack.append((line: currentLine, charIndex: i))
            } else if ch == 125, let open = stack.popLast() { // '}'
                if currentLine > open.line {
                    let foldStart = open.charIndex + 1
                    let foldLength = i - foldStart
                    if foldLength > 0 {
                        result[open.line] = NSRange(location: foldStart, length: foldLength)
                    }
                }
            }
        }
        return result
    }
}

final class PathBarScrollView: NSScrollView {
    weak var pathBarHost: NSView?
    var pathBarHeight: CGFloat = 28

    /// The bar's measured SwiftUI height (path row plus any find bar), pushed
    /// in by `onGeometryChange`. Zero until the first measurement.
    var barContentHeight: CGFloat = 0 {
        didSet {
            guard barContentHeight != oldValue else { return }
            needsLayout = true
        }
    }

    /// The bar's top edge follows `window.contentLayoutRect`, which moves
    /// without resizing this view — entering/leaving full screen, and the
    /// full-screen toolbar sliding in with the menu bar. None of those call
    /// `layout()` here, so the bar kept a stale offset and height while the
    /// clip view's automatic insets had already moved on.
    private var contentLayoutObservation: NSKeyValueObservation?
    private var windowObservers: [any NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        contentLayoutObservation = nil
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        guard let window else { return }

        contentLayoutObservation = window.observe(\.contentLayoutRect) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.needsLayout = true }
        }
        let names: [Notification.Name] = [
            NSWindow.didEnterFullScreenNotification,
            NSWindow.didExitFullScreenNotification,
            NSWindow.didResizeNotification,
        ]
        windowObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsLayout = true }
            }
        }
    }

    /// AppKit re-tiles on inset changes without always running `layout()`.
    override func tile() {
        super.tile()
        layoutPathBar()
    }

    override func layout() {
        super.layout()
        layoutPathBar()
    }

    private func layoutPathBar() {
        guard let pathBarHost else { return }

        let windowTopInset: CGFloat
        if let window = self.window {
            let contentTopInView = convert(NSPoint(x: 0, y: window.contentLayoutRect.maxY), from: nil).y
            windowTopInset = max(0, contentTopInView)
        } else {
            windowTopInset = 0
        }

        // Follow the bar's content: the find bar stacks under the path row.
        let height = max(pathBarHeight, ceil(barContentHeight))

        pathBarHost.frame = NSRect(
            x: 0,
            y: windowTopInset,
            width: bounds.width,
            height: height
        )
        // Keep the text below the bar; only write on change, since this
        // re-triggers layout.
        applyTopInset(windowTopInset + height)
        if subviews.last !== pathBarHost {
            addSubview(pathBarHost)
        }
    }

    /// Sets the top inset synchronously and keeps the text anchored, so the
    /// first lines are never left under the bar for a frame.
    ///
    /// - While the top of the document is showing (origin at or above 0 —
    ///   which includes a freshly built editor, whose origin is still 0),
    ///   the document is pinned to the new top.
    /// - Scrolled further down, the origin moves by the change, so the line
    ///   under the bar's old bottom edge stays right under its new one.
    private func applyTopInset(_ top: CGFloat) {
        let previous = contentInsets.top
        guard previous != top else { return }
        let clipView = contentView
        var origin = clipView.bounds.origin
        let showsDocumentTop = origin.y <= 0
        contentInsets.top = top
        origin.y = showsDocumentTop ? -top : max(origin.y - (top - previous), -top)
        clipView.scroll(to: origin)
        reflectScrolledClipView(clipView)
    }
}





extension NSColor {

    /// Builds a color from a CSS-style color code, for pasting swatches straight
    /// out of Xcode's color picker or a published theme.
    ///
    /// Anything ColorCode understands works: `#RRGGBB`, `#RRGGBBAA`, `#RGB`,
    /// `#RGBA`, `rgb(…)`/`rgba(…)`, `hsl(…)`/`hsla(…)`, `hwb(…)`, or a CSS
    /// keyword. The leading `#` is optional.
    ///
    /// The components are reinterpreted in sRGB, which is what Xcode's picker,
    /// `.xccolortheme` files, and every web tool mean by a hex triplet.
    /// ColorCode hands back `calibratedRGB` for CotEditor's sake, and taking
    /// those numbers at face value in that space measurably shifts saturated
    /// hues — a pasted swatch would not match its source.
    ///
    /// Traps on a malformed code instead of silently substituting a default, so
    /// a typo surfaces the first time the theme is built. Only use this for
    /// literals compiled into the app — user-supplied themes should come in
    /// through `Theme`'s decoder, which degrades to `Style.invalid` rather than
    /// crashing on bad input.
    ///
    /// - Parameters:
    ///   - colorCode: The color code to parse.
    ///   - alpha: An opacity to apply on top of the parsed color.
    static func hex(_ colorCode: String, alpha: CGFloat = 1) -> NSColor {
        guard let color = sRGB(colorCode: colorCode, alpha: alpha) else {
            preconditionFailure("Invalid color code “\(colorCode)” in the TypeNBash theme.")
        }
        return color
    }

    /// The non-trapping form of `hex(_:alpha:)`, for codes read back from user
    /// defaults, where a bad value should fall back rather than crash.
    static func sRGB(colorCode: String, alpha: CGFloat = 1) -> NSColor? {
        // Try the code as written, then with the `#` that bare hex digits omit.
        guard let parsed = NSColor(colorCode: colorCode) ?? NSColor(colorCode: "#" + colorCode) else {
            return nil
        }

        // Re-tag, don't convert: the parsed components are already the sRGB
        // values the code names, just labelled with the wrong color space.
        return NSColor(srgbRed: parsed.redComponent,
                       green: parsed.greenComponent,
                       blue: parsed.blueComponent,
                       alpha: parsed.alphaComponent * alpha)
    }

    /// This color as an sRGB `#RRGGBBAA` code — the inverse of
    /// `sRGB(colorCode:)`, used to store theme overrides.
    var sRGBColorCode: String? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
        // Extended-range components can fall outside 0...1; clamp before encoding.
        return "#" + components
            .map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }
            .joined()
    }
}
