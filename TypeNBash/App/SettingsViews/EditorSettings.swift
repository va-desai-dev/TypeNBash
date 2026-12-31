import AppKit
import Defaults
import SwiftUI
import SyntaxFormat
import SyntaxParsers
internal import URLUtils

/// The editor options shared by every editor. The same controls sit in each
/// editor's options menu and in the Settings window; both write the same
/// user defaults, so a change in either place reaches every open editor.
struct EditorOptionsControls: View {
    @AppStorage(.editorShowsInvisibles) private var showsInvisibles: Bool
    @AppStorage(.editorShowsIndentGuides) private var showsIndentGuides: Bool
    @AppStorage(.editorShowsLineNumbers) private var showsLineNumbers: Bool
    @AppStorage(.editorShowsChanges) private var showsChanges: Bool
    @AppStorage(.editorWrapsLines) private var wrapsLines: Bool
    @AppStorage(.editorAutomaticCompletion) private var automaticCompletion: Bool
    @AppStorage(.editorUsesSpaces) private var usesSpaces: Bool
    @AppStorage(.editorTabWidth) private var tabWidth: Int

    var body: some View {
        Form {
            Section("Editor View") {
                Toggle("Show Invisibles", isOn: $showsInvisibles)
                Toggle("Show Indent Guides", isOn: $showsIndentGuides)
                Toggle("Show Line Numbers", isOn: $showsLineNumbers)
            }
            #if DIRECT_DISTRIBUTION && !APP_STORE
            LanguageServerControls()
            #endif
            Section("Text & Lines") {
                Toggle("Show Changes", isOn: $showsChanges)
                Toggle("Wrap Lines", isOn: $wrapsLines)
                Toggle("Automatic Word Completion", isOn: $automaticCompletion)
                Toggle("Indent Using Spaces", isOn: $usesSpaces)
                if #available(macOS 27.0, *) {
                    Picker("Indent Width", selection: $tabWidth) {
                        Text("2").tag(2)
                        Text("4").tag(4)
                        Text("8").tag(8)
                    }
                    .pickerStyle(.tabs)
                } else {
                    Picker("Indent Width", selection: $tabWidth) {
                        Text("2").tag(2)
                        Text("4").tag(4)
                        Text("8").tag(8)
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

#if DIRECT_DISTRIBUTION && !APP_STORE
struct LanguageServerControls: View {
    private let store = LanguageServerStore.shared
    @State private var removing: LanguageServerPackage?

    var body: some View {
        Section {
            ForEach(LanguageServerPackage.catalog) { item in
                let installed = store.managed.contains(item.id)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                        Text(item.packages.joined(separator: "  ·  "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.active == item.id {
                        ProgressView().controlSize(.small)
                        if !installed {
                            Button("Cancel") { store.cancel() }
                                .tint(.primary)
                        }
                    } else if installed {
                        Button("Remove…") { removing = item }
                            .tint(.primary)
                            .disabled(store.active != nil)

                    } else {
                        Button("Install") { store.change(item) }
                            .tint(.primary)
                            .disabled(store.active != nil || !store.hasNPM)
                    }
                }
            }
            if !store.hasNPM {
                Link("Get Node.js and npm to install language servers", destination: URL(string: "https://nodejs.org/en/download")!)
            }
            if let failure = store.failure {
                Text(failure).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
        } header: {
            Text("Language Servers")
        } footer: {
            Text("Installs from npm for TypeNBash only. Projects require trust before a server runs. Swift uses the installed Swift toolchain.")
        }
        .confirmationDialog("Remove \(removing?.title ?? "") support from TypeNBash?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { item in
            Button("Remove", role: .destructive) { store.change(item) }
        } message: { _ in
            Text("This removes the TypeNBash copy. Any language server on your PATH stays available.")
        }
    }
}
#endif

