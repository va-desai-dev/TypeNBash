import AppKit
import SwiftUI
import SyntaxFormat
import TextEditing

/// The UI bridge belongs to one editor, so toolbar actions never reach a terminal
/// or another window through the application-wide responder chain.
@Observable final class EditorSession {
    @ObservationIgnored weak var textView: EditorTextView?
    let language = EditorLanguageService()

    @ObservationIgnored weak var csvDataset: CSVDataset?
    @ObservationIgnored var commitCSVEdit: (() -> Void)?

    var mdViewSelection: MDViewStyle = .fancy
    var markdownFinder: MarkdownFindController?
    var findTextView: NSTextView? { markdownFinder?.textView ?? textView }
    var hasPendingCSVEdit = false
    var syntaxController: SyntaxController?
    var position = "Ln 1, Col 1"
    /// The jump bar follows the caret independently of the pinned declaration.
    var caretAnchorLocation = 0
    var selectedFontTraits: NSFontTraitMask = []
    var selectedHeadingLevel: Int? = 0
    var canSetHeadingLevel = false
    var selectionContainsList = false
    var canSetListKind = false

    /// Whether this editor's inline Find & Replace bar is showing.
    var isFindBarPresented = false

    /// Bumped every time the find field should take focus, so pressing ⌘F again
    /// while the bar is already open still moves the caret back into it.
    private(set) var findFocusRequest = 0

    /// ⌘F reaches the text view as `performTextFinderAction(_:)`, which posts
    /// `ShowFindInterfaceMessage`. The session owns this observer — not the bar —
    /// because the bar is only mounted once it is presented, so an observer
    /// inside it could never open it.
    @ObservationIgnored private var showFindObserver: NotificationCenter.ObservationToken?

    init() {
        showFindObserver = NotificationCenter.default.addObserver(for: TextFinder.ShowFindInterfaceMessage.self) { [weak self] message in
            guard let self, let client = message.client, client === self.findTextView else { return }
            self.find()
        }
    }

    private(set) var sourceNavigation: SourceNavigation?
    @ObservationIgnored private var appliedSourceNavigationID: UUID?

    struct SourceNavigation: Equatable {
        let id = UUID()
        let url: URL
        let text: String
        let range: NSRange
    }

    func revealSource(at url: URL, text: String, range: NSRange) {
        sourceNavigation = SourceNavigation(url: url, text: text, range: range)
    }

    /// Called when the matching source editor mounts or receives new content.
    func applySourceNavigation(to view: EditorTextView, fileURL: URL?) {
        guard let request = sourceNavigation, request.id != appliedSourceNavigationID,
              request.url == fileURL, request.text.utf8.elementsEqual(view.string.utf8),
              NSMaxRange(request.range) <= (view.string as NSString).length else { return }
        view.setSelectedRange(request.range)
        view.scrollRangeToVisible(request.range)
        if let window = view.window {
            window.makeFirstResponder(view)
            appliedSourceNavigationID = request.id
        }
    }

    func csvSnapshot(scope: CSVSnapshot.Scope = .allRows) throws -> CSVSnapshot {
        commitCSVEdit?()
        guard let csvDataset else { throw CSVSnapshotError.noTable }
        return csvDataset.snapshot(scope: scope)
    }

    /// The line prefix that delimits runnable cells in a script, as in RStudio,
    /// Positron and VS Code's Python interactive window.
    static let cellMarker = "# %%"

    func canRunFile(_ model: FileBrowserModel) -> Bool {
        let supported = ["r", "py", "sh", "zsh"].contains(model.selectedFile?.pathExtension.lowercased() ?? "")
        return supported
    }

    /// The text to hand the console: the selection, or the `# %%` cell the caret
    /// sits in when nothing is selected.
    ///
    /// This is the RStudio and Positron gesture. The console is the result
    /// surface — output lands there and stays there — so all this has to do is
    /// decide which lines to send.
    func consoleSnippet() -> String? {
        guard let textView else { return nil }
        let selection = textView.selectedString
        if !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return selection }

        let text = textView.string as NSString
        guard text.length > 0 else { return nil }
        var lines: [NSRange] = []
        var position = 0
        while position < text.length {
            let line = text.lineRange(for: NSRange(location: position, length: 0))
            lines.append(line)
            position = NSMaxRange(line)
        }
        guard !lines.isEmpty else { return nil }

        func isMarker(_ index: Int) -> Bool {
            text.substring(with: lines[index])
                .trimmingCharacters(in: .whitespaces)
                .hasPrefix(Self.cellMarker)
        }

        let caret = min(textView.selectedRange().location, text.length)
        var current = lines.lastIndex { $0.location <= caret } ?? 0
        // A caret resting on the delimiter means the cell it introduces.
        if isMarker(current) { current = min(current + 1, lines.count - 1) }

        var start = current
        while start > 0, !isMarker(start) { start -= 1 }
        if isMarker(start) { start += 1 }
        var end = current
        while end + 1 < lines.count, !isMarker(end + 1) { end += 1 }
        guard start <= end, end < lines.count else { return nil }

        let snippet = text.substring(with: NSRange(location: lines[start].location,
                                                   length: NSMaxRange(lines[end]) - lines[start].location))
        return snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : snippet
    }

    func perform(_ action: Selector) {
        guard let textView, let window = textView.window else { return }
        window.makeFirstResponder(textView)
        NSApp.sendAction(action, to: textView, from: nil)
    }

    /// Reveals the find bar and puts focus in its search field.
    func find() {
        guard let textView = findTextView else { return }

        // Seed the field from the selection, the way ⌘F does elsewhere on the
        // platform — but only on the way in, so re-invoking it does not discard
        // a search the user has already typed. Regex is switched off with it
        // because literal selections routinely contain metacharacters.
        if !self.isFindBarPresented {
            let selection = textView.selectedString
            if !selection.isEmpty, !selection.contains(where: \.isNewline) {
                TextFinderSettings.shared.findString = selection
                TextFinderSettings.shared.usesRegularExpression = false
            }
        }

        self.isFindBarPresented = true
        self.findFocusRequest += 1
    }

    /// Hides the find bar, drops the match highlighting, and hands focus back
    /// to the text view.
    func dismissFind() {
        self.isFindBarPresented = false
        guard let textView = findTextView else { return }
        textView.unhighlight(nil)
        textView.window?.makeFirstResponder(textView)
    }

    /// Runs a find action against this editor and no other.
    ///
    /// The find panel dispatched through `NSApp.sendAction(_:to:from:)` with a
    /// `nil` target, which walks the application-wide responder chain and can
    /// land on whichever text view happens to be first responder. Addressing
    /// the session's own text view keeps a window's search inside that window.
    func performFind(_ action: TextFinder.Action) {
        if let markdownFinder { markdownFinder.perform(action); return }
        guard let textView else { return }
        let item = NSMenuItem()
        item.tag = action.rawValue
        textView.performEditorTextFinderAction(item)
    }

    /// Runs the debounced search-as-you-type pass for this editor.
    func incrementalSearch() {
        if let markdownFinder { markdownFinder.incrementalSearch(); return }
        self.textView?.incrementalSearch(nil)
    }

    func select(_ range: NSRange) {
        guard let textView, NSMaxRange(range) <= (textView.string as NSString).length else { return }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }
}

struct EditorOptions: Equatable {
    var showsInvisibles = true
    var showsIndentGuides = true
    var showsLineNumbers = true
    var wrapsLines = true
    var automaticCompletion = true
    var usesSpaces = true
    var tabWidth = 4
    var showsChanges = true

    func apply(to canvas: CodeCanvasView) {
        let view = canvas.textView
        if view.showsInvisibles != showsInvisibles { view.showsInvisibles = showsInvisibles }
        if view.showsIndentGuides != showsIndentGuides { view.showsIndentGuides = showsIndentGuides }
        if let ruler = view.enclosingScrollView?.verticalRulerView as? LineNumberView {
            ruler.showsNumbers = showsLineNumbers
            ruler.showsChanges = showsChanges
            ruler.toolTip = showsChanges ? "Changes: Diff Additions = added, blue = modified, Diff Deletions = deleted" : nil
        }
        view.enclosingScrollView?.rulersVisible = showsLineNumbers || showsChanges
        canvas.setWrapping(wrapsLines)
        view.isAutomaticCompletionEnabled = automaticCompletion
        view.isAutomaticTabExpansionEnabled = usesSpaces
        if view.tabWidth != tabWidth { view.tabWidth = tabWidth }
    }
}

extension EditorTextView {
    func applySyntax(_ syntax: Syntax) {
        commentDelimiters = syntax.commentDelimiters
        indentTokens = syntax.indentation.blockDelimiters.compactMap {
            IndentToken(begin: $0.begin, end: $0.end, ignoreCase: $0.ignoreCase)
        }
        quoteDelimiters = syntax.stringDelimiters + syntax.characterDelimiters
        syntaxCompletionWords = syntax.completionWords
    }
}
