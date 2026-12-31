import AppKit
import SwiftUI
import Invisible
import LineEnding
import SyntaxFormat
import SyntaxParsers
@testable import TypeNBash

/// Exercises the actual SwiftUI/AppKit bridge against the bundled grammars.
@main
struct EditorIntegrationChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            await run()
            exit(0)
        }
        NSApp.run()
    }

    @MainActor static func run() async {
        let mapURL = Bundle.main.url(forResource: "SyntaxMap", withExtension: "json")!
        let map = try! JSONDecoder().decode([String: [String: [String]]].self, from: Data(contentsOf: mapURL))
        check(!map.isEmpty, "The app includes a syntax map")
        for name in map.keys.sorted() {
            check(SyntaxDefinition.load(name: name) != nil, "Loads the bundled \(name) syntax")
        }
        for syntax in TreeSitterSyntax.allCases {
            check((try? LanguageRegistry.shared.parser(syntax: syntax)) != nil, "Loads \(syntax.rawValue) queries")
        }

        let findPasteboard = NSPasteboard(name: .find)
        let previousSearch = findPasteboard.string(forType: .string)
        defer {
            findPasteboard.clearContents()
            if let previousSearch { findPasteboard.setString(previousSearch, forType: .string) }
        }
        var contents = "func example() {\r\n    let exampleValue = 1\r\n}\r\n"
        let binding = Binding(get: { contents }, set: { contents = $0 })
        let session = EditorSession()
        let bridge = CodeEditorTextView(text: binding, fileURL: URL(filePath: "/tmp/example.swift"),
                                        options: EditorOptions(), session: session)
        let host = NSHostingView(rootView: bridge)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "CENTCOM Editor Integration Checks"
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        await settle()
        guard let view = session.textView else { fatalError("Editor did not mount") }
        window.makeFirstResponder(view)
        check(view.lineEnding == .crlf, "Preserves CRLF for inserted newlines")
        check(view.showsInvisibles && view.shownInvisibles == Set(Invisible.allCases), "Invisible glyph categories reach the layout manager")
        check(view.showsIndentGuides && view.enclosingScrollView?.rulersVisible == true, "Indent guides and line numbers enabled")
        check(!view.syntaxCompletionWords.isEmpty && !view.commentDelimiters.isEmpty && !view.indentTokens.isEmpty && !view.quoteDelimiters.isEmpty, "Swift grammar configures completion, comments, indentation, and quotes")
        check(view.isAutomaticCompletionEnabled, "Automatic completion enabled")
        check(session.syntaxController?.outlineItems?.contains(where: { $0.title.contains("example") }) == true, "Parser supplies the symbol navigator")

        // Exercise native completion with a language keyword and a document identifier.
        replace(view, with: "ret")
        var index = 0
        let keywords = view.completions(forPartialWordRange: NSRange(location: 0, length: 3), indexOfSelectedItem: &index) ?? []
        check(keywords.contains("return"), "Swift keyword completion returns return")
        view.insertCompletion("return", forPartialWordRange: NSRange(location: 0, length: 3), movement: NSReturnTextMovement, isFinal: true)
        check(view.string == "return" && contents == "return", "Accepting completion replaces the prefix and updates the binding")
        replace(view, with: "exampleValue\nexam")
        let words = view.completions(forPartialWordRange: NSRange(location: 13, length: 4), indexOfSelectedItem: &index) ?? []
        check(words.contains("exampleValue"), "Document identifier completion works")
        replace(view, with: "_exam")
        check(view.rangeForUserCompletion == NSRange(location: 0, length: 5), "Completion includes underscore at document start")

        replace(view, with: "let value = 1")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        send(view, key: "/", code: 44, modifiers: .command)
        check(view.string == "// let value = 1", "Command-/ comments the current line")
        send(view, key: "/", code: 44, modifiers: .command)
        check(view.string == "let value = 1", "Command-/ uncomments the line")
        send(view, key: "]", code: 30, modifiers: .command)
        check(view.string == "    let value = 1", "Command-] indents")
        send(view, key: "[", code: 33, modifiers: .command)
        check(view.string == "let value = 1", "Command-[ outdents")
        check(contents == view.string, "Editing commands update the SwiftUI binding")

        replace(view, with: "")
        view.insertText("\"", replacementRange: view.selectedRange())
        check(view.string == "\"\"" && view.selectedRange().location == 1, "Language quotes auto-pair")
        replace(view, with: "if true {")
        view.insertNewline(nil)
        check(view.string == "if true {\r\n    ", "Return applies language indentation and CRLF")

        replace(view, with: "first\r\nsecond")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        send(view, key: "\u{F701}", code: 125, modifiers: [.command, .option])
        check(view.string == "second\r\nfirst", "Move-line shortcut preserves contents and line endings")
        // Undo groups close at event boundaries, as they do between real keystrokes.
        await settle()
        session.perform(#selector(EditorTextView.duplicateLine(_:)))
        check(view.string.components(separatedBy: "first").count == 3, "Toolbar action duplicates the selected line")
        await settle()
        view.undoManager?.undo()
        check(view.string == "second\r\nfirst", "Line operation is undoable")

        var options = EditorOptions()
        options.showsInvisibles = false
        options.showsIndentGuides = false
        options.showsLineNumbers = false
        options.showsChanges = false
        options.wrapsLines = false
        options.automaticCompletion = false
        options.usesSpaces = false
        options.tabWidth = 2
        host.rootView = CodeEditorTextView(text: binding, fileURL: URL(filePath: "/tmp/example.swift"), options: options, session: session)
        await settle()
        check(!view.showsInvisibles && !view.showsIndentGuides && view.enclosingScrollView?.rulersVisible == false, "Display settings propagate to the mounted editor")
        check(!view.wrapsLines && view.enclosingScrollView?.hasHorizontalScroller == true, "Disabling wrapping enables horizontal scrolling")
        check(!view.isAutomaticCompletionEnabled && !view.isAutomaticTabExpansionEnabled && view.tabWidth == 2, "Editing settings propagate")

        host.rootView = CodeEditorTextView(text: binding, fileURL: URL(filePath: "/tmp/example.py"), options: options, session: session)
        await settle()
        replace(view, with: "value = 1")
        view.toggleComment(nil)
        check(view.string == "# value = 1", "Switching grammar changes comment delimiters to Python")
        host.rootView = CodeEditorTextView(text: binding, fileURL: URL(filePath: "/tmp/example.unknown"), options: options, session: session)
        await settle()
        check(view.syntaxCompletionWords.isEmpty && view.commentDelimiters.isEmpty && view.indentTokens.isEmpty && view.quoteDelimiters.isEmpty, "Plain text clears prior language behavior")
        check(session.syntaxController == nil && view.layoutManager?.syntaxHighlights().isEmpty == true, "Plain text clears the controller and old highlighting")

        // The original integration held the initial Binding forever. Replace it and edit.
        var replacementContents = "new document"
        let replacementBinding = Binding(get: { replacementContents }, set: { replacementContents = $0 })
        host.rootView = CodeEditorTextView(text: replacementBinding, fileURL: nil, options: options, session: session)
        await settle()
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.insertText("!", replacementRange: view.selectedRange())
        check(replacementContents == "new document!", "Coordinator uses the current binding after a view update")

        // The inline find bar opens against this editor and native find/replace
        // reaches its text.
        replace(view, with: "alpha beta alpha")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        TextFinderSettings.shared.findString = "beta"
        TextFinderSettings.shared.replacementString = "gamma"
        session.find()
        await settle()
        check(session.isFindBarPresented, "Find and Replace bar opens")
        session.performFind(.nextMatch)
        await settle()
        check((view.string as NSString).substring(with: view.selectedRange()) == "beta", "Find selects the requested match")
        session.performFind(.replace)
        await settle()
        check(view.string == "alpha gamma alpha", "Replace updates the matching text")
        session.dismissFind()
        // ⌘F is covered by `EditorFindBar`, which observes the text view's
        // request for the find interface. It is not mounted here — this harness
        // hosts the bare text view, without the header that carries the bar.

        // Render the production editor bridge using a self-contained source fixture.
        let previewSession = EditorSession()
        let preview = CodeEditorTextView(text: .constant("struct Example {\n    let title = \"CENTCOM\"\n\n    func greet() {\n        print(title)\n    }\n}\n"), fileURL: URL(filePath: "/tmp/Example.swift"), options: EditorOptions(), session: previewSession,
                                         savedText: "// Removed comment\nstruct Example {\n    let title = \"Old\"\n\n    func greet() {\n    }\n}\n", comparesWithGit: false)
            .preferredColorScheme(.dark)
        let previewHost = NSHostingView(rootView: preview)
        window.contentView = previewHost
        await settle()
        func findEditor(_ parent: NSView) -> EditorTextView? {
            if let editor = parent as? EditorTextView { return editor }
            return parent.subviews.compactMap { findEditor($0) }.first
        }
        let previewEditor = findEditor(previewHost)!
        let ruler = previewEditor.enclosingScrollView!.verticalRulerView as! LineNumberView
        let changes = ruler.lineChanges
        check(changes.lines[2] == .modified && changes.lines[5] == .added && changes.deletions == [1],
              "Live editor bridge publishes additions, modifications, and deletion anchors")
        func coloredRows(_ bitmap: NSBitmapImageRep, matching predicate: (NSColor) -> Bool) -> Int {
            (0..<bitmap.pixelsHigh).filter { y in
                (0..<bitmap.pixelsWide).contains { x in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return predicate(color)
                }
            }.count
        }
        if let bitmap = ruler.bitmapImageRepForCachingDisplay(in: ruler.bounds) {
            ruler.cacheDisplay(in: ruler.bounds, to: bitmap)
            let hasVisibleNumbers = (0..<bitmap.pixelsHigh).contains { y in
                (0..<bitmap.pixelsWide).contains { x in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return color.alphaComponent > 0.5 && color.redComponent > 0.4
                }
            }
            check(hasVisibleNumbers, "Line-number ruler draws visible glyphs in dark mode")
            check(coloredRows(bitmap) { $0.greenComponent > $0.redComponent * 1.4 && $0.greenComponent > $0.blueComponent * 1.2 } > 0,
                  "Added-line strip is visible")
            check(coloredRows(bitmap) { $0.blueComponent > $0.redComponent * 1.4 && $0.blueComponent > $0.greenComponent * 1.2 } > 0,
                  "Modified-line strip is visible")
            check(coloredRows(bitmap) { $0.redComponent > $0.greenComponent * 1.4 && $0.redComponent > $0.blueComponent * 1.2 } > 0,
                  "Deleted-line notch is visible")
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/centcom-editor-ruler.png"))
        }
        if let bitmap = previewHost.bitmapImageRepForCachingDisplay(in: previewHost.bounds) {
            previewHost.cacheDisplay(in: previewHost.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/centcom-editor-preview.png"))
        }
        let source = previewEditor.string
        let layout = previewEditor.layoutManager as! LayoutManager
        func clickFold(at token: String) {
            let range = (source as NSString).range(of: token)
            let row = ruler.convert(previewEditor.boundingRect(for: range)!, from: previewEditor)
            let control = NSRect(x: ruler.bounds.maxX - 14, y: row.minY, width: 14, height: row.height)
            // Unfolded chevrons are drawn only while the bracket is hovered.
            let point = ruler.convert(NSPoint(x: control.midX, y: control.midY), to: nil)
            ruler.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                      clickCount: 0, pressure: 0)!)
            let bitmap = ruler.bitmapImageRepForCachingDisplay(in: control)!
            ruler.cacheDisplay(in: control, to: bitmap)
            check(coloredRows(bitmap) { $0.redComponent > 0.4 && $0.alphaComponent > 0.5 } > 0,
                  "Fold chevron is visible beside \(token)")
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                           clickCount: 1, pressure: 1)!
            ruler.mouseDown(with: event)
            layout.ensureLayout(for: previewEditor.textContainer!)
        }
        clickFold(at: "func")
        check(layout.foldedRanges == [ruler.foldableRange(at: 4)!], "Clicking the inner chevron folds only the function")
        clickFold(at: "struct")
        var lines: [Int] = []
        previewEditor.enumerateLineFragments(in: previewEditor.range(for: previewEditor.visibleRect)!) { _, line, _ in
            lines.append(line)
        }
        check(lines == [1, 8], "Hidden lines and nested chevrons stay off the collapsed row")
        check(abs(layout.extraLineFragmentRect.minY - layout.lineHeight) < 0.1, "Collapsed block occupies one row")
        clickFold(at: "struct")
        check(layout.foldedRanges == [ruler.foldableRange(at: 4)!], "Reopening a parent preserves its nested fold")
        clickFold(at: "func")
        check(layout.foldedRanges.isEmpty && previewEditor.string == source, "Unfold restores the original text")

        let selected = previewEditor.selectedRange()
        let originalHeight = layout.extraLineFragmentRect.minY
        let titleRange = (source as NSString).range(of: "title")
        let titleRow = ruler.convert(previewEditor.boundingRect(for: titleRange)!, from: previewEditor)
        let show = ruler.changeMenu(at: NSPoint(x: 6, y: titleRow.midY))!
        check(show.items.first?.title == "Show Change", "The modified marker offers an inline preview")
        show.performActionForItem(at: 0)
        ruler.toggleChange(at: 5)
        let deletionY = ruler.convert(previewEditor.textContainerOrigin, from: previewEditor).y
        ruler.changeMenu(at: NSPoint(x: 6, y: deletionY))!.performActionForItem(at: 0)
        await settle()
        let strip = NSRect(x: 0, y: 0, width: 12, height: ruler.bounds.height)
        let markers = ruler.bitmapImageRepForCachingDisplay(in: strip)!
        ruler.cacheDisplay(in: strip, to: markers)
        check(coloredRows(markers) { $0.blueComponent > 0.5 && $0.blueComponent > $0.greenComponent * 1.2 } > 8 &&
              coloredRows(markers) { $0.greenComponent > 0.5 && $0.greenComponent > $0.redComponent * 1.4 } > 8 &&
              coloredRows(markers) { $0.redComponent > 0.5 && $0.redComponent > $0.greenComponent * 1.4 } > 8,
              "Expanded changes retain blue, green and red gutter pills")
        let oldTitle = previewEditor.inlineChanges[2]!
        check(oldTitle.removed?.string == "    let title = \"Old\"" && oldTitle.hunk.removed.first?.number == 3,
              "A replacement shows the original numbered Git row")
        check(previewEditor.inlineChanges[1]?.removed?.string == "// Removed comment" &&
              previewEditor.inlineChanges[5]?.removed == nil, "Deletions and additions expand independently")
        check(previewEditor.string == source && previewEditor.selectedRange() == selected && oldTitle.removed?.isEditable == false,
              "Showing changes preserves the buffer and selection")
        check(abs(layout.extraLineFragmentRect.minY - originalHeight - layout.lineHeight * 2) < 0.1,
              "Only the two removed lines consume additional editor rows")
        if let bitmap = previewHost.bitmapImageRepForCachingDisplay(in: previewHost.bounds) {
            previewHost.cacheDisplay(in: previewHost.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/centcom-editor-inline.png"))
        }
        let issues = previewEditor.issueOverlay!
        let warning = "Immutable value 'title' was never used"
        let note = "Replace the initialization with an assignment to '_' or remove it."
        issues.update([
            EditorDiagnostic(range: titleRange, line: 1, message: warning, severity: 2),
            EditorDiagnostic(range: titleRange, line: 1, message: note, severity: 3)
        ])
        issues.layoutSubtreeIfNeeded()
        let badges = issues.subviews.compactMap { $0 as? NSButton }
        check(badges.count == 1 && badges[0].title.hasPrefix("2"), "Multiple issues on a line share one control")
        let issueRow = issues.convert(previewEditor.boundingRect(for: titleRange)!, from: previewEditor)
        check(abs(badges[0].frame.midY - issueRow.midY) < 1, "Issue follows the live row below a removed Git line")
        badges[0].performClick(nil)
        let details = issues.subviews.compactMap { $0 as? NSScrollView }.first!
        let message = (details.documentView as! NSTextField).stringValue
        check(message.contains(warning) && message.contains(note), "Expanded issue block includes every message")
        if let bitmap = previewHost.bitmapImageRepForCachingDisplay(in: previewHost.bounds) {
            previewHost.cacheDisplay(in: previewHost.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/tnb-editor-issues.png"))
        }
        ruler.toggleChange(at: 1)
        clickFold(at: "struct")
        issues.layoutSubtreeIfNeeded()
        check(issues.subviews.isEmpty && issues.expandedLine == nil, "A collapsed scope hides its issues")
        check(oldTitle.removed?.isHidden == true && abs(layout.extraLineFragmentRect.minY - layout.lineHeight) < 0.1,
              "A folded parent hides its inline changes without leaving a gap")
        clickFold(at: "struct")
        check(oldTitle.removed?.isHidden == false, "Unfolding restores inline changes")
        issues.layoutSubtreeIfNeeded()
        check(issues.subviews.count == 1, "Unfolding restores the issue marker")
        issues.update([])
        let removedRow = ruler.convert(oldTitle.removed!.bounds, from: oldTitle.removed!)
        let hide = ruler.changeMenu(at: NSPoint(x: 6, y: removedRow.midY))!
        check(hide.items.first?.title == "Hide Change", "The removed row can collapse the whole change")
        hide.performActionForItem(at: 0)
        ruler.toggleChange(at: 5)
        check(previewEditor.inlineChanges.isEmpty && abs(layout.extraLineFragmentRect.minY - originalHeight) < 0.1,
              "Hiding changes restores the original layout")

        var gutterOptions = EditorOptions()
        gutterOptions.showsLineNumbers = false
        let wrappedText = String(repeating: "word ", count: 90)
        previewHost.rootView = CodeEditorTextView(text: .constant(wrappedText), fileURL: nil,
                                                 options: gutterOptions, session: previewSession,
                                                 savedText: "", comparesWithGit: false).preferredColorScheme(.dark)
        await settle()
        let wrappedEditor = previewSession.textView!
        let wrappedRange = NSRange(location: 145, length: 1)
        let wrappedIssues = wrappedEditor.issueOverlay!
        wrappedIssues.update([EditorDiagnostic(range: wrappedRange, line: 0, message: warning, severity: 2)])
        wrappedIssues.layoutSubtreeIfNeeded()
        let wrappedBadge = wrappedIssues.subviews.compactMap { $0 as? NSButton }.first!
        let fragment = wrappedIssues.convert(wrappedEditor.boundingRect(for: wrappedRange)!, from: wrappedEditor)
        check(abs(wrappedBadge.frame.midY - fragment.midY) < 1 && wrappedBadge.imagePosition == .imageOnly,
              "A packed wrapped fragment uses one compact issue icon")
        wrappedIssues.update([])
        let compactRuler = wrappedEditor.enclosingScrollView!.verticalRulerView!
        check(wrappedEditor.enclosingScrollView!.rulersVisible && compactRuler.ruleThickness == 12,
              "Changes remain visible in a compact gutter when line numbers are hidden")
        let wrappedBitmap = compactRuler.bitmapImageRepForCachingDisplay(in: compactRuler.bounds)!
        compactRuler.cacheDisplay(in: compactRuler.bounds, to: wrappedBitmap)
        check(coloredRows(wrappedBitmap) { $0.greenComponent > $0.redComponent * 1.4 && $0.greenComponent > $0.blueComponent * 1.2 } > 80,
              "Added-line marker spans wrapped fragments")
        previewHost.rootView = CodeEditorTextView(text: .constant("new\n"), fileURL: nil, options: gutterOptions,
                                                 session: previewSession, savedText: wrappedText + "\n",
                                                 comparesWithGit: false).preferredColorScheme(.dark)
        await settle()
        let replacement = previewSession.textView!
        let replacementRuler = replacement.enclosingScrollView!.verticalRulerView as! LineNumberView
        replacementRuler.toggleChange(at: 1)
        let baselineRow = replacement.inlineChanges[1]!.removed!
        let replacementLayout = replacement.layoutManager as! LayoutManager
        check(baselineRow.frame.height > replacementLayout.lineHeight * 2 &&
              abs(baselineRow.frame.maxY - replacement.boundingRect(for: NSRange(location: 0, length: 1))!.minY) < 0.1,
              "Wrapped baseline text ends where the editable line begins")
        replacementRuler.lineChanges = .init()
        check(replacement.inlineChanges.isEmpty && baselineRow.superview == nil && replacementLayout.inlineHeights.isEmpty,
              "Refreshing the baseline removes stale previews and their spacing")

        for contents in ["tail\n", ""] {
            previewHost.rootView = CodeEditorTextView(text: .constant(contents), fileURL: nil, options: gutterOptions,
                                                      session: previewSession, savedText: contents + "gone\n\n",
                                                      comparesWithGit: false).preferredColorScheme(.dark)
            await settle()
            let editor = previewSession.textView!
            let gutter = editor.enclosingScrollView!.verticalRulerView as! LineNumberView
            let manager = editor.layoutManager as! LayoutManager
            let anchor = contents.isEmpty ? 1 : 2
            let initial = manager.extraLineFragmentRect.minY
            gutter.toggleChange(at: anchor)
            check(abs(manager.extraLineFragmentRect.minY - initial - manager.lineHeight * 2) < 0.1,
                  "A trailing deletion reserves rows above the insertion point, including blank lines")
            gutter.showsChanges = false
            check(editor.inlineChanges.isEmpty && abs(manager.extraLineFragmentRect.minY - initial) < 0.1,
                  "Hiding changes clears the trailing preview")
        }
        print("All editor integration checks passed.")
        window.orderOut(nil)
    }

    @MainActor static func replace(_ view: EditorTextView, with text: String) {
        view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
        view.insertText(text, replacementRange: view.selectedRange())
        view.breakUndoCoalescing()
    }

    @MainActor static func send(_ view: EditorTextView, key: String, code: UInt16, modifiers: NSEvent.ModifierFlags) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                    timestamp: 0, windowNumber: view.window!.windowNumber, context: nil,
                                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
        check(view.performKeyEquivalent(with: event), "Shortcut handled by the focused editor")
    }

    @MainActor static func settle() async { try? await Task.sleep(for: .milliseconds(800)) }
    static func check(_ result: @autoclosure () -> Bool, _ message: String) {
        guard result() else { fatalError("FAIL: \(message)") }
        print("PASS: \(message)")
    }
}
