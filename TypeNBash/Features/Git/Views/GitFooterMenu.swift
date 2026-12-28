import SwiftUI

/// The Source Control tab's footer menu: the project's repository commands.
/// Results and failures come back through `GitWorkspace.notice`, since
/// nothing else in the sidebar shows them.
struct GitFooterMenu: View {
    let git: GitWorkspace

    var body: some View {
        let status = git.status
        let snapshot = status.snapshot
        let remotes = snapshot?.remotes ?? []
        Button("Refresh", systemImage: "arrow.clockwise") { git.perform { await $0.run(.refresh) } }
            .disabled(status.isBusy)
        Divider()
        Button("Stage All") { git.perform { await $0.stageAll() } }
            .disabled(status.isBusy || status.stageablePaths.isEmpty)
        Button("Restore All") { git.perform { await $0.unstageAll() } }
            .disabled(status.isBusy || status.unstagablePaths.isEmpty)
        Button(status.needsIdentity ? "Set Commit Identity…" : "Commit…", action: git.beginCommit)
            .disabled(status.isBusy || snapshot?.changes.contains(where: \.staged) != true
                      || snapshot?.changes.contains(where: \.conflicted) == true)
        Divider()
        remoteCommand("Fetch", systemImage: "arrow.down", remotes: remotes) { remote in
            git.perform { await $0.run(.fetch(remote)) }
        }
        .disabled(status.isBusy || remotes.isEmpty)
        remoteCommand("Push \(snapshot?.branch ?? "Branch")", systemImage: "arrow.up", remotes: remotes) { remote in
            git.perform { await $0.run(.push(remote)) }
        }
        .disabled(status.isBusy || remotes.isEmpty || snapshot?.unborn != false || snapshot?.detached != false)
        Divider()
        Button("Open Source Control…") { git.showsSheet = true }
    }

    /// One remote acts directly; several become a submenu, with the
    /// remote the sheet last chose first.
    @ViewBuilder private func remoteCommand(_ title: String, systemImage: String, remotes: [String],
                                            action: @escaping (String) -> Void) -> some View {
        if remotes.count > 1 {
            let selected = git.status.selectedRemote
            Menu(title, systemImage: systemImage) {
                ForEach(remotes.filter { $0 == selected } + remotes.filter { $0 != selected }, id: \.self) { remote in
                    Button(remote) { action(remote) }
                }
            }
        } else {
            Button(remotes.first.map { "\(title) · \($0)" } ?? title, systemImage: systemImage) {
                remotes.first.map(action)
            }
        }
    }
}
