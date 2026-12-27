import AppKit
import PDFKit
import QuickLookUI
import SwiftUI
import WebKit
@testable import TypeNBash

/// Use actual file routing, the split accessory and an AppKit toolbar. Geometry
/// here is in window points, including PDFKit's magnified clip coordinates.
@main @MainActor
struct PreviewViewportIntegrationChecks {
    static func main() {
        setbuf(stdout, nil)
        NSApplication.shared.setActivationPolicy(.regular)
        AppDefaults.register()
        Task { @MainActor in
            do { try await run() } catch { fatalError("Preview checks failed: \(error)") }
            exit(0)
        }
        NSApp.run()
    }

    private static func backingPixels(_ view: NSView) -> Data {
        let scale = view.window!.backingScaleFactor
        let width = Int(ceil(view.bounds.width * scale)), height = Int(ceil(view.bounds.height * scale))
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        view.layer!.render(in: context)
        return Data(bytes: context.data!, count: width * height * 4)
    }

    static func run() async throws {
        let model = FileBrowserModel()
        let session = EditorSession()
        let split = ProjectSplitView<AnyView, AnyView, EmptyView, EmptyView>.Controller(
            editor: AnyView(WorkspacePane(model: model, session: session, showsBrowser: .constant(false))),
            header: AnyView(FilePathBar(model: model, session: session)), footer: EmptyView(), console: EmptyView())
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 800, height: 500),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbar = NSToolbar(identifier: "PreviewViewport")
        window.contentViewController = split
        window.setContentSize(NSSize(width: 800, height: 500))
        split.setConsoleHidden(true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        defer { window.close() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func settle() async throws { try await Task.sleep(for: .milliseconds(450)) }
        func checkFullscreen(_ checkLayout: () -> Void) async throws {
            guard ProcessInfo.processInfo.environment["TNB_TEST_FULLSCREEN"] == "1" else { return }
            window.collectionBehavior = .fullScreenPrimary
            for fullscreen in [true, false] {
                window.toggleFullScreen(nil)
                try await Task.sleep(for: .seconds(2))
                precondition(window.styleMask.contains(.fullScreen) == fullscreen)
                checkLayout()
            }
        }
        func open(_ name: String, _ data: Data) async throws {
            let file = root.appendingPathComponent(name)
            try data.write(to: file)
            model.select(WorkspaceFileEntry(url: file, isDirectory: false, byteCount: nil))
            for _ in 0..<100 {
                guard case .none = model.preview else { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try await settle()
        }
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let match = view as? T { return match }
            return view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
        func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }
        func check(_ scroll: NSScrollView, extra: CGFloat = 0) {
            let clip = scroll.contentView
            precondition(scroll.automaticallyAdjustsContentInsets && clip.automaticallyAdjustsContentInsets)
            precondition(abs(frame(scroll).maxY - window.contentView!.bounds.height) < 1)
            let top = frame(scroll).maxY - clip.contentInsets.top * scroll.magnification
            precondition(abs(top - frame(split.header).minY + extra) < 1, "Obscured preview in \(scroll)")
        }

        try await open("Long.md", Data(String(repeating: "# Title\n\nBody text\n\n", count: 80).utf8))
        guard let markdown = session.markdownFinder?.textView?.enclosingScrollView else { fatalError("Missing rich editor") }
        check(markdown)
        let clip = markdown.contentView
        precondition(abs(clip.bounds.minY + clip.contentInsets.top) < 1)
        clip.scroll(to: NSPoint(x: 0, y: 245 - clip.contentInsets.top))
        markdown.reflectScrolledClipView(clip)
        for shown in [true, false] {
            session.isFindBarPresented = shown
            try await settle()
            check(markdown)
            precondition(abs(clip.bounds.minY + clip.contentInsets.top - 245) < 1, "Find displaced Markdown")
        }
        try await open("Short.md", Data("Short document".utf8))
        guard let short = session.markdownFinder?.textView?.enclosingScrollView else { fatalError("Missing short document") }
        for shown in [true, false] {
            session.isFindBarPresented = shown
            try await settle()
            check(short)
            precondition(abs(frame(short.documentView!).minY - frame(short).minY) < 1, "Extra scroll range")
        }
        window.setContentSize(NSSize(width: 800, height: 615))
        try await settle()
        precondition(abs(frame(short.documentView!).minY - frame(short).minY) < 1, "Short editor failed to grow")
        print("PASS: rich Markdown, Find and short document sizing")

        let fields = (0..<12).map { "Field \($0)" }.joined(separator: ",")
        let rows = String(repeating: "0,1,2,3,4,5,6,7,8,9,10,11\n", count: 128)
        try await open("Rows.csv", Data((fields + "\n" + rows).utf8))
        guard let scroll = find(CSVTableScrollView.self, in: split.editor.view),
              let grid = scroll.documentView as? NSTableView, let header = grid.headerView,
              let index = scroll.verticalRulerView as? CSVCaseIndexRuler,
              let dataset = session.csvDataset else { fatalError("Missing CSV table") }
        func checkCSV() {
            check(scroll, extra: header.bounds.height)
            precondition(abs(frame(header).maxY - frame(split.header).minY) < 1, "Detached CSV header")
            precondition(abs(frame(header).minX - frame(grid).minX) < 1, "Header and columns diverged")
            precondition(abs(frame(scroll.indexCorner).minY - frame(header).minY) < 1)
            precondition(abs(frame(index).minX - frame(scroll).minX) < 1, "Detached row numbers")
        }
        func checkFirstCell() {
            checkCSV()
            precondition(abs(frame(grid).maxY - frame(header).minY) < 1, "Obscured first row")
            precondition(abs(frame(grid).minX - frame(index).maxX) < 1, "Obscured first column")
        }
        checkFirstCell()
        let revision = dataset.revision
        grid.scrollColumnToVisible(11)
        grid.scrollRowToVisible(85)
        try await settle()
        precondition(scroll.contentView.bounds.minX > 0 && scroll.contentView.bounds.minY > 0)
        let y = scroll.contentView.bounds.minY
        dataset.columnFilter = "Field 11"
        try await settle()
        checkCSV()
        precondition(abs(frame(grid).minX - frame(index).maxX) < 1, "Search left matching columns offscreen")
        precondition(abs(scroll.contentView.bounds.minY - y) < 1, "Column search displaced the visible rows")
        dataset.columnFilter = ""
        try await settle()
        checkCSV()
        precondition(abs(frame(grid).minX - frame(index).maxX) < 1, "Clearing search obscured the first column")
        grid.scrollColumnToVisible(11)
        // Compare live backing pixels with a complete redraw after fractional
        // scrolls in both directions: stale ruler labels must not accumulate.
        index.wantsLayer = true
        for offset: CGFloat in [600.5, 613, 637.5, 650, 626.5, 602, 0, 713.5] {
            scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(50))
            let livePixels = backingPixels(index)
            index.needsDisplay = true
            index.displayIfNeeded()
            precondition(livePixels == backingPixels(index), "Live ruler matches a clean redraw at scroll offset \(offset)")
        }

        for visible in [true, false, true] {
            window.toolbar?.isVisible = visible
            try await settle()
            checkCSV()
        }
        try await checkFullscreen(checkCSV)
        grid.scrollColumnToVisible(0)
        grid.scrollRowToVisible(0)
        try await settle()
        checkFirstCell()
        precondition(revision == dataset.revision && !model.hasUnsavedChanges)
        print("PASS: native CSV header and row ruler during two-axis scrolling and toolbar changes")

        let image = NSImage(size: NSSize(width: 400, height: 510), flipped: false) { rect in
            NSColor.orange.setFill()
            rect.fill()
            return true
        }
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try await open("Picture.png", png)
        guard let picture = find(NSImageView.self, in: split.editor.view),
              let imageScroll = picture.enclosingScrollView,
              let backdrop = find(NSBackgroundExtensionView.self, in: imageScroll) else { fatalError("Missing image backdrop") }
        func checkImage() {
            check(imageScroll)
            let visible = frame(imageScroll.documentView!)
            let content = frame(picture)
            precondition(abs(frame(backdrop).maxY - frame(imageScroll).maxY) < 1, "Backdrop stops below toolbar")
            precondition(abs(visible.maxY - frame(split.header).minY) < 1)
            precondition(abs(content.midX - visible.midX) < 1 && abs(content.midY - visible.midY) < 1)
            precondition(abs(min(content.minX - visible.minX, content.minY - visible.minY) - 16) < 1)
            precondition(abs(content.width / content.height - image.size.width / image.size.height) < 0.01)
            let mask = (backdrop.layer?.mask as? CAShapeLayer)?.path
            let toolbar = NSPoint(x: visible.midX, y: window.contentLayoutRect.maxY + 4)
            let margin = NSPoint(x: visible.midX, y: visible.maxY - 8)
            precondition(mask?.contains(backdrop.convert(toolbar, from: nil)) == true, "Toolbar lost image tint")
            precondition(mask?.contains(backdrop.convert(margin, from: nil)) == false, "Mirrored image in margin")
        }
        for size in [NSSize(width: 420, height: 720), NSSize(width: 650, height: 400)] {
            window.setContentSize(size)
            try await settle()
            checkImage()
        }
        for visible in [false, true] {
            window.toolbar?.isVisible = visible
            try await settle()
            checkImage()
        }
        try await checkFullscreen(checkImage)
        let pdf = PDFDocument()
        for i in 0..<4 { pdf.insert(PDFPage(image: image)!, at: i) }
        try await open("Pages.pdf", pdf.dataRepresentation()!)
        let viewer = find(PDFView.self, in: split.editor.view)!
        check(viewer.documentView!.enclosingScrollView!)
        let word = NSAttributedString(string: "First line\n" + String(repeating: "Document text\n", count: 100))
        let docx = try word.data(from: NSRange(location: 0, length: word.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        func checkWord() {
            guard let preview = find(QLPreviewView.self, in: split.editor.view),
                  let page = find(WKWebView.self, in: preview) else { fatalError("Missing DOCX renderer") }
            precondition(abs(frame(preview).maxY - window.contentView!.bounds.height) < 1)
            let top = frame(page).maxY - page.obscuredContentInsets.top
            precondition(abs(top - frame(split.header).minY) < 1, "Word content starts at \(top), expected \(frame(split.header).minY)")
        }
        for name in ["First.docx", "Second.docx"] {
            try await open(name, docx)
            for _ in 0..<100 {
                if let page = find(WKWebView.self, in: split.editor.view), page.bounds.height > 0 { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try await settle()
            checkWord()
        }
        for visible in [false, true] {
            window.toolbar?.isVisible = visible
            try await settle()
            checkWord()
        }
        try await checkFullscreen(checkWord)
        print("PASS: fitted image, PDFKit and Quick Look")

        let browser = BrowserModel(initialURL: nil)
        let page = browser.activeTab!.page
        split.header.rootView = AnyView(EmptyView())
        split.editor.rootView = AnyView(BrowserView(model: browser))
        try await settle()
        let request = URLRequest(url: URL(string: "https://fixture.invalid/")!)
        for try await _ in page.load(simulatedRequest: request, responseHTML: "<body style='height:3000px'>Top</body>") {}
        let web = find(WKWebView.self, in: split.editor.view)!
        func checkBrowser() {
            precondition(abs(frame(web).maxY - window.contentView!.bounds.height) < 1)
            let bars = web.obscuredContentInsets.top - web.safeAreaInsets.top
            precondition((68...72).contains(bars), "Expected two PaneBar rows, got \(bars)")
        }
        for visible in [true, false, true] {
            window.toolbar?.isVisible = visible
            try await settle()
            checkBrowser()
        }
        try await checkFullscreen(checkBrowser)
        let help = NSHostingController(rootView: HelpView())
        window.contentViewController = help
        try await settle()
        let guide = find(WKWebView.self, in: help.view)!
        precondition(abs(frame(guide).maxY - window.contentView!.bounds.height) < 1)
        precondition(abs(frame(guide).maxY - guide.obscuredContentInsets.top - window.contentLayoutRect.maxY) < 1)
        print("PASS: WebKit viewport, browser controls and Help")
    }
}
