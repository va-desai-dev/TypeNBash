import SwiftUI

/// One scrolling surface for all the file disclosures and their patch rows.
struct GitDiffView: View {
    let model: GitDiffModel
    var onClose: (() -> Void)?
    var showsFooter = true
    @State private var searchText = ""

    var body: some View {
        DiffComparisons(model: model)
            .paneBar(.bottom) {
                if showsFooter {
                    PaneBar(edge: .bottom) {
                        GitDiffStatusLabel(model: model)
                    }
                }
            }
    }
}

struct GitDiffRefreshButton: View {
    let model: GitDiffModel

    var body: some View {
        Button("Refresh", systemImage: "arrow.clockwise") {
            Task { await model.refresh() }
        }
        .disabled(model.isLoading)
    }
}

struct DiffComparisons: View {
    @Bindable var model: GitDiffModel

    var body: some View {
        comparison
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .overlay { diffEmptyOverlay }
    }

    private var comparison: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if shownResult != nil {
                    // File heights vary from one header to thousands of lines.
                    // Measure the cards here and defer long patches in GitDiffLines.
                    VStack(spacing: 8) {
                        ForEach(model.shownFiles) { file in
                            GitDiffFileCard(file: file, model: model)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
            .onChange(of: model.selectedPath, initial: true) { _, path in
                if let path { proxy.scrollTo(path, anchor: .top) }
            }
            .background(AppTheme.shared.windowBackground)
        }
    }

    @ViewBuilder private var diffEmptyOverlay: some View {
        // Only the first load covers the pane; later ones keep the list up.
        ScrollView {
            if model.isLoading && shownResult == nil {
                ProgressView("Loading changes…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.errorMessage {
                ContentUnavailableView("Comparison unavailable", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shownResult == nil {
                ContentUnavailableView("Changes", systemImage: "arrow.left.arrow.right",
                                       description: Text(model.result?.message ?? "Select a changed file."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.shownFiles.isEmpty {
                ContentUnavailableView("No \(model.stageFilter.rawValue) Changes",
                                       systemImage: "line.3.horizontal.decrease",
                                       description: Text("Stage or unstage files, or pick another filter."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.shared.windowBackground)
    }

    private var shownResult: GitDiffResult? {
        guard let result = model.result, !result.files.isEmpty else { return nil }
        return result
    }
}

private struct GitDiffFileCard: View {
    let file: GitDiffFile
    let model: GitDiffModel

    var body: some View {
        let isExpanded = model.expandedPaths.contains(file.path)
        let preview = model.previews[file.path]
        VStack(spacing: 0) {
            Button {
                if isExpanded { model.collapse(file.path) }
                else { model.select(file.path) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    HStack(spacing: 8) {
                        FileTypeIconView(
                            icon: file.icon,
                            symbolStyle: Color.accentColor,
                            renderingMode: .original
                        )
                        Text(file.label)
                            .strikethrough(file.status == .deleted)
                            .font(.headline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if isExpanded, let preview, !preview.rows.isEmpty {
                        Text("\(preview.rows.count) lines")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    model.badgeView(for: file)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(file.path)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .background(Color.primary.opacity(0.04))

            if isExpanded {
                Divider()

                if let preview {
                    GitDiffLines(preview: preview)
                    if let message = preview.message {
                        Text(message)
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .padding(12)
                        .task(id: model.isLoading) { await model.loadPreview(for: file.path) }
                }
            }
        }
        .clipShape(contentShape(isExpanded))
        .overlay {
            contentShape(isExpanded)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        }
    }

    private func contentShape(_ condition: Bool) -> AnyShape {
        if condition {
            AnyShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            AnyShape(Capsule())
        }
    }
}

/// The last selected file. Preview messages live in their respective cards.
struct GitDiffStatusLabel: View {
    let model: GitDiffModel

    var body: some View {
        Text(model.selectedPath ?? "Saved files only — save editor changes before comparing.")
            .lineLimit(1).truncationMode(.middle)
    }
}

/// Insertions and deletions across the whole comparison.
struct GitDiffStatsLabel: View {
    let model: GitDiffModel
    var body: some View {
        let stats = model.result?.stats ?? GitDiffStats()
        HStack(alignment: .center, spacing: 6) {
            Text("+ \(stats.insertions, format: .number)")
                .foregroundStyle(Color.diffAdded)
                .font(.headline.bold())
                .lineLimit(1)
            Text("- \(stats.deletions, format: .number)")
                .foregroundStyle(Color.diffRemoved)
                .lineLimit(1)
                .font(.headline.bold())
        }
    }
}

/// Filters the comparison pane to staged, unstaged, or all uncommitted
/// changes. Filtering is local to the model; staging itself stays on the
/// Stage/Unstage buttons.
struct GitDiffScopePicker: View {
    @Bindable var model: GitDiffModel

    var body: some View {
        if #available(macOS 27.0, *) {
            picker.pickerStyle(.tabs)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var picker: some View {
        Picker("Show", selection: $model.stageFilter) {
            ForEach(FileStatuses.allCases) {
                Text($0.rawValue)
                    .font(.body)
                    .tag($0)
            }
        }
        .labelsHidden()
        .controlSize(.large)
        .disabled(model.scope != .uncommitted)
    }
}


//MARK: Canvas bar items
/// The comparison's header: totals on the left, the scope picker centred.
struct GitDiffHeaderItems: View {
    let model: GitDiffModel
    @Bindable var sourceModel: SourceControlModel


    var body: some View {
        PaneBar(showsDivider: true, isTransperent: true) {
            gitIdentityLabel(remote: sourceModel.account, local: sourceModel)
            Spacer()
            Group {
                if sourceModel.stageablePaths.isEmpty {
                    Button("Unstage All") {
                        Task { await sourceModel.unstageAll() }
                    }
                    .disabled(sourceModel.unstagablePaths.isEmpty)
                } else {
                    Button("Stage All") {
                        Task { await sourceModel.stageAll() }
                    }
                    .disabled(sourceModel.stageablePaths.isEmpty)
                }
                Button("Commit") {
                    Task { await sourceModel.run(.commit(sourceModel.commitMessage)) }
                }
                .disabled(!sourceModel.canCommit)
            }
            .font(.caption)
            .tint(Color.primary)
            .controlSize(.small)
        } accessory: {
            PaneBar(showsDivider: true, isTransperent: true) {
                TextField("Commit message", text: $sourceModel.commitMessage, axis: .vertical)
                    .padding(.vertical, 6)
                    .lineLimit(2...4)
                    .textFieldStyle(.plain)
                    .disabled(sourceModel.isBusy || sourceModel.account.isBusy)
            } accessory: {
                PaneBar(showsDivider: true, isTransparent: true) {
                    GitDiffStatsLabel(model: model)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    GitDiffScopePicker(model: model)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Spacer()
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}


@ViewBuilder
func gitIdentityLabel(remote: GitHubAccountModel, local: SourceControlModel) -> some View {
    if local.remote == nil, let identity = local.effectiveIdentity {
        Label("\(identity.name) <\(identity.email)>", systemImage: "person.crop.circle.badge.checkmark")
    } else if let login = remote.login {
        Label("GitHub · \(login)", systemImage: "person.crop.circle.badge.checkmark")
    } else {
        Button("Set Commit Identity", action: local.editIdentity)
            .font(.caption)
            .tint(Color.primary)
            .controlSize(.small)
            .disabled(local.isBusy || local.account.isBusy)
    }
}


/// The comparison's status-bar items.
struct GitDiffStatusItems: View {
    let model: GitDiffModel

    var body: some View {
        GitDiffStatusLabel(model: model)
    }
}
