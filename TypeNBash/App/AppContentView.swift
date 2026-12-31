import SwiftUI

enum ViewMode: CaseIterable, Identifiable, Hashable, Sendable {
    var id: Self { self }
    case terminal
    case previewMode
}

struct ContentView: View {
    let router: AppRouter

    var body: some View {
        Group {
            if let project = router.session.activeProject {
                ProjectWorkspaceView(session: router.session, projects: router.projects.store)
                    .id(project.id)
            }
        }
    }
}

//MARK: WORKSPACECANVAS
/// Lives for one project. Editor, comparison and console state end with it.
struct ProjectWorkspaceView: View {
    let session: WindowSession
    let projects: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var editorSession: EditorSession
    @State private var terminalController = TerminalController()
    @State private var hideConsole = true
    @State private var inspectorSelection: InspectorTabs = .telemtry
    @State private var search: ProjectSearchModel
    @State private var git: GitWorkspace
    @State private var showsInspector = true
    @State private var showsBrowser = false
    @State private var selectedTab: SidebarTabs = .files
    @State private var sidebarPanel: SidebarPanels = .navigation
    @State private var showingAgentChat = false
    @State private var highlightedGitFile: String?

    @State private var clickedCommit = false
    @State private var clickedPush = false


    init(session: WindowSession, projects: ProjectStore) {
        self.session = session
        self.projects = projects
        let editor = EditorSession()
        _editorSession = State(initialValue: editor)
        _search = State(initialValue: ProjectSearchModel(session: session, editor: editor))
        _git = State(initialValue: GitWorkspace(directory: session.rootDirectory, remote: session.remoteGit))
    }

    /// The comparison only owns the canvas from the Source Control tab. The
    /// Agents panel loads the same model but shows it in the console slot.
    private var canvasDiff: GitDiffModel? {
        sidebarPanel == .navigation && selectedTab == .git ? git.diff : nil
    }

    /// An SSH project whose connection is lost: everything that reaches the
    /// host is greyed out until it reconnects. The editor stays editable, since
    /// typing only changes the in-memory draft; saving waits for the link.
    private var isDisconnected: Bool { session.lostConnection != nil }

    private var activeAgentSession: AgentSession? {
        if sidebarPanel == .agents, showingAgentChat, let agent = session.agent {
            return agent
        }
        return nil
    }

    /// Shows the editor's path, or on the Source Control tab the path of the
    /// highlighted change, resolved through the comparison's repository root.
    private var filePathBar: some View {
        FilePathBar(model: session.fileBrowser, session: editorSession,
                    tab: selectedTab, pane: sidebarPanel,
                    showingContent: activeAgentSession != nil,
                    diff: git.diff, highlightedGitFile: highlightedGitFile) {
            if let activeAgentSession {
                AgentChatHeader(session: activeAgentSession)
            }
        }
        .unavailableWhileDisconnected(isDisconnected)
    }

    private var canvas: some View {
        CanvasView(
            windowSession: session,
            terminalController: terminalController,
            onOpenInTerminal: {
                hideConsole = false
            },
            content: {
                ProjectSplitView(hideConsole: $hideConsole) {
                    Group {
                        if let canvasDiff {
                            GitDiffView(model: canvasDiff, showsFooter: false)
                                .unavailableWhileDisconnected(isDisconnected)
                        } else if let activeAgentSession {
                            AgenticChatView(session: activeAgentSession)
                                .unavailableWhileDisconnected(isDisconnected)
                        } else {
                            WorkspacePane(model: session.fileBrowser, session: editorSession,
                                          showsFooter: false, onRunInConsole: runInConsole, showsBrowser: $showsBrowser)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                } header: {
                    if canvasDiff == nil && !showsBrowser {
                        filePathBar
                    } else if let canvasDiff {
                        VStack(spacing: 0) {
                            filePathBar
                            GitDiffHeaderItems(model: canvasDiff, sourceModel: git.status)
                        }
                    }
                } footer: {
                    // The split view draws the divider above this slot.
                    PaneBar(edge: .bottom, showsDivider: false) {
                        if let canvasDiff {
                            GitDiffStatusItems(model: canvasDiff)
                        } else {
                            EditorStatusItems(model: session.fileBrowser, session: editorSession)
                        }
                    }
                } console: {
                    if let lost = session.lostConnection {
                        // Captured here: the console is hosted by AppKit and
                        // doesn't inherit the window's dismiss action.
                        ReconnectCard(session: session, profile: lost, onClose: { dismiss() })
                    } else if sidebarPanel == .agents, let diff = git.diff {
                        DiffComparisons(model: diff)
                    } else {
                        TerminalPane(session: session, controller: terminalController)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                // Let the native editor surface extend under the toolbar. AppKit
                // positions the split item's accessory below it, including in full screen.
                .ignoresSafeArea(.container, edges: .top)
            },
            sidebar: {
                Group {
                    switch sidebarPanel {
                        case .navigation:
                            NavigationSidebar(session: session, git: git, search: search,
                                              selectedTab: $selectedTab, hideConsole: $hideConsole, higlightedGitFile: $highlightedGitFile)
                        case .agents:
                            AgentsSidebar(agent: session.agent) { showingAgentChat = true }
                    }
                }
                .unavailableWhileDisconnected(isDisconnected)
            },
            inspector: {
                WorkspaceInspector(
                    session: session,
                    selection: $inspectorSelection,
                    onRunSnippet: runInConsole
                )
                .unavailableWhileDisconnected(isDisconnected)
            },
            editorToolbar: {
                ToolbarItem(placement: .navigation) {
                    FileBrowserNavigationControls(tree: session.fileBrowser.tree)
                        .disabled(isDisconnected)
                }
                ToolbarItem(placement: .navigation) {
                    Image("type.n.bash.square.fill")
                        .font(.largeTitle)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(AppTheme.shared.accent)
                        .fontWeight(.black)
                }
                .sharedBackgroundVisibility(.hidden)
                // Table import and export read and write through the host.
                if canvasDiff == nil && !showsBrowser && !isDisconnected {
                    CSVToolbarItems(model: session.fileBrowser, session: editorSession)
                }
                ToolbarItem(placement: .primaryAction) {
                    // Disabling the button also disables its ⌘S shortcut.
                    EditorSaveButton(model: session.fileBrowser, session: editorSession)
                        .disabled(isDisconnected)
                }
                if let canvasDiff {
                    ToolbarItem {
                        GitDiffRefreshButton(model: canvasDiff)
                            .disabled(isDisconnected)
                    }
                }
            },
            sidebarToolbar: {
                RunInConsoleButton(
                    session: editorSession,
                    run: runInConsole,
                    model: session.fileBrowser
                )
                .disabled(isDisconnected)
            },
            exportControl: {
            },
            panel: $sidebarPanel,
            showsInspector: $showsInspector,
            tree: session.fileBrowser.tree
        )
    }

    var body: some View {
        canvas
        .gitPresentation(git)
        .onChange(of: projects.projects.first { $0.id == session.activeProject?.id }, initial: true) { _, project in
            editorSession.language.restoreTrust(for: project, at: session.rootDirectory, in: projects)
        }
        .projectSearchLifecycle(search, buffer: session.fileBrowser.searchText) { selectedTab = .search }
        // Deletes, renames and moves in the file browser show up in Changes.
        .onChange(of: session.fileBrowser.workTreeRevision) { git.invalidate(from: .files) }
        // The sidebar tab is the single source of truth for what the canvas
        // shows; toolbar buttons and navigation only ever change the tab.
        .onChange(of: selectedTab) { _, tab in showCanvas(for: tab, panel: sidebarPanel) }
        .onChange(of: sidebarPanel) { _, panel in showCanvas(for: selectedTab, panel: panel) }
        // A new shell or connection starts the project over. Git is rebuilt
        // rather than reset, since a reconnected SSH project has a new host link.
        .onChange(of: session.terminalGeneration) {
            search.reset()
            selectedTab = .files
            git = GitWorkspace(directory: session.rootDirectory, remote: session.remoteGit)
        }
        // A lost SSH connection is reported where the console was. Anything
        // mid-flight against the host is closed rather than left to fail.
        .onChange(of: isDisconnected) { _, lost in
            guard lost else { return }
            hideConsole = false
            search.cancel()
            git.showsSheet = false
            git.isCommitting = false
            selectedTab = .files
        }
    }

    /// Sends a snippet to this project's console, revealing it if it was hidden.
    /// Output lands there and stays there — nothing reads it back.
    private func runInConsole(_ snippet: String) {
        guard !isDisconnected else { return }
        hideConsole = false
        terminalController.send(snippet)
    }

    /// Puts the canvas in step with the sidebar tab. Source Control owns the
    /// canvas; Project and Find show the editor.
    private func showCanvas(for tab: SidebarTabs, panel: SidebarPanels) {
        showsBrowser = false
        if tab == .git || panel == .agents {
            // The Agents panel shows the comparison in the console slot.
            if panel == .agents { hideConsole = false }
            git.activate(selectedFile: session.fileBrowser.selectedFile, files: session.fileBrowser)
        } else {
            git.deactivate()
        }
    }
}
