import SwiftUI

/// The Project tab's footer menu.
struct FilesFooterMenu: View {
    let files: FileBrowserModel
    let onNewFolder: () -> Void

    var body: some View {
        Button("New File") { files.newFile() }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .help("New File")
        Button("New Folder", action: onNewFolder)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .help("New Folder")
    }
}

/// The Find tab's footer menu.
struct SearchFooterMenu: View {
    let search: ProjectSearchModel

    var body: some View {
        Button("Replace…") { search.previewReplacement() }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .help("Preview Replace All…")
            .disabled(!search.canReplace)
    }
}

//MARK: Folder creation
/// Asks for a folder name, creates it in the file browser's target folder,
/// and reports a failure. The name starts fresh each time it's presented.
private struct FolderCreation: ViewModifier {
    @Binding var isPresented: Bool
    let files: FileBrowserModel
    @State private var name = ""
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, shown in
                if shown { name = "untitled folder" }
            }
            .alert("New Folder", isPresented: $isPresented) {
                TextField("Folder name", text: $name)
                Button("Create", action: create)
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Create a folder in “\(files.tree.targetDirectory.lastPathComponent)”.")
            }
            .alert("Couldn’t Create Folder", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(error ?? "")
            }
    }

    private func create() {
        let name = name
        Task { error = await files.newFolder(named: name) }
    }
}

extension View {
    func folderCreation(isPresented: Binding<Bool>, in files: FileBrowserModel) -> some View {
        modifier(FolderCreation(isPresented: isPresented, files: files))
    }
}
