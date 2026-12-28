import Foundation
import Observation

@MainActor
@Observable
final class WindowSession {
    enum State: Equatable {
        case local
        case connecting(SSHConnectionProfile)
        case remote(SSHConnectionProfile)
        case failed(SSHConnectionProfile, String)
        /// An SSH project's shell exited or its connection dropped. The project
        /// stays open, so the window can reconnect to the same folder; the
        /// message is the last reconnection failure, if any.
        case disconnected(SSHConnectionProfile, String?)
    }

    private(set) var state: State
    private(set) var location: WorkspaceLocation
    private(set) var rootDirectory: URL
    private(set) var fileBrowser: FileBrowserModel

    private(set) var storedSnippets: SnippetsStore

    /// How the terminal for the current workspace should be launched. Replaced
    /// wholesale on every backend transition, so the view can key off it.
    private(set) var terminalConfiguration: TerminalLaunchConfiguration

    /// Identifies the terminal and all callbacks belonging to this backend.
    private(set) var terminalGeneration = 0
    private(set) var terminalHost: String?

    /// Where the console last reported itself to be. Nil until a shell reports,
    /// and stale while something else is in the foreground — an R session has
    /// its own prompt and emits nothing — which is the point: it holds the
    /// shell's directory rather than guessing at the foreground program's.
    private(set) var consoleDirectory: URL?

    /// The project this window was opened for, if any. Retained because
    /// `rootDirectory` alone can't survive a shell exit: the window would
    /// otherwise re-root at whatever directory the terminal was last in.
    private(set) var activeProject: Project? {
        didSet {
            fileBrowser.tree.navigationRoot = activeProject == nil ? nil : rootDirectory
            // Projects are always adopted before they become active, so the
            // backend here already works in the project's root.
            guard activeProject?.id != oldValue?.id || agent?.workingDirectory != rootDirectory else { return }
            restartAgent()
        }
    }

    /// Replaces the project's agent so it works through the current backend.
    private func restartAgent() {
        agent?.stop()
        agent = activeProject.map { project in
            AgentSession(workingDirectory: rootDirectory,
                workspaceID: project.id.uuidString + ":" + rootDirectory.path,
                isLocal: location == .local, remoteFileSystem: fileSystem as? SSHWorkspaceFileSystem,
                folderGrant: folderGrant)
        }
    }

    /// The host an open SSH project has lost, while it's disconnected or
    /// reconnecting. Nil while connected, and for local projects.
    var lostConnection: SSHConnectionProfile? {
        guard activeProject != nil else { return nil }
        switch state {
        case .disconnected(let profile, _), .connecting(let profile): return profile
        case .local, .remote, .failed: return nil
        }
    }

    /// Prose formats the writing-stats inspector understands.
    static func textFileTypes(for url: URL) -> Bool {
        let fileExtension = url.pathExtension.lowercased()
        switch fileExtension {
            case "md", "txt": return true
            default: return false
        }
    }

    /// The coding agent attributed to the open project, working in its root.
    /// Nil until a project opens; replaced whenever the project or root changes.
    private(set) var agent: AgentSession?


    /// Whether a project folder is open. A workspace window always has one;
    /// it is briefly false while a window is being set up or torn down.
    var hasProject: Bool { activeProject != nil }

    /// The active workspace's filesystem, so analysis and export read and write
    /// through the same backend the browser and project files use.
    var fileSystem: any WorkspaceFileSystem { self.backend.fileSystem }

    /// The host's own Git, when the workspace is remote. Nil means source
    /// control runs locally through libgit2.
    var remoteGit: RemoteGit? {
        (backend as? SSHWorkspaceBackend).map { RemoteGit(backend: $0) }
    }

    private var folderGrant: WorkspaceFolderGrant?
    private var localDirectory: URL

    private var backend: any WorkspaceBackend
    private var transitionGeneration = 0
    private var lastTerminalRestart: Date?

    init(localRoot: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let localBackend = LocalWorkspaceBackend(rootDirectory: localRoot)
        localDirectory = localRoot
        backend = localBackend
        state = .local
        location = .local
        rootDirectory = localRoot
        storedSnippets = .shared
        terminalConfiguration = localBackend.makeTerminalConfiguration()
        fileBrowser = FileBrowserModel(fileSystem: localBackend.fileSystem)
        AgentEditorCoordinator.shared.register(fileBrowser)
        fileBrowser.tree.navigate(to: localRoot)
    }

    /// Connects the entire window to one SSH workspace. The current backend is
    /// retained until the remote connection and root directory are both valid.
    @discardableResult
    func connect(
        to profile: SSHConnectionProfile,
        authentication: SSHAuthentication = .keyOrAgent
    ) async -> Bool {
        #if APP_STORE
        state = .failed(profile, "SSH workspaces are not yet supported in this build.")
        return false
        #else
        transitionGeneration &+= 1
        let generation = transitionGeneration
        // Preserve the current project until a replacement connection succeeds.
        let retainedState: State
        switch location {
        case .local:
            retainedState = .local
        case .ssh(let activeProfile):
            retainedState = .remote(activeProfile)
        }
        state = .connecting(profile)
        let remoteBackend = SSHWorkspaceBackend(
            profile: profile,
            authentication: authentication
        )

        do {
            try await remoteBackend.connect()
            guard generation == transitionGeneration else {
                remoteBackend.disconnect()
                return false
            }
            try Task.checkCancellation()
            try adopt(remoteBackend)
            state = .remote(profile)
            activeProject = nil
            return true
        } catch {
            remoteBackend.disconnect()
            if generation == transitionGeneration {
                if error is CancellationError {
                    state = retainedState
                } else {
                    state = .failed(profile, error.localizedDescription)
                }
            }
            return false
        }
        #endif
    }

    /// Opens a project as the window's workspace, retaining it so the root
    /// outlives the shell that happens to be running in it.
    ///
    /// The target is resolved by the caller, which keeps the SSH profile (and
    /// Keychain) lookup out of the session.
    func open(_ project: Project, at target: ProjectTarget, folderGrant: WorkspaceFolderGrant? = nil) async {
        switch target {
        case .local(let url):
            disconnectToLocal(rootDirectory: url)
            self.folderGrant = folderGrant
            #if APP_STORE && DEBUG
            terminalConfiguration.workspaceGrant = folderGrant
            #endif
            activeProject = project

        case .remote(let profile, let authentication):
            let connected = await connect(to: profile, authentication: authentication)
            // A failed connection leaves the window where it was, so the
            // project never became the active one.
            if connected {
                activeProject = project
            }
        }
    }

    /// Borrow the current connection so password-only sessions can browse without reauthenticating.
    func projectBackend(for profile: SSHConnectionProfile) -> SSHWorkspaceBackend? {
        guard case .ssh(var current) = location else { return nil }
        var requested = profile
        current.remoteRoot = nil
        requested.remoteRoot = nil
        guard current == requested else { return nil }
        return backend as? SSHWorkspaceBackend
    }

    func openRemoteProject(_ project: Project, backend remote: SSHWorkspaceBackend, root: URL) throws {
        let previousRoot = remote.rootDirectory
        remote.setProjectRoot(root)
        do {
            try adopt(remote)
        } catch {
            remote.setProjectRoot(previousRoot)
            throw error
        }
        transitionGeneration &+= 1
        if case .ssh(let profile) = location { state = .remote(profile) }
        var resolved = project
        resolved.directoryPath = root.path(percentEncoded: false)
        activeProject = resolved
    }

    /// Returns the whole window to a fresh local workspace context.
    ///
    /// A nil `rootDirectory` means an implicit return (the shell exited or is
    /// being restarted), which must land back at the open project's root rather
    /// than at whatever directory the terminal was last in.
    func disconnectToLocal(
        rootDirectory: URL? = nil
    ) {
        transitionGeneration &+= 1
        if rootDirectory != nil || activeProject?.isLocal == false {
            activeProject = nil
        }
        let fallbackRoot = activeProjectLocalRoot ?? localDirectory
        let localBackend = LocalWorkspaceBackend(rootDirectory: rootDirectory ?? fallbackRoot)
        do {
            try adopt(localBackend)
            localDirectory = localBackend.rootDirectory
            state = .local
        } catch {
            // Local construction has no throwing operations today. Keeping this
            // branch prevents a future backend failure from destroying the active one.
        }
    }

    /// Stops treating the window as scoped to a project, releasing the root
    /// boundary without moving the workspace.
    func closeProject() {
        activeProject = nil
        folderGrant = nil
        #if APP_STORE && DEBUG
        terminalConfiguration.workspaceGrant = nil
        terminalGeneration &+= 1
        #endif
    }

    private var activeProjectLocalRoot: URL? {
        guard let activeProject, activeProject.isLocal else { return nil }
        return activeProject.localDirectoryURL
    }

    /// Shared destination for future export actions. Created only when an export asks for it.
    func prepareProjectOutputDirectory() async throws -> URL {
        guard let project = activeProject else {
            throw ProjectSetupError.invalid("Open a project before exporting project files.")
        }
        let name = project.manifest?.outputDirectory ?? "output"
        try ProjectManifest.validateFolderName(name)
        let root = rootDirectory
        let currentBackend = backend
        let generation = terminalGeneration
        let target = root.appendingPathComponent(name, isDirectory: true)
        let entries = try await currentBackend.fileSystem.contentsOfDirectory(at: root, includingHiddenFiles: true)
        try Task.checkCancellation()
        guard generation == terminalGeneration, activeProject?.id == project.id else { throw CancellationError() }
        if let existing = entries.first(where: { $0.url.lastPathComponent == name }) {
            guard existing.isDirectory else { throw ProjectSetupError.invalid("The output path is already a file.") }
        } else {
            try await currentBackend.fileSystem.createDirectory(at: target)
        }
        let resolvedRoot: URL
        let resolvedTarget: URL
        if let remote = currentBackend as? SSHWorkspaceBackend {
            resolvedRoot = try await remote.resolveRemotePath(root.path)
            resolvedTarget = try await remote.resolveRemotePath(target.path)
        } else {
            resolvedRoot = root.resolvingSymlinksInPath()
            resolvedTarget = target.resolvingSymlinksInPath()
        }
        guard resolvedTarget.pathComponents.starts(with: resolvedRoot.pathComponents),
              resolvedTarget.pathComponents.count > resolvedRoot.pathComponents.count else {
            throw ProjectSetupError.invalid("The output folder must resolve inside the project directory.")
        }
        try Task.checkCancellation()
        guard generation == terminalGeneration, activeProject?.id == project.id else { throw CancellationError() }
        return resolvedTarget
    }

    func streamTelemetry(to monitor: SystemMonitor) async {
        switch location {
        case .local:
            try? await backend.applyTelemetry(to: monitor)
        case .ssh:
            monitor.useRemoteTelemetry(reset: true)
            while !Task.isCancelled {
                do {
                    try await backend.applyTelemetry(to: monitor)
                } catch {
                    guard !Task.isCancelled else { return }
                    monitor.isConnected = false
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func close() {
        agent?.stop()
        folderGrant = nil
        #if APP_STORE && DEBUG
        terminalConfiguration.workspaceGrant = nil
        #endif
        transitionGeneration &+= 1
        terminalGeneration &+= 1
        backend.disconnect()
    }

    /// Directory reports may update only the backend that launched their shell.
    /// A host report is never permission to create or switch SSH connections.
    func terminalReported(host: String?, directory: URL, generation: Int) {
        guard generation == terminalGeneration else { return }
        if let host, !host.isEmpty {
            let normalized = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if let known = terminalHost, known != normalized { return }
            terminalHost = normalized
        }
        // Recorded so an action that depends on where the console is — running a
        // script whose data paths are project-relative — can tell whether it
        // needs to move it. Recording is not following: the navigator is
        // scoped to the project folder and never tracks the shell's directory,
        // which would discard the selected file and draft.
        consoleDirectory = directory
        fileBrowser.refreshEditorGitBaseline()
    }

    /// A local project's console restarts in place. An SSH project's shell owns
    /// its connection: `exit`, Ctrl-D or a dropped link closes the connection
    /// but keeps the project open, so the window can offer to reconnect.
    func handleTerminalExit(generation: Int) {
        guard generation == terminalGeneration else { return }
        let now = Date()
        if location == .local, let last = lastTerminalRestart,
           now.timeIntervalSince(last) < 1 { return }
        lastTerminalRestart = now
        if activeProject?.isLocal == true {
            // Restart only the console. Re-adopting the backend resets the navigator
            // and discards the project's open file or unsaved draft.
            terminalGeneration &+= 1
            terminalHost = nil
        } else if activeProject != nil, case .ssh(let profile) = location {
            transitionGeneration &+= 1
            agent?.stop()
            backend.disconnect()
            state = .disconnected(profile, nil)
        } else {
            disconnectToLocal()
        }
    }

    /// Opens a fresh connection to a disconnected SSH project's host and
    /// re-adopts the same folder. The project, its open file and any unsaved
    /// draft stay put; the console, Git and the agent start over on the new
    /// connection. On failure the window stays disconnected with the reason.
    @discardableResult
    func reconnect(authentication: SSHAuthentication) async -> Bool {
        guard case .disconnected(let profile, _) = state, let project = activeProject else { return false }
        transitionGeneration &+= 1
        let generation = transitionGeneration
        state = .connecting(profile)
        var hostProfile = profile
        hostProfile.remoteRoot = nil
        let remote = SSHWorkspaceBackend(profile: hostProfile, authentication: authentication)
        do {
            try await remote.connect()
            let root = URL(fileURLWithPath: project.directoryPath)
            // The folder may have been moved or removed while disconnected.
            _ = try await remote.fileSystem.contentsOfDirectory(at: root, includingHiddenFiles: false)
            guard generation == transitionGeneration else {
                remote.disconnect()
                return false
            }
            try openRemoteProject(project, backend: remote, root: root)
            restartAgent()
            return true
        } catch {
            remote.disconnect()
            if generation == transitionGeneration {
                state = .disconnected(profile, error is CancellationError ? nil : error.localizedDescription)
            }
            return false
        }
    }

    private func adopt(
        _ newBackend: any WorkspaceBackend
    ) throws {
        // Validate the new terminal configuration before tearing down the active backend.
        let newConfiguration = try newBackend.makeTerminalConfiguration()

        if backend !== newBackend { backend.disconnect() }

        backend = newBackend
        location = newBackend.location
        rootDirectory = newBackend.rootDirectory
        terminalConfiguration = newConfiguration
        fileBrowser.use(
            fileSystem: newBackend.fileSystem,
            initialDirectory: newBackend.rootDirectory
        )

        fileBrowser.tree.navigationRoot = activeProject == nil ? nil : rootDirectory
        terminalGeneration &+= 1
        terminalHost = nil
    }
}
