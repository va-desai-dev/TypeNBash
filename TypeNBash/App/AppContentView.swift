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
                ProjectWorkspaceView(session: router.session)
                    .id(project.id)
            }
        }
    }
}

//MARK: WORKSPACECANVAS
/// Lives for one project. Editor, comparison and console state end with it.
struct ProjectWorkspaceView: View {
    let session: WindowSession
    @State private var editorSession: EditorSession
    @State private var terminalController = TerminalController()
    @State private var diffModel: GitDiffModel?
    @State private var isFiltering = false
    @State private var isNamingFolder = false
    @State private var newFolderName = ""
    @State private var newFolderError: String?
    @State private var showsSourceControl = false
    @State private var hideConsole = true
    @State private var inspectorSelection: InspectorTabs = .telemtry
    @State private var search: ProjectSearchModel
    @State private var gitModel: SourceControlModel
    @State private var isCommitting = false
    @State private var gitNotice: GitNotice?
    @State private var showsInspector = true
    @State private var showsBrowser = false
    @State private var selectedTab: SidebarTabs = .files
    @State private var sidebarPanel: SidebarPanels = .navigation
    @State private var showingAgentChat = false


    init(session: WindowSession) {
        self.session = session
        let editor = EditorSession()
        _editorSession = State(initialValue: editor)
        _search = State(initialValue: ProjectSearchModel(session: session, editor: editor))
        _gitModel = State(
            initialValue: SourceControlModel(
                directory: session.rootDirectory,
                remote: session.remoteGit,
                identitySettings: .shared
            )
        )
    }

    /// The comparison only owns the canvas from the Source Control tab. The
    /// Agents panel loads the same model but shows it in the console slot.
    private var canvasDiff: GitDiffModel? {
        sidebarPanel == .navigation && selectedTab == .git ? diffModel : nil
    }

    private var activeAgentSession: AgentSession? {
        if sidebarPanel == .agents, showingAgentChat, let agent = session.agent {
            return agent
        }
        return nil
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
                        } else if showingAgentChat, sidebarPanel == .agents, let agent = session.agent {
                            AgenticChatView(session: agent)
                        } else {
                            WorkspacePane(model: session.fileBrowser, session: editorSession,
                                          showsFooter: false, onRunInConsole: runInConsole, showsBrowser: $showsBrowser)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                } header: {
                    if canvasDiff == nil && !showsBrowser {
                        FilePathBar(model: session.fileBrowser, session: editorSession, showingContent: activeAgentSession != nil) {
                            if let activeAgentSession {
                                AgentChatHeader(session: activeAgentSession)
                            }
                        }
                    } else if let canvasDiff {
                        PaneBar(showsDivider: true, isTransparent: true) {
                            HStack {
                                GitDiffStatsLabel(model: canvasDiff)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            HStack {
                                GitDiffScopePicker(model: canvasDiff)
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            HStack {
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                } footer: {
                    // The split view draws the divider above this slot.
                    PaneBar(edge: .bottom, showsDivider: false) {
                        if let canvasDiff {
                            GitDiffStatusLabel(model: canvasDiff)
                            Spacer()
                            Text("Read-only · − Removed / + Added")
                        } else {
                            Text(editorSession.position)
                            Spacer()
                            EditorDocumentKindLabel(
                                model: session.fileBrowser,
                                session: editorSession
                            )
                            Spacer()
                            EditorIndentationLabel()
                        }
                    }
                } console: {
                    if sidebarPanel == .agents, let diffModel {
                        DiffComparisons(model: diffModel)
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
                switch sidebarPanel {
                    case .navigation:
                        Sidebar(
                            session: session,
                            diffModel: diffModel,
                            selectedTab: $selectedTab,
                            hideConsole: $hideConsole,
                            search: search,
                            content: {
                                searchfooterMenuItems(tab: selectedTab)
                            },
                            isFiltering: $isFiltering,
                            treeModel: session.fileBrowser.tree,
                            openSearchResult: openSearchResult
                        )
                    case .agents:
                        if let agent = session.agent {
                            AgenticChatList(session: agent) { _ in
                                showingAgentChat = true
                            }
                            .id(ObjectIdentifier(agent))
                            .safeAreaBar(edge: .top) {
                                PaneBar(showsDivider: false, isTransparent: true) {
                                    Button { agent.startNewChat()
                                    } label: {
                                        HStack {
                                            Text("New Conversation")
                                        }
                                        .frame(maxWidth: .infinity, alignment: .center)

                                    }
                                    .tint(.clear)
                                    .buttonStyle(.glass(.regular))
                                    .controlSize(.large)
                                }
                            }
                        } else {
                            ContentUnavailableView(
                                "No Project Open",
                                systemImage: "folder",
                                description: Text("Agents work inside a project's folder.")
                            )
                        }
                }
            },
            inspector: {
                WorkspaceInspector(
                    session: session,
                    selection: $inspectorSelection,
                    onRunSnippet: runInConsole
                )
            },
            editorToolbar: {
                ToolbarItem(placement: .navigation) {
                    FileBrowserNavigationControls(tree: session.fileBrowser.tree)
                }
                ToolbarItem(placement: .navigation) {
                    Image("type.n.bash.square.fill")
                        .font(.largeTitle)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(AppTheme.shared.accent)
                        .fontWeight(.black)
                }
                .sharedBackgroundVisibility(.hidden)
                if canvasDiff == nil && !showsBrowser {
                    CSVToolbarItems(model: session.fileBrowser, session: editorSession)
                }
                ToolbarItem(placement: .primaryAction) {
                    EditorSaveButton(model: session.fileBrowser, session: editorSession)
                }
                if let canvasDiff {
                    ToolbarItem {
                        GitDiffRefreshButton(model: canvasDiff)
                    }
                }
            },
            sidebarToolbar: {
                RunInConsoleButton(
                    session: editorSession,
                    run: runInConsole,
                    model: session.fileBrowser
                )
            },
            exportControl: {
                Button {
                    showsSourceControl = true
                } label: {
                    Label("Source Control", image: "vault.symbols.2")
                }
                .help("Source control for this project")
            },
            panel: $sidebarPanel,
            showsInspector: $showsInspector,
            tree: session.fileBrowser.tree
        )
    }

    var body: some View {
        canvas
        // The footer's model only refreshes while its tab is showing; opening
        // the tab refreshes it too. Its own posts already left it current.
        .onReceive(NotificationCenter.default.publisher(for: .gitRepositoryDidChange)) { note in
            guard selectedTab == .git, note.object as AnyObject? !== gitModel else { return }
            Task { await gitModel.run(.refresh) }
        }
        .alert("Commit Staged Changes", isPresented: $isCommitting) {
            TextField("Commit message", text: $gitModel.commitMessage)
            Button("Commit") { runGit { await gitModel.run(.commit(gitModel.commitMessage)) } }
                .disabled(!gitModel.canCommit)
            Button("Cancel", role: .cancel) { }
        } message: {
            let staged = gitModel.snapshot?.changes.filter(\.staged).count ?? 0
            Text("\(staged) staged \(staged == 1 ? "file" : "files") on “\(gitModel.snapshot?.branch ?? "")”. The commit is saved locally until you push.")
        }
        .alert(gitNotice?.title ?? "", isPresented: Binding<Bool>(
            get: { gitNotice != nil }, set: { if !$0 { gitNotice = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(gitNotice?.message ?? "")
        }
        .task(id: diffModel.map { ObjectIdentifier($0) }) {
            await diffModel?.refresh()
        }
        // The sidebar tab is the single source of truth for what the canvas
        // shows; toolbar buttons and navigation only ever change the tab.
        .onChange(of: selectedTab) { _, tab in showCanvas(for: tab, panel: sidebarPanel) }
        .onChange(of: sidebarPanel) { _, panel in showCanvas(for: selectedTab, panel: panel) }
        // ⇧⌘F and the file browser's Find button land on the Find tab.
        .onChange(of: search.focusRequest) { selectedTab = .search }
        .onChange(of: session.terminalGeneration) {
            search.reset()
            selectedTab = .files
            diffModel = nil
            showsSourceControl = false
        }
        .onChange(of: session.fileBrowser.searchText) { search.bufferDidChange() }
        .focusedSceneValue(\.projectSearch, search)
        .onDisappear { search.cancel() }
        .onChange(of: isFiltering) { _, isShown in
            if !isShown { session.fileBrowser.tree.filter = "" }
        }
        .alert("New Folder", isPresented: $isNamingFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Create", action: createFolder)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Create a folder in “\(session.fileBrowser.tree.targetDirectory.lastPathComponent)”.")
        }
        .alert(
            "Couldn’t Create Folder",
            isPresented: Binding<Bool>(
                get: { newFolderError != nil },
                set: { if !$0 { newFolderError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(newFolderError ?? "")
        }
    }

    @ViewBuilder private func searchfooterMenuItems(tab: SidebarTabs) -> some View {
        switch tab  {
            case .files:
                Button("New File") {
                    session.fileBrowser.newFile()
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .help("New File")
                Button("New Folder") {
                    newFolderName = "untitled folder"
                    isNamingFolder = true
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .help("New Folder")
            case .search:
                Button("Replace…") { search.previewReplacement() }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .help("Preview Replace All…")
                    .disabled(!search.canReplace)
            case .git:
                gitFooterMenuItems
        }
    }

    /// The active session's repository commands. Results and failures come
    /// back as an alert, since nothing else in the sidebar shows them.
    @ViewBuilder private var gitFooterMenuItems: some View {
        let snapshot = gitModel.snapshot
        let remotes = snapshot?.remotes ?? []
        Button("Refresh", systemImage: "arrow.clockwise") { runGit { await gitModel.run(.refresh) } }
            .disabled(gitModel.isBusy)
        Divider()
        Button("Stage All") { runGit { await gitModel.stageAll() } }
            .disabled(gitModel.isBusy || gitModel.stageablePaths.isEmpty)
        Button("Restore All") { runGit { await gitModel.unstageAll() } }
            .disabled(gitModel.isBusy || gitModel.unstagablePaths.isEmpty)
        // A missing identity is set in the sheet, which already has that form.
        Button(gitModel.needsIdentity ? "Set Commit Identity…" : "Commit…") {
            if gitModel.needsIdentity { showsSourceControl = true } else { isCommitting = true }
        }
        .disabled(gitModel.isBusy || snapshot?.changes.contains(where: \.staged) != true
                  || snapshot?.changes.contains(where: \.conflicted) == true)
        Divider()
        remoteCommand("Fetch", systemImage: "arrow.down", remotes: remotes) { remote in
            runGit { await gitModel.run(.fetch(remote)) }
        }
        .disabled(gitModel.isBusy || remotes.isEmpty)
        remoteCommand("Push \(snapshot?.branch ?? "Branch")", systemImage: "arrow.up", remotes: remotes) { remote in
            runGit { await gitModel.run(.push(remote)) }
        }
        .disabled(gitModel.isBusy || remotes.isEmpty || snapshot?.unborn != false || snapshot?.detached != false)
        Divider()
        Button("Open Source Control…") { showsSourceControl = true }
    }

    /// One remote acts directly; several become a submenu, with the
    /// remote the sheet last chose first.
    @ViewBuilder private func remoteCommand(_ title: String, systemImage: String, remotes: [String],
                                            action: @escaping (String) -> Void) -> some View {
        if remotes.count > 1 {
            Menu(title, systemImage: systemImage) {
                let preferred = remotes.filter { $0 == gitModel.selectedRemote }
                ForEach(preferred + remotes.filter { $0 != gitModel.selectedRemote }, id: \.self) { remote in
                    Button(remote) { action(remote) }
                }
            }
        } else {
            Button(remotes.first.map { "\(title) · \($0)" } ?? title, systemImage: systemImage) {
                remotes.first.map(action)
            }
        }
    }

    private func runGit(_ operation: @escaping () async -> Void) {
        Task {
            await operation()
            if let error = gitModel.errorMessage {
                gitNotice = GitNotice(title: "Source Control Failed", message: error)
            } else if let result = gitModel.resultMessage {
                gitNotice = GitNotice(title: "Source Control", message: result)
            }
        }
    }


    /// Sends a snippet to this project's console, revealing it if it was hidden.
    /// Output lands there and stays there — nothing reads it back.
    private func runInConsole(_ snippet: String) {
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
            // Nothing else loads the footer's model, whose snapshot its
            // menu commands are enabled from.
            Task { await gitModel.run(.refresh) }
            if diffModel == nil {
                diffModel = GitDiffModel(directory: session.rootDirectory, selectedFile: session.fileBrowser.selectedFile,
                                         remote: session.remoteGit)
            }
        } else {
            diffModel = nil
        }
    }

    private func openSearchResult(_ file: ProjectSearchResult, _ match: ProjectSearchMatch) {
        Task { _ = await search.open(file, match: match) }
    }
    private func createFolder() {
        let name = newFolderName
        Task {
            if let error = await
                session.fileBrowser.newFolder(named: name) {
                newFolderError = error
            }
        }
    }
}


/// The outcome of a sidebar footer Git command.
struct GitNotice {
    let title: String
    let message: String
}

struct Sidebar<Content: View>: View {
    let session: WindowSession
    let diffModel: GitDiffModel?
    @Binding var selectedTab: SidebarTabs
    @Binding var hideConsole: Bool
    let search: ProjectSearchModel
    @ViewBuilder var content: Content
    @Binding var isFiltering: Bool
    let treeModel: FileTreeModel
    @State private var selection: DiffListTab = .changes



    let openSearchResult: (ProjectSearchResult, ProjectSearchMatch) -> Void

    /// The footer field filters whichever list the tab shows, and each tab
    /// keeps its own text, so switching tabs never carries a filter across.
    private var filter: Binding<String> {
        switch selectedTab {
            case .files:
                Binding(get: { treeModel.filter }, set: { treeModel.filter = $0 })
            case .search:
                Binding(get: { search.pathFilter }, set: { search.pathFilter = $0 })
            case .git:
                diffModel.map { model in Binding(get: { model.fileFilter }, set: { model.fileFilter = $0 }) }
                ?? .constant("")
        }
    }

    var body: some View {
        ZStack {
            tabsContent
        }
        .safeAreaBar(edge: .top) {
            VStack(spacing: 0) {
                SidebarTabPicker(selection: $selectedTab)
                safeAreaAccessory
            }
        }
        .safeAreaInset(edge: .bottom, alignment: .center) {
            SidebarFooterSearch(
                menuLabel: selectedTab.menuLabel,
                menuIcon: selectedTab.menuIcon,
                menuHelp: selectedTab.menuHelp,
                filter: filter,
                filterPlaceholder: selectedTab.filterPlaceholder,
                isFiltering: $isFiltering,
                menuItems: {
                    content
                }
            )
        }
    }

    @ViewBuilder
    private var tabsContent: some View {
        switch selectedTab {
            case .files:
                WorkspaceSidebar(
                    model: session.fileBrowser,
                    isLocal: session.location == .local,
                    onOpenInTerminal: { _ in hideConsole = false },
                    showsSearch: true,
                    action: search.reveal
                )
            case .git:
                if let diffModel {
                    GitDiffFileList(model: diffModel, files: session.fileBrowser, selection: selection)
                }
            case .search:
                ProjectSearchView(
                    model: search,
                    onOpen: openSearchResult,
                    files: session.fileBrowser
                )
        }
    }


    @ViewBuilder
    private var safeAreaAccessory: some View {
        if selectedTab == .search {
            VStack(spacing: 0) {
                ProjectSearchControls(model: search)
                    .padding(.horizontal, 10)
                Divider()
                Text(search.resultString)
                    .foregroundStyle(AppTheme.shared.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                Divider()
            }
        } else if selectedTab == .git {
            PaneBar(showsDivider: false, isTransparent: true) {
                FillingTabStrip(accessibilityLabel: "Source Control Tabs", tabs: DiffListTab.allCases,
                                selection: $selection, title: \.rawValue) {
                    .title($0.rawValue)
                }
            }
        }
    }
}
