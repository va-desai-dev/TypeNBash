import AppKit
import Foundation
import SwiftUI

struct SSHConnectionSheet: View {
    let profileStore: SSHProfileStore
    /// Called with the saved profile's ID once its handshake succeeds.
    var onConnect: (UUID) -> Void = { _ in }
    /// Pre-fills the form when returning from the project step, so a re-test
    /// saves over the same profile instead of creating a duplicate.
    var initialProfile: SSHConnectionProfile?
    var onCancel: () -> Void = {}

    @State private var host = ""
    @State private var user = ""
    @State private var port = "22"
    @State private var authenticationStyle = AuthenticationStyle.keyOrAgent
    @State private var identityPath = ""
    @State private var password = ""
    @State private var connectionError: String?
    @State private var isConnecting = false
    @State private var connectionTask: Task<Void, Never>?
    @State private var editingProfileID: UUID?
    @State private var rememberPassword = false
    @State private var isChoosingIdentity = false
    @FocusState private var focusedField: Field?

    private var openFileURL: some View {
        Button("Choose Key", systemImage: "folder.fill") {  isChoosingIdentity = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(Color.blue)
            .symbolColorRenderingMode(.gradient)
            .disabled(isConnecting)
    }

    /// The app's own picker rather than NSOpenPanel. Opens in ~/.ssh with hidden
    /// files shown, so a private key or config can be picked directly.
    private var identityPicker: some View {
        let current = identityPath.trimmingCharacters(in: .whitespaces)
        let currentURL = current.isEmpty
            ? nil
            : URL(fileURLWithPath: (current as NSString).expandingTildeInPath).standardizedFileURL
        return WorkspaceFilePickerSheet(
            title: "Choose SSH Private Key",
            fileSystem: LocalWorkspaceFileSystem(),
            startPath: currentURL?.deletingLastPathComponent().path ?? "~/.ssh",
            selectedFile: currentURL,
            showsHiddenFiles: true,
            emptyText: "No folders or keys",
            // Public halves and known_hosts are never the identity file.
            accepts: { $0.pathExtension != "pub" && !$0.lastPathComponent.hasPrefix("known_hosts") },
            confirmTitle: "Use"
        ) { identityPath = $0.path }
    }

    private enum Field: Hashable {
        case host
    }

    private enum AuthenticationStyle: String, CaseIterable, Identifiable {
        case keyOrAgent
        case password

        var id: Self { self }

        var title: String {
            switch self {
            case .keyOrAgent: "Key / Agent"
            case .password: "Password"
            }
        }
    }

    var body: some View {
        connectionForm
            .safeAreaBar(edge: .top) {
                PaneBar(edge: .top, vspacing: 4, showsDivider: true, isTransparent: true) {
                    header
                }
            }
            .safeAreaBar(edge: .bottom) {
                PaneBar(edge: .bottom, vspacing: 4, showsDivider: true, isTransparent: true) {
                    actions
                }
            }
            .frame(width: 420, height: 780)
            .background(AppTheme.shared.sidePaneBackground)
            .foregroundStyle(Color.primary)
            .tint(Color.accentColor)
            .onAppear {
                if let initialProfile { apply(initialProfile) }
                focusedField = .host
            }
            .onDisappear { connectionTask?.cancel() }
            .sheet(isPresented: $isChoosingIdentity) { identityPicker }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "network")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text("Add SSH Connection")
                    .font(.headline)
                Text("Tests the handshake and saves the host. Choose a folder when creating a project.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(16)
    }

    private var connectionForm: some View {
        Form {
            Section("Connection") {
                TextField("Host", text: $host)
                    .focused($focusedField, equals: .host)
                    .disabled(isConnecting)

                TextField("User", text: $user)
                    .disabled(isConnecting)

                TextField("Port", text: $port)
                    .disabled(isConnecting)
            }

            Section {
                HStack {
                    TextField("Identity File", text: $identityPath)
                        .disabled(isConnecting)
                    Spacer()
                    openFileURL
                }

                if authenticationStyle == .password {
                    SecureField("Password or Key", text: $password)
                        .disabled(isConnecting)
                    Toggle("Save in Keychain", isOn: $rememberPassword)
                        .disabled(isConnecting)
                }
            } header: {
                if #available(macOS 27.0, *) {
                    Picker("Authentication", selection: $authenticationStyle) {
                        ForEach(AuthenticationStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .buttonSizing(.flexible)
                    .labelsHidden()
                    .pickerStyle(.tabs)
                    .controlSize(.large)
                    .disabled(isConnecting)
                } else {
                    Picker("Authentication", selection: $authenticationStyle) {
                        ForEach(AuthenticationStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .buttonSizing(.flexible)
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                    .disabled(isConnecting)
                }
            } footer: {
                if !identityPathIsValid {
                    Label("The identity file does not exist.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.red)
                } else {
                    Text(footerNote)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if let connectionError {
                Section {
                    Label(connectionError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.red)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.shared.sidePaneBackground)
        .foregroundStyle(AppTheme.shared.foreground)
        .tint(AppTheme.shared.accent)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button("Cancel", role: .cancel, action: cancel)
                .tint(Color.clear)
                .buttonStyle(.glass(.regular))
                .controlSize(.large)
            Spacer()
            Button(action: beginConnection) {
                if isConnecting {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Testing")
                    }
                } else {
                    Text("Test & Save")
                }
            }
            .buttonStyle(.glass(.regular))
            .controlSize(.large)
            .disabled(!isValid || isConnecting)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.vertical, 6)
    }

    private var isValid: Bool {
        !trimmedHost.isEmpty &&
        parsedPort != nil &&
        identityPathIsValid &&
        (authenticationStyle != .password || !password.isEmpty)
    }

    private var footerNote: String {
        switch authenticationStyle {
        case .keyOrAgent:
            "Uses OpenSSH config, known hosts, and key or agent credentials."
        case .password:
            "Password authentication requires a previously trusted host key."
        }
    }

    private var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedPort: Int? {
        guard let value = Int(port), (1...65_535).contains(value) else { return nil }
        return value
    }

    private var identityFile: URL? {
        let path = identityPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    private var identityPathIsValid: Bool {
        guard let identityFile else { return true }
        return FileManager.default.fileExists(atPath: identityFile.path)
    }

    private func apply(_ profile: SSHConnectionProfile) {
        editingProfileID = profile.id
        host = profile.host
        user = profile.user ?? ""
        port = profile.port.map(String.init) ?? "22"
        identityPath = profile.identityFile?.path ?? ""
        connectionError = nil
        if let savedPassword = profileStore.password(for: profile.id) {
            authenticationStyle = .password
            password = savedPassword
            rememberPassword = true
        } else {
            authenticationStyle = .keyOrAgent
            password = ""
            rememberPassword = false
        }
    }

    /// Opens a throwaway connection to prove the handshake (host key, auth,
    /// a working remote shell), then saves the profile. The window's session
    /// is never touched: the project folder is chosen in the New Project sheet.
    private func beginConnection() {
        guard let parsedPort else { return }
        let trimmedUser = user.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = SSHConnectionProfile(
            id: editingProfileID ?? UUID(),
            name: trimmedHost,
            host: trimmedHost,
            user: trimmedUser.isEmpty ? nil : trimmedUser,
            port: parsedPort == 22 ? nil : parsedPort,
            identityFile: identityFile,
            remoteRoot: nil
        )
        let authentication: SSHAuthentication = switch authenticationStyle {
        case .keyOrAgent:
            .keyOrAgent
        case .password:
            .password(password)
        }
        let secret = (authenticationStyle == .password && rememberPassword) ? password : nil

        connectionError = nil
        isConnecting = true
        connectionTask = Task {
            let probe = SSHWorkspaceBackend(profile: profile, authentication: authentication)
            defer { probe.disconnect() }
            do {
                try await probe.connect()
                try Task.checkCancellation()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                isConnecting = false
                connectionError = error.localizedDescription
                return
            }
            isConnecting = false
            profileStore.save(profile, password: secret)
            editingProfileID = profile.id
            onConnect(profile.id)
        }
    }

    private func cancel() {
        connectionTask?.cancel()
        onCancel()
    }
}

