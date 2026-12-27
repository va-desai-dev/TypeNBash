import AppKit
import SwiftUI

struct CSVPreviewView: View {
    let dataset: CSVDataset
    let session: EditorSession

    var body: some View {
        NativeCSVTable(dataset: dataset, session: session, revision: dataset.revision,
                       columnFilter: dataset.columnFilter.trimmingCharacters(in: .whitespaces))
            .ignoresSafeArea(.container, edges: .top)
    }
}

/// The project window owns these controls above the AppKit split.
struct CSVToolbarItems: ToolbarContent {
    let model: FileBrowserModel
    let session: EditorSession

    var body: some ToolbarContent {
        if case .table(_) = model.preview {
            ToolbarItem { TableDataMenu(session: session) }
        }
    }
}

private final class CSVTableView: NSTableView {
    weak var session: EditorSession?
    var activeColumn = 0

    func publishSelection() {
        guard let session, let dataset = session.csvDataset else { return }
        guard let row = dataset.arrangement.storageRow(selectedRow),
              tableColumns.indices.contains(activeColumn), !tableColumns[activeColumn].isHidden,
              let column = Int(tableColumns[activeColumn].identifier.rawValue) else {
            session.position = "No selection"
            return
        }
        session.position = "Row \(row + 1), Col \(column + 1)"
    }

    override func drawRow(_ row: Int, clipRect: NSRect) {
        if row.isMultiple(of: 2), !selectedRowIndexes.contains(row) {
            NSColor(AppTheme.shared.sidePaneBackground).setFill()
            rect(ofRow: row).fill()
        }
        super.drawRow(row, clipRect: clipRect)
    }

    // Preserve spreadsheet keyboard entry using the native field editor.
    override func keyDown(with event: NSEvent) {
        guard selectedRow >= 0, editedRow < 0, selectedRowIndexes.count == 1,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let first = tableColumns.firstIndex(where: { !$0.isHidden }) else {
            super.keyDown(with: event)
            return
        }
        if !tableColumns.indices.contains(activeColumn) || tableColumns[activeColumn].isHidden { activeColumn = first }
        switch event.keyCode {
        case 123, 124:
            let step = event.keyCode == 123 ? -1 : 1
            var next = activeColumn + step
            while tableColumns.indices.contains(next), tableColumns[next].isHidden { next += step }
            guard tableColumns.indices.contains(next) else { return }
            activeColumn = next
            scrollColumnToVisible(next)
            publishSelection()
        case 36, 76:
            editColumn(activeColumn, row: selectedRow, with: nil, select: true)
        default:
            guard let characters = event.characters, let scalar = characters.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(scalar), !(0xF700...0xF8FF).contains(scalar.value) else {
                super.keyDown(with: event)
                return
            }
            editColumn(activeColumn, row: selectedRow, with: nil, select: true)
            currentEditor()?.insertText(characters)
        }
    }
}

/// WriterTex's native table keeps display positions separate from file coordinates.
private struct NativeCSVTable: NSViewRepresentable {
    let dataset: CSVDataset
    let session: EditorSession
    let revision: Int
    let columnFilter: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {

        let table = CSVTableView()
        table.session = session
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear

        table.allowsColumnResizing = true
        table.allowsColumnReordering = true

        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.rowHeight = 22
        table.focusRingType = .none
        table.gridStyleMask = .solidVerticalGridLineMask
        table.allowsColumnSelection = true
        table.allowsMultipleSelection = true
        table.intercellSpacing = NSSize(width: 8, height: 2)
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.action = #selector(Coordinator.selectCell(_:))
        table.doubleAction = #selector(Coordinator.editCell(_:))
        table.pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryDefault)

        let scroll = CSVTableScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = true
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear

        let coordinator = context.coordinator
        coordinator.table = table
        session.csvDataset = dataset
        session.commitCSVEdit = { [weak coordinator] in coordinator?.commitEditing() }
        for index in dataset.columns.indices {
            let column = NSTableColumn(identifier: .init(String(index)))
            column.width = 150
            column.minWidth = 44
            column.isEditable = true
            let cell = NSTextFieldCell()
            cell.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            cell.textColor = NSColor(AppTheme.shared.foreground.mix(with: AppTheme.shared.card, by: 0.25))
            cell.isEditable = true
            cell.isScrollable = true
            cell.lineBreakMode = .byTruncatingTail
            cell.alignment = .right
            column.dataCell = cell
            table.addTableColumn(column)
        }
        scroll.documentView = table

        let index = CSVCaseIndexRuler(scrollView: scroll, orientation: .verticalRuler)
        index.ruleThickness = max(44, CGFloat(String(max(1, dataset.rows.count)).count) * 8 + 16)
        index.clipsToBounds = true
        index.clientView = table
        index.reservedThicknessForMarkers = 0
        index.reservedThicknessForAccessoryView = 0
        index.dataset = dataset
        scroll.verticalRulerView = index
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        scroll.addSubview(scroll.indexCorner)
        scroll.tile()
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.editBegan(_:)),
                                               name: NSControl.textDidBeginEditingNotification, object: table)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.editChanged(_:)),
                                               name: NSControl.textDidChangeNotification, object: table)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.editEnded(_:)),
                                               name: NSControl.textDidEndEditingNotification, object: table)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.commitEditing()
        coordinator.popover?.close()
        let session = coordinator.owner.session
        if session.csvDataset === coordinator.owner.dataset {
            session.commitCSVEdit = nil
            session.csvDataset = nil
            session.hasPendingCSVEdit = false
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var owner: NativeCSVTable
        weak var table: CSVTableView?
        var popover: NSPopover?
        private var displayedRevision = -1
        private var displayedColumns: [String] = []
        private var lastColumnFilter: String?
        private var editingPosition: (row: Int, column: Int)?

        init(_ owner: NativeCSVTable) { self.owner = owner }
        deinit { NotificationCenter.default.removeObserver(self) }

        func update(_ owner: NativeCSVTable) {
            self.owner = owner
            guard let table else { return }
            let names = owner.dataset.columns
            let renamed = displayedColumns != names
            if renamed || lastColumnFilter != owner.columnFilter {
                commitEditing()
                // Move off the trailing edge before shrinking the document. Otherwise
                // AppKit can preserve that edge and leave the matches offscreen.
                if lastColumnFilter != nil, lastColumnFilter != owner.columnFilter, let scroll = table.enclosingScrollView {
                    let clip = scroll.contentView
                    clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: clip.bounds.minY))
                    scroll.reflectScrolledClipView(clip)
                }
                for column in table.tableColumns {
                    guard let index = Int(column.identifier.rawValue) else { continue }
                    let title = names[index]
                    if renamed {
                        column.title = title
                        column.headerCell.attributedStringValue = NSAttributedString(string: title, attributes: [
                            .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize),
                            .foregroundColor: NSColor(AppTheme.shared.foreground)
                        ])
                    }
                    let hidden = !owner.columnFilter.isEmpty && !title.localizedCaseInsensitiveContains(owner.columnFilter)
                    if column.isHidden != hidden { column.isHidden = hidden }
                }
                if table.tableColumns.indices.contains(table.activeColumn), table.tableColumns[table.activeColumn].isHidden,
                   let first = table.tableColumns.firstIndex(where: { !$0.isHidden }) {
                    table.activeColumn = first
                }
                displayedColumns = names
                lastColumnFilter = owner.columnFilter
            }
            if displayedRevision != owner.revision {
                displayedRevision = owner.revision
                table.reloadData()
                table.enclosingScrollView?.verticalRulerView?.needsDisplay = true
                if table.selectedRow < 0 && table.numberOfRows > 0 {
                    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                }
            }
            table.publishSelection()
        }

        func numberOfRows(in tableView: NSTableView) -> Int { owner.dataset.arrangement.rowCount }

        func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
            guard let column = tableColumn.flatMap({ Int($0.identifier.rawValue) }),
                  let source = owner.dataset.arrangement.storageRow(row) else { return nil }
            return owner.dataset.value(row: source, column: column)
        }

        @objc func editBegan(_ notification: Notification) {
            guard let table, table.editedColumn >= 0,
                  let column = Int(table.tableColumns[table.editedColumn].identifier.rawValue),
                  let source = owner.dataset.arrangement.storageRow(table.editedRow) else { return }
            editingPosition = (source, column)
            table.activeColumn = table.editedColumn
            table.publishSelection()
        }

        func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
            guard let column = editingPosition?.column ?? tableColumn.flatMap({ Int($0.identifier.rawValue) }),
                  let source = editingPosition?.row ?? owner.dataset.arrangement.storageRow(row) else { return }
            editingPosition = nil
            owner.session.hasPendingCSVEdit = false
            owner.dataset.setValue(object as? String ?? "", row: source, column: column)
            // AppKit already updates this cell. Reloading here would tear down
            // the next field editor opened by native Tab/Return navigation.
            if !owner.dataset.arrangement.affectsArrangement(column: column) {
                displayedRevision = owner.dataset.revision
            }
        }

        func commitEditing() {
            guard let table, table.editedRow >= 0 else { return }
            table.window?.makeFirstResponder(table)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            table?.abortEditing()
            editingPosition = nil
            owner.session.hasPendingCSVEdit = false
            if let table { table.window?.makeFirstResponder(table) }
            return true
        }

        @objc func editChanged(_ notification: Notification) {
            guard let position = editingPosition, let editor = table?.currentEditor() else { return }
            owner.session.hasPendingCSVEdit = editor.string != owner.dataset.value(row: position.row, column: position.column)
        }

        @objc func editEnded(_ notification: Notification) {
            editingPosition = nil
            owner.session.hasPendingCSVEdit = false
        }

        @objc func editCell(_ sender: NSTableView) {
            guard sender.clickedRow >= 0, sender.clickedColumn >= 0,
                  sender.tableColumns[sender.clickedColumn].isEditable else { return }
            sender.editColumn(sender.clickedColumn, row: sender.clickedRow, with: nil, select: true)
        }

        @objc func selectCell(_ sender: NSTableView) {
            if sender.clickedColumn >= 0 { table?.activeColumn = sender.clickedColumn }
            table?.publishSelection()
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            table?.publishSelection()
        }

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            guard let column = Int(tableColumn.identifier.rawValue),
                  let position = tableView.tableColumns.firstIndex(of: tableColumn),
                  let header = tableView.headerView else { return }
            commitEditing()
            popover?.close()
            let dataset = owner.dataset
            let rules = dataset.arrangement
            let menu = CSVColumnArrangementMenu(
                columnName: dataset.columns[column],
                direction: rules.isSorted(column) ? rules.sortDirection : nil,
                filter: rules.filters[column] ?? .init(),
                onRename: { dataset.renameColumn(column, to: $0) }
            ) { direction, filter in
                dataset.apply(column: column, direction: direction, filter: filter)
            }
            let host = NSHostingController(rootView: menu)
            host.sizingOptions = .preferredContentSize
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentViewController = host
            self.popover = popover
            popover.show(relativeTo: header.headerRect(ofColumn: position), of: header, preferredEdge: .maxY)
        }
    }
}

/// Use the native table’s row frames and the original file’s row numbers.
final class CSVCaseIndexRuler: NSRulerView {
    weak var dataset: CSVDataset?
    private let numberCell: NSTextFieldCell = {
        let cell = NSTextFieldCell()
        cell.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        cell.alignment = .right
        cell.textColor = NSColor(AppTheme.shared.foreground)
        return cell
    }()

    override var requiredThickness: CGFloat {
        return ruleThickness
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let table = clientView as? NSTableView, let dataset else { return }
        NSColor(AppTheme.shared.sidePaneBackground).setFill()
        bounds.fill()
        let visible = table.rows(in: table.visibleRect)
        if visible.location != NSNotFound {
            for row in visible.location..<NSMaxRange(visible) {
                guard let source = dataset.arrangement.storageRow(row) else { continue }
                let frame = convert(table.rect(ofRow: row), from: table)
                if row % 2 == 1 {
                    NSColor(AppTheme.shared.paneBackground).setFill()
                    NSRect(x: 0, y: frame.minY, width: frame.width, height: frame.height).fill()
                }
                let cellFrame = frame.insetBy(dx: 0, dy: table.intercellSpacing.height / 2)
                numberCell.stringValue = String(source + 1)
                numberCell.draw(withFrame: NSRect(x: 4, y: cellFrame.minY,
                                                  width: bounds.width - 12, height: cellFrame.height), in: self)
            }
        }
    }
}

/// Cover the header where it scrolls behind the row numbers.
final class CSVTableScrollView: NSScrollView {
    let indexCorner: NSView = {
        let corner = NSView()
        corner.wantsLayer = true
        corner.layer?.backgroundColor = NSColor(AppTheme.shared.paneBackground).cgColor
        return corner
    }()

    private var lastLeadingInset: CGFloat = 0

    /// The clip view runs under the index ruler, which arrives as a leading content
    /// inset during tiling. AppKit shifts the origin for the top (header) inset but not
    /// this one, leaving the first column under the ruler; carry the delta ourselves.
    override func tile() {
        super.tile()
        let inset = contentView.contentInsets.left
        guard inset != lastLeadingInset else { return }
        let delta = inset - lastLeadingInset
        lastLeadingInset = inset
        var origin = contentView.bounds.origin
        origin.x -= delta
        contentView.scroll(to: origin)
        reflectScrolledClipView(contentView)
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard clipView === contentView, let ruler = verticalRulerView else { return }

        // The header's clip view carries the same leading inset but isn't moved
        // with the body when that inset changes; keep the variable names aligned.
        if let headerClip = (documentView as? NSTableView)?.headerView?.superview as? NSClipView,
           headerClip.bounds.origin.x != contentView.bounds.origin.x {
            headerClip.scroll(to: NSPoint(x: contentView.bounds.origin.x, y: headerClip.bounds.origin.y))
        }

        // NSRulerView caches tick marks. Row numbers need a fresh draw after scrolling.
        ruler.needsDisplay = true
    }

    override func layout() {
        super.layout()
        guard let ruler = verticalRulerView, let header = (documentView as? NSTableView)?.headerView else { return }
        let band = convert(header.bounds, from: header)
        indexCorner.frame = NSRect(x: ruler.frame.minX, y: band.minY,
                                  width: ruler.frame.width, height: band.height)
    }
}

struct CSVColumnArrangementMenu: View {
    private let onChange: (CSVArrangement.Direction?, CSVArrangement.Filter) -> Void
    private let onRename: (String) -> Void

    @State private var columnName: String
    @State private var direction: CSVArrangement.Direction?
    @State private var filter: CSVArrangement.Filter
    @FocusState private var nameFocused: Bool

    init(columnName: String,
         direction: CSVArrangement.Direction?,
         filter: CSVArrangement.Filter,
         onRename: @escaping (String) -> Void,
         onChange: @escaping (CSVArrangement.Direction?, CSVArrangement.Filter) -> Void) {
        self.onChange = onChange
        self.onRename = onRename
        _columnName = State(initialValue: columnName)
        _direction = State(initialValue: direction)
        _filter = State(initialValue: filter)
    }

    private var hasRules: Bool { direction != nil || filter.isActive }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Untitled Column", text: $columnName)
                .textFieldStyle(.plain)
                .font(.headline)
                .lineLimit(1)
                .foregroundStyle(Color.foreground)
                .focused($nameFocused)
                .onSubmit { onRename(columnName) }
                .onChange(of: nameFocused) { if !nameFocused { onRename(columnName) } }
            Divider()

            Text("Sort")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Sort", selection: $direction) {
                Text("None").tag(nil as CSVArrangement.Direction?)
                Text("A→Z").tag(CSVArrangement.Direction.ascending)
                Text("Z→A").tag(CSVArrangement.Direction.descending)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Divider()

            Text("Filter")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Condition", selection: $filter.condition) {
                ForEach(CSVArrangement.Condition.allCases) { condition in
                    Text(condition.rawValue).tag(condition)
                }
            }
            .labelsHidden()

            if filter.condition.needsValue {
                TextField("Value", text: $filter.value)
                    .textFieldStyle(.plain)
            }

            Divider()

            Button("Clear Column Rules") {
                direction = nil
                filter = CSVArrangement.Filter()
            }
            .disabled(!hasRules)
        }
        .focusEffectDisabled()
        .padding(12)
        .frame(width: 230)
        .tint(Color.accentColor)
        .onDisappear { onRename(columnName) }
        .onChange(of: direction) { _, newValue in onChange(newValue, filter) }
        .onChange(of: filter) { _, newValue in onChange(direction, newValue) }
    }
}
