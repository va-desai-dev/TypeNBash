import Foundation
import Observation
import SwiftUI

/// Owns project selection and temporary SSH browsing without changing the window.
@MainActor
@Observable
final class ProjectPickerModel {
    let store: ProjectStore
    let session: WindowSession
    let profiles: SSHProfileStore
    enum SetupMode: String, CaseIterable, Identifiable {
        case newFolder = "New Folder"
        case openFolder = "Existing Folder"
        var id: Self { self }
    }

    /// The typed parts of the New Project form, kept by the router so they
    /// survive a detour through SSH setup (which rebuilds the form).
    struct Draft: Equatable {
        var name = ""
        var directoryPath = ""
        var setupMode = SetupMode.newFolder
    }

    var setupMode = SetupMode.openFolder
    var name = ""
    var directoryPath = ""
    var selectedProfileID: UUID?
    var password = ""
    var showsHiddenFiles = false
    private(set) var folders: [WorkspaceFileEntry] = []
    private(set) var browsedDirectory: URL?
    private(set) var error: String?
    private(set) var isBusy = false
    var isBrowsing = false
    private var browsingBackend: SSHWorkspaceBackend?
    private var ownsBackend = false
    private var task: Task<Void, Never>?
    private var generation = 0

    init(session: WindowSession, profiles: SSHProfileStore, store: ProjectStore? = nil) {
        self.store = store ?? .shared
        self.session = session
        self.profiles = profiles
        if case .ssh(let profile) = session.location {
            selectedProfileID = profile.id
        }
    }

    var availableProfiles: [SSHConnectionProfile] {
        var result = profiles.profiles
        if case .ssh(let active) = session.location,
           !result.contains(where: { $0.id == active.id }) {
            result.append(active)
        }
        return result
    }

    var canOpen: Bool {
        !directoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy
            && (setupMode != .newFolder || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var draft: Draft {
        Draft(name: name, directoryPath: directoryPath, setupMode: setupMode)
    }

    func apply(_ draft: Draft) {
        name = draft.name
        directoryPath = draft.directoryPath
        setupMode = draft.setupMode
    }

    func locationChanged() {
        cancel()
        directoryPath = ""
        password = ""
        error = nil
        browsedDirectory = nil
        folders = []
        isBrowsing = false
    }

    func chooseFolder() {
        #if APP_STORE
        guard selectedProfileID == nil else { error = "SSH workspaces are not yet supported in this build."; return }
        do {
            if let grant = try WorkspaceFolderAuthorization.choose() {
                directoryPath = grant.url.path
                isBrowsing = false
            }
        } catch { self.error = error.localizedDescription }
        return
        #else
        isBrowsing = true
        let initialPath = selectedProfileID == nil && session.location == .local
            ? session.fileBrowser.tree.directory.path(percentEncoded: false) : nil
        browse(path: directoryPath.isEmpty ? initialPath : directoryPath)
        #endif
    }

    func browse(path: String? = nil) {
        run { [self] in
            let fileSystem: any WorkspaceFileSystem
            let directory: URL
            if selectedProfileID == nil {
                fileSystem = LocalWorkspaceFileSystem()
                let expandedPath = ((path ?? fileSystem.homeDirectory.path) as NSString).expandingTildeInPath
                directory = URL(fileURLWithPath: expandedPath).standardizedFileURL.resolvingSymlinksInPath()
            } else {
                let backend = try await remoteBackend()
                fileSystem = backend.fileSystem
                directory = try await backend.resolveRemotePath(path ?? fileSystem.homeDirectory.path)
            }
            let entries = try await fileSystem.contentsOfDirectory(
                at: directory, includingHiddenFiles: showsHiddenFiles
            )
            try Task.checkCancellation()
            browsedDirectory = directory
            folders = entries.filter(\.isDirectory).sorted {
                $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
            }
        }
    }

    func useBrowsedFolder() {
        guard let browsedDirectory, !isBusy, error == nil else { return }
        directoryPath = browsedDirectory.path(percentEncoded: false)
        isBrowsing = false
    }

    func label(for project: Project) -> String {
        guard let id = project.sshProfileID else { return "This Mac" }
        return availableProfiles.first(where: { $0.id == id })?.destination ?? "Missing SSH connection"
    }
    @ViewBuilder
    func labelView(for project: Project) -> some View {
        if let id = project.sshProfileID {
            if let available = availableProfiles.first(where: { $0.id == id })?.destination {
                Text(available)
                    .fontWeight(.semibold)
                    .textCase(.uppercase)
                    .font(.footnote)
                    .foregroundStyle(Color.purple)
            } else {
                Text("Missing Host")
                    .fontWeight(.semibold)
                    .textCase(.uppercase)
                    .font(.footnote)
                    .foregroundStyle(Color.red)
            }
        }
    }

    func projIconTint(for project: Project) -> Color {
        guard let id = project.sshProfileID else { return Color.gray }
        if (availableProfiles.first(where: { $0.id == id }) != nil) {
            return Color.purple
        } else {
            return Color.red
        }
    }


    func openSaved(_ project: Project, completion: @escaping () -> Void) {
        if selectedProfileID != project.sshProfileID {
            selectedProfileID = project.sshProfileID
            locationChanged()
        }
        name = project.name
        directoryPath = project.directoryPath
        open(mode: .openFolder, completion: completion)
    }

    func saveAndOpen(completion: @escaping () -> Void) {
        guard canOpen else { return }
        open(mode: setupMode, completion: completion)
    }

    private func open(mode: SetupMode, completion: @escaping () -> Void) {
        let input = directoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        run { [self, selectedProfileID] in
            #if APP_STORE
            guard selectedProfileID == nil else { throw AgentFailure("SSH workspaces are not yet supported in this build.") }
            #endif
            var folderGrant: WorkspaceFolderGrant?
            let backend = selectedProfileID == nil ? nil : try await remoteBackend()
            let fileSystem: any WorkspaceFileSystem = backend?.fileSystem ?? LocalWorkspaceFileSystem()
            var root = if let backend {
                try await backend.resolveRemotePath(input)
            } else {
                URL(fileURLWithPath: (input as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
            }
            #if APP_STORE
            folderGrant = try WorkspaceFolderAuthorization.acquire(root)
            #endif
            try Task.checkCancellation()
            switch mode {
            case .newFolder:
                guard !projectName.isEmpty, projectName != ".", projectName != "..",
                      !projectName.contains("/"), !projectName.contains("\\"), !projectName.contains("\0") else {
                    throw ProjectError.invalidFolderName
                }
                root.appendPathComponent(projectName, isDirectory: true)
                try await fileSystem.createDirectory(at: root)
            case .openFolder:
                // Verify access before replacing the current workspace.
                _ = try await fileSystem.contentsOfDirectory(at: root, includingHiddenFiles: false)
            }
            try Task.checkCancellation()
            let path = root.path(percentEncoded: false)
            var opened = store.project(atDirectory: path, sshProfileID: selectedProfileID)
                ?? store.makeProject(directoryPath: path, sshProfileID: selectedProfileID)
            if !projectName.isEmpty { opened.name = projectName }
            if let backend, let id = selectedProfileID {
                try session.openRemoteProject(opened, backend: backend, root: root)
                ownsBackend = false
                browsingBackend = nil
                if !profiles.profiles.contains(where: { $0.id == id }),
                   case .ssh(let profile) = session.location {
                    profiles.save(profile, password: nil)
                }
            } else {
                await session.open(opened, at: .local(root), folderGrant: folderGrant)
            }
            if let saved = store.save(opened) { store.markOpened(saved) }
            password = ""
            completion()
        }
    }

    private func remoteBackend() async throws -> SSHWorkspaceBackend {
        if let browsingBackend { return browsingBackend }
        guard let profile = availableProfiles.first(where: { $0.id == selectedProfileID }) else {
            throw ProjectError.missingConnection(projectName: name)
        }
        if let active = session.projectBackend(for: profile) {
            browsingBackend = active
            ownsBackend = false
            return active
        }
        var browsingProfile = profile
        browsingProfile.remoteRoot = nil
        let secret = password.isEmpty ? profiles.password(for: profile.id) : password
        let backend = SSHWorkspaceBackend(
            profile: browsingProfile,
            authentication: secret.map(SSHAuthentication.password) ?? .keyOrAgent
        )
        do {
            try await backend.connect()
            try Task.checkCancellation()
            browsingBackend = backend
            ownsBackend = true
            return backend
        } catch {
            backend.disconnect()
            throw error
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        task?.cancel()
        generation &+= 1
        let request = generation
        error = nil
        isBusy = true
        task = Task {
            do { try await operation() }
            catch {
                if request == generation, !Task.isCancelled { self.error = error.localizedDescription }
            }
            if request == generation { isBusy = false }
        }
    }

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
        if ownsBackend { browsingBackend?.disconnect() }
        browsingBackend = nil
        ownsBackend = false
        isBusy = false
    }
}
