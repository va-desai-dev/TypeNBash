//
//  SettingsPanes.swift
//  TypeNBash
//
//  The management panes of the Settings window. Each works directly on the
//  app-wide store the welcome window and workspaces already use, so an edit
//  here is what every other window sees.
//

import AppKit
import SwiftUI

// MARK: - SSH Connections

struct SSHConnectionsSettingsPane: View {
    private let profiles = SSHProfileStore.shared
    private let projects = ProjectStore.shared

    @State private var editing: SSHConnectionProfile?
    @State private var profileToDelete: SSHConnectionProfile?
    /// Re-read after a password is forgotten; the Keychain isn't observable.
    @State private var passwordRevision = 0

    var body: some View {
        Form {
            Section {
                if profiles.profiles.isEmpty {
                    Text("No saved connections. Add one from the welcome window with New SSH Host….")
                        .foregroundStyle(.secondary)
                }
                ForEach(profiles.profiles) { profile in
                    row(for: profile)
                }
            } header: {
                Text("Saved Connections")
            } footer: {
                Text("New connections are added from the welcome window, where they're tested before saving.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { profile in
            SSHProfileEditor(profile: profile) { profiles.update($0) }
        }
        .confirmationDialog("Delete saved connection?", isPresented: Binding(
            get: { profileToDelete != nil },
            set: { if !$0 { profileToDelete = nil } }
        ), titleVisibility: .visible) {
            if let profile = profileToDelete {
                Button("Delete \(profile.name)", role: .destructive) { profiles.delete(profile) }
            }
        } message: {
            if let profile = profileToDelete {
                Text(deleteMessage(for: profile))
            }
        }
    }

    private func row(for profile: SSHConnectionProfile) -> some View {
        let hasPassword = { _ = passwordRevision; return profiles.hasPassword(for: profile.id) }()
        return HStack {
            Image(systemName: "network").foregroundStyle(Color.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name).fontWeight(.medium)
                Text(details(for: profile))
                    .font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            if hasPassword {
                Button("Forget Password") {
                    profiles.forgetPassword(for: profile.id)
                    passwordRevision += 1
                }
                .help("Remove the saved password from Keychain. Key or agent sign-in is used instead.")
            }
            Button("Edit…") { editing = profile }
                .tint(Color.primary)
            Button("Delete", role: .destructive) { profileToDelete = profile }
                .tint(Color.primary)
        }
    }

    private func details(for profile: SSHConnectionProfile) -> String {
        var parts = [profile.destination]
        if let port = profile.port { parts[0] += ":\(port)" }
        if let key = profile.identityFile { parts.append(key.lastPathComponent) }
        if let root = profile.remoteRoot, !root.isEmpty { parts.append(root) }
        return parts.joined(separator: " · ")
    }

    private func deleteMessage(for profile: SSHConnectionProfile) -> String {
        let dependents = projects.projects(referencing: profile.id)
        let base = "Its saved password is removed from Keychain."
        switch dependents.count {
            case 0: return base
            case 1: return base + " The project “\(dependents[0].name)” opens over it and will no longer open."
            default: return base + " \(dependents.count) projects open over it and will no longer open."
        }
    }
}

/// Edits the details of a saved connection. The password is left alone.
private struct SSHProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile: SSHConnectionProfile
    @State private var portText: String
    let onSave: (SSHConnectionProfile) -> Void

    init(profile: SSHConnectionProfile, onSave: @escaping (SSHConnectionProfile) -> Void) {
        _profile = State(initialValue: profile)
        _portText = State(initialValue: profile.port.map(String.init) ?? "")
        self.onSave = onSave
    }

    private var trimmedHost: String { profile.host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var port: Int?? {
        let text = portText.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .some(nil) }
        guard let value = Int(text), (1...65535).contains(value) else { return nil }
        return .some(value)
    }

    var body: some View {
        Form {
            TextField("Name", text: $profile.name)
            TextField("Host", text: $profile.host)
            TextField("User", text: Binding(
                get: { profile.user ?? "" },
                set: { profile.user = $0.isEmpty ? nil : $0 }))
            TextField("Port", text: $portText, prompt: Text("22"))
            TextField("Default Folder", text: Binding(
                get: { profile.remoteRoot ?? "" },
                set: { profile.remoteRoot = $0.isEmpty ? nil : $0 }))
            if port == nil {
                Text("Port must be a number from 1 to 65535.")
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .frame(minWidth: 400)
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.shared.sidePaneBackground)
        .safeAreaBar(edge: .bottom) {
            PaneBar(edge: .bottom, showsDivider: true, isTransparent: true, alignment: .trailing) {
                Group {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .tint(Color.primary)
                        .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        guard let port else { return }
                        var saved = profile
                        saved.host = trimmedHost
                        saved.port = port
                        let name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        saved.name = name.isEmpty ? saved.destination : name
                        onSave(saved)
                        dismiss()
                    }
                    .tint(Color.primary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedHost.isEmpty || port == nil)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .presentationSizing(.fitted)
    }
}

// MARK: - Projects

struct ProjectsSettingsPane: View {
    private let store = ProjectStore.shared
    private let profiles = SSHProfileStore.shared

    @State private var projectToDelete: Project?

    var body: some View {
        Form {
            Section {
                ForEach(store.alphabetized.filter { $0.isLocal }) { project in
                    row(for: project)
                }
            } header: {
                Label("Local Projects", systemImage: "desktopcomputer")
            }
            Section {
                ForEach(store.alphabetized.filter { !$0.isLocal }) { project in
                    row(for: project)
                }
            } header: {
                Label("Remote Projects", systemImage: "network")
            }
        }
        .formStyle(.grouped)
        .safeAreaBar(edge: .bottom) {
            PaneBar(edge: .bottom, showsDivider: true, isTransparent: true) {
                Text("Removing a project only takes it off TypeNBash's list. Its folder and files are untouched.")
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Remove saved project?", isPresented: Binding(
            get: { projectToDelete != nil },
            set: { if !$0 { projectToDelete = nil } }
        ), titleVisibility: .visible) {
            if let project = projectToDelete {
                Button("Remove \(project.name)", role: .destructive) { store.delete(project) }
            }
        } message: {
            Text("The folder and its files will remain untouched.")
        }
        .overlay(alignment: .center) {
            if store.projects.isEmpty {
                ContentUnavailableView("No Saved Projects", systemImage: "folder.fill.badge.questionmark")
            }
        }
    }

    private func row(for project: Project) -> some View {
        let connection = project.sshProfileID.flatMap { id in profiles.profiles.first { $0.id == id } }
        let isMissingConnection = !project.isLocal && connection == nil
        return HStack {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.metallicGold)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .fontWeight(.medium)
                Text(project.directoryPath)
                    .font(.caption)
                    .foregroundStyle(AppTheme.shared.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 4) {
                    if isMissingConnection {
                        Label("Missing SSH connection", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else {
                        Text(connection?.destination ?? "This Mac")
                    }
                    Text("· opened \(project.lastOpened, format: .relative(presentation: .named))")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove", role: .destructive) { projectToDelete = project }
                .tint(Color.primary)
        }
        .contentShape(.rect)
        .contextMenu {
            if project.isLocal {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([project.localDirectoryURL])
                }
            }
        }
    }
}

// MARK: - Source Control

struct SourceControlSettingsPane: View {
    private let profiles = SSHProfileStore.shared
    @Bindable private var identitySettings = SourceControlIdentitySettings.shared
    @State private var account = GitHubAccountModel()
    /// Mirrors `GitHubLending`, which lives in per-host user defaults keys.
    @State private var lending: [UUID: Bool] = [:]

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $identitySettings.draft.name)
                TextField("Email", text: $identitySettings.draft.email)
                    .autocorrectionDisabled()
            } header: {
                HStack {
                    Text("Default Commit Identity")
                    Spacer()
                    InfoButton("Saved in TypeNBash on this Mac. Existing Git identity values take precedence. Missing values are copied into a local repository’s Git settings when you commit; changing or clearing this default leaves those saved values in place. SSH repositories use the host’s identity. Your name and email are visible in shared commits.")
                }
            } footer: {
                VStack(alignment: .trailing) {
                    HStack {
                        Button(defaultSaved ? "Default Saved" : "Save Default", action: identitySettings.save)
                            .tint(Color.primary)
                            .disabled(!identitySettings.canSave)
                        Button("Clear Default", action: identitySettings.clear)
                            .tint(Color.primary)
                            .disabled(identitySettings.identity == nil)
                    }
                    if let error = identitySettings.errorMessage {
                        Text(error).foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            Section {
                GitHubAccountView(model: account)
            } header: {
                HStack {
                    Text("GitHub Account")
                    Spacer()
                    InfoButton("Authorize repository and profile access in your browser. Credentials stay in Keychain.")
                }
            } footer: {
                if account.userCode != nil {
                    Text("Enter this code in your browser and approve access. Waiting for GitHub…")
                        .font(.caption).foregroundStyle(.secondary)
                } else if account.login != nil, GitHubSignInStatus.shared.needsSignIn {
                    Text("GitHub no longer accepts this sign-in. Approve access in your browser to reconnect; your code and history are unaffected.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let error = account.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            if !profiles.profiles.isEmpty {
                Section {
                    ForEach(profiles.profiles) { profile in
                        Toggle(isOn: binding(for: profile.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                Text(profile.destination)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Use My GitHub Sign-In on Remote Hosts")
                        Spacer()
                        InfoButton("A host that's turned on can push and pull with your GitHub sign-in, in Source Control and in its terminals. The token is handed out per request and never stored on the host. Terminals already open keep their current setting.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: reloadLending)
        .onChange(of: profiles.profiles) { reloadLending() }
    }

    private var defaultSaved: Bool {
        identitySettings.identity != nil && identitySettings.draft == identitySettings.identity
    }

    private func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { lending[id] ?? false },
            set: {
                GitHubLending.setEnabled($0, for: id)
                lending[id] = $0
            }
        )
    }

    private func reloadLending() {
        lending = Dictionary(uniqueKeysWithValues: profiles.profiles.map {
            ($0.id, GitHubLending.isEnabled(for: $0.id))
        })
    }
}

struct InfoButton: View {
    let message: String
    @State private var isPresented = false

    init(_ message: String) {
        self.message = message
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $isPresented) {
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 260, alignment: .leading)
                .padding(12)
        }
        .presentationCompactAdaptation(.popover)
    }
}

