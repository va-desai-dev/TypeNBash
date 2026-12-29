import SwiftUI

struct SourceControlView: View {
    @Environment(\.dismiss) private var dismiss
    /// The project's shared status model, so the footer and the sheet never
    /// disagree about the repository.
    @Bindable var model: SourceControlModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Source Control", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.headline)
                Spacer()
                if model.isBusy { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await model.run(.refresh) }
                }
                .disabled(model.isBusy || model.account.isBusy)
            }
            GitHubAccountView(model: model.account)
                .disabled(model.isBusy)
            if model.remote != nil {
                Toggle("Use my GitHub sign-in on this host", isOn: $model.lendsGitHubSignIn)
                    .disabled(model.isBusy || model.account.isBusy || model.account.login == nil)
                Text(model.lendsGitHubSignIn && model.account.login != nil
                     ? "Fetch and push to https://github.com remotes use your TypeNBash sign-in. The token is sent over SSH for each command and never saved on the host."
                     : "This repository is on the remote host. Fetch and push use that host’s own Git credentials.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if let snapshot = model.snapshot {
                Text(snapshot.root.path(percentEncoded: false))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Label(snapshot.branch, systemImage: "arrow.triangle.branch")
                    Spacer()
                    Button("Stage All") { Task { await model.stageAll() } }
                        .disabled(model.isBusy || model.stageablePaths.isEmpty)
                }
                if model.remote == nil {
                    if model.isEditingIdentity {
                        GroupBox("Commit Identity") {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("Name", text: $model.identityDraft.name)
                                TextField("Email", text: $model.identityDraft.email)
                                    .autocorrectionDisabled()
                                Toggle("Remember as app default for other repositories", isOn: $model.rememberIdentity)
                                Text("Saved in this repository’s Git settings. This name and email are recorded in future commits and visible when you share them.")
                                    .font(.caption).foregroundStyle(.secondary)
                                HStack {
                                    Button("Save for This Repository") { Task { await model.saveIdentity() } }
                                        .disabled(!model.canSaveIdentity)
                                    if !model.needsIdentity { Button("Cancel", action: model.cancelIdentityEditing) }
                                }
                            }.textFieldStyle(.roundedBorder)
                        }
                        .disabled(model.isBusy || model.account.isBusy)
                    } else {
                        HStack {
                            Button("Commit Identity…", action: model.editIdentity)
                                .disabled(model.isBusy || model.account.isBusy)
                            if let identity = model.effectiveIdentity {
                                Text("\(identity.name) <\(identity.email)>")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                List(snapshot.changes) { change in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(change.path).lineLimit(1).truncationMode(.middle)
                            Text(change.conflicted ? "Conflict" : change.staged
                                 ? (change.unstaged ? "Staged · additional changes" : "Staged") : "Unstaged")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if change.unstaged && !change.conflicted {
                            Button("Stage") { Task { await model.run(.stage(change.path)) } }
                        }
                        if change.staged && !snapshot.unborn && !change.conflicted {
                            Button("Unstage") { Task { await model.run(.unstage(change.path)) } }
                        }
                    }
                }
                .overlay {
                    if snapshot.changes.isEmpty { Text("Working tree is clean").foregroundStyle(.secondary) }
                }
                .disabled(model.isBusy || model.account.isBusy)
                TextField("Commit message", text: $model.commitMessage, axis: .vertical)
                    .lineLimit(2...4)
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.isBusy || model.account.isBusy)
                HStack {
                    Button("Commit Staged Changes") {
                        Task { await model.run(.commit(model.commitMessage)) }
                    }
                    .disabled(!model.canCommit)
                    Spacer()
                    if !snapshot.remotes.isEmpty {
                        Picker("Remote", selection: $model.selectedRemote) {
                            ForEach(snapshot.remotes, id: \.self) { Text($0).tag($0) }
                        }
                        .fixedSize()
                        Button("Fetch") { Task { await model.run(.fetch(model.selectedRemote)) } }
                        Button("Push", systemImage: "arrow.up") {
                            Task { await model.run(.push(model.selectedRemote)) }
                        }
                        .disabled(snapshot.unborn || snapshot.detached)
                        .help("Push \(snapshot.branch) to \(model.selectedRemote)/\(snapshot.branch)")
                    }
                }
                .disabled(model.isBusy || model.account.isBusy)
                Text("Commit saves locally. Push publishes the current branch under the same name on the selected remote.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Spacer()
            }
            if let error = model.errorMessage {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            if let result = model.resultMessage {
                Text(result).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isBusy || model.account.isBusy)
            }
        }
        .padding(20)
        .frame(width: 620, height: 610)
        .background(AppTheme.shared.sidePaneBackground)
        .interactiveDismissDisabled(model.isBusy || model.account.isBusy)
        .task { await model.run(.refresh) }
    }
}

//MARK: Presentation
/// Everything `GitWorkspace` presents over the project window: the footer's
/// quick-commit alert, its result notice and the Source Control sheet.
private struct GitPresentation: ViewModifier {
    @Bindable var git: GitWorkspace

    func body(content: Content) -> some View {
        @Bindable var status = git.status
        content
            .alert("Commit Staged Changes", isPresented: $git.isCommitting) {
                TextField("Commit message", text: $status.commitMessage)
                Button("Commit") { git.perform { await $0.run(.commit($0.commitMessage)) } }
                    .disabled(!status.canCommit)
                Button("Cancel", role: .cancel) { }
            } message: {
                let staged = status.snapshot?.changes.filter(\.staged).count ?? 0
                Text("\(staged) staged \(staged == 1 ? "file" : "files") on “\(status.snapshot?.branch ?? "")”. The commit is saved locally until you push.")
            }
            .alert(git.notice?.title ?? "", isPresented: Binding(
                get: { git.notice != nil }, set: { if !$0 { git.notice = nil } }
            )) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(git.notice?.message ?? "")
            }
            .sheet(isPresented: $git.showsSheet) {
                SourceControlView(model: status)
            }
    }
}

extension View {
    func gitPresentation(_ git: GitWorkspace) -> some View {
        modifier(GitPresentation(git: git))
    }
}
