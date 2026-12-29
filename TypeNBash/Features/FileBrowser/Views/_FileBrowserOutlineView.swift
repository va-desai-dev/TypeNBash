//
//  FileBrowserOutlineView.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 12/28/26.
//


import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist. Only the file tree reads it, so drags from
    /// other apps never land as moves.
    nonisolated static let fileTreeItem = UTType(exportedAs: "VD.TypeNBash.file-tree-item")
}
extension NSPasteboard.PasteboardType {
    static let fileTreeDragItem = NSPasteboard.PasteboardType(UTType.fileTreeItem.identifier)
}


struct FileBrowserOutlineView: NSViewRepresentable {
    @Bindable var tree: FileTreeModel
    let isLocal: Bool
    /// Names the delete command: to the Trash locally, permanent over SSH.
    let deletionIsRecoverable: Bool
    let onOpen: (WorkspaceFileEntry) -> Void
    let onOpenInTerminal: (WorkspaceFileEntry) -> Void
    /// Asks for a new name; the caller prompts for it.
    let onRename: (WorkspaceFileEntry) -> Void
    /// Asks to delete; the caller confirms first.
    let onDelete: (WorkspaceFileEntry) -> Void
    /// Moves dragged rows into a folder.
    let onDropItems: ([FileTreeDragItem], URL) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.backgroundColor = NSColor(AppTheme.shared.sidePaneBackground)
        // The bars around the pane are SwiftUI's and opaque; AppKit insetting
        // for them too makes the content jump as layout settles.
        scrollView.automaticallyAdjustsContentInsets = false

        let outlineView = FileTreeOutlineView()
        outlineView.headerView = nil
        outlineView.backgroundColor = .clear
        outlineView.style = .sourceList
        outlineView.floatsGroupRows = false
        outlineView.indentationPerLevel = 14
        outlineView.rowSizeStyle = .custom
        outlineView.rowHeight = 32
        outlineView.intercellSpacing = NSSize(width: 0, height: 2)
        outlineView.selectionHighlightStyle = .regular
        outlineView.allowsMultipleSelection = false
        outlineView.autosaveExpandedItems = false
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MainColumn"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        outlineView.delegate = context.coordinator
        outlineView.dataSource = context.coordinator
        outlineView.target = context.coordinator
        outlineView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))

        // NSView's own menu(for:) shows this on right-click and highlights
        // the clicked row; the coordinator fills it in for that row.
        let menu = NSMenu()
        menu.delegate = context.coordinator
        outlineView.menu = menu

        let coordinator = context.coordinator
        outlineView.onOpenSelection = { [weak coordinator] in coordinator?.openSelection() ?? false }
        outlineView.onDeleteSelection = { [weak coordinator] in coordinator?.deleteSelection() ?? false }

        outlineView.registerForDraggedTypes([.fileTreeDragItem])
        outlineView.setDraggingSourceOperationMask(.move, forLocal: true)

        scrollView.documentView = outlineView
        outlineView.sizeLastColumnToFit()
        coordinator.outlineView = outlineView
        coordinator.apply(tree)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(tree)
    }
}


/// A row being dragged within a file tree. `source` is the tree it came
/// from, so a drop into another window's tree — whose paths may be another
/// host's — is refused.
nonisolated struct FileTreeDragItem: Codable, Transferable {
    let source: UUID
    let path: String
    let isDirectory: Bool

    var entry: WorkspaceFileEntry {
        WorkspaceFileEntry(url: URL(filePath: path, directoryHint: isDirectory ? .isDirectory : .notDirectory),
                           isDirectory: isDirectory, byteCount: nil)
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .fileTreeItem)
    }
}

/// How fast a drag held near the list's top or bottom edge scrolls it. Kept
/// apart from the view so it can be checked without a real drag session.
nonisolated enum FileTreeAutoscroll {
    /// The band inside each edge that scrolls, and how far past the edge the
    /// pointer can stray, over a header or footer, and still scroll at full speed.
    static let edge: CGFloat = 36
    static let overshoot: CGFloat = 40
    /// Points per frame at the edge itself.
    static let maxStep: CGFloat = 16

    /// Points to scroll this frame, given how far the pointer is inside the
    /// list's top and bottom edges: negative is up, positive down, faster
    /// nearer the edge, and nil anywhere else.
    static func step(fromTop top: CGFloat, fromBottom bottom: CGFloat) -> CGFloat? {
        func speed(_ distance: CGFloat) -> CGFloat? {
            guard distance < edge, distance > -overshoot else { return nil }
            let closeness = min((edge - distance) / edge, 1)
            return max(2, maxStep * closeness)
        }
        if let up = speed(top), top <= bottom { return -up }
        if let down = speed(bottom) { return down }
        return nil
    }
}

/// Holds the list's scroll view without keeping it alive. Not observed:
/// nothing on screen changes when it's found.
private final class WeakScrollView {
    weak var view: NSScrollView?
}

/// Finds the AppKit scroll view behind a SwiftUI `List`, which auto-scroll
/// moves directly: SwiftUI reports no row positions as an AppKit list
/// scrolls, so they can't steer it.
struct ScrollViewLocator: NSViewRepresentable {
    let found: (NSScrollView) -> Void

    func makeNSView(context: Context) -> Probe { Probe(found: found) }
    func updateNSView(_ view: Probe, context: Context) { view.found = found }

    final class Probe: NSView {
        var found: (NSScrollView) -> Void
        init(found: @escaping (NSScrollView) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The list lays out alongside this background; look once it has.
            DispatchQueue.main.async { [weak self] in self?.locate() }
        }

        /// The innermost scroll view, near this probe, under its centre.
        private func locate() {
            guard window != nil else { return }
            let centre = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
            var ancestor = superview
            while let view = ancestor {
                let candidates = Self.scrollViews(in: view).filter {
                    $0.convert($0.bounds, to: nil).contains(centre)
                }
                if let match = candidates.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                    return found(match)
                }
                ancestor = view.superview
            }
        }

        private static func scrollViews(in view: NSView) -> [NSScrollView] {
            view.subviews.flatMap { child -> [NSScrollView] in
                (child as? NSScrollView).map { [$0] } ?? scrollViews(in: child)
            }
        }
    }
}


//MARK: FileBrowser core sidebar tab
/// Finder-style pane beside the console. Works for both the local and SSH
/// Workspace filesystems since it talks only to `FileBrowserModel`.
struct FileBrowserView: View {
    @Bindable var model: FileBrowserModel
    /// Whether the workspace is local (enables app-open / reveal actions).
    var isLocal = true


    /// Requests that the console cd to this entry's directory.
    var onOpenInTerminal: (WorkspaceFileEntry) -> Void = { _ in }
    @State private var pendingDeletion: WorkspaceFileEntry?
    @State private var renaming: WorkspaceFileEntry?
    @State private var newName = ""
    /// A failed delete or rename: its title and message.
    @State private var failure: (title: String, message: String)?


    var body: some View {
        FileBrowserList(
            tree: model.tree,
            isLocal: isLocal,
            deletionIsRecoverable: model.deletionIsRecoverable,
            onOpen: model.select,
            onOpenInTerminal: onOpenInTerminal,
            onRename: { entry in
                newName = entry.label
                renaming = entry
            },
            onMove: { entry, folder in
                Task {
                    if let message = await model.move(entry, into: folder) { failure = ("Couldn’t Move", message) }
                }
            },
            onDelete: { pendingDeletion = $0 }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .overlay { listOverlay }
        // Always confirmed, even for the Trash: a folder takes everything in it.
        .confirmationDialog(deletionTitle, isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { entry in
            Button(model.deletionIsRecoverable ? "Move to Trash" : "Delete", role: .destructive) {
                Task {
                    if let message = await model.delete(entry) { failure = ("Couldn’t Delete", message) }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: { entry in
            Text(deletionMessage(for: entry))
        }
        .alert("Rename", isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } }
        ), presenting: renaming) { entry in
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName
                Task {
                    if let message = await model.rename(entry, to: name) { failure = ("Couldn’t Rename", message) }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: { entry in
            Text("Enter a new name for “\(entry.label)”.")
        }
        .alert(failure?.title ?? "", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(failure?.message ?? "")
        }
    }

    private var deletionTitle: String {
        guard let entry = pendingDeletion else { return "" }
        return model.deletionIsRecoverable
            ? "Move “\(entry.label)” to the Trash?"
            : "Permanently delete “\(entry.label)”?"
    }

    private func deletionMessage(for entry: WorkspaceFileEntry) -> String {
        let what = entry.isDirectory ? "This folder and everything in it" : "This file"
        var message = model.deletionIsRecoverable
            ? "\(what) can be restored from the Trash."
            : "\(what) will be deleted from the remote host. This can’t be undone."
        if model.deletionDiscardsEdits(entry.url) {
            message += " The open file’s unsaved edits will be lost."
        }
        return message
    }

    @ViewBuilder var listOverlay: some View {
        if let error = model.tree.errorMessage {
            ContentUnavailableView(
                "Folder Unavailable",
                systemImage: "folder.badge.questionmark",
                description: Text(error)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if model.tree.rows.isEmpty && model.tree.filterMatches != nil {
            ContentUnavailableView.search(text: model.tree.filter)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if model.tree.rows.isEmpty && !model.tree.isLoading {
            ContentUnavailableView("Empty Folder", systemImage: "folder")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }
}

//MARK: Filebrowser/row primitive component TO BE REUSED
struct FileListRow<Tag: Hashable, LeadingItem: View, TrailingItem: View>: View {

    let filename: String
    let icon: FileTypeIcon
    let style: Color
    let selectionRender: Image.TemplateRenderingMode
    let tag: Tag
    let leadingItem: LeadingItem
    let trailingItem: TrailingItem

    init(
        filename: String,
        icon: FileTypeIcon,
        style: Color,
        selectionRender: Image.TemplateRenderingMode,
        tag: Tag,
        @ViewBuilder leadingItem: () -> LeadingItem = { EmptyView() },
        @ViewBuilder trailingItem: () -> TrailingItem
    ) {
        self.filename = filename
        self.icon = icon
        self.style = style
        self.selectionRender = selectionRender
        self.tag = tag
        self.leadingItem = leadingItem()
        self.trailingItem = trailingItem()
    }

    var body: some View {
        HStack(spacing: 8) {
            leadingItem
            FileTypeIconView(icon: icon, symbolStyle: style, renderingMode: selectionRender)
            Text(filename)
                .lineLimit(1)
                .foregroundStyle(AppTheme.shared.foreground)
                .truncationMode(.tail)
            Spacer()
            trailingItem
        }
        .frame(height: 24)
        .contentShape(Rectangle())
        .tag(tag)
    }
}

//MARK: FileTree ListView
/// The browser's rows, flat or as a tree. Every decision about what a click or
/// key does lives in `FileTreeModel`; this only draws rows and forwards input.
struct FileBrowserList: View {
    @Bindable var tree: FileTreeModel
    let isLocal: Bool
    /// Names the delete command: to the Trash locally, permanent over SSH.
    let deletionIsRecoverable: Bool
    let onOpen: (WorkspaceFileEntry) -> Void
    let onOpenInTerminal: (WorkspaceFileEntry) -> Void
    /// Asks for a new name; the caller prompts for it.
    let onRename: (WorkspaceFileEntry) -> Void
    /// Moves a dragged entry into a folder.
    let onMove: (WorkspaceFileEntry, URL) -> Void
    /// Asks to delete; the caller confirms first.
    let onDelete: (WorkspaceFileEntry) -> Void
    /// The row id a drag is over, or the root's key over empty space.
    @State private var dropTarget: String?
    /// The scroll view behind the list, found once it's on screen.
    @State private var scrollView = WeakScrollView()
    @State private var autoscrollTask: Task<Void, Never>?

    var body: some View {
        FileBrowserOutlineView(
            tree: tree,
            isLocal: isLocal,
            deletionIsRecoverable: deletionIsRecoverable,
            onOpen: onOpen,
            onOpenInTerminal: onOpenInTerminal,
            onRename: onRename,
            onDelete: onDelete,
            onDropItems: drop
        )
    }

    /// Only drags from this tree count; each item moves on its own.
    private func drop(_ items: [FileTreeDragItem], into folder: URL) -> Bool {
        dropTarget = nil
        let mine = items.filter { $0.source == tree.dragSourceID }
        for item in mine { onMove(item.entry, folder) }
        return !mine.isEmpty
    }
}


//MARK: Native outline: nodes, cells, coordinator

/// `NSOutlineView` with the two keys the tree adds: Return opens, ⌘⌫ deletes
/// (it still asks first). Arrows, type-select and the rest stay native.
final class FileTreeOutlineView: NSOutlineView {
    var onOpenSelection: (() -> Bool)?
    var onDeleteSelection: (() -> Bool)?

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
            case 36, 76: // Return, keypad Enter
                if onOpenSelection?() == true { return }
            case 51 where flags == .command: // ⌘⌫
                if onDeleteSelection?() == true { return }
            default:
                break
        }
        super.keyDown(with: event)
    }
}

/// One row's view: icon, name, and a trailing status. Plain AppKit, so a
/// scroll only re-points labels at new rows rather than laying out SwiftUI.
final class FileTreeCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("FileTreeCell")

    private let iconView = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let accessory = NSImageView()
    private var icon: FileTypeIcon?
    private let iconSize: CGFloat = 16

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.identifier

        iconView.imageScaling = .scaleProportionallyDown
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        nameField.lineBreakMode = .byTruncatingTail
        nameField.font = .preferredFont(forTextStyle: .body)

        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false

        accessory.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        accessory.contentTintColor = .tertiaryLabelColor
        accessory.setContentHuggingPriority(.required, for: .horizontal)

        // NSTableCellView recolours these for the selection on its own.
        imageView = iconView
        textField = nameField

        let stack = NSStackView(views: [iconView, nameField, spinner, accessory])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: iconSize + 3),
            iconView.heightAnchor.constraint(equalToConstant: iconSize + 3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ row: FileTreeRow, layout: FileTreeLayout) {
        nameField.stringValue = row.entry.label
        if icon != row.entry.icon {
            icon = row.entry.icon
            refreshIcon()
        }

        if row.isLoading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        spinner.isHidden = !row.isLoading

        if !row.isLoading, let failure = row.failure {
            accessory.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Failed")
            accessory.toolTip = failure
            accessory.isHidden = false
        } else if !row.isLoading, layout == .list, row.entry.isDirectory {
            accessory.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
            accessory.toolTip = nil
            accessory.isHidden = false
        } else {
            accessory.isHidden = true
        }
    }

    /// Set by `FileTreeRowView` whenever its row is selected, focused or not,
    /// as the SwiftUI row's `selectedID` check was.
    var isRowSelected = false {
        didSet { if oldValue != isRowSelected { refreshIcon() } }
    }

    /// Emphasized is a selected row in the focused outline: the selection
    /// tint changes from the foreground colour to the contrasting one.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { if oldValue != backgroundStyle { refreshIcon() } }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshIcon()
    }

    /// Mirrors `FileTypeIconView`: own colours when idle, flat (`.template`)
    /// on a selected row — in the foreground colour, or the contrasting
    /// selection colour while the outline has focus.
    private func refreshIcon() {
        guard let icon else { return }
        let isSelected = isRowSelected
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let foreground = NSColor(Color.foreground)
        let selectedTint = backgroundStyle == .emphasized ? NSColor.alternateSelectedControlTextColor : foreground
        iconView.removeAllSymbolEffects(animated: false)

        switch icon.glyph {
            case .material(let name):
                iconView.symbolConfiguration = nil
                let variant = !isDark && FileTypeIcon.lightVariants.contains(name) ? "\(name)_light" : name
                let image = NSImage(named: "material/\(variant)")
                if isSelected, let template = image?.copy() as? NSImage {
                    template.isTemplate = true
                    iconView.image = template
                    iconView.contentTintColor = selectedTint
                } else {
                    iconView.image = image
                    iconView.contentTintColor = nil
                }
            case .symbol(let name):
                // `.renderingMode(.original)` in the SwiftUI row: multicolor
                // where the symbol has it, the tint for the rest. Selected rows
                // draw flat, like `.template`.
                // The placeholder has no multicolor variant, and multicolor
                // mode ignores the tint, so its grey goes in as a palette.
                let size = NSImage.SymbolConfiguration(pointSize: iconSize, weight: .regular)
                    .applying(.init(colorRenderingMode: .gradient))
                let colors: NSImage.SymbolConfiguration = if isSelected {
                    .init(paletteColors: [selectedTint])
                } else if name == "questionmark.app.dashed" {
                    .init(paletteColors: [.secondaryLabelColor])
                } else {
                    .preferringMulticolor()
                }
                iconView.symbolConfiguration = size.applying(colors)
                iconView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
                iconView.contentTintColor = isSelected ? selectedTint : foreground
                addEffect(icon.effect)
            case .custom(let name):
                iconView.symbolConfiguration = .init(pointSize: iconSize, weight: .regular)
                let image = NSImage(symbolName: name, bundle: .main, variableValue: 1) ?? NSImage(named: name)
                iconView.image = image
                iconView.contentTintColor = isSelected ? selectedTint : Self.brandColor(icon.brandRGB) ?? foreground
                addEffect(icon.effect)
        }
    }

    private func addEffect(_ effect: FileTypeIcon.Effect?) {
        switch effect {
            case nil: break
            case .pulse: iconView.addSymbolEffect(.pulse)
            case .breathe: iconView.addSymbolEffect(.breathe)
            case .variableColor: iconView.addSymbolEffect(.variableColor.iterative)
            case .rotate: iconView.addSymbolEffect(.rotate)
        }
    }

    /// Near-black/white brand marks follow the appearance for contrast.
    private static func brandColor(_ rgb: UInt32?) -> NSColor? {
        guard let rgb else { return nil }
        let red = (rgb >> 16) & 0xFF, green = (rgb >> 8) & 0xFF, blue = rgb & 0xFF
        let high = max(red, green, blue), low = min(red, green, blue)
        if high - low <= 32 && (high <= 50 || low >= 210) { return .labelColor }
        return NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}

/// Tells its cell when the row is selected, so the icon can go flat the
/// moment the selection lands — not only once the outline has focus.
final class FileTreeRowView: NSTableRowView {
    override var isSelected: Bool {
        didSet { syncCells() }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? FileTreeCellView)?.isRowSelected = isSelected
    }

    private func syncCells() {
        for case let cell as FileTreeCellView in subviews { cell.isRowSelected = isSelected }
    }
}

/// A menu item that runs a closure; the menu owns it, so it can target itself.
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}

extension FileBrowserOutlineView {
    /// A row's identity for AppKit. Kept across updates — keyed by row id —
    /// so the outline holds on to expansion, selection and scroll position
    /// instead of treating every update as a brand-new tree.
    final class TreeNode: NSObject {
        var row: FileTreeRow
        var children: [TreeNode] = []

        init(row: FileTreeRow) {
            self.row = row
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        var parent: FileBrowserOutlineView
        weak var outlineView: NSOutlineView?

        private var rootNodes: [TreeNode] = []
        private var nodes: [String: TreeNode] = [:]
        private var appliedLayout: FileTreeLayout?
        private var appliedSelection: String?
        /// Set while the model is pushed into the outline, so the delegate
        /// callbacks that causes aren't read as user input and sent back.
        private var isApplyingModel = false

        /// How long a drag must rest on a closed folder before it opens.
        /// AppKit's own spring-loading opens almost on contact, so every
        /// folder a drag merely crosses would unfold.
        private static let springLoadDelay: Duration = .milliseconds(1200)
        /// True while a drag is over the outline; AppKit's expansion requests
        /// are refused then, and only the spring-load timer opens folders.
        private var isDragHovering = false
        /// The closed folder the drag is resting on, and the timer that opens it.
        private weak var springLoadNode: TreeNode?
        private var springLoadTask: Task<Void, Never>?

        init(parent: FileBrowserOutlineView) {
            self.parent = parent
        }

        private var tree: FileTreeModel { parent.tree }

        // MARK: Model → outline

        /// Brings the outline in line with `tree.rows` touching as little as
        /// it can: unchanged updates (most of them) do nothing, a folder that
        /// opened or was re-read reloads only its own children, and a row
        /// whose spinner or status changed just reconfigures its cell.
        func apply(_ tree: FileTreeModel) {
            let rows = tree.rows
            let layout = tree.layout
            let selectedID = tree.selectedID
            guard let outlineView else { return }

            let oldRootIDs = rootNodes.map(\.row.id)
            let oldChildIDs = nodes.mapValues { $0.children.map(\.row.id) }

            var newNodes: [String: TreeNode] = [:]
            var roots: [TreeNode] = []
            var stack: [TreeNode] = []
            var restyled: [TreeNode] = []
            for row in rows {
                let node: TreeNode
                if let existing = nodes[row.id] {
                    if existing.row != row { restyled.append(existing) }
                    existing.row = row
                    existing.children = []
                    node = existing
                } else {
                    node = TreeNode(row: row)
                }
                newNodes[row.id] = node
                while let last = stack.last, last.row.depth >= row.depth { stack.removeLast() }
                if let parentNode = stack.last { parentNode.children.append(node) } else { roots.append(node) }
                stack.append(node)
            }
            rootNodes = roots
            nodes = newNodes

            isApplyingModel = true
            defer { isApplyingModel = false }

            if layout != appliedLayout || roots.map(\.row.id) != oldRootIDs {
                appliedLayout = layout
                outlineView.reloadData()
            } else {
                // Display order puts a folder before anything inside it, so
                // skipping descendants of a reloaded folder avoids repeat work.
                var reloaded: [String] = []
                for row in rows {
                    guard let node = newNodes[row.id],
                          node.children.map(\.row.id) != (oldChildIDs[row.id] ?? []),
                          !reloaded.contains(where: { row.id.hasPrefix($0 + "/") }) else { continue }
                    reloaded.append(row.id)
                    outlineView.reloadItem(node, reloadChildren: true)
                }
                for node in restyled {
                    let index = outlineView.row(forItem: node)
                    guard index >= 0,
                          let cell = outlineView.view(atColumn: 0, row: index, makeIfNecessary: false) as? FileTreeCellView
                    else { continue }
                    cell.configure(node.row, layout: layout)
                }
            }

            // Expansion follows the model; display order opens parents first.
            for row in rows where row.entry.isDirectory {
                guard let node = newNodes[row.id] else { continue }
                let isOpen = outlineView.isItemExpanded(node)
                if row.isExpanded && !isOpen {
                    outlineView.expandItem(node)
                } else if !row.isExpanded && isOpen {
                    outlineView.collapseItem(node)
                }
            }

            let target = selectedID.flatMap { newNodes[$0] }.map { outlineView.row(forItem: $0) } ?? -1
            if target >= 0 {
                if outlineView.selectedRow != target {
                    outlineView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
                }
                // Only a selection made elsewhere (the editor, New File) scrolls.
                if selectedID != appliedSelection { outlineView.scrollRowToVisible(target) }
            } else if outlineView.selectedRow >= 0 {
                outlineView.deselectAll(nil)
            }
            appliedSelection = selectedID
        }

        // MARK: Data source

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let node = item as? TreeNode else { return rootNodes.count }
            return node.children.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let node = item as? TreeNode else { return rootNodes[index] }
            return node.children[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let node = item as? TreeNode else { return false }
            return node.row.entry.isDirectory && tree.layout == .tree
        }

        // MARK: Delegate

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            FileTreeRowView()
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? TreeNode else { return nil }
            let cell = outlineView.makeView(withIdentifier: FileTreeCellView.identifier, owner: self) as? FileTreeCellView
                ?? FileTreeCellView(frame: .zero)
            cell.configure(node.row, layout: tree.layout)
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isApplyingModel, let outlineView else { return }
            let node = outlineView.item(atRow: outlineView.selectedRow) as? TreeNode
            appliedSelection = node?.row.id
            tree.selectedID = node?.row.id
        }

        /// A click on the triangle, an arrow key or Option-click: the model
        /// opens the folder (and reads it); the outline follows on the next update.
        func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
            if isApplyingModel { return true }
            guard !isDragHovering, let node = item as? TreeNode, tree.layout == .tree, !tree.isFiltering else { return false }
            tree.setExpanded(node.row.entry.url, true)
            return true
        }

        func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
            if isApplyingModel { return true }
            guard let node = item as? TreeNode, !tree.isFiltering else { return false }
            tree.setExpanded(node.row.entry.url, false)
            return true
        }

        @objc func handleDoubleClick(_ sender: NSOutlineView) {
            guard let node = sender.item(atRow: sender.clickedRow) as? TreeNode else { return }
            parent.onOpen(node.row.entry)
        }

        private var selectedEntry: WorkspaceFileEntry? {
            guard let outlineView else { return nil }
            return (outlineView.item(atRow: outlineView.selectedRow) as? TreeNode)?.row.entry
        }

        func openSelection() -> Bool {
            guard let entry = selectedEntry else { return false }
            parent.onOpen(entry)
            return true
        }

        func deleteSelection() -> Bool {
            guard let entry = selectedEntry else { return false }
            parent.onDelete(entry)
            return true
        }

        // MARK: Drag & drop

        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
            guard let node = item as? TreeNode else { return nil }
            let entry = node.row.entry
            let dragItem = FileTreeDragItem(source: tree.dragSourceID, path: entry.url.path, isDirectory: entry.isDirectory)
            guard let data = try? JSONEncoder().encode(dragItem) else { return nil }
            let pasteboardItem = NSPasteboardItem()
            pasteboardItem.setData(data, forType: .fileTreeDragItem)
            return pasteboardItem
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            validateDrop info: any NSDraggingInfo,
            proposedItem item: Any?,
            proposedChildIndex index: Int
        ) -> NSDragOperation {
            guard info.draggingPasteboard.availableType(from: [.fileTreeDragItem]) != nil else { return [] }
            isDragHovering = true
            let point = outlineView.convert(info.draggingLocation, from: nil)
            scheduleSpringLoad(for: outlineView.item(atRow: outlineView.row(at: point)) as? TreeNode, in: outlineView)
            // A file passes the drop to the folder it's in.
            if let node = item as? TreeNode, !node.row.entry.isDirectory {
                outlineView.setDropItem(outlineView.parent(forItem: node), dropChildIndex: NSOutlineViewDropOnItemIndex)
            } else {
                outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
            }
            return .move
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            acceptDrop info: any NSDraggingInfo,
            item: Any?,
            childIndex index: Int
        ) -> Bool {
            endDragHover()
            guard let data = info.draggingPasteboard.data(forType: .fileTreeDragItem),
                  let dragItem = try? JSONDecoder().decode(FileTreeDragItem.self, from: data) else { return false }
            // Empty space is the folder being browsed.
            let folder: URL
            if let node = item as? TreeNode {
                folder = node.row.entry.isDirectory ? node.row.entry.url : node.row.entry.url.deletingLastPathComponent()
            } else {
                folder = tree.directory
            }
            return parent.onDropItems([dragItem], folder)
        }

        /// Drags start here, so this also covers one that leaves the outline
        /// and ends elsewhere or is cancelled.
        func outlineView(
            _ outlineView: NSOutlineView,
            draggingSession session: NSDraggingSession,
            endedAt screenPoint: NSPoint,
            operation: NSDragOperation
        ) {
            endDragHover()
        }

        /// Starts the open timer for a closed folder under the drag, keeps
        /// the running one while the drag stays on it, and cancels it as soon
        /// as the drag moves to another row.
        private func scheduleSpringLoad(for node: TreeNode?, in outlineView: NSOutlineView) {
            let candidate = node.flatMap { node -> TreeNode? in
                guard tree.layout == .tree, !tree.isFiltering,
                      node.row.entry.isDirectory, !outlineView.isItemExpanded(node) else { return nil }
                return node
            }
            guard candidate !== springLoadNode else { return }
            springLoadTask?.cancel()
            springLoadNode = candidate
            guard let candidate else { return }
            springLoadTask = Task { [weak self, weak outlineView, weak candidate] in
                try? await Task.sleep(for: Self.springLoadDelay)
                guard !Task.isCancelled, let self, let outlineView, let candidate,
                      candidate === self.springLoadNode else { return }
                // validateDrop stops when the drag leaves the outline, so
                // check the drag is still alive and still on this row.
                guard NSEvent.pressedMouseButtons & 1 != 0, let window = outlineView.window else {
                    return self.endDragHover()
                }
                let point = outlineView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                guard outlineView.visibleRect.contains(point),
                      outlineView.item(atRow: outlineView.row(at: point)) as? TreeNode === candidate else {
                    self.springLoadNode = nil
                    return
                }
                self.springLoadNode = nil
                self.tree.setExpanded(candidate.row.entry.url, true)
            }
        }

        private func endDragHover() {
            isDragHovering = false
            springLoadTask?.cancel()
            springLoadTask = nil
            springLoadNode = nil
        }

        // MARK: Context menu

        /// Built fresh for the right-clicked row each time the menu opens.
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let outlineView,
                  let node = outlineView.item(atRow: outlineView.clickedRow) as? TreeNode else { return }
            let entry = node.row.entry
            let parent = parent
            let tree = tree

            if parent.isLocal && !entry.isDirectory {
                menu.addItem(ClosureMenuItem("Open in Default App", symbol: "arrow.up.forward.app") {
                    NSWorkspace.shared.open(entry.url)
                })
            }
            if entry.isDirectory {
                if tree.layout == .tree {
                    menu.addItem(ClosureMenuItem("Open as Root", symbol: "folder") {
                        tree.navigate(to: entry.url)
                    })
                }
                menu.addItem(ClosureMenuItem("Open in Terminal", symbol: "terminal") {
                    parent.onOpenInTerminal(entry)
                })
            }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(ClosureMenuItem("Copy Path", symbol: "document.on.document") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.url.path, forType: .string)
            })
            if parent.isLocal {
                menu.addItem(ClosureMenuItem("Reveal in Finder", symbol: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                })
            }
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem("Rename…", symbol: "pencil") {
                parent.onRename(entry)
            })
            menu.addItem(ClosureMenuItem(parent.deletionIsRecoverable ? "Move to Trash…" : "Delete Permanently…",
                                         symbol: "trash") {
                parent.onDelete(entry)
            })
        }
    }
}
