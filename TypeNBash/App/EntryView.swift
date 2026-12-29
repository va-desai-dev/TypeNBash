//
//  EntryView.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 9/19/26.
//

import SwiftUI

/// Owns only the welcome window and its inline setup forms.
struct EntryView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var router = AppRouter()
    let windows: WorkspaceWindows

    var body: some View {
        ZStack {
            if router.route == .sshSetup {
                SSHConnectionSheet(
                    profileStore: router.profiles,
                    onConnect: router.connectionSaved,
                    initialProfile: router.selectedSSHProfile,
                    onCancel: router.cancelSetup
                )
            } else if router.route == .projectSetup {
                ProjectCreationSheet(
                    windowSession: router.session,
                    profileStore: router.profiles,
                    store: router.projects.store,
                    addNewSSH: router.addSSHHost(keeping:),
                    onOpen: router.setupCompleted,
                    isEmbedded: true,
                    onCancel: router.cancelSetup,
                    initialProfileID: router.selectedSSHProfileID,
                    initialDraft: router.projectDraft
                )
            } else {
                StartupDashboardView(router: router)
            }
        }
        .onChange(of: router.route) {
            guard router.route == .workspace else { return }
            let id = windows.insert(router)
            openWindow(id: WorkspaceWindows.workspaceID, value: id)
            dismissWindow(id: WorkspaceWindows.welcomeID)
        }
        .onAppear {
            let fresh = AppRouter()
            if windows.pendingSSHSetup {
                windows.pendingSSHSetup = false
                fresh.newSSHConnection()
            }
            if windows.creatingNewProject {
                windows.creatingNewProject = false
                fresh.newProject()
            }
            router = fresh
        }
        // The window may already be open when the menu command fires.
        .onChange(of: windows.pendingSSHSetup) {
            guard windows.pendingSSHSetup else { return }
            windows.pendingSSHSetup = false
            router.newSSHConnection()
        }
        .onChange(of: windows.creatingNewProject) {
            guard windows.creatingNewProject else { return }
            windows.creatingNewProject = false
            router.newProject()
        }
        .onDisappear {
            // A handed-off session now belongs to its workspace window.
            if router.route != .workspace { router.close() }
        }
    }
}

struct StartupDashboardView: View {
    @Bindable var router: AppRouter

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Image("TypeNBashLogo")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 128, height: 128)
                Text("TypeNBash")
                    .font(.title)
                    .fontWeight(.bold)
                Text("Version \(AppVersion.current)")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Copyright © 2026 Vedant A. Desai")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 32)

            VStack(alignment: .leading, spacing: 12) {
                if router.projects.isBusy {
                    VStack(spacing: 4) {
                        HStack {
                            Text("Initializing")
                                .font(.title2)
                                .foregroundStyle(.primary)
                                .bold()
                            Spacer()
                            Button { router.projects.cancel() } label: {
                                Text("Cancel")
                            }
                            .tint(Color.clear)
                            .buttonStyle(.glass(.regular))
                            .controlSize(.large)
                        }
                        ProgressView().progressViewStyle(.linear)
                    }
                } else {
                    HStack {
                        Text("Recents")
                            .font(.title2)
                            .foregroundStyle(.primary)
                            .bold()
                        Spacer()
                        Button("New Project", action: router.newProject)
                            .tint(Color.clear)
                            .buttonStyle(.glass(.regular))
                            .controlSize(.large)
                    }
                }
                List {
                    Section {
                        ForEach(router.localProjects) { project in
                            Button { router.openProject(project) } label: {
                                RecentItemRow(
                                    title: project.name,
                                    isSelected: router.selectedProjectID == project.id,
                                    path: router.projects.labelView(for: project),
                                    symbol: router.projectRowIcon(project)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Open \(project.name)")
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text("Local")
                            .font(.body)
                            .bold()
                            .foregroundStyle(Color.primary)
                    }
                    Section {
                        ForEach(router.remoteProjects) { project in
                            Button { router.openProject(project) } label: {
                                RecentItemRow(
                                    title: project.name,
                                    isSelected: router.selectedProjectID == project.id,
                                    path: router.projects.labelView(for: project),
                                    symbol: router.projectRowIcon(project)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Open \(project.name)")
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text("Remote")
                            .font(.body)
                            .bold()
                            .foregroundStyle(Color.primary)
                    }
                }
                .safeAreaBar(edge: .bottom) {
                    if let error = router.projects.error {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(Color(NSColor.systemRed))
                            .bold()
                            .textSelection(.enabled)
                            .padding(12)
                    }
                }
                .listStyle(.plain)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if router.recentProjects.isEmpty {
                        ContentUnavailableView(
                            router.startupLocation == .local ? "No Local Projects" : "No SSH Projects",
                            systemImage: "folder",
                            description: Text("Create a project to open a folder as a workspace.")
                        )
                    }
                }
                .disabled(router.projects.isBusy)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .frame(width: 420, height: 780)
        .background(AppTheme.shared.sidePaneBackground)
    }

}

struct RecentItemRow<I: View, T: View>: View {
    let title: String
    let isSelected: Bool
    let path: T
    var symbol: I

    var body: some View {
        HStack {
            symbol
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .fontWeight(.bold)
                path
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .listRowBackground(isSelected ? Color.accentColor : Color.clear)
        .foregroundStyle(isSelected ? .white : .primary)
    }
}



struct UpdateButton: View {

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.and.line.horizontal.and.arrow.up")
                .fontWeight(.semibold)
                .foregroundColor(Color.accentColor)

            Text("A fresh build of TypeNBash is available.")
                .font(.subheadline)

            Spacer()

            Button("Update Now") {
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            // The Dismiss Button
            Button(action: {
            }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
        .background(Color(NSColor.controlBackgroundColor))
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(Color(NSColor.separatorColor)),
            alignment: .bottom
        )
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

