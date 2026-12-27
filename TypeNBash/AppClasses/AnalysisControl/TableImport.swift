//
//  Item.swift
//  DFeZY
//
//  Created by Vedant A. Desai on 9/13/26.
//

import Foundation
import SwiftUI
import Observation
import UniformTypeIdentifiers

/// Parsed off the main actor and copied by value for exports.
nonisolated struct CSVTable: Sendable {
    var columns: [String] = []
    var rows: [[String]] = []

    /// No columns means there was no header row to read, so nothing to table.
    var isEmpty: Bool { self.columns.isEmpty }
}

/// The open file owns the cells and their display order. As in WriterTex,
/// the table observes one revision instead of tracking each cell separately.
@MainActor @Observable
final class CSVDataset {
    @ObservationIgnored private(set) var table: CSVTable
    let arrangement: CSVArrangement
    private(set) var revision = 0
    var columnFilter = ""
    @ObservationIgnored var onEdit: (() -> Void)?

    var columns: [String] { table.columns }
    var rows: [[String]] { table.rows }

    nonisolated init(_ table: CSVTable) {
        self.table = table
        arrangement = CSVArrangement(rowCount: table.rows.count)
    }

    func value(row: Int, column: Int) -> String {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return "" }
        return rows[row][column]
    }

    func setValue(_ value: String, row: Int, column: Int) {
        guard rows.indices.contains(row), columns.indices.contains(column),
              self.value(row: row, column: column) != value else { return }
        while table.rows[row].count <= column { table.rows[row].append("") }
        table.rows[row][column] = value
        if arrangement.affectsArrangement(column: column) { arrangement.rebuild(from: self) }
        revision += 1
        onEdit?()
    }

    func renameColumn(_ column: Int, to name: String) {
        guard columns.indices.contains(column), columns[column] != name else { return }
        table.columns[column] = name
        revision += 1
        onEdit?()
    }

    func apply(column: Int, direction: CSVArrangement.Direction?, filter: CSVArrangement.Filter) {
        guard columns.indices.contains(column) else { return }
        if let direction {
            arrangement.sortColumn = column
            arrangement.sortDirection = direction
        } else if arrangement.sortColumn == column {
            arrangement.sortColumn = nil
        }
        arrangement.filters[column] = filter.isActive ? filter : nil
        arrangement.rebuild(from: self)
        revision += 1
    }

    func snapshot(scope: CSVSnapshot.Scope) -> CSVSnapshot {
        let sourceRows = scope == .allRows ? Array(rows.indices) : arrangement.visibleRows
        let captured = scope == .allRows ? table : CSVTable(columns: columns, rows: sourceRows.map { rows[$0] })
        return CSVSnapshot(table: captured, sourceRows: sourceRows)
    }
}

/// Sorting and filtering change the display order without changing the file.
@MainActor
final class CSVArrangement {

    enum Direction: Hashable {
        case ascending, descending
    }

    /// Numbers' filter conditions. The two emptiness tests take no operand,
    /// which is what `needsValue` drives in the popover.
    enum Condition: String, CaseIterable, Identifiable {
        case contains = "contains"
        case doesNotContain = "does not contain"
        case equals = "is"
        case doesNotEqual = "is not"
        case beginsWith = "begins with"
        case endsWith = "ends with"
        case isEmpty = "is empty"
        case isNotEmpty = "is not empty"

        var id: String { self.rawValue }
        var needsValue: Bool { self != .isEmpty && self != .isNotEmpty }

        func matches(_ field: String, _ value: String) -> Bool {
            switch self {
            case .contains: field.localizedCaseInsensitiveContains(value)
            case .doesNotContain: !field.localizedCaseInsensitiveContains(value)
            case .equals: field.caseInsensitiveCompare(value) == .orderedSame
            case .doesNotEqual: field.caseInsensitiveCompare(value) != .orderedSame
            case .beginsWith: field.lowercased().hasPrefix(value.lowercased())
            case .endsWith: field.lowercased().hasSuffix(value.lowercased())
            case .isEmpty: field.isEmpty
            case .isNotEmpty: !field.isEmpty
            }
        }
    }

    struct Filter: Equatable {
        var condition: Condition = .contains
        var value: String = ""

        /// `contains ""` matches every row, so treat a half-typed rule as no
        /// rule rather than blanking the table while the user types.
        var isActive: Bool { !self.condition.needsValue || !self.value.isEmpty }
    }

    var sortColumn: Int?
    var sortDirection: Direction = .ascending
    var filters: [Int: Filter] = [:]

    /// Display row → storage row.
    private(set) var visibleRows: [Int]

    nonisolated init(rowCount: Int) {
        visibleRows = Array(0..<rowCount)
    }

    var rowCount: Int { self.visibleRows.count }

    /// The storage row behind a display row, or nil past the end.
    func storageRow(_ displayRow: Int) -> Int? {
        self.visibleRows.indices.contains(displayRow) ? self.visibleRows[displayRow] : nil
    }

    func isSorted(_ column: Int) -> Bool { self.sortColumn == column }

    func isFiltered(_ column: Int) -> Bool { self.filters[column]?.isActive == true }

    /// Whether a column's rules decide what shows or in what order — an edit to
    /// such a column has to rebuild, since the row may now belong elsewhere.
    func affectsArrangement(column: Int) -> Bool {
        self.sortColumn == column || self.isFiltered(column)
    }

    /// Recomputes `visibleRows`: O(rows) filtering, O(rows log rows) sorting.
    /// Cheap enough to run on every rule change and after edits to a ruled
    /// column, which is the only thing that keeps the mapping honest.
    fileprivate func rebuild(from storage: CSVDataset) {
        let active = self.filters
            .filter(\.value.isActive)
            .map { (column: $0.key, filter: $0.value) }

        var indices: [Int]
        if active.isEmpty {
            indices = Array(storage.rows.indices)
        } else {
            indices = storage.rows.indices.filter { row in
                active.allSatisfy {
                    $0.filter.condition.matches(storage.value(row: row, column: $0.column), $0.filter.value)
                }
            }
        }

        if let column = self.sortColumn {
            let ascending = self.sortDirection == .ascending
            indices.sort { lhs, rhs in
                let left = storage.value(row: lhs, column: column)
                let right = storage.value(row: rhs, column: column)
                // Blanks sink to the bottom in both directions, like a spreadsheet.
                if left.isEmpty != right.isEmpty { return right.isEmpty }
                let order = Self.compare(left, right)
                // Keep equal values in file order in either direction.
                if order == .orderedSame { return lhs < rhs }
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
        }

        self.visibleRows = indices
    }

    /// Numeric when both sides parse as numbers, so "10" sorts after "9" rather
    /// than between "1" and "2"; otherwise a localized compare, which still
    /// orders embedded digits sensibly.
    private static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        if let left = Double(lhs), let right = Double(rhs) {
            if left == right { return .orderedSame }
            return left < right ? .orderedAscending : .orderedDescending
        }
        return lhs.localizedStandardCompare(rhs)
    }
}

struct CSVTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var text: String

    init(text: String = "") { self.text = text }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents {
            self.text = String(data: data, encoding: .utf8) ?? ""
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = text.data(using: .utf8) ?? Data()
        return FileWrapper(regularFileWithContents: data)
    }
}

struct CSVEngine {

    /// Parses into a value, so a preview can be built off the main actor.
    nonisolated static func parse(_ text: String) -> CSVTable {
        var parsedRows: [[String]] = []
        var currentField = ""
        var currentRow: [String] = []
        var insideQuotes = false

        var iterator = text.makeIterator()
        var next = iterator.next()
        var hasRecord = false
        while let char = next {
            next = iterator.next()
            hasRecord = true
            if insideQuotes {
                if char == "\"" {
                    if next == "\"" {
                        currentField.append("\"")
                        next = iterator.next()
                    } else {
                        insideQuotes = false
                    }
                } else {
                    currentField.append(char)
                }
            } else {
                switch char {
                case "\"":
                    insideQuotes = true
                case ",":
                    currentRow.append(currentField)
                    currentField = ""
                case "\n", "\r", "\r\n":
                    currentRow.append(currentField)
                    parsedRows.append(currentRow)
                    currentField = ""
                    currentRow = []
                    hasRecord = false
                default:
                    currentField.append(char)
                }
            }
        }

        if hasRecord {
            currentRow.append(currentField)
            parsedRows.append(currentRow)
        }

        guard let firstRow = parsedRows.first else { return CSVTable() }
        return CSVTable(columns: firstRow, rows: Array(parsedRows.dropFirst()))
    }

    nonisolated static func generate(from table: CSVTable) -> String {
        var output = ""
        let escapedHeaders = table.columns.map { escapeField($0) }.joined(separator: ",")
        output.append(escapedHeaders + "\n")

        for row in table.rows {
            let escapedCells = row.map { escapeField($0) }.joined(separator: ",")
            output.append(escapedCells + "\n")
        }
        return output
    }

    nonisolated private static func escapeField(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains(where: \.isNewline) {
            let sanitized = field.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(sanitized)\""
        }
        return field
    }
}
