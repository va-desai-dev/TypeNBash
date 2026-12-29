import SwiftUI

/// The sidebar's Navigation panel: the Project, Source Control and Find tabs,
/// each with its own list, top accessory and footer menu.
struct NavigationSidebar: View {
    let session: WindowSession
    let git: GitWorkspace
    let search: ProjectSearchModel
    @Binding var selectedTab: SidebarTabs
    @Binding var hideConsole: Bool
    @State private var diffListTab: DiffListTab = .changes
    @State private var isFiltering = false
    @State private var isNamingFolder = false
    @Binding var higlightedGitFile: String?

    private var tree: FileTreeModel { session.fileBrowser.tree }

    /// The footer field filters whichever list the tab shows, and each tab
    /// keeps its own text, so switching tabs never carries a filter across.
    private var filter: Binding<String> {
        switch selectedTab {
            case .files:
                Binding(get: { tree.filter }, set: { tree.filter = $0 })
            case .search:
                Binding(get: { search.pathFilter }, set: { search.pathFilter = $0 })
            case .git:
                git.diff.map { model in Binding(get: { model.fileFilter }, set: { model.fileFilter = $0 }) }
                ?? .constant("")
        }
    }

    var body: some View {
        Group {
            if selectedTab == .files {
                NativeFileOutlineHost { tabContent } topBar: { header } bottomBar: { footer }
                    .ignoresSafeArea(.container, edges: .vertical)
            } else {
                ZStack { tabContent }
                    .scrollEdgeEffectStyle(.hard, for: .vertical)
                    .background(AppTheme.shared.sidePaneBackground)
                    .safeAreaBar(edge: .top) { header }
                    .safeAreaBar(edge: .bottom) { footer }
            }
        }
        .onChange(of: isFiltering) { _, isShown in
            if !isShown { tree.filter = "" }
        }
        .folderCreation(isPresented: $isNamingFolder, in: session.fileBrowser)
    }

    @ViewBuilder
    private var tabContent: some View {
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
                if let diff = git.diff, let refs = git.refs {
                    GitDiffFileList(
                        model: diff,
                        selection: diffListTab,
                        refs: refs,
                        control: git.status
                    )
                }
            case .search:
                ProjectSearchView(
                    model: search,
                    onOpen: { file, match in Task { _ = await search.open(file, match: match) } },
                    files: session.fileBrowser
                )
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            SidebarTabPicker(selection: $selectedTab)
            topAccessory
        }
    }

    private var footer: some View {
        SidebarFooterSearch(
            menuLabel: selectedTab.menuLabel,
            menuIcon: selectedTab.menuIcon,
            menuHelp: selectedTab.menuHelp,
            filter: filter,
            filterPlaceholder: selectedTab.filterPlaceholder,
            isFiltering: $isFiltering,
            menuItems: { footerMenu }
        )
    }

    @ViewBuilder
    private var footerMenu: some View {
        switch selectedTab {
            case .files:
                FilesFooterMenu(files: session.fileBrowser) { isNamingFolder = true }
            case .search:
                SearchFooterMenu(search: search)
            case .git:
                GitFooterMenu(git: git)
        }
    }

    @ViewBuilder
    private var topAccessory: some View {
        switch selectedTab {
            case .search:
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
            case .git:
                PaneBar(showsDivider: false, isTransparent: true) {
                    FillingTabStrip(accessibilityLabel: "Source Control Tabs", tabs: DiffListTab.allCases,
                                    selection: $diffListTab, title: \.rawValue) {
                        .title($0.rawValue)
                    }
                }
            case .files:
                EmptyView()
        }
    }
}
