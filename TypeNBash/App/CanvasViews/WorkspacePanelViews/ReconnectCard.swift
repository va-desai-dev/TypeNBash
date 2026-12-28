import SwiftUI

/// Shown in the console slot when an SSH project's shell exits or its
/// connection drops. The project stays open behind it; Reconnect re-adopts the
/// same folder over a fresh connection, and Close Window ends the workspace.
struct ReconnectCard: View {
    let session: WindowSession
    let profile: SSHConnectionProfile
    var profiles: SSHProfileStore = .shared
    let onClose: () -> Void
    @State private var password = ""

    private var isConnecting: Bool {
        if case .connecting = session.state { return true }
        return false
    }

    private var failure: String? {
        if case .disconnected(_, let message) = session.state { return message }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Disconnected from \(profile.destination)")
                    .font(.headline)
            } icon: {
                Image(systemName: "network.slash")
                    .foregroundStyle(AppTheme.shared.accent)
            }
            Text("The remote shell exited or the connection dropped. Your project and open file are kept; reconnecting starts a new console.")
                .font(.callout)
                .foregroundStyle(AppTheme.shared.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                // Offered only after a failure: key and agent sign-in, or a
                // saved password, normally succeed without asking.
                SecureField("Password (if the host needs one)", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isConnecting)
            }
            HStack {
                if isConnecting {
                    ProgressView().controlSize(.small)
                    Text("Reconnecting…").foregroundStyle(AppTheme.shared.secondary)
                }
                Spacer()
                Button("Close Window", action: onClose)
                    .disabled(isConnecting)
                Button("Reconnect", action: reconnect)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isConnecting)
            }
        }
        .padding(20)
        .frame(maxWidth: 440)
        .background(AppTheme.shared.windowBackground, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.separator)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }

    private func reconnect() {
        let typed = password
        let authentication: SSHAuthentication = if !typed.isEmpty {
            .password(typed)
        } else if let saved = profiles.password(for: profile.id) {
            .password(saved)
        } else {
            .keyOrAgent
        }
        Task {
            if await session.reconnect(authentication: authentication) { password = "" }
        }
    }
}

#Preview {
    ReconnectCard(session: WindowSession(),
                  profile: SSHConnectionProfile(name: "Lab", host: "lab.example.edu"),
                  onClose: {})
        .frame(width: 700, height: 260)
}

extension View {
    /// Greys out a surface that reads or writes the workspace while its SSH
    /// connection is lost. Hit testing is dropped as well as `disabled`, so
    /// AppKit-backed lists and outlines inside can't be driven either.
    func unavailableWhileDisconnected(_ isDisconnected: Bool) -> some View {
        disabled(isDisconnected)
            .opacity(isDisconnected ? 0.45 : 1)
            .allowsHitTesting(!isDisconnected)
            .animation(.default, value: isDisconnected)
    }
}
