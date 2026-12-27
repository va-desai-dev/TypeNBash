import Foundation
import Observation

struct GitDiffPreview {
    static let lineLimit = 200
    let rows: [GitDiffRow]
    let message: String?

    var initialRows: ArraySlice<GitDiffRow> { rows.prefix(Self.lineLimit) }
    var remainingRows: ArraySlice<GitDiffRow> { rows.dropFirst(Self.lineLimit) }
}

@MainActor
@Observable
final class GitDiffModel {
    let directory: URL
    private(set) var scope = GitDiffScope.uncommitted
    private(set) var selectedPath: String?
    private(set) var result: GitDiffResult?
    private(set) var expandedPaths: Set<String> = []
    private(set) var previews: [String: GitDiffPreview] = [:]
    private(set) var errorMessage: String?
    private(set) var isLoading = false
    /// The sidebar footer's filter: narrows the Changes list to files whose
    /// path contains it, ignoring case. The comparison and its totals are
    /// unaffected.
    var fileFilter = ""
    private let service = GitDiffService()
    /// Set for an SSH workspace, whose repository lives on the host.
    let remote: RemoteGit?
    private var generation = 0

    init(directory: URL, selectedFile: URL?, remote: RemoteGit? = nil) {
        self.directory = directory
        self.remote = remote
        selectedPath = selectedFile?.path
    }

    var visibleFiles: [GitDiffFile] {
        let files = result?.files ?? []
        let filter = fileFilter.trimmingCharacters(in: .whitespaces)
        guard !filter.isEmpty else { return files }
        return files.filter { $0.path.localizedCaseInsensitiveContains(filter) }
    }

    func select(_ path: String) {
        selectedPath = path
        expandedPaths.insert(path)
    }

    func collapse(_ path: String) {
        expandedPaths.remove(path)
    }

    // Each open card can finish independently, even if another file is selected.
    func loadPreview(for path: String) async {
        guard !isLoading, previews[path] == nil else { return }
        let request = generation
        do {
            let loaded = try await load(path)
            guard request == generation, !Task.isCancelled else { return }
            guard loaded.selectedPath == path else {
                previews[path] = GitDiffPreview(rows: [], message: "Change no longer available. Refresh to update the list.")
                return
            }
            previews[path] = GitDiffPreview(rows: loaded.rows, message: loaded.message)
        } catch {
            guard request == generation, !Task.isCancelled else { return }
            previews[path] = GitDiffPreview(rows: [], message: error.localizedDescription)
        }
    }

    private func load(_ path: String?) async throws -> GitDiffResult {
        if let remote {
            return try await remote.diff(directory: directory, scope: scope, selectedPath: path)
        }
        return try await service.load(directory: directory, scope: scope, selectedPath: path)
    }

    func setScope(_ scope: GitDiffScope) {
        guard self.scope != scope else { return }
        self.scope = scope
        // Keep the picker and file list mounted until the new snapshot arrives.
        expandedPaths = selectedPath.map { [$0] } ?? []
        Task { await refresh() }
    }

    func refresh() async {
        generation &+= 1
        let request = generation
        let requestedPath = selectedPath
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await load(requestedPath)
            guard request == generation else { return }
            let files = Set(loaded.files.map(\.path))
            let openSelection = result == nil || requestedPath != loaded.selectedPath
            result = loaded
            expandedPaths.formIntersection(files)
            previews.removeAll()
            if let path = loaded.selectedPath {
                previews[path] = GitDiffPreview(rows: loaded.rows, message: loaded.message)
            }
            if selectedPath == requestedPath || selectedPath.map(files.contains) != true {
                selectedPath = loaded.selectedPath
                if openSelection, let selectedPath { expandedPaths.insert(selectedPath) }
            }
            // Losing the upstream drops the Committed list it came from.
            if !loaded.hasUpstream { scope = .uncommitted }
        } catch {
            guard request == generation else { return }
            result = nil
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
