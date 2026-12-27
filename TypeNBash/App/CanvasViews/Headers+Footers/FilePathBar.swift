import SwiftUI
import SyntaxParsers
import LineEnding
import AppKit
import ColorCode

/// Xcode-style jump bar for the open file: one segment per folder from the
/// project root down to the file, each clickable to reveal it in the tree.
/// Goes inside a `PaneBar`; it draws no chrome of its own.
struct FilePathBar<Content: View>: View {
    let model: FileBrowserModel
    let session: EditorSession
    let showingContent: Bool
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme

    /// The open file and each folder above it, root first. Built as URLs, not a
    /// joined string, so every level stays a real location the tree can reveal.
    /// Stops at the project root (or the tree's folder outside a project), so the
    /// bar reads `Project › Sources › File.swift` rather than `/Users/…`.
    private var segments: [URL] {
        let root = (model.tree.navigationRoot ?? model.tree.directory).standardizedFileURL
        guard let file = model.selectedFile?.standardizedFileURL else {
            return [root]
        }
        var trail = [file]
        var folder = file.deletingLastPathComponent()
        while folder.pathComponents.count >= root.pathComponents.count,
              folder.pathComponents.starts(with: root.pathComponents) {
            trail.append(folder)
            if folder.pathComponents.count == root.pathComponents.count { break }
            folder = folder.deletingLastPathComponent()
        }
        return trail.reversed()
    }


    var body: some View {
        if showingContent {
            PaneBar(edge: .top, spacing: 6, showsDivider: true, isTransparent: true) {
                content
            }
        } else {
            bar
        }
    }

    private var bar: some View {
        let segments = segments
        return PaneBar(edge: .top, spacing: 6, showsDivider: true, isTransperent: true) {
                HStack {
                    ForEach(segments, id: \.self) { url in
                        let isFile = (model.selectedFile != nil && url == segments.last && !url.hasDirectoryPath)
                        Menu {
                            menuContent(url)
                        } label: {
                            segment(url, isFile: isFile)
                        }
                        .menuIndicator(.hidden)
                        .menuStyle(.button)
                        .buttonStyle(
                            .navigator(
                                icon: "",
                                isFirst: url == segments.first,
                                isLast: url == segments.last))
                        .help(url.path)
                        .disabled(url == segments.first)
                    }
                    editorOutlineContent
                }
        } accessory: {
            EditorStickyHeaderBar(session: session)
                .frame(maxWidth: .infinity)
                .background(AppTheme.shared.paneBackground)
            if session.isFindBarPresented {
                EditorFindBar(session: session)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var editorOutlineContent: some View {
        if let controller = session.syntaxController,
           let items = controller.outlineItems,
           // The symbol the caret sits in, like Xcode's jump bar; above the
           // first symbol there is nothing to name, so show the first one.
           let selected = items.item(at: session.caretAnchorLocation) ?? items.first(where: { !$0.isSeparator }) {
            Menu {
                ForEach(items) { item in
                    if item.isSeparator {
                        Divider()
                    } else {
                        Button { session.select(item.range) } label: {
                            customSegment(item.title)
                        }
                        .labelStyle(.titleAndIcon)
                    }
                }
            } label: {
                customSegment(selected.title)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.navigator(icon: ""))
            .help("Jump to Symbol")
            .accessibilityLabel("Jump to Symbol")
        } else {
            EmptyView()
        }
    }


    @ViewBuilder private func menuContent(_ url: URL) -> some View {
        let parentDir = url.deletingLastPathComponent()
        let items = directoryContents(of: parentDir)

        ForEach(items, id: \.self) { item in
            let isFile = !item.hasDirectoryPath
            Button {
                reveal(item, isFile: isFile)
            } label: {
                menuSegment(item, isFile: isFile)
                    .labelStyle(.titleAndIcon)
            }
        }
    }

    // 2. Dedicated label for NSMenu dropdown rows:
    private func menuSegment(_ url: URL, isFile: Bool) -> some View {
        Label {
            Text(url.lastPathComponent)
        } icon: {
            Image(nsImage: renderedMenuIcon(for: url, isFile: isFile))
        }
    }


    private func directoryContents(of directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    private func customSegment(_ label: String) -> some View {
        Label {
            Text(label)
                .foregroundStyle(AppTheme.shared.foreground)
        } icon: {
            FileTypeIconView(
                icon: .symbol("s.square.fill"),
                symbolStyle: AppTheme.shared.accent,
                renderingMode: .original
            )
        }
    }

    @ViewBuilder
    private func segment(_ url: URL, isFile: Bool) -> some View {
        let root = (model.tree.navigationRoot ?? model.tree.directory).standardizedFileURL
        let isRoot = url.standardizedFileURL == root
        Label {
            Text(url.lastPathComponent)
                .foregroundStyle(AppTheme.shared.foreground)
        } icon: {
            FileTypeIconView(
                icon: .icon(for: url, isDirectory: !isFile),
                symbolStyle: Color.accentColor,
                isRoot: isRoot,
                renderingMode: isRoot ? .template : .original
            )
        }
    }


    @MainActor
    private func renderedMenuIcon(for url: URL, isFile: Bool) -> NSImage {
        let icon = FileTypeIcon.icon(for: url, isDirectory: !isFile)

        var hasher = Hasher()
        hasher.combine(icon)
        hasher.combine(colorScheme)
        let cacheKey = NSNumber(value: hasher.finalize())

        if let cached = MenuIconCache.shared.object(forKey: cacheKey) {
            return cached
        }

        let view = FileTypeIconView(
            icon: icon,
            symbolStyle: Color.accentColor,
            renderingMode: .original
        )
        .environment(\.colorScheme, colorScheme)

        let renderer = ImageRenderer(content: view)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0

        guard let nsImage = renderer.nsImage else {
            return NSImage()
        }
        nsImage.isTemplate = false
        MenuIconCache.shared.setObject(nsImage, forKey: cacheKey)
        return nsImage
    }

    /// In the tree layout, folders and the file expand into view. In the list
    /// layout a folder becomes the listed directory.
    private func reveal(_ url: URL, isFile: Bool) {
        let tree = model.tree
        if isFile || tree.layout == .tree {
            tree.reveal(url)
        } else {
            tree.navigate(to: url)
        }
    }
}

private struct EditorStickyHeaderBar: NSViewRepresentable {
    let session: EditorSession

    func makeNSView(context: Context) -> StickyHeaderView { StickyHeaderView() }

    func updateNSView(_ view: StickyHeaderView, context: Context) {
        view.update(editor: session.textView, outline: session.syntaxController?.outlineItems ?? [])
    }
}

/// One declaration at the visible edge. AppKit includes this row in the clip
/// insets, so its height must never be added to the scroll position again.
final class StickyHeaderView: NSView {
    private weak var editor: EditorTextView?
    private var containers: [OutlineItem] = []
    private var rowHeight: CGFloat = 0
    private(set) var lineNumber: Int?
    private(set) var declaration: NSAttributedString?
    private var lineRange = NSRange()

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: rowHeight)
    }

    func update(editor: EditorTextView?, outline: [OutlineItem]) {
        if self.editor !== editor {
            NotificationCenter.default.removeObserver(self)
            self.editor = editor
            if let clip = editor?.enclosingScrollView?.contentView {
                for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: name, object: clip)
                }
            }
        }
        containers = outline.filter { $0.containerRange != nil }
        lineNumber = nil
        refresh()
    }

    @objc private func refresh() {
        guard !containers.isEmpty, let editor, let clip = editor.enclosingScrollView?.contentView,
              let layout = editor.layoutManager as? LayoutManager, let container = editor.textContainer,
              let storage = editor.textStorage, storage.length > 0, clip.bounds.width > 0 else {
            clear()
            return
        }

        let y = clip.bounds.minY + clip.contentInsets.top - editor.textContainerOrigin.y
        let index = layout.characterIndex(for: NSPoint(x: 0, y: max(0, y)), in: container,
                                          fractionOfDistanceBetweenInsertionPoints: nil)
        let scanner = layout.lineEndingScanner
        let top = scanner.lineStartIndex(at: min(index, storage.length))
        guard let item = containers.last(where: {
            $0.range.location < top && ($0.containerRange?.upperBound ?? 0) > top
        }), item.range.upperBound <= storage.length else {
            clear()
            return
        }

        let range = scanner.lineContentsRange(for: NSRange(location: item.range.location, length: 0))
        if lineNumber == nil || lineRange != range {
            lineRange = range
            let number = scanner.lineNumber(at: range.location)
            lineNumber = number
            let line = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            // CotEditor paints syntax colors as temporary layout attributes.
            layout.enumerateTemporaryAttribute(.foregroundColor, type: NSColor.self, in: range) { color, run, _ in
                line.addAttribute(.foregroundColor, value: color,
                                  range: NSRange(location: run.location - range.location, length: run.length))
            }
            declaration = line
            setAccessibilityLabel("Line \(number), \(line.string)")
        }
        let height = ceil(layout.lineHeight * editor.scale) + 1
        if rowHeight != height {
            rowHeight = height
            invalidateIntrinsicContentSize()
        }
        needsDisplay = true
    }

    private func clear() {
        guard rowHeight != 0 else { return }
        declaration = nil
        setAccessibilityLabel(nil)
        lineNumber = nil
        rowHeight = 0
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let scroll = editor.enclosingScrollView, let declaration, let lineNumber else { return }
        let gutter = scroll.rulersVisible ? scroll.verticalRulerView as? LineNumberView : nil
        let width = gutter?.ruleThickness ?? 0
        let row = NSRect(x: 0, y: 0, width: width, height: max(0, bounds.height - 1))
        gutter?.drawPinnedLine(lineNumber, in: row)
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: row.maxY, width: bounds.width, height: 1).fill()

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSRect(x: width, y: 0, width: max(0, bounds.width - width), height: row.height).clip()
        let origin = convert(editor.textContainerOrigin, from: editor)
        let scale = editor.scale
        NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
        declaration.draw(at: NSPoint(x: origin.x / scale + (editor.textContainer?.lineFragmentPadding ?? 0),
                                     y: (row.height / scale - declaration.size().height) / 2))
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor, let lineNumber, lineRange.upperBound <= (editor.textStorage?.length ?? 0) else { return }
        if let scroll = editor.enclosingScrollView, scroll.rulersVisible,
           let ruler = scroll.verticalRulerView as? LineNumberView, ruler.showsNumbers,
           convert(event.locationInWindow, from: nil).x < ruler.ruleThickness,
           let range = ruler.foldableRanges[lineNumber] {
            ruler.onToggleFold?(range)
        } else {
            editor.scrollRangeToVisible(lineRange)
        }
    }
}

private final class MenuIconCache {
    static let shared = NSCache<NSNumber, NSImage>()
}
