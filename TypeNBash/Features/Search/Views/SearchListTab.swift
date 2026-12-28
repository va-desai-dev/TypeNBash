import SwiftUI
import Foundation
import AppKit

struct ProjectSearchView: View {
    @Bindable var model: ProjectSearchModel
    let onOpen: (ProjectSearchResult, ProjectSearchMatch) -> Void
    let files: FileBrowserModel

    var body: some View {
        List(model.visibleResults) { file in
            ProjectSearchFileRow(model: model, file: file, onOpen: onOpen)
        }
        .scrollContentBackground(.hidden)
        .overlay(alignment: .center) {
            if model.results.isEmpty {
                ContentUnavailableView(model.query.isEmpty ? "Search this project" : model.isSearching ? "Searching…" : "No matches",
                                       systemImage: "magnifyingglass",
                                       description: Text("Search text files inside the project root."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.visibleResults.isEmpty {
                ContentUnavailableView(
                    "No matching files",
                    systemImage: "line.3.horizontal.decrease",
                                       description: Text("No file with matches has “\(model.pathFilter)” in its path."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(item: $model.review) { review in
            ProjectReplacementReviewView(model: model, review: review)
        }
    }
}

struct ProjectSearchFileRow: View {
    let model: ProjectSearchModel
    let file: ProjectSearchResult
    let onOpen: (ProjectSearchResult, ProjectSearchMatch) -> Void
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(file.matches) { match in
                Button { onOpen(file, match) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(match.line)").foregroundStyle(.secondary).monospacedDigit()
                        Text("\(match.before)\(Text(match.matched).bold().foregroundStyle(Color.accentColor))\(match.after)")
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(file.path), line \(match.line): \(match.before)\(match.matched)\(match.after)")
                .contextMenu {
                    Button("Open Match") { onOpen(file, match) }
                    Button("Preview Replace Match…") { model.previewReplacement(file: file, match: match.range) }
                        .disabled(!model.canReplace || !model.showsReplacement)
                }
            }
        } label: {
            FileListRow(
                filename: file.label,
                icon: file.icon,
                style: .secondary,
                selectionRender: .original,
                tag: file.url
            ) {
                Text("\(file.matches.count)").foregroundStyle(.secondary).monospacedDigit()
            }
            .help(file.path)
            .contextMenu {
                Button("Preview Replace in File…") { model.previewReplacement(file: file) }
                    .disabled(!model.canReplace || !model.showsReplacement)
            }
        }
    }
}

//MARK: Lifecycle
/// Keeps project search in step with the window: publishes it to menu
/// commands, re-runs it when the open buffer changes, and cancels it when
/// the project closes. ⇧⌘F and the file browser's Find button call
/// `onFocusRequest`, which brings the Find tab forward.
private struct ProjectSearchLifecycle: ViewModifier {
    let search: ProjectSearchModel
    let buffer: String?
    let onFocusRequest: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: search.focusRequest) { onFocusRequest() }
            .onChange(of: buffer) { search.bufferDidChange() }
            .focusedSceneValue(\.projectSearch, search)
            .onDisappear { search.cancel() }
    }
}

extension View {
    func projectSearchLifecycle(_ search: ProjectSearchModel, buffer: String?,
                                onFocusRequest: @escaping () -> Void) -> some View {
        modifier(ProjectSearchLifecycle(search: search, buffer: buffer, onFocusRequest: onFocusRequest))
    }
}
