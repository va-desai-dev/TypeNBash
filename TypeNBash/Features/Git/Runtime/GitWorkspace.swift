import Foundation
import Observation

/// The outcome of a Git command run from the sidebar footer.
struct GitNotice: Equatable {
    let title: String
    let message: String
}

/// One project's Git runtime: the repository status, the comparison and the
/// refs outline, plus what the UI presents about them. Views read and drive
/// this; none of them own Git models or keep them in sync themselves.
///
/// The status model lives as long as the project. The comparison and refs
/// exist only while something shows them (the Source Control tab or the
/// Agents panel), so their previews and outline are released on the way out.
@MainActor
@Observable
final class GitWorkspace {
    /// Where a repository change came from, so that model isn't reloaded
    /// a second time. Each model already reloads itself after its own actions.
    enum Source { case status, refs, files }

    let status: SourceControlModel
    private(set) var diff: GitDiffModel?
    private(set) var refs: GitRefsModel?

    /// The footer's last result or failure, shown as an alert.
    var notice: GitNotice?
    /// Whether the footer's quick-commit alert is open.
    var isCommitting = false
    /// Whether the full Source Control sheet is open.
    var showsSheet = false

    private let directory: URL
    private let remote: RemoteGit?

    init(directory: URL, remote: RemoteGit?) {
        self.directory = directory
        self.remote = remote
        status = SourceControlModel(directory: directory, remote: remote, identitySettings: .shared)
        status.repositoryDidChange = { [weak self] in self?.invalidate(from: .status) }
    }

    var isActive: Bool { diff != nil }

    /// Loads the comparison and refs for a surface that shows them. The
    /// comparison opens on `selectedFile` the first time.
    func activate(selectedFile: URL?, files: FileBrowserModel) {
        // The footer's commands are enabled from the status snapshot, and
        // nothing else loads it.
        Task { await status.run(.refresh) }
        guard diff == nil else { return }
        let diff = GitDiffModel(directory: directory, selectedFile: selectedFile, remote: remote)
        let refs = GitRefsModel(directory: directory, remote: remote, files: files)
        refs.repositoryDidChange = { [weak self] in self?.invalidate(from: .refs) }
        self.diff = diff
        self.refs = refs
        Task { await diff.refresh() }
    }

    func deactivate() {
        diff = nil
        refs = nil
    }

    /// Something changed the index, HEAD or the work tree. Reloads whatever
    /// is on screen, except the model that made the change.
    func invalidate(from source: Source) {
        guard isActive else { return }
        if source != .status { Task { await status.run(.refresh) } }
        if source != .refs, let refs { Task { await refs.refresh() } }
        // Staging, commits, switches, merges and file moves all change what
        // differs from HEAD.
        if let diff { Task { await diff.refresh() } }
    }

    /// Runs a footer command, then reports its result or failure as a notice.
    func perform(_ operation: @escaping (SourceControlModel) async -> Void) {
        Task {
            await operation(status)
            if let error = status.errorMessage {
                notice = GitNotice(title: "Source Control Failed", message: error)
            } else if let result = status.resultMessage {
                notice = GitNotice(title: "Source Control", message: result)
            }
        }
    }

    /// Commit needs an identity first; the sheet already has that form.
    func beginCommit() {
        if status.needsIdentity { showsSheet = true } else { isCommitting = true }
    }
}
