//
//  GitDiffFileList.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 10/24/26.
//

import SwiftUI

enum DiffListTab: String, CaseIterable, Sendable, Hashable, Identifiable {
    case changes = "Changes"
    case repos = "Repositories"
    var id: String { rawValue }
}

enum RepoDisclosureItems: String, CaseIterable, Sendable, Hashable, Identifiable {
    case branches = "Branches"
    case recents = "Recents"
    case tags = "Tags"
    case stashes = "Stashes"
    case remotes = "Remotes"
    var id: String { rawValue }

    var icon: String {
        switch self {
            case .branches: "externaldrive.fill"
            case .recents: "clock.fill"
            case .tags: "tag.square.fill"
            case .stashes: "tray.2.fill"
            case .remotes: "network"
        }
    }
}


/// A sidebar row's identity. The same path can be both committed and
/// still edited, so a row is keyed by its section as well as its path.
struct GitDiffListID: Hashable {
    let scope: GitDiffScope
    let path: String
}

struct GitDiffFileList: View {
    /// The list shares the comparison's model rather than owning one, so
    /// selecting a row expands the corresponding file card.
    let model: GitDiffModel
    @State private var highlightedFiles: Set<GitDiffListID> = []
    @State private var showsUncommitted = true
    /// Commit sections start closed, so their files load only when opened.
    @State private var openCommits: Set<String> = []
    let selection: DiffListTab
    /// Owned by `GitWorkspace` rather than the Repositories list, which is
    /// rebuilt on every tab switch, so expansion and selection survive the trip.
    let refs: GitRefsModel
    let control: SourceControlModel

    var body: some View {
        Group {
            if selection == .changes {
                changeList
            } else if selection == .repos {
                RepoDisclosureList(model: refs)
            }
        }
    }

    var changeList: some View {
        List(selection: $highlightedFiles) {
            Section {
                DisclosureGroup(isExpanded: $showsUncommitted) {
                    rows(in: .uncommitted)
                } label: {
                    HStack(spacing: 8) {
                        FileTypeIconView(
                            icon: .init(glyph: .custom("pack/plusminus.rectangle.portrait")),
                            symbolStyle: Color.blue,
                            renderingMode: .original
                        )
                        .padding(.leading, 4)
                        Text("Uncommitted Changes")
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .fontWeight(.semibold)
                        Spacer()
                        Text("\(model.visibleFiles(in: .uncommitted).count)")
                            .bold()
                            .foregroundStyle(AppTheme.shared.secondary)
                    }
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
            } header: {
                if let snapshot = control.snapshot {
                    HStack(spacing: 4) {
                        Text(refs.directory.lastPathComponent)
                            .bold()
                        Text(snapshot.branch)
                    }
                    .font(.headline)
                    .foregroundStyle(AppTheme.shared.secondary)
                } else {
                    Text(refs.directory.lastPathComponent)
                        .font(.headline)
                        .bold()
                        .foregroundStyle(AppTheme.shared.secondary)
                }
            }
            if !model.commits.isEmpty {
                Section {
                    ForEach(model.commits) { commit in
                        DisclosureGroup(isExpanded: isOpen(commit)) {
                            commitRows(commit)
                        } label: {
                            GitCommitHeader(commit: commit)
                        }
                    }
                } header: {
                    Text("Commits")
                        .font(.headline)
                        .bold()
                        .foregroundStyle(AppTheme.shared.secondary)
                }
            }
        }
        .contextMenu(forSelectionType: GitDiffListID.self) { selectedIDs in
            // Staging only applies to the working tree; committed rows are skipped.
            let paths = Set(selectedIDs.filter { $0.scope == .uncommitted }.map(\.path))
            let files = model.visibleFiles(in: .uncommitted).filter { paths.contains($0.path) }
            if !files.isEmpty {
                Button(files.count == 1 ? "Stage Changes in \(files[0].label)" : "Stage Changes in \(files.count) files") {
                    Task {
                        for file in files where !file.staged {
                            await control.run(.stage(file.id))
                        }
                    }
                }
                .disabled(files.allSatisfy(\.staged))

                Button(files.count == 1 ? "Unstage Changes in \(files[0].label)" : "Unstage Changes in \(files.count) files") {
                    Task {
                        for file in files where !file.unstaged {
                            await control.run(.unstage(file.id))
                        }
                    }
                }
                .disabled(files.allSatisfy(\.unstaged))
            }
        }
        .scrollContentBackground(.hidden)
        .listStyle(.sidebar)
        .onChange(of: highlightedFiles) { oldSelection, newSelection in
            if let id = newSelection.subtracting(oldSelection).first ?? newSelection.first,
               model.visibleFiles(in: id.scope).contains(where: { $0.path == id.path }) {
                model.select(id.path, in: id.scope)
            }
        }
        .onChange(of: currentID, initial: true) { _, id in
            // Keep the pane's commit visible in the list.
            if case .commit(let commit)? = id?.scope { openCommits.insert(commit) }
            if let id, model.visibleFiles(in: id.scope).contains(where: { $0.path == id.path }) {
                if !highlightedFiles.contains(id) { highlightedFiles = [id] }
            } else if id == nil {
                highlightedFiles.removeAll()
            }
        }
    }

    /// The pane's selection, as the row that shows it.
    private var currentID: GitDiffListID? {
        model.selectedPath.map { GitDiffListID(scope: model.scope, path: $0) }
    }

    private func isOpen(_ commit: GitUnpushedCommit) -> Binding<Bool> {
        Binding(
            get: { openCommits.contains(commit.id) },
            set: { open in
                if open { openCommits.insert(commit.id) } else { openCommits.remove(commit.id) }
            }
        )
    }

    /// A commit's files, or a placeholder that loads them on first open.
    @ViewBuilder
    private func commitRows(_ commit: GitUnpushedCommit) -> some View {
        let scope = GitDiffScope.commit(commit.id)
        if model.lists[scope] != nil {
            rows(in: scope)
        } else if model.failedLists.contains(scope) {
            Text("Couldn’t list this commit’s files.")
                .foregroundStyle(.secondary)
        } else {
            ProgressView()
                .controlSize(.small)
                .task { await model.loadFiles(in: scope) }
        }
    }

    private func rows(in scope: GitDiffScope) -> some View {
        ForEach(model.visibleFiles(in: scope)) { file in
            let id = GitDiffListID(scope: scope, path: file.path)
            HStack(spacing: 8) {
                FileTypeIconView(
                    icon: file.icon,
                    symbolStyle: Color.accentColor,
                    renderingMode: highlightedFiles.contains(id) ? .template : .original
                )
                Text(file.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .strikethrough(file.status == .deleted)
                Spacer()
                model.badgeView(for: file, in: scope)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .tag(id)
        }
    }
}

/// A commit section's title: its summary, with the short ID beside it.
private struct GitCommitHeader: View {
    let commit: GitUnpushedCommit

    var body: some View {
        HStack(spacing: 8) {
            FileTypeIconView(
                icon: .init(glyph: .custom("pack/commit.rectangle.portrait")),
                symbolStyle: Color.yellow,
                renderingMode: .original
            )
            .padding(.leading, 4)
            Text("Commit: \(commit.shortID)")
                .lineLimit(1)
                .truncationMode(.tail)
                .fontWeight(.semibold)
            Spacer()
            Text("\(commit.date.formatted(date: .abbreviated, time: .shortened))")
                .fontWeight(.semibold)
                .foregroundStyle(AppTheme.shared.secondary)
        }
        .frame(height: 24)
        .contentShape(Rectangle())
        .help(
            "\(commit.author) at \(commit.date.formatted(date: .abbreviated, time: .shortened)): \(commit.summary)"
        )
    }
}

extension GitDiffModel {
    /// Filled when the change is staged, outlined when it is only in the
    /// working tree, and both — a faint fill inside the outline — when
    /// part of it is staged.
    func badgeView(for file: GitDiffFile, in listScope: GitDiffScope? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        let accent = file.status.color
        let fill = !file.staged ? 0 : file.unstaged ? 0.3 : 0.7
        return Text(file.status.letter)
            .font(.caption.monospaced().weight(.heavy))
            .frame(width: 16, height: 16)
            .background(accent.opacity(fill), in: shape)
            .overlay {
                if file.unstaged { shape.strokeBorder(accent, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
            .help(badgeHelp(for: file, in: listScope))
    }
}

//MARK: Repositories outline
/// Branches, recents, tags, stashes and remotes as an Xcode-style outline.
/// Everything it shows comes from `GitRefsModel`; this only draws rows.
struct RepoDisclosureList: View {
    @Bindable var model: GitRefsModel
    @State private var forkSource: GitBranchRef?
    @State private var newBranchName = ""
    @State private var mergeSource: GitBranchRef?

    var body: some View {
        List(selection: $model.selection) {
            ForEach(RepoDisclosureItems.allCases) { section in
                RepoOutlineRow(model: model, id: "section:" + section.rawValue,
                               children: model.nodes(for: section), command: run) {
                    RepoRowLabel(title: section.rawValue, icon: section.icon, tint: .secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .listStyle(.sidebar)
        .alert("New Branch", isPresented: isPresent($forkSource), presenting: forkSource) { source in
            TextField("Branch name", text: $newBranchName)
            Button("Create") {
                let name = newBranchName
                Task { await model.perform(.newBranch(name, from: source)) }
            }
            Button("Cancel", role: .cancel) { }
        } message: { source in
            Text("Create a branch at “\(source.name)” and switch to it.")
        }
        .confirmationDialog(mergeTitle, isPresented: isPresent($mergeSource), presenting: mergeSource) { source in
            Button("Merge") { Task { await model.perform(.merge(source)) } }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text("Fast-forwards when possible, otherwise records a merge commit. Conflicts are left in the work tree to resolve.")
        }
        .alert(model.notice?.title ?? "", isPresented: isPresent($model.notice)) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(model.notice?.message ?? "")
        }
        // Each visit reloads, which picks up fetches and checkouts made in
        // the console. Changes made in the app reload it through `GitWorkspace`.
        .task { await model.refresh() }
    }

    /// Switching runs at once, since a safe checkout refuses to overwrite
    /// uncommitted work; the other two ask first.
    private func run(_ command: RepoBranchCommand) {
        switch command {
        case .switchTo(let ref): Task { await model.perform(.switchTo(ref)) }
        case .newBranch(let ref):
            newBranchName = ""
            forkSource = ref
        case .merge(let ref): mergeSource = ref
        }
    }

    private var mergeTitle: String {
        guard let mergeSource else { return "" }
        return "Merge “\(mergeSource.name)” into “\(model.snapshot?.current ?? "HEAD")”?"
    }

    private func isPresent<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

enum RepoBranchCommand {
    case switchTo(GitBranchRef), newBranch(GitBranchRef), merge(GitBranchRef)
}

/// A row and, recursively, its children. Rows with children disclose them;
/// every disclosure starts open and remembers being closed in the model.
private struct RepoOutlineRow<Label: View>: View {
    let model: GitRefsModel
    let id: String
    let children: [GitRefNode]
    let command: (RepoBranchCommand) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        if children.isEmpty {
            label.tag(id)
        } else {
            DisclosureGroup(isExpanded: isExpanded) {
                ForEach(children) { child in
                    RepoOutlineRow<RepoNodeLabel>(model: model, id: child.id, children: child.children,
                                                  command: command) {
                        RepoNodeLabel(model: model, node: child, command: command)
                    }
                }
            } label: {
                label.tag(id)
            }
        }
    }

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { !model.collapsed.contains(id) },
            set: { open in
                if open { model.collapsed.remove(id) } else { model.collapsed.insert(id) }
            }
        )
    }
}

/// A ref's row, with the branch actions on branches. Tags get none.
private struct RepoNodeLabel: View {
    let model: GitRefsModel
    let node: GitRefNode
    let command: (RepoBranchCommand) -> Void

    var body: some View {
        if let ref = node.ref {
            RepoRowLabel(node: node).contextMenu {
                let blocked = model.actionBlocker != nil
                let current = model.snapshot?.current
                Button("Switch to “\(ref.name)”") { command(.switchTo(ref)) }
                    .disabled(blocked || node.isCurrent)
                Button("New Branch from “\(ref.name)”…") { command(.newBranch(ref)) }
                    .disabled(blocked)
                Divider()
                Button("Merge “\(ref.name)” into “\(current ?? "Current Branch")”…") { command(.merge(ref)) }
                    .disabled(blocked || current == nil || node.isCurrent)
                if let blocker = model.actionBlocker {
                    Divider()
                    Text(blocker)
                }
            }
        } else {
            RepoRowLabel(node: node)
        }
    }
}

private struct RepoRowLabel: View {
    let title: String
    let icon: String
    var tint: Color = .accentColor
    var isCurrent = false
    var help: String?

    init(title: String, icon: String, tint: Color = .accentColor, isCurrent: Bool = false, help: String? = nil) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.isCurrent = isCurrent
        self.help = help
    }

    init(node: GitRefNode) {
        self.init(title: node.title, icon: node.icon,
                  tint: node.kind == .folder ? .secondary : .accentColor,
                  isCurrent: node.isCurrent, help: node.detail)
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            if isCurrent {
                Text("(current)")
                    .foregroundStyle(.secondary)
            }
        }
        .help(help ?? title)
    }
}

