import AppKit
import SwiftUI
@testable import TypeNBash

/// Exercise the native accessory and the editor in the same full-size window.
/// Run with TNB_TEST_FULLSCREEN=1 to include the animated Space transitions.
@main @MainActor
struct EditorViewportIntegrationChecks {
    static func main() {
        setbuf(stdout, nil)
        NSApplication.shared.setActivationPolicy(.regular)
        AppDefaults.register()
        Task { @MainActor in
            await run()
            exit(0)
        }
        NSApp.run()
    }

    static func run() async {
        // A real match intentionally reveals itself and changes the scroll position.
        let pasteboard = NSPasteboard(name: .find)
        let previousFind = pasteboard.string(forType: .string)
        TextFinderSettings.shared.findString = ""
        defer {
            pasteboard.clearContents()
            if let previousFind { pasteboard.setString(previousFind, forType: .string) }
        }
        let model = FileBrowserModel()
        let session = EditorSession()
        let split = ProjectSplitView<WorkspacePane, FilePathBar, EmptyView, EmptyView>.Controller(
            editor: WorkspacePane(model: model, session: session, showsBrowser: .constant(false)),
            header: FilePathBar(model: model, session: session), footer: EmptyView(), console: EmptyView())
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 800, height: 500),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbar = NSToolbar(identifier: "EditorViewport")
        window.contentViewController = split
        window.setContentSize(NSSize(width: 800, height: 500))
        split.setConsoleHidden(true)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        await settle()
        let header = split.header
        let pathHeight = header.frame.height
        await checkDeclaration(model: model, session: session, header: header)
        model.newFile()
        model.updatePreviewText(String(repeating: "short line\n", count: 1_000))
        await settle()
        precondition(header.frame.height == pathHeight, "An untitled file must clear the previous declaration")
        guard let view = session.textView, let scroll = view.enclosingScrollView,
              let canvas = scroll.documentView as? CodeCanvasView else { fatalError("Missing editor canvas") }
        let clip = scroll.contentView
        precondition(scroll.automaticallyAdjustsContentInsets && clip.automaticallyAdjustsContentInsets)
        func checkLayout() {
            let bar = header.convert(header.bounds, to: nil)
            let surface = scroll.convert(scroll.bounds, to: nil)
            precondition(bar.height > 0 && abs(bar.maxY - window.contentLayoutRect.maxY) < 1)
            precondition(abs(surface.maxY - window.contentView!.bounds.height) < 1, "Toolbar needs content behind it")
            precondition(abs(surface.maxY - bar.minY - clip.contentInsets.top * scroll.magnification) < 1)
            let width = clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
            precondition(width > 0 && abs(view.frame.width - width) < 1, "Wrapped editor must fit beside the ruler")
            precondition(canvas.frame.size == view.frame.size && view.frame.origin == .zero)
        }
        func checkFind() async {
            let anchor = clip.bounds.minY + clip.contentInsets.top
            let height = header.frame.height
            for shown in [true, false] {
                session.isFindBarPresented = shown
                await settle()
                checkLayout()
                precondition((header.frame.height > height) == shown)
                precondition(abs(clip.bounds.minY + clip.contentInsets.top - anchor) < 1, "Find displaced the document from \(anchor) to \(clip.bounds.minY + clip.contentInsets.top) (shown \(shown), fullscreen \(window.styleMask.contains(.fullScreen)))")
            }
        }

        checkLayout()
        precondition(clip.bounds.minY + clip.contentInsets.top <= view.textContainerInset.height)
        await checkFind()
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: 235 - clip.contentInsets.top))
        scroll.reflectScrolledClipView(clip)
        await checkFind()
        window.setContentSize(NSSize(width: 650, height: 550))
        await settle()
        checkLayout()
        precondition(abs(clip.bounds.minY + clip.contentInsets.top - 235) < 1, "Resize displaced the document")
        precondition(!scroll.allowsMagnification, "Pinch zoom must stay disabled")
        session.perform(#selector(EditorTextView.biggerFont(_:)))
        await settle()
        precondition(abs(scroll.magnification - 1.1) < 0.001)
        checkLayout()
        session.perform(#selector(EditorTextView.smallerFont(_:)))
        await settle()
        precondition(abs(scroll.magnification - 1) < 0.001)
        session.perform(#selector(EditorTextView.smallerFont(_:)))
        await settle()
        precondition(scroll.magnification < 1)
        session.perform(#selector(EditorTextView.resetFont(_:)))
        await settle()
        precondition(scroll.magnification == 1 && !scroll.allowsMagnification)
        checkLayout()
        precondition(abs(clip.bounds.minY + clip.contentInsets.top - 235) < 1, "Zoom reset displaced the document")
        if ProcessInfo.processInfo.environment["TNB_TEST_FULLSCREEN"] == "1" {
            window.collectionBehavior = .fullScreenPrimary
            NSApp.activate()
            for fullscreen in [true, false] {
                window.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(2))
                precondition(window.styleMask.contains(.fullScreen) == fullscreen)
                checkLayout()
                precondition(abs(clip.bounds.minY + clip.contentInsets.top - 235) < 1,
                             "Full-screen transition displaced the document")
                await checkFind()
            }
        }
        let end = NSRange(location: (view.string as NSString).length - 1, length: 1)
        view.scrollRangeToVisible(end)
        for _ in 0..<40 {
            if view.visibleRect.intersects(view.boundingRect(for: end)!) { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        precondition(view.visibleRect.intersects(view.boundingRect(for: end)!), "Last line must be reachable")
        model.updatePreviewText(String(repeating: "word ", count: 200))
        await settle()
        canvas.setWrapping(false)
        await settle()
        precondition(scroll.hasHorizontalScroller && canvas.frame.width > clip.bounds.width)
        canvas.setWrapping(true)
        await settle()
        precondition(!scroll.hasHorizontalScroller && view.textContainer!.size.width <= view.frame.width)
        checkLayout()
        print("PASS: editor accessory, native insets, Find anchoring, resizing, zoom, wrapping and document extent")
    }

    static func checkDeclaration(model: FileBrowserModel, session: EditorSession, header: NSView) async {
        func sticky(_ parent: NSView) -> StickyHeaderView? {
            if let view = parent as? StickyHeaderView { return view }
            return parent.subviews.lazy.compactMap { sticky($0) }.first
        }
        let pathHeight = header.frame.height
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Pinned-\(UUID()).swift")
        let padding = String(repeating: "        // pad\n", count: 40)
        let code = "// 🐝\npublic struct Outer {\n    let brace = \"}\"\n    // start\n    struct Inner {\n        // nested\n"
            + padding + "    }\n    // resumed\n" + padding + "}\n// outside\n" + padding
        try! code.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        model.select(WorkspaceFileEntry(url: file, isDirectory: false, byteCount: nil))
        for _ in 0..<100 {
            if session.syntaxController?.outlineItems?.contains(where: { $0.title == "Inner" }) == true { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        await settle()
        guard let view = session.textView, let clip = view.enclosingScrollView?.contentView,
              let row = sticky(header) else { fatalError("Missing editor or declaration header") }
        func move(_ target: String, line: Int?) async {
            let range = (view.string as NSString).range(of: target)
            let y = view.boundingRect(for: range)!.minY + 2
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y - clip.contentInsets.top))
            await settle()
            precondition(abs(clip.bounds.minY + clip.contentInsets.top - y) < 1, "Pin displaced the document")
            precondition(row.lineNumber == line && (row.frame.height > 0) == (line != nil), "Wrong scope at \(target)")
            precondition(header.frame.height == pathHeight + row.frame.height)
        }
        await move("public struct", line: nil)
        await move("// start", line: 2)
        await move("// nested", line: 5)
        let pinned = row.declaration!
        precondition(pinned.string == "    struct Inner {")
        let keyword = pinned.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor
        let identifier = pinned.attribute(.foregroundColor, at: 11, effectiveRange: nil) as? NSColor
        precondition(keyword != nil && identifier != nil && keyword != identifier)
        let height = row.frame.height
        let anchor = clip.bounds.minY + clip.contentInsets.top
        for shown in [true, false] {
            session.isFindBarPresented = shown
            await settle()
            precondition(row.lineNumber == 5 && abs(clip.bounds.minY + clip.contentInsets.top - anchor) < 1)
        }
        session.perform(#selector(EditorTextView.biggerFont(_:)))
        await settle()
        precondition(row.lineNumber == 5 && row.frame.height > height)
        session.perform(#selector(EditorTextView.resetFont(_:)))
        await settle()
        await move("// resumed", line: 2)
        await move("// outside", line: nil)
        await move("// nested", line: 5)
        model.updatePreviewText(code.replacingOccurrences(of: "struct Inner", with: "struct After"))
        for _ in 0..<100 {
            if row.declaration?.string == "    struct After {" { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        precondition(row.declaration?.string == "    struct After {", "Reparse left the old declaration pinned")
        print("PASS: pinned declarations follow nested types, syntax colors, edits and magnification")
    }

    static func settle() async { try? await Task.sleep(for: .milliseconds(450)) }
}
