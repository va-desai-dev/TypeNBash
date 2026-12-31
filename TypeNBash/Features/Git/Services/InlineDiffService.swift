import Foundation
import StringUtils
import libgit2

nonisolated struct EditorLineChanges: Equatable, Sendable {
    enum Kind: Sendable { case added, modified }
    var lines: [Int: Kind] = [:]
    /// One-based line immediately after a removed block; may be past EOF.
    var deletions: Set<Int> = []
    /// Each hunk's new-side lines (1-based, half-open) and the baseline lines it replaced.
    var hunks: [Hunk] = []

    func hunk(at line: Int) -> Hunk? {
        let end = hunks.partitioningIndex { $0.newLines.lowerBound > line }
        guard end > 0 else { return nil }
        let hunk = hunks[end - 1]
        return hunk.newLines.lowerBound == line || hunk.newLines.contains(line) ? hunk : nil
    }

    struct Hunk: Equatable, Sendable {
        var newLines: Range<Int>
        var removed: [GitDiffLine]
    }
}

/// Compares the live buffer off the UI actor. No files or index entries are written.
actor EditorChangeService {
    func changes(text: String, savedText: String, fileURL: URL?) -> EditorLineChanges {
        guard !Task.isCancelled, text.utf8.count <= 2 * 1024 * 1024,
              git_libgit2_init() >= 0 else { return .init() }
        defer { git_libgit2_shutdown() }
        let baseline = fileURL.flatMap { headContents(for: $0) } ?? savedText
        guard baseline != text, baseline.utf8.count <= 2 * 1024 * 1024 else { return .init() }
        let old = Data(baseline.utf8), new = Data(text.utf8)
        var options = git_diff_options()
        guard git_diff_options_init(&options, UInt32(GIT_DIFF_OPTIONS_VERSION)) == 0 else { return .init() }
        options.context_lines = 0
        // libgit2's line contents borrow the input buffers. Copy them before either
        // withUnsafeBytes returns, including when Data stores a short file inline.
        return old.withUnsafeBytes { oldBytes in
            new.withUnsafeBytes { newBytes in
                var patch: OpaquePointer?
                let status = git_patch_from_buffers(&patch, oldBytes.baseAddress, oldBytes.count, nil,
                                                    newBytes.baseAddress, newBytes.count, nil, &options)
                defer { git_patch_free(patch) }
                guard status == 0, let patch else { return .init() }
                return readChanges(from: patch)
            }
        }
    }

    private func readChanges(from patch: OpaquePointer) -> EditorLineChanges {
        var changes = EditorLineChanges()
        for index in 0..<git_patch_num_hunks(patch) {
            guard !Task.isCancelled else { return .init() }
            var hunk: UnsafePointer<git_diff_hunk>?
            var count = 0
            guard git_patch_get_hunk(&hunk, &count, patch, index) == 0, let hunk else { continue }
            let value = hunk.pointee
            var removed: [GitDiffLine] = []
            for lineIndex in 0..<count {
                if removed.count == value.old_lines { break }
                var line: UnsafePointer<git_diff_line>?
                guard git_patch_get_line_in_hunk(&line, patch, index, lineIndex) == 0, let line,
                      line.pointee.origin == CChar(UInt8(ascii: "-")), let content = line.pointee.content else { continue }
                let bytes = UnsafeRawBufferPointer(start: content, count: Int(line.pointee.content_len))
                var text = String(decoding: bytes, as: UTF8.self)
                if text.last?.isNewline == true { text.removeLast() }
                removed.append(GitDiffLine(number: Int(line.pointee.old_lineno), text: text, changed: true))
            }
            // Git gives the preceding line for an empty new side, including zero at BOF.
            let start = Int(value.new_start) + (value.new_lines == 0 ? 1 : 0)
            let newLines = start..<start + Int(value.new_lines)
            changes.hunks.append(.init(newLines: newLines, removed: removed))
            if newLines.isEmpty {
                changes.deletions.insert(start)
            } else {
                let kind: EditorLineChanges.Kind = value.old_lines == 0 ? .added : .modified
                for line in newLines {
                    changes.lines[line] = kind
                }
            }
        }
        return changes
    }

    /// nil means no usable Git baseline; an absent HEAD path is a new file.
    private func headContents(for url: URL) -> String? {
        guard url.isFileURL,
              let root = try? SourceControlService.repositoryRoot(in: url.deletingLastPathComponent()) else { return nil }
        var repo: OpaquePointer?
        guard git_repository_open(&repo, root.path) == 0, let repo else { return nil }
        defer { git_repository_free(repo) }
        if git_repository_head_unborn(repo) == 1 { return "" }
        var tree: OpaquePointer?
        guard git_revparse_single(&tree, repo, "HEAD^{tree}") == 0, let tree else { return nil }
        defer { git_object_free(tree) }
        let path = String(url.standardizedFileURL.path.dropFirst(root.path.count + 1))
        var entry: OpaquePointer?
        var status = git_tree_entry_bypath(&entry, tree, path)
        // macOS filenames may use a different Unicode normalization than the Git tree.
        for spelling in [path.decomposedStringWithCanonicalMapping, path.precomposedStringWithCanonicalMapping]
            where status == GIT_ENOTFOUND.rawValue {
            status = git_tree_entry_bypath(&entry, tree, spelling)
        }
        if status == GIT_ENOTFOUND.rawValue { return "" }
        guard status == 0, let entry else { return nil }
        defer { git_tree_entry_free(entry) }
        guard git_tree_entry_type(entry) == GIT_OBJECT_BLOB else { return nil }
        var blob: OpaquePointer?
        guard git_blob_lookup(&blob, repo, git_tree_entry_id(entry)) == 0, let blob else { return nil }
        defer { git_blob_free(blob) }
        let size = git_blob_rawsize(blob)
        guard size <= 2 * 1024 * 1024, git_blob_is_binary(blob) == 0 else { return nil }
        guard size > 0 else { return "" }
        guard let bytes = git_blob_rawcontent(blob) else { return nil }
        return String(data: Data(bytes: bytes, count: Int(size)), encoding: .utf8)
    }
}
