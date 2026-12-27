# The CSV snapshot

`EditorSession.csvSnapshot(scope:)` is how data leaves the grid. It commits an
active cell edit before reading storage, so the snapshot contains the latest
edits rather than only the saved file.

```swift
let snapshot = try session.csvSnapshot(scope: .visibleRows)
NSPasteboard.general.setString(snapshot.csvText, forType: .string)
```

The snapshot is an immutable `Sendable` value. Taking one is an explicit action,
not work performed while drawing, scrolling, or editing each cell, and later
edits never reach a snapshot already taken.

- `.allRows`: all records in file order, regardless of sorting/filtering.
- `.visibleRows`: all records passing the filters, in displayed sort order. This
  means the filtered dataset, not only the cells currently inside the viewport.
- `table`: headers and raw strings, including unsaved edits.
- `sourceRows`: zero-based original record indices, aligned with snapshot rows.
- `csvText`: serialized captured data with headers, suitable for pasting or for
  saving as the input to a script run in the project console.

The preview header's **Data** menu provides all-row and filtered-row CSV copy
actions built on this API.

Statistics are not part of TypeNBash. WriterTex, free on the App Store, carries
the point-and-click statistics suite built on the same kernel.
