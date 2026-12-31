import Foundation
import StringUtils

/// Fold ranges exclude both braces and use TextKit's UTF-16 offsets.
nonisolated struct FoldEdit {
    let range: NSRange  // after replacement
    let delta: Int

    func applying(to fold: NSRange, collapsed: Bool = false) -> NSRange? {
        let oldEnd = range.upperBound - delta
        if oldEnd < fold.location { return NSRange(location: fold.location + delta, length: fold.length) }
        if range.location > fold.upperBound { return fold }
        // Replacing either delimiter retires the marker. Editing the hidden
        // body opens that fold, but leaves sibling folds alone.
        guard !collapsed, range.location >= fold.location, oldEnd <= fold.upperBound,
              fold.length + delta > 0 else { return nil }
        return NSRange(location: fold.location, length: fold.length + delta)
    }
}

/// Ordered by opening brace. Parent links let a viewport lookup skip all the
/// preceding siblings, even when a single type encloses thousands of methods.
nonisolated struct FoldIndex: Sendable {
    private struct Entry: Sendable {
        let range: NSRange
        let parent: Int?
    }

    private var entries: [Entry] = []
    private var edits: [FoldEdit] = []

    @concurrent static func scan(_ string: String) async -> Self {
        var ranges: [Int: NSRange] = [:]
        var stack: [(line: Int, start: Int)] = []
        var line = 1
        var previous: UInt16?
        for (i, ch) in string.utf16.enumerated() {
            if i.isMultiple(of: 4096), Task.isCancelled { return Self() }
            switch ch {
            case 13: line += 1
            case 10 where previous != 13: line += 1
            case 123: stack.append((line, i + 1))
            case 125:
                if let open = stack.popLast(), line > open.line {
                    ranges[open.line] = NSRange(open.start..<i)
                }
            default: break
            }
            previous = ch
        }

        var index = Self()
        var parent: Int?
        for range in ranges.values.sorted(by: { $0.location < $1.location }) {
            while let i = parent, index.entries[i].range.upperBound < range.location {
                parent = index.entries[i].parent
            }
            index.entries.append(Entry(range: range, parent: parent))
            parent = index.entries.count - 1
        }
        return index
    }

    /// Bridge the debounce interval without rewriting the entire index on input.
    mutating func note(_ edit: FoldEdit) {
        guard !entries.isEmpty else { return }
        if let last = edits.last, last.delta == last.range.length, edit.delta == edit.range.length,
           last.range.upperBound == edit.range.location {
            edits[edits.count - 1] = FoldEdit(range: last.range.union(edit.range), delta: last.delta + edit.delta)
        } else {
            edits.append(edit)
        }
    }

    func ranges(intersecting visible: NSRange) -> [NSRange] {
        var end = visible.upperBound
        for edit in edits.reversed() where end >= edit.range.location {
            end = max(end, edit.range.upperBound) - edit.delta
        }
        var i = entries.partitioningIndex { $0.range.location - 1 > end } - 1
        var result: [NSRange] = []
        while i >= 0 {
            let entry = entries[i]
            var range: NSRange? = entry.range
            for edit in edits { range = range.flatMap { edit.applying(to: $0) } }
            if let range, range.upperBound < visible.location {
                i = entry.parent ?? -1
                continue
            }
            if let range, range.location - 1 <= visible.upperBound { result.append(range) }
            i -= 1
        }
        return result.reversed()
    }
}
