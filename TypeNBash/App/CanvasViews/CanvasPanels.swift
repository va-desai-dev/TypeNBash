import SwiftUI

enum HeaderKind: Equatable {
    case text, markdown, table, readOnly

    /// Nil while the file is still loading.
    init?(_ model: FileBrowserModel) {
        switch model.preview {
            case .none: return nil
            case .markdown: self = .markdown
            case .table: self = .table
            default: self = model.isReadOnly ? .readOnly : .text
        }
    }
}

struct WorkspacePane: View {
    let model: FileBrowserModel
    @State var session = EditorSession()
    var showsFooter = true
    /// Present only where a console is mounted, which is project mode.
    var onRunInConsole: ((String) -> Void)?
    @Binding var showsBrowser: Bool
    /// Created on first show and kept, so tabs survive toggling back to the editor.
    @State private var browserModel: BrowserModel?
    /// What the header's controls are laid out for. Opening a file blanks
    /// `preview` until the read lands, so this holds the previous document's
    /// layout through that gap and the bar changes once per file, not once
    /// per loading step.
    @State private var headerKind: HeaderKind = .text

    var body: some View {
        Group {
            if showsBrowser, let browserModel {
                    BrowserView(model: browserModel)
            } else {
                FileViewer(model: model, session: session)
                    .toolbar {
                        if headerKind == .markdown || headerKind == .text {
                            editorHeader
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if !session.language.dismissedTrustPrompt,
                           let root = model.languageRoot,
                           session.language.trustedRoot == nil {

                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Trust this project for language servers?")
                                        .font(.headline)
                                        .foregroundStyle(AppTheme.shared.foreground)
                                    Text("TypeNBash will remember this project. Servers can download dependencies and run project code.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Button("Dismiss") {
                                    withAnimation(.snappy) {
                                        session.language.dismissedTrustPrompt = true
                                    }
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)

                                Button("Trust and Enable") {
                                    withAnimation(.snappy) {
                                        session.language.setTrust(true, at: root)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(AppTheme.shared.paneBackground)
                                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(.separator, lineWidth: 1)
                            )
                            .padding(16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                BrowserToggleButton(showsBrowser: $showsBrowser)
            }
        }
        .onChange(of: showsBrowser) {
            if showsBrowser && browserModel == nil {
                browserModel = BrowserModel()
            }
        }
        .onChange(of: session.sourceNavigation?.id) {
            if session.sourceNavigation != nil {
                showsBrowser = false
                session.mdViewSelection = .plain
            }
        }
        .onChange(of: HeaderKind(model), initial: true) { _, kind in
            if let kind { headerKind = kind }
        }
    }



    @ViewBuilder
    private var editorHeader: some ToolbarContent {
        ToolbarItemGroup {
            if headerKind == .markdown {
                MarkdownViewPicker(selection: $session.mdViewSelection)
            }
            EditorActionsMenu(session: session, model: model)
        }
    }
}


struct TerminalPane: View {
    let session: WindowSession
    let controller: TerminalController

    var body: some View {
        TerminalHostView(
            configuration: session.terminalConfiguration,
            controller: controller,
            onDirectoryChange: { [generation = session.terminalGeneration] host, directory in
                session.terminalReported(host: host, directory: directory, generation: generation)
            },
            onExit: { [generation = session.terminalGeneration] _ in
                session.handleTerminalExit(generation: generation)
            }
        )
        .id(session.terminalGeneration)
    }
}


