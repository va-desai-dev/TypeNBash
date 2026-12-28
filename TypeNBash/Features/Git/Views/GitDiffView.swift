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
                        Spacer()
                        Text("Read-only · − Removed / + Added")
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
                if let result = shownResult {
                    // File heights vary from one header to thousands of lines.
                    // Measure the cards here and defer long patches in GitDiffLines.
                    VStack(spacing: 8) {
                        ForEach(result.files) { file in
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
            .backgroundStyle(AppTheme.shared.windowBackground)
        }
    }

    @ViewBuilder private var diffEmptyOverlay: some View {
        // Only the first load covers the pane; later ones keep the list up.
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
        }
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

                    Text(file.label)
                        .strikethrough(file.status == .deleted)
                        .font(.headline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    if isExpanded, let preview, !preview.rows.isEmpty {
                        Text("\(preview.rows.count) lines")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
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

/// Shown only for a branch with an upstream; otherwise there is just the
/// Uncommitted list.
struct GitDiffScopePicker: View {
    let model: GitDiffModel

    var body: some View {
        if model.result?.hasUpstream == true {
            picker
        }
    }

    @ViewBuilder
    private var picker: some View {
        if #available(macOS 27.0, *) {
            Picker("Compare", selection: Binding(get: { model.scope }, set: model.setScope)) {
                ForEach(GitDiffScope.allCases) {
                    Text($0.rawValue)
                        .font(.body)
                        .tag($0)
                }
            }
            .labelsHidden()
            .pickerStyle(.tabs)
            .controlSize(.large)
        } else {
            Picker("Compare", selection: Binding(get: { model.scope }, set: model.setScope)) {
                ForEach(GitDiffScope.allCases) {
                    Text($0.rawValue)
                        .font(.body)
                        .tag($0)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
        }
    }
}


//MARK: Canvas bar items
/// The comparison's header: totals on the left, the scope picker centred.
struct GitDiffHeaderItems: View {
    let model: GitDiffModel

    var body: some View {
        GitDiffStatsLabel(model: model)
            .frame(maxWidth: .infinity, alignment: .leading)
        GitDiffScopePicker(model: model)
            .frame(maxWidth: .infinity, alignment: .center)
        Spacer()
            .frame(maxWidth: .infinity)
    }
}

/// The comparison's status-bar items.
struct GitDiffStatusItems: View {
    let model: GitDiffModel

    var body: some View {
        GitDiffStatusLabel(model: model)
        Spacer()
        Text("Read-only · − Removed / + Added")
    }
}
