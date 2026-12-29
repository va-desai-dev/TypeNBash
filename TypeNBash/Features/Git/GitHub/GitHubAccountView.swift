import SwiftUI

struct GitHubAccountView: View {
    @Bindable var model: GitHubAccountModel

    var body: some View {
        Group {
            if let code = model.userCode {
                HStack {
                    HStack(alignment: .center, spacing: 4) {
                        Text(code)
                            .font(.headline.monospaced())
                            .textSelection(.enabled)
                        Button("Copy code", systemImage: "document.on.document") { model.copyCode() }
                            .buttonStyle(PressFillButtonStyle())
                            .labelStyle(.iconOnly)
                            .font(.footnote)
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 4)
                    Spacer()
                    openInGitHubButton
                    cancelButton
                }
            } else if let login = model.login, GitHubSignInStatus.shared.needsSignIn {
                // A refused login is always "sign in again" — never a reason to
                // touch the repository.
                HStack {
                    Label("GitHub · \(login) · sign-in expired", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    loginGitHubButton("Sign In Again")
                    if model.isBusy {
                        cancelButton
                    }
                }
            } else if let login = model.login {
                HStack {
                    Label("GitHub · \(login)", image: "pack/github")
                    Spacer()
                    Button("Disconnect") { Task { await model.disconnect() } }
                        .tint(Color.primary)
                        .disabled(model.isBusy)
                        .help("Remove authorization from this Mac. Revoke app access on GitHub to invalidate it.")
                }
            } else {
                HStack {
                    loginGitHubButton("Sign In with GitHub")
                    Spacer()
                    if model.isBusy {
                        cancelButton
                    }
                }
            }
        }
        .task { await model.load() }
        .onDisappear { model.cancel() }
    }

    @ViewBuilder
    private func loginGitHubButton(_ string: String) -> some View {
        Button { model.connect() } label: {
            Label(string, image: "pack/github")
                .font(.headline)
                .fontWeight(.semibold)
                .foregroundStyle(Color.white)
        }
        .tint(Color.black)
        .buttonStyle(.borderedProminent)
        .disabled(model.isBusy)
    }

    @ViewBuilder
    private var openInGitHubButton: some View {
        Button { model.openBrowser() } label: {
            HStack(alignment: .center, spacing: 4) {
                Label("Open GitHub", image: "pack/github")
                Image(systemName: "arrow.up.forward")
                    .font(.footnote)
            }
            .foregroundStyle(Color.white)
        }
        .tint(Color.black)
        .buttonStyle(.borderedProminent)
    }

    @ViewBuilder
    private var cancelButton: some View {
        Button { model.cancel() } label: {
            Label {
                Text("Cancel")
            } icon: {
                ProgressView().controlSize(.small)
            }
        }
        .tint(Color.primary)
    }
}

struct PressFillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .symbolVariant(configuration.isPressed ? .fill : .none)
    }
}

