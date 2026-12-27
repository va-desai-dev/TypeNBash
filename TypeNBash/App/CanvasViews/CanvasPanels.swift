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
    /// Lives here because both the header (which toggles it) and the viewer
    /// (which renders it) hang off this pane.
    @State private var mdViewSelection: MDViewStyle = .fancy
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
                FileViewer(
                    model: model,
                    session: session,
                    mdViewSelection: mdViewSelection
                )
                .toolbar {
                    switch headerKind {
                        case .markdown, .text: editorHeader
                        case .table: csvHeaderItems
                        case .readOnly: previewHeader
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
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
                mdViewSelection = .plain
            }
        }
        .onChange(of: HeaderKind(model), initial: true) { _, kind in
            if let kind { headerKind = kind }
        }
    }

    @ViewBuilder
    private var csvHeaderItems: some ToolbarContent {
        ToolbarSpacer()
        ToolbarItem {
            TableDataMenu(session: session)
        }
        ToolbarSpacer()
    }
    @ViewBuilder
    private var previewHeader: some ToolbarContent {
        ToolbarItem {
            ReadOnlyBadge()
        }
        ToolbarSpacer()
    }



    @ViewBuilder
    private var editorHeader: some ToolbarContent {
        ToolbarSpacer()
            .sharedBackgroundVisibility(.hidden)
        ToolbarItemGroup {
            if headerKind == .markdown {
                MarkdownViewPicker(selection: $mdViewSelection)
            }
            EditorOutlineMenu(session: session)
            EditorActionsMenu(session: session)
        }
        ToolbarSpacer()
            .sharedBackgroundVisibility(.hidden)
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


