import Foundation
import Observation

struct GitDiffPreview {
    static let lineLimit = 200
    let rows: [GitDiffRow]
    let message: String?

    var initialRows: ArraySlice<GitDiffRow> { rows.prefix(Self.lineLimit) }
    var remainingRows: ArraySlice<GitDiffRow> { rows.dropFirst(Self.lineLimit) }
}
enum FileStatuses: String, CaseIterable, Sendable, Identifiable {
    case staged = "Staged"
    case unstaged = "Unstaged"
    case all = "All Changes"
    var id: String { self.rawValue }
}

@MainActor
@Observable
final class GitDiffModel {
    let directory: URL
    private(set) var scope = GitDiffScope.uncommitted
    /// Always repository-relative, the same key as `GitDiffFile.id`.
    private(set) var selectedPath: String?
    /// The file to open on, as an absolute URL from the tree. Its
    /// repository-relative path isn't known until a load finds the root, so
    /// it waits here rather than sitting in `selectedPath` as a key no row has.
    private var openingFile: URL?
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
        openingFile = selectedFile
    }

    /// Commits a push would send, newest first. Each is its own sidebar
    /// section; empty without an upstream.
    private(set) var commits: [GitUnpushedCommit] = []

    /// Each sidebar section's files. `result` holds only the comparison the
    /// pane is showing. Uncommitted reloads with every refresh; a commit's
    /// files load when its section first opens and then stay, because a
    /// commit never changes.
    private(set) var lists: [GitDiffScope: [GitDiffFile]] = [:]
    /// Sections whose files couldn't be listed.
    private(set) var failedLists: Set<GitDiffScope> = []

    /// Lists a commit's files the first time its section opens.
    func loadFiles(in scope: GitDiffScope) async {
        guard scope.isCommit, lists[scope] == nil else { return }
        do {
            let files = try await load(nil, scope: scope).files
            failedLists.remove(scope)
            lists[scope] = files
        } catch {
            failedLists.insert(scope)
        }
    }

    /// One sidebar section's files, narrowed by the footer's path filter.
    func visibleFiles(in scope: GitDiffScope) -> [GitDiffFile] {
        let files = lists[scope] ?? []
        let filter = fileFilter.trimmingCharacters(in: .whitespaces)
        guard !filter.isEmpty else { return files }
        return files.filter { $0.path.localizedCaseInsensitiveContains(filter) }
    }

    /// A changed file's location in the workspace tree. Diff paths are
    /// relative to the repository root, so resolve them against that rather
    /// than the project folder, which may sit above or below it.
    func url(for path: String) -> URL? {
        result?.root.appending(path: path, directoryHint: .notDirectory).standardizedFileURL
    }

    func select(_ path: String) {
        selectedPath = path
        expandedPaths.insert(path)
    }

    func collapse(_ path: String) {
        expandedPaths.remove(path)
    }

    /// Selects a row from any sidebar section, switching the pane to that
    /// section's comparison first when it isn't already showing it.
    func select(_ path: String, in scope: GitDiffScope) {
        guard self.scope != scope else { return select(path) }
        self.scope = scope
        previews.removeAll()
        expandedPaths = [path]
        selectedPath = path
        // The commit list and Uncommitted haven't changed; only the pane has.
        Task { await refresh(reloadingLists: false) }
    }

    func badgeHelp(for file: GitDiffFile, in listScope: GitDiffScope? = nil) -> String {
        let stage = switch (file.staged, file.unstaged) {
        case _ where (listScope ?? scope).isCommit: "Committed, not pushed"
        case (true, true): "Partially staged"
        case (true, false): "Staged"
        default: "Not staged"
        }
        return "\(file.tipMessage) · \(stage)"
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

    private func load(_ path: String?, scope: GitDiffScope? = nil) async throws -> GitDiffResult {
        let scope = scope ?? self.scope
        if let remote {
            return try await remote.diff(directory: directory, scope: scope, selectedPath: path)
        }
        return try await service.load(directory: directory, scope: scope, selectedPath: path)
    }

    /// The detail pane's stage filter. A pure projection over `result.files`,
    /// whose `staged`/`unstaged` flags come from the repository status, so
    /// switching it needs no reload. A partially staged file passes both.
    var stageFilter: FileStatuses = .all

    /// The files the comparison pane shows. A commit has no index/worktree
    /// split, so the filter only narrows the Uncommitted comparison.
    var shownFiles: [GitDiffFile] {
        let files = result?.files ?? []
        guard scope == .uncommitted else { return files }
        return switch stageFilter {
        case .all: files
        case .staged: files.filter(\.staged)
        case .unstaged: files.filter(\.unstaged)
        }
    }


    func refresh() async {
        await refresh(reloadingLists: true)
    }

    /// Reloads the pane's comparison and, unless only the pane changed,
    /// the commit list and the Uncommitted section with it.
    private func refresh(reloadingLists: Bool) async {
        generation &+= 1
        let request = generation
        isLoading = true
        errorMessage = nil
        if reloadingLists {
            // A failed commit list shouldn't hide uncommitted work.
            let commits = (try? await loadCommits()) ?? []
            guard request == generation else { return }
            self.commits = commits
            // Pushed or rewritten commits drop out; the rest keep their files.
            let live = Set(commits.map { GitDiffScope.commit($0.id) })
            lists = lists.filter { $0.key == .uncommitted || live.contains($0.key) }
            failedLists.formIntersection(live)
            if scope.isCommit, !live.contains(scope) {
                scope = .uncommitted
                expandedPaths = []
            }
        }
        // Snapshot the user's selection separately from what's sent: a pending
        // opening file goes to the service, which relativizes it against the root.
        let selectionAtRequest = selectedPath
        let requestedPath = selectedPath ?? openingFile?.path
        let requestedScope = scope
        do {
            let loaded = try await load(requestedPath)
            guard request == generation else { return }
            let files = Set(loaded.files.map(\.path))
            let openSelection = result == nil || requestedPath != loaded.selectedPath
            result = loaded
            openingFile = nil
            expandedPaths.formIntersection(files)
            previews.removeAll()
            if let path = loaded.selectedPath {
                previews[path] = GitDiffPreview(rows: loaded.rows, message: loaded.message)
            }
            if selectedPath == selectionAtRequest || selectedPath.map(files.contains) != true {
                selectedPath = loaded.selectedPath
                if openSelection, let selectedPath { expandedPaths.insert(selectedPath) }
            }
            lists[requestedScope] = loaded.files
            // The Uncommitted section stays current while the pane shows a commit.
            if reloadingLists, requestedScope != .uncommitted {
                let uncommitted = try? await load(nil, scope: .uncommitted)
                guard request == generation else { return }
                if let uncommitted { lists[.uncommitted] = uncommitted.files }
            }
        } catch {
            guard request == generation else { return }
            result = nil
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadCommits() async throws -> [GitUnpushedCommit] {
        if let remote { return try await remote.unpushedCommits(directory: directory) }
        return try await service.unpushedCommits(directory: directory)
    }
}
