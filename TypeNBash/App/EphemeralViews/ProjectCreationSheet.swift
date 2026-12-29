import SwiftUI

struct ProjectCreationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: ProjectPickerModel
    @State private var projectToDelete: Project?

    /// Receives the form's current draft so the caller can restore it later.
    let addNewSSH: (ProjectPickerModel.Draft) -> ()
    private let onOpen: () -> Void
    private let isEmbedded: Bool
    private let onCancel: (() -> Void)?

    init(
        windowSession: WindowSession,
        profileStore: SSHProfileStore,
        store: ProjectStore? = nil,
        addNewSSH: @escaping (ProjectPickerModel.Draft) -> (),
        onOpen: @escaping () -> Void = {},
        isEmbedded: Bool = false,
        onCancel: (() -> Void)? = nil,
        initialProfileID: UUID? = nil,
        initialDraft: ProjectPickerModel.Draft? = nil) {
            let model = ProjectPickerModel(session: windowSession, profiles: profileStore, store: store)
            model.setupMode = isEmbedded ? .newFolder : .openFolder
            if isEmbedded { model.selectedProfileID = initialProfileID }
            if let initialDraft { model.apply(initialDraft) }
            _model = State(initialValue: model)
            self.addNewSSH = addNewSSH
            self.onOpen = onOpen
            self.isEmbedded = isEmbedded
            self.onCancel = onCancel
        }

    var body: some View {
        Form {
            if !isEmbedded && !model.store.projects.isEmpty {
                Section("Saved projects") {
                    ForEach(model.store.projects) { project in
                        HStack {
                            Button {
                                model.openSaved(project) { onOpen(); if !isEmbedded { dismiss() } }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(project.name).fontWeight(.medium)
                                    Text("\(model.label(for: project)) · \(project.directoryPath)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button(role: .destructive) { projectToDelete = project } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .disabled(model.isBusy)
                    }
                }
            }
            Section {
                TextField( "Project Name", text: $model.name)
                    .disabled(model.isBusy)
                HStack {
                    TextField("Location", text: $model.directoryPath)
                    Button("Choose Folder", systemImage: "folder.fill") { model.chooseFolder() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(model.setupMode == .newFolder ? Color.metallicGold : Color.blue)
                        .symbolColorRenderingMode(.gradient)
                }
                .disabled(model.isBusy)
                HStack {
                    Text("Host Machine")
                    Spacer()
                    Menu {
                        Toggle(isOn: locationBinding(for: nil)) {
                            Label("This Mac", systemImage: "applelogo")
                        }
                        .tint(Color.black)
                        .labelStyle(.titleAndIcon)

                        ForEach(model.availableProfiles) { profile in
                            Toggle(isOn: locationBinding(for: profile.id)) {
                                Label(profile.destination, systemImage: "network")
                            }
                            .tint(Color.purple)
                            .labelStyle(.titleAndIcon)
                        }
                        Button("Add New", systemImage: "plus") { addNewSSH(model.draft) }
                            .labelStyle(.titleAndIcon)
                    } label: {
                        Label(selectedLocationTitle, systemImage: selectedProfileIcon)
                            .tint(selectedProfileTint)
                            .labelStyle(.titleAndIcon)

                    }
                    .menuStyle(.button)
                    .buttonStyle(.navigator(icon: ""))
                    .disabled(model.isBusy)
                }
                if model.selectedProfileID != nil {
                    SecureField("Login Password", text: $model.password)
                        .disabled(model.isBusy)
                } else if model.availableProfiles.isEmpty {

                }
            } header: {
                Text("New Project")
            } footer: {
                if let error = model.error, !model.isBrowsing {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.red).textSelection(.enabled)
                } else if model.selectedProfileID != nil {
                    Text("Uses your active connection, saved password, or SSH key. A password entered here is used only for this connection.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if model.availableProfiles.isEmpty {
                    Text("Add a remote connection first if you wish to work in an SSH project.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .safeAreaBar(edge: .top) {
            PaneBar(edge: .top, vspacing: 4, showsDivider: false, isTransperent: true) {
                Image(systemName: "folder.fill")
                    .font(.largeTitle)
                    .symbolRenderingMode(.monochrome)
                    .symbolColorRenderingMode(.gradient)
                    .foregroundStyle(Color.metallicGold)
                VStack(alignment: .leading, spacing: 5) {
                    Text("New Project").font(.headline)
                    Text("Choose a workspace on this Mac or an SSH host.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            } accessory: {
                PaneBar(showsDivider: true, isTransparent: true) {
                    if #available(macOS 27.0, *) {
                        Picker("Action", selection: $model.setupMode) {
                            ForEach(ProjectPickerModel.SetupMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .buttonSizing(.flexible)
                        .pickerStyle(.tabs)
                        .controlSize(.large)
                        .disabled(model.isBusy)
                    } else {
                        Picker("Action", selection: $model.setupMode) {
                            ForEach(ProjectPickerModel.SetupMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .buttonSizing(.flexible)
                        .pickerStyle(.segmented)
                        .controlSize(.large)
                        .disabled(model.isBusy)
                    }
                }
            }
        }
        .safeAreaBar(edge: .bottom) {
            PaneBar(edge: .bottom, showsDivider: true, isTransparent: true) {
                Button("Cancel", role: .cancel) { model.cancel(); if let onCancel { onCancel() } else { dismiss() } }
                    .tint(Color.clear)
                    .buttonStyle(.glass(.regular))
                    .controlSize(.large)
                Spacer()
                if model.isBusy { ProgressView().controlSize(.small) }
                Button(model.setupMode == .openFolder ? "Open Project" : "Create Project") { model.saveAndOpen { onOpen(); if !isEmbedded { dismiss() } } }
                    .buttonStyle(.glass(.regular))
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canOpen)
            }
        }
        .frame(width: isEmbedded ? 420 : 560, height: isEmbedded ? 780 : 580)
        .background(AppTheme.shared.sidePaneBackground)
        .foregroundStyle(AppTheme.shared.foreground)
        .tint(AppTheme.shared.accent)
        .onDisappear { model.cancel() }
        .sheet(isPresented: $model.isBrowsing) { directoryPicker }
        .confirmationDialog("Remove saved project?", isPresented: Binding(
            get: { projectToDelete != nil },
            set: { if !$0 { projectToDelete = nil } }
        ), titleVisibility: .visible) {
            if let project = projectToDelete {
                Button("Remove \(project.name)", role: .destructive) { model.store.delete(project) }
            }
        } message: {
            Text("The folder and its files will remain untouched.")
        }
    }

    private func locationBinding(for id: UUID?) -> Binding<Bool> {
        Binding(
            get: { model.selectedProfileID == id },
            set: { isSelected in
                if isSelected {
                    model.selectedProfileID = id
                    model.locationChanged()
                }
            }
        )
    }

    private var selectedLocationTitle: String {
        if let id = model.selectedProfileID,
           let match = model.availableProfiles.first(where: { $0.id == id }) {
            return match.destination
        }
        return "This Mac"
    }

    private var selectedProfileTint: Color {
        if model.selectedProfileID != nil {
            return Color.purple
        }
        return Color.black
    }

    private var selectedProfileIcon: String {
        if model.selectedProfileID != nil {
            return "network"
        }
        return "applelogo"
    }



    private var directoryPicker: some View {
        WorkspaceBrowserSheet(
            title: model.selectedProfileID == nil ? "Choose Local Folder" : "Choose Remote Folder",
            directory: model.browsedDirectory,
            entries: model.folders,
            isBusy: model.isBusy,
            error: model.error,
            showsHiddenFiles: $model.showsHiddenFiles,
            pendingPath: model.directoryPath,
            onBrowse: { model.browse(path: $0) },
            onCancel: { model.cancel(); model.isBrowsing = false },
            confirmTitle: "Use This Folder",
            canConfirm: !model.isBusy && model.browsedDirectory != nil && model.error == nil,
            onConfirm: model.useBrowsedFolder
        )
    }
}

