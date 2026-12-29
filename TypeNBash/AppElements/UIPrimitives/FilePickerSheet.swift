import SwiftUI

/// The app's own folder and file browser, drawn in place of `NSOpenPanel` so
/// every "choose a location" or "choose a file" flow looks the same and works
/// the same over local and SSH workspaces. It owns no file system: the caller
/// lists `entries` for `directory` and reacts to `onBrowse`. For a ready-made
/// file picker over any `WorkspaceFileSystem`, use `WorkspaceFilePickerSheet`.
///
/// Folder rows navigate. File rows, when the caller lists any, select through
/// `onSelectFile`, and the selected one is highlighted.
struct WorkspaceBrowserSheet<Accessory: View>: View {
    let title: String
    let directory: URL?
    let entries: [WorkspaceFileEntry]
    let isBusy: Bool
    let error: String?
    @Binding var showsHiddenFiles: Bool
    /// Shown in the path field until the first listing arrives.
    var pendingPath = ""
    var emptyText = "No subfolders"
    var selectedFile: URL?
    var onSelectFile: ((URL) -> Void)?
    /// Called with the path to list, or nil for the home folder.
    let onBrowse: (String?) -> Void
    let onCancel: () -> Void
    let confirmTitle: String
    let canConfirm: Bool
    let onConfirm: () -> Void
    /// Extra controls between the list and the buttons.
    @ViewBuilder var accessory: Accessory

    @State private var browsePath = ""
    /// The deepest folder visited at or below the current one. Going up keeps
    /// it, so Forward can walk back down the same branch one level at a time,
    /// like Finder. Visiting a folder outside that branch replaces it.
    @State private var forwardTrail: URL?

    /// The child of `directory` that leads toward `forwardTrail`, or nil when
    /// there is no deeper folder in the history (including the initial state).
    private var forwardStep: URL? {
        guard let directory, let forwardTrail else { return nil }
        let here = directory.standardizedFileURL.pathComponents
        let deep = forwardTrail.standardizedFileURL.pathComponents
        guard deep.count > here.count, Array(deep.prefix(here.count)) == here else { return nil }
        return directory.appending(component: deep[here.count])
    }

    /// Keeps the trail when `directory` is on it (moving up or back down);
    /// otherwise the new folder starts a fresh trail.
    private func recordVisit(_ directory: URL?) {
        guard let directory else { return }
        let here = directory.standardizedFileURL.pathComponents
        if let forwardTrail {
            let deep = forwardTrail.standardizedFileURL.pathComponents
            if deep.count >= here.count, Array(deep.prefix(here.count)) == here { return }
        }
        forwardTrail = directory
    }

    var body: some View {
        List(Array(entries.enumerated()), id: \.element.id) { index, entry in
            Button {
                if entry.isDirectory {
                    onBrowse(entry.url.path)
                } else {
                    onSelectFile?(entry.url)
                }
            } label: {
                Label {
                    Text(entry.url.lastPathComponent)
                        .lineLimit(1)
                } icon: {
                    FileTypeIconView(
                        icon: entry.icon,
                        symbolStyle: Color.accentColor,
                        renderingMode: entry.url == selectedFile ? .template : .original
                    )
                }
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowSeparator(.hidden)
            .listRowBackground(
                index.isMultiple(of: 2)
                    ? Color.clear
                    : Color.primary.opacity(0.04)
            )
            .listRowInsets(.horizontal, 8)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .disabled(isBusy)
        .overlay {
            if isBusy {
                ProgressView()
            } else if entries.isEmpty, error == nil {
                Text(emptyText).foregroundStyle(AppTheme.shared.secondary)
            }
        }
        .safeAreaBar(edge: .bottom) {
            if Accessory.self != EmptyView.self {
                PaneBar(edge: .bottom, showsDivider: true, isTransperent: false, background: .sidepane) {
                    accessory
                } accessory: {
                    PaneBar(edge: .bottom, vspacing: 6, showsDivider: false, isTransparent: false, background: .sidepane) {
                        HStack {
                            Button("Cancel", role: .cancel, action: onCancel)
                                .tint(Color.clear)
                                .buttonStyle(.glass(.regular))
                            Spacer()
                            if let error {
                                Label(error, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption).foregroundStyle(.red).textSelection(.enabled)
                            }
                            Button(confirmTitle, action: onConfirm)
                                .buttonStyle(.glass(.regular))
                                .keyboardShortcut(.defaultAction)
                                .disabled(!canConfirm)
                        }
                        .padding(8)
                    }
                }
            } else {
                PaneBar(edge: .bottom, vspacing: 6, showsDivider: true, isTransparent: false, background: .sidepane) {
                    HStack {
                        Button("Cancel", role: .cancel, action: onCancel)
                            .tint(Color.clear)
                            .buttonStyle(.glass(.regular))
                        Spacer()
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.red).textSelection(.enabled)
                        }
                        Button(confirmTitle, action: onConfirm)
                            .buttonStyle(.glass(.regular))
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canConfirm)
                    }
                    .padding(8)
                }
            }
        }
        .safeAreaBar(edge: .top) {
            PaneBar(edge: .top, showsDivider: false, isTransperent: false, background: .sidepane) {
                HStack {
                    Text(title)
                        .font(.title2)
                        .bold()
                    Spacer()
                    Toggle(isOn: $showsHiddenFiles) {
                        Label(showsHiddenFiles ? "Hide Hidden" : "Show Hidden", systemImage: showsHiddenFiles ? "eye.slash" : "eye")
                    }
                    .tint(showsHiddenFiles ? AppTheme.shared.accent : Color.clear)
                    .toggleStyle(.button)
                    .buttonStyle(.glass(.regular))
                    .controlSize(.large)
                    .onChange(of: showsHiddenFiles) {
                        onBrowse(directory?.path)
                    }
                    .padding(.vertical, 4)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            } accessory: {
                PaneBar(edge: .top, showsDivider: true, isTransparent: false, background: .sidepane) {
                    HStack {
                        DynamicLiquidGlassStrip {
                            Button("Up a path", systemImage: "chevron.backward") {
                                if let directory {
                                    onBrowse(directory.deletingLastPathComponent().path)
                                }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.glassSegment)
                            .disabled(directory == nil || directory?.path == "/")
                            Button("Home", systemImage: "house") { onBrowse(nil) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.glassSegment)
                            Button("Down a path", systemImage: "chevron.forward") {
                                if let forwardStep {
                                    onBrowse(forwardStep.path)
                                }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.glassSegment)

                            .disabled(forwardStep == nil)
                        }
                        .disabled(isBusy)
                        TextField("Folder path, such as ~/projects", text: $browsePath)
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .textFieldStyle(.plain)
                            .glassEffect(.regular, in: .capsule)
                            .onSubmit { onBrowse(browsePath) }
                            .disabled(isBusy)
                        Button("Go") { onBrowse(browsePath) }
                            .tint(Color.clear)
                            .buttonStyle(.glass(.regular))
                            .controlSize(.large)
                            .disabled(isBusy)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(width: 560, height: 440)
        .background(AppTheme.shared.sidePaneBackground)
        .foregroundStyle(AppTheme.shared.foreground)
        .interactiveDismissDisabled(isBusy)
        .onAppear {
            browsePath = directory?.path(percentEncoded: false) ?? pendingPath
            recordVisit(directory)
        }
        .onChange(of: directory) {
            browsePath = directory?.path(percentEncoded: false) ?? ""
            recordVisit(directory)
        }
    }
}

extension WorkspaceBrowserSheet where Accessory == EmptyView {
    init(title: String, directory: URL?, entries: [WorkspaceFileEntry],
         isBusy: Bool, error: String?, showsHiddenFiles: Binding<Bool>,
         pendingPath: String = "", onBrowse: @escaping (String?) -> Void,
         onCancel: @escaping () -> Void, confirmTitle: String,
         canConfirm: Bool, onConfirm: @escaping () -> Void) {
        self.init(title: title, directory: directory, entries: entries,
                  isBusy: isBusy, error: error, showsHiddenFiles: showsHiddenFiles,
                  pendingPath: pendingPath, onBrowse: onBrowse, onCancel: onCancel,
                  confirmTitle: confirmTitle, canConfirm: canConfirm,
                  onConfirm: onConfirm) { EmptyView() }
    }
}
