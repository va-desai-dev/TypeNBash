import Foundation
import Observation
import SwiftUI

/// What the welcome window was asked to do. Every route ends in a project
/// folder; an SSH connection is only a step on the way to choosing one.
enum AppStartupModes: String, CaseIterable, Identifiable, Sendable, Hashable {
    case projectNew = "Project Space"
    case projectOpen = "Open Project"

    var id: Self { self }
}

/// Retains prepared sessions while their independent workspace windows are open.
@MainActor
@Observable
final class WorkspaceWindows {
    static let welcomeID = "welcome"
    static let workspaceID = "workspace"
    private(set) var sessions: [UUID: AppRouter] = [:]
    /// Set by the menu command so the welcome window opens straight into SSH setup.
    var pendingSSHSetup = false
    var creatingNewProject = false

    func workspaceName(_ router: AppRouter) -> String {
        let name = router.projects.name
        if name.isEmpty { return Self.workspaceID } else {
            return name
        }
    }

    func insert(_ router: AppRouter) -> UUID {
        let id = UUID()
        sessions[id] = router
        return id
    }

    func close(_ id: UUID) {
        sessions.removeValue(forKey: id)?.close()
    }
}

/// One router per window. Setup and the canvas share the same workspace session.
@MainActor
@Observable
final class AppRouter {
    enum StartupLocation: String, CaseIterable, Identifiable {
        case local = "Local", ssh = "SSH"
        var id: Self { self }
    }
    enum Route: String, Hashable, Decodable { case entry, sshSetup, projectSetup, workspace }
    private(set) var route: Route = .entry
    var startupLocation: StartupLocation = .local {
        didSet {
            guard startupLocation != oldValue else { return }
            selectedProjectID = nil
            projects.locationChanged()
        }
    }
    var selectedSSHProfileID: UUID?
    /// Where SSH setup was opened from, so Cancel can return there.
    private var sshSetupOrigin: Route = .entry
    private var profileBeforeSSHSetup: UUID?
    /// New Project form contents held across the SSH setup detour.
    private(set) var projectDraft = ProjectPickerModel.Draft()
    var selectedProjectID: Project.ID?
    let session: WindowSession
    let profiles: SSHProfileStore
    let projects: ProjectPickerModel

    init(session: WindowSession? = nil, profiles: SSHProfileStore? = nil, store: ProjectStore? = nil) {
        let session = session ?? WindowSession()
        let profiles = profiles ?? .shared
        self.session = session
        self.profiles = profiles
        projects = ProjectPickerModel(session: session, profiles: profiles, store: store)
    }

    func launch(_ mode: AppStartupModes) {
        guard route == .entry, !projects.isBusy else { return }
        switch mode {
        case .projectNew:
            newProject()
        case .projectOpen:
            guard let project = projects.store.projects.first(where: { $0.id == selectedProjectID }) else {
                newProject()
                return
            }
            projects.openSaved(project) { [weak self] in self?.route = .workspace }
        }
    }

    
    var selectedSSHProfile: SSHConnectionProfile? {
        profiles.profiles.first { $0.id == selectedSSHProfileID }
    }

    var recentProjects: [Project] {
        projects.store.recents
    }

    var localProjects: [Project] {
        recentProjects.filter { $0.isLocal }
    }

    var remoteProjects: [Project] {
        recentProjects.filter { !$0.isLocal }
    }

    @ViewBuilder
    func projectRowIcon(_ project: Project) -> some View {
        let local = project.isLocal
        if local {
            Image(systemName: "desktopcomputer")
                .foregroundStyle(projects.projIconTint(for: project))
                .symbolColorRenderingMode(.gradient)
        } else {
            Image(systemName: "network")
                .foregroundStyle(projects.projIconTint(for: project))
                .symbolColorRenderingMode(.gradient)
        }
    }

    func openProject(_ project: Project) {
        guard route == .entry, !projects.isBusy, recentProjects.contains(where: { $0.id == project.id }) else { return }
        selectedProjectID = project.id
        launch(.projectOpen)
    }

    func newProject() {
        guard route == .entry, !projects.isBusy else { return }
        selectedProjectID = nil
        projectDraft = .init()
        if startupLocation == .ssh {
            selectedSSHProfileID = selectedSSHProfile?.id ?? profiles.profiles.first?.id
            route = selectedSSHProfile == nil ? .sshSetup : .projectSetup
        } else {
            selectedSSHProfileID = nil
            route = .projectSetup
        }
    }
    /// Connects to a new host, then continues to choosing the project folder
    /// on it.
    /// Reachable from the dashboard or from the New Project form's host menu;
    /// saving continues to the project form either way, cancelling returns to
    /// wherever it was opened from.
    func newSSHConnection() {
        guard route == .entry || route == .projectSetup, !projects.isBusy else { return }
        sshSetupOrigin = route
        profileBeforeSSHSetup = selectedSSHProfileID
        selectedSSHProfileID = nil
        startupLocation = .ssh
        route = .sshSetup
    }

    /// "Add New" in the project form's host menu: remember what was typed,
    /// then run SSH setup.
    func addSSHHost(keeping draft: ProjectPickerModel.Draft) {
        guard route == .projectSetup, !projects.isBusy else { return }
        projectDraft = draft
        newSSHConnection()
    }

    func cancelSetup() {
        guard route == .sshSetup || route == .projectSetup else { return }
        if route == .sshSetup, sshSetupOrigin == .projectSetup {
            // Back to the project form with the host it had selected.
            sshSetupOrigin = .entry
            selectedSSHProfileID = profileBeforeSSHSetup
            route = .projectSetup
            return
        }
        if session.location != .local { session.disconnectToLocal() }
        projectDraft = .init()
        route = .entry
    }

    func setupCompleted() {
        guard route == .projectSetup else { return }
        projectDraft = .init()
        route = .workspace
    }

    /// A saved, handshake-tested host isn't a workspace: continue to choosing
    /// a folder on it in the New Project sheet.
    func connectionSaved(_ profileID: UUID) {
        guard route == .sshSetup else { return }
        sshSetupOrigin = .entry
        // The folder path belonged to the previous host; keep name and mode.
        projectDraft.directoryPath = ""
        selectedSSHProfileID = profileID
        route = .projectSetup
    }

    func close() {
        projects.cancel()
        session.close()
    }
}
