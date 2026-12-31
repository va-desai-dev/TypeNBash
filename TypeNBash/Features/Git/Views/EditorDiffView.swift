import SwiftUI

/// Patch rows participate directly in the comparison's scroll view.
struct GitDiffLines: View {
    let preview: GitDiffPreview
    @State private var showAll = false

    var body: some View {
        // Keep the preview's measured height stable when the lazy tail disappears.
        VStack(spacing: 0) {
            ForEach(preview.initialRows) { row in
                GitDiffLineView(row: row)
            }
            if !preview.remainingRows.isEmpty {
                if showAll {
                    LazyVStack(spacing: 0) {
                        ForEach(preview.remainingRows) { row in
                            GitDiffLineView(row: row)
                        }
                    }
                }
                
                Divider()
                Button {
                    showAll.toggle()
                } label: {
                    if showAll {
                        Label("Show fewer lines", systemImage: "chevron.up")
                    } else {
                        Label("Show all \(preview.rows.count) lines", systemImage: "chevron.down")
                    }
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
        }
    }
}

private struct GitDiffLineView: View {
    let row: GitDiffRow

    var body: some View {
        let removed = row.left?.changed == true
        let added = row.right?.changed == true
        let tint: Color = removed ? .diffRemoved : added ? .diffAdded : .clear
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !row.isHeader {
                Text(row.left?.number.map(String.init) ?? "")
                    .frame(width: 38, alignment: .trailing)
                Text(row.right?.number.map(String.init) ?? "")
                    .frame(width: 38, alignment: .trailing)
                Text(removed ? "−" : added ? "+" : "")
                    .foregroundStyle(tint)
                    .frame(width: 10)
            }
            Text(verbatim: (row.right ?? row.left)?.text ?? "")
                .font(Font(CodeEditorTextView.editorFont))
                .foregroundStyle(row.isHeader ? Color.secondary : Color.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, row.isHeader ? 4 : 1)
        .background(row.isHeader ? Color.secondary.opacity(0.10) : tint.opacity(GitDiffColors.washAlpha))
    }
}
