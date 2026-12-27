import AppKit
import SwiftUI
@testable import TypeNBash

@main
struct CSVIntegrationChecks {
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        AppDefaults.register()
        let original = CSVTable(columns: ["Name", "Notes"], rows: [
            ["quoted \"name\"", "comma, newline\nnext"], ["", "line\r\nbreak"], ["", ""]
        ])
        let roundTrip = CSVEngine.parse(CSVEngine.generate(from: original))
        check(roundTrip.columns == original.columns && roundTrip.rows == original.rows,
              "CSV serialization preserves quotes, delimiters, newlines and empty cells")
        check(CSVEngine.parse("A\n\"\"").rows == [[""]], "Quoted empty final records survive parsing")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("fixture.csv")
        try Data("Name,Value\nold,1\nnext,2\n".utf8).write(to: url)
        let model = FileBrowserModel()
        model.select(WorkspaceFileEntry(url: url, isDirectory: false, byteCount: nil))
        for _ in 0..<100 {
            if case .table = model.preview { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .table(let dataset) = model.preview else { fatalError("CSV preview did not load") }
        let session = EditorSession()
        // The enclosing project window supplies the Save command to WorkspacePane.
        let host = NSHostingView(rootView: VStack(spacing: 0) {
            EditorSaveButton(model: model, session: session)
            WorkspacePane(model: model, session: session, showsBrowser: .constant(false))
        }.frame(width: 800, height: 400))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<20 {
            host.layoutSubtreeIfNeeded()
            if nativeTable(in: host) != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let grid = nativeTable(in: host) else { fatalError("Grid did not mount") }
        window.makeFirstResponder(grid)
        NSApp.activate()
        grid.editColumn(0, row: 0, with: nil, select: true)
        try await Task.sleep(for: .milliseconds(50))
        guard let editor = window.firstResponder as? NSTextView else { fatalError("Native field editor did not open") }
        editor.insertText("edited \"name\"", replacementRange: editor.selectedRange())
        check(session.hasPendingCSVEdit && !model.hasUnsavedChanges, "Typing enables Save before the cell is committed")
        try await Task.sleep(for: .milliseconds(50))
        let save = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                   characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)!
        check(window.performKeyEquivalent(with: save), "The project Save command handles Command-S while a cell is focused")
        for _ in 0..<100 {
            if !model.isSaving { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let saved = CSVEngine.parse(try String(contentsOf: url, encoding: .utf8))
        check(saved.rows[0][0] == "edited \"name\"" && !model.hasUnsavedChanges && !session.hasPendingCSVEdit,
              "Command-S commits the field editor and persists its latest text")
        grid.editColumn(0, row: 0, with: nil, select: true)
        let cancelEditor = window.firstResponder as! NSTextView
        cancelEditor.insertText("discard", replacementRange: cancelEditor.selectedRange())
        cancelEditor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        check(!session.hasPendingCSVEdit && !model.hasUnsavedChanges,
              "Escape discards the draft without dirtying the document")
        grid.editColumn(0, row: 0, with: nil, select: true)
        let tabEditor = window.firstResponder as! NSTextView
        tabEditor.insertText("tabbed", replacementRange: tabEditor.selectedRange())
        tabEditor.insertTab(nil)
        try await Task.sleep(for: .milliseconds(80))
        check(model.hasUnsavedChanges && window.firstResponder is NSTextView, "Tab commits and opens the next cell")
        guard case .table(let changed) = model.preview else { fatalError("Lost table") }
        check(changed.rows[0][0] == "tabbed", "Tab publishes the edited table to the model")
        session.commitCSVEdit?()
        grid.editColumn(0, row: 0, with: nil, select: true)
        let pending = window.firstResponder as! NSTextView
        pending.insertText("snapshot edit", replacementRange: pending.selectedRange())
        let live = try session.csvSnapshot()
        check(live.table.rows[0][0] == "snapshot edit" && !session.hasPendingCSVEdit,
              "Snapshot commits the active cell before reading data")

        grid.tableColumns[1].width = 180
        grid.moveColumn(1, toColumn: 0)
        grid.editColumn(0, row: 0, with: nil, select: true)
        let reorderedEditor = window.firstResponder as! NSTextView
        reorderedEditor.insertText("12", replacementRange: reorderedEditor.selectedRange())
        reorderedEditor.insertNewline(nil)
        check(dataset.rows[0] == ["snapshot edit", "12"], "Return writes the original column after a drag")
        dataset.apply(column: 1, direction: .ascending, filter: .init())
        try await Task.sleep(for: .milliseconds(100))
        grid.editColumn(0, row: 0, with: nil, select: true)
        let sortedEditor = window.firstResponder as! NSTextView
        sortedEditor.insertText("20", replacementRange: sortedEditor.selectedRange())
        _ = try session.csvSnapshot()
        check(dataset.rows[1][1] == "20" && dataset.arrangement.visibleRows == [0, 1],
              "A sorted edit updates its original record before re-sorting")
        dataset.renameColumn(1, to: "Renamed")
        try await Task.sleep(for: .milliseconds(100))
        check(grid.tableColumns[0].title == "Renamed" && grid.tableColumns[0].width == 180,
              "A rename preserves the native column order and width")
        model.save()
        for _ in 0..<100 where model.isSaving { try await Task.sleep(for: .milliseconds(20)) }
        let reordered = CSVEngine.parse(try String(contentsOf: url, encoding: .utf8))
        check(reordered.columns == ["Name", "Renamed"] && reordered.rows == dataset.rows,
              "Saving preserves source column order and writes renamed headers")

        dataset.columnFilter = " rena "
        try await Task.sleep(for: .milliseconds(100))
        let filtered = try session.csvSnapshot(scope: .visibleRows)
        check(!grid.tableColumns[0].isHidden && grid.tableColumns[1].isHidden &&
              filtered.table.columns == reordered.columns && !model.hasUnsavedChanges,
              "Column search only changes visibility and keeps every source column in exports")
        dataset.columnFilter = ""
        try await Task.sleep(for: .milliseconds(100))
        check(grid.tableColumns.allSatisfy { !$0.isHidden } && grid.tableColumns[0].width == 180,
              "Clearing search restores all columns and preserves their widths")

        let snapshotSession = EditorSession()
        let independent = CSVDataset(CSVTable(columns: ["value", "value"], rows: [
            ["1", "10"], ["", "20"], ["bad", "30"], ["Inf"], ["5", "50"]
        ]))
        snapshotSession.csvDataset = independent
        independent.apply(column: 0, direction: nil,
                          filter: CSVArrangement.Filter(condition: .doesNotContain, value: "bad"))
        let all = try snapshotSession.csvSnapshot()
        let visible = try snapshotSession.csvSnapshot(scope: .visibleRows)
        check(all.sourceRows == [0, 1, 2, 3, 4] && visible.sourceRows == [0, 1, 3, 4],
              "All-row snapshots preserve file order; filtered snapshots preserve record identity")
        independent.setValue("999", row: 0, column: 0)
        check(visible.table.rows[0][0] == "1", "Later edits do not mutate a snapshot")
        independent.apply(column: 1, direction: .descending, filter: CSVArrangement.Filter())
        let sorted = try snapshotSession.csvSnapshot(scope: .visibleRows)
        check(sorted.sourceRows == [4, 1, 0, 3], "Snapshots follow sorted display order without losing original row indices")
        let exported = CSVEngine.parse(visible.csvText)
        check(exported.rows == visible.table.rows, "Snapshot CSV serializes exactly the captured rows")
        independent.setValue("filled", row: 3, column: 1)
        check(independent.rows[3] == ["Inf", "filled"], "Editing a short row fills its missing cells")
        model.newFile()
        for _ in 0..<100 where session.csvDataset != nil { try await Task.sleep(for: .milliseconds(20)) }
        check(session.commitCSVEdit == nil, "Closing the table releases the native editor")
        do {
            _ = try session.csvSnapshot()
            preconditionFailure("Closed CSV should not remain available for snapshots")
        } catch CSVSnapshotError.noTable { }
        print("All CSV integration checks passed")
    }

    @MainActor static func nativeTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { nativeTable(in: $0) }.first
    }

    static func check(_ value: Bool, _ description: String) {
        precondition(value, description)
        print("PASS: \(description)")
    }
}
