//
//  CanvasView.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 10/24/26.
//
import SwiftUI

extension AppTheme {
    /// Fill for the sidebar and inspector: the card nudged toward the
    /// foreground, so the side columns read apart from the editor's page.
    var sidePaneBackground: Color {
        card.mix(with: foreground, by: 0.04)
    }
}

/// Shared window chrome. Feature state belongs to the selected workspace view.
struct CanvasView<Content: View, Sidebar: View, Inspector: View, ExportControl: View, EditorToolbar: ToolbarContent, SidebarToolbar: View>: View {
    let windowSession: WindowSession
    let terminalController: TerminalController
    let onOpenInTerminal: () -> Void
    var sidebarRevealRequest = 0
    @ViewBuilder let content: Content
    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let inspector: Inspector
    @ViewBuilder let editorToolbar: EditorToolbar
    @ViewBuilder let sidebarToolbar: SidebarToolbar
    @ViewBuilder let exportControl: ExportControl

    @Binding var panel: SidebarPanels
    @Binding var showsInspector: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var theme = AppTheme.shared
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @Bindable var tree: FileTreeModel



    /// The split view's own sidebar state, as a Bool. It's the one source of
    /// truth, so the toolbar toggle, View ▸ Show Sidebar (⌃⌘S), and dragging
    /// the divider closed all stay in step.
    private var showsSidebar: Binding<Bool> {
        Binding {
            columnVisibility != .detailOnly
        } set: { shown in
            withAnimation {
                columnVisibility = shown ? .all : .detailOnly
            }
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .foregroundStyle(AppTheme.shared.foreground)
                .toolbar {
                    ToolbarItem {
                        PanelTabSwitcher(
                            panelName: panel.title,
                            isShown: showsSidebar,
                            selection: $panel,
                            tabs: SidebarPanels.allCases
                        ) { tab in
                            tab.icon
                        }
                    }
                    ToolbarSpacer(columnVisibility == .detailOnly ? .fixed : .flexible)
                    ToolbarItem {
                        sidebarToolbar
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
                .toolbar(removing: .sidebarToggle)
                .listItemTint(Color.accentColor)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .navigationSplitViewColumnWidth(min: 250, ideal: 280)
                .background(theme.sidePaneBackground)
        } detail: {
            content
                .navigationSplitViewColumnWidth(min: 400, ideal: 650)
            // Keep pane ownership without a shared AppKit customization family.
                .toolbar {
                    editorToolbar
                }
                .foregroundStyle(AppTheme.shared.foreground)
        }
        .inspector(isPresented: $showsInspector) {
            inspector
                .foregroundStyle(AppTheme.shared.foreground)
                .inspectorColumnWidth(min: 260, ideal: 280, max: 360)
                .background(theme.sidePaneBackground)
                .toolbar {
                    ToolbarSpacer(.flexible)
                        .sharedBackgroundVisibility(.hidden)
                    ToolbarItem {
                        HStack(spacing: 0) { exportControl }
                            .foregroundStyle(AppTheme.shared.foreground)
                    }
                    ToolbarSpacer(.fixed)
                        .sharedBackgroundVisibility(.hidden)
                    ToolbarItem {
                        Button {
                            showsInspector.toggle()
                        } label: {
                            Label(
                                showsInspector ? String(localized: "Hide inspector") : String(localized: "Show inspector"),
                                systemImage: "sidebar.trailing"
                            )
                        }
                        .help(showsInspector ? String(localized: "Hide inspector") : String(localized: "Show inspector"))
                        .foregroundStyle(AppTheme.shared.foreground)
                    }
                }
        }
        .containerBackground(theme.windowBackground,
                             for: .window
        )
    }

    private func openInTerminal(_ entry: WorkspaceFileEntry) {
        let directory = entry.isDirectory ? entry.url : entry.url.deletingLastPathComponent()
        terminalController.changeDirectory(to: directory.path)
        onOpenInTerminal()
    }
}

struct EmptyToolbarContent: ToolbarContent {
    var body: some ToolbarContent {}
}

extension FocusedValues {
    /// The key window's sidebar visibility, published by `CanvasView`.
    @Entry var sidebarIsShown: Binding<Bool>?
    /// The key window's sidebar tabs, published by workspaces that have several.
    /// The key window's inspector visibility, published by workspaces with inspector tabs.
    @Entry var inspectorIsShown: Binding<Bool>?
    /// The key window's inspector tabs, published by workspaces that have several.
}


struct SidebarToggleMenu: View {
    @Binding var isShown: Bool

    var body: some View {
            Button {
                isShown.toggle()
            } label: {
                toggleLabel
            }
            .help(isShown ? String(localized: "Hide sidebar") : String(localized: "Show sidebar"))
    }

    private var toggleLabel: some View {
        Label {
            Text(isShown ? String(localized: "Hide sidebar") : String(localized: "Show sidebar"))
        } icon: {
            Image(systemName: "sidebar.leading")
                .foregroundStyle(AppTheme.shared.foreground)
        }
    }
}

struct CustomizableEmptyToolbarContent: CustomizableToolbarContent {
    var body: some CustomizableToolbarContent {}
}
