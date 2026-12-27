import Foundation

/// An immutable copy of the open grid's cells, captured only when an action
/// (such as Copy CSV) requests it, so later edits never reach it.
nonisolated struct CSVSnapshot: Sendable {
    enum Scope: String, CaseIterable, Identifiable, Codable, Sendable {
        case allRows, visibleRows

        var id: String { self.rawValue }
        var label: String { self == .allRows ? "All rows" : "Filtered rows" }
    }

    let table: CSVTable
    /// Zero-based record indices in the source, even when rows are sorted or filtered.
    let sourceRows: [Int]

    var csvText: String { CSVEngine.generate(from: self.table) }
}

nonisolated enum CSVSnapshotError: LocalizedError {
    case noTable

    var errorDescription: String? {
        switch self {
        case .noTable: "No CSV table is open."
        }
    }
}
