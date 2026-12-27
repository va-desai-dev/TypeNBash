import SwiftUI

/// Xcode-style jump bar for the open file: one segment per folder from the
/// project root down to the file, each clickable to reveal it in the tree.
/// Goes inside a `PaneBar`; it draws no chrome of its own.
struct FilePathBar: View {
    let model: FileBrowserModel
    let session: EditorSession

    /// The open file and each folder above it, root first. Built as URLs, not a
    /// joined string, so every level stays a real location the tree can reveal.
    /// Stops at the project root (or the tree's folder outside a project), so the
    /// bar reads `Project › Sources › File.swift` rather than `/Users/…`.
    private var segments: [URL] {
        guard let file = model.selectedFile?.standardizedFileURL else { return [] }
        let root = (model.tree.navigationRoot ?? model.tree.directory).standardizedFileURL.pathComponents
        var trail = [file]
        var folder = file.deletingLastPathComponent()
        // Climb while still at or below the root; a file opened from outside it
        // just shows its own name.
        while folder.pathComponents.count >= root.count, folder.pathComponents.starts(with: root) {
            trail.append(folder)
            if folder.pathComponents.count == root.count { break }
            folder = folder.deletingLastPathComponent()
        }
        return trail.reversed()
    }

    var body: some View {
        let segments = segments
        PaneBar(edge: .top, spacing: 6, showsDivider: true) {
            if segments.isEmpty {
                segment(model.tree.directory, isFile: false)
            }
            ForEach(segments, id: \.self) { url in
                Button {
                    reveal(url, isFile: url == segments.last)
                } label: {
                    HStack(spacing: 4) {
                        if url != segments.first, !segments.isEmpty {
                            Image(systemName: "chevron.compact.right")
                                .foregroundStyle(AppTheme.shared.foreground)
                                .fontWeight(.semibold)
                        }
                        segment(url, isFile: url == segments.last)
                    }
                }
                .buttonStyle(.borderless)
                .help(url.path)
            }
        } accessory: {
            if session.isFindBarPresented {
                EditorFindBar(session: session)
            }
        }
        .lineLimit(1)
    }

    private func segment(_ url: URL, isFile: Bool) -> some View {
        HStack(spacing: 4) {
            FileTypeIconView(
                icon: .icon(for: url, isDirectory: !isFile),
                symbolStyle: Color.accentColor,
                renderingMode: .original
            )
            Text(url.lastPathComponent)
                .foregroundStyle(AppTheme.shared.foreground)
        }
    }

    /// In the tree layout, folders and the file expand into view. In the list
    /// layout a folder becomes the listed directory.
    private func reveal(_ url: URL, isFile: Bool) {
        let tree = model.tree
        if isFile || tree.layout == .tree {
            tree.reveal(url)
        } else {
            tree.navigate(to: url)
        }
    }
}
