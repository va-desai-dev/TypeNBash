//
//  SidebarTabs.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 10/24/26.
//
import SwiftUI
import AppKit

enum SidebarTabs: String, CaseIterable, Hashable, Sendable, Identifiable {
    case files = "Project"
    case git = "Source Control"
    case search = "Find"

    var id: String { rawValue }

    var menuLabel: String {
        switch self {
            case .files: "Add New"
            case .git: "Options"
            case .search: "Review Replace"
        }
    }
    var menuHelp: String {
        switch self {
            case .files: "Add new files & folders"
            case .git: "Source control commands"
            case .search: "Review and replace matches"
        }
    }
    /// The footer filter field's prompt, naming what it narrows.
    var filterPlaceholder: String {
        switch self {
            case .files: "Find Files"
            case .git: "Filter Changes"
            case .search: "Filter Results by Path"
        }
    }
    var menuIcon: String {
        switch self {
            case .files: "plus"
            case .git: "ellipsis"
            case .search: "checkmark"
        }
    }
    var icon: Image {
        switch self {
            case .files: Image(systemName: "folder")
            case .git: Image("vault.symbols.2")
            case .search: Image(systemName: "magnifyingglass")
        }
    }
    var nsImage: NSImage? {
        switch self {
            case .files: NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            case .git: NSImage(symbolName: "vault.symbols.2", bundle: .main, variableValue: 1)
            case .search: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        }
    }
}

struct SidebarTabPicker: View {
    @Binding var selection: SidebarTabs

    var body: some View {
        if #available(macOS 27.0, *) {
            Picker("Sidebar Tabs", selection: $selection) {
                ForEach(SidebarTabs.allCases) { tab in
                    tab.icon
                        .help(tab.rawValue)
                        .tag(tab)
                }
            }
            .pickerStyle(.tabs)
            .labelsHidden()
            .controlSize(.large)
            .buttonSizing(.flexible)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        } else {
            Picker("Sidebar Tabs", selection: $selection) {
                ForEach(SidebarTabs.allCases) { tab in
                    tab.icon
                        .help(tab.rawValue)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .buttonSizing(.flexible)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }
}
/// Back, enclosing folder, and forward through the browsed directories.
struct FileBrowserNavigationControls: View {
    let tree: FileTreeModel

    var body: some View {
        ControlGroup {
            Button { tree.goBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!tree.canGoBack)
            .help("Back")
            Button { tree.goForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!tree.canGoForward)
            .help("Forward")
        }
        .controlGroupStyle(.navigation)
    }
}

enum SidebarPanels: String, Hashable, Sendable, CaseIterable, Identifiable {
    var id: String { self.rawValue }
    case navigation, agents

    var icon: String {
        switch self {
            case .navigation: return "list.bullet"
            case .agents: return "text.bubble.badge.sparkles"
        }
    }
    var title: String {
        switch self {
            case .navigation: return "Navigation"
            case .agents: return "Coding Agent"
        }
    }
}

import AppKit


struct PanelTabSwitcher<Tab: Hashable & Identifiable>: NSViewRepresentable {
    let panelName: String
    @Binding var isShown: Bool
    @Binding var selection: Tab
    let tabs: [Tab]
    let symbolName: (Tab) -> String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.segmentStyle = .automatic
        control.trackingMode = .selectAny
        control.segmentDistribution = .fit
        // Replaces the pink system accent with neutral monochrome haze:
        control.selectedSegmentBezelColor = NSColor.labelColor.withAlphaComponent(0.14)
        control.target = context.coordinator
        control.action = #selector(Coordinator.segmentClicked(_:))
        control.setAccessibilityLabel(panelName)

        rebuildSegments(control)
        syncSelection(control)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if control.segmentCount != tabs.count {
            rebuildSegments(control)
        }
        syncSelection(control)
    }

    private func rebuildSegments(_ control: NSSegmentedControl) {
        control.segmentCount = tabs.count
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [.labelColor])) // Locks icon to white in dark mode

        for (index, tab) in tabs.enumerated() {
            if let image = NSImage(
                systemSymbolName: symbolName(tab),
                accessibilityDescription: nil
            )?
                .withSymbolConfiguration(config) {
                image.isTemplate = false // Prevents AppKit from inverting selected icon to black
                control.setImage(image, forSegment: index)
            }
            control.setWidth(32, forSegment: index)
        }
    }


    private func syncSelection(_ control: NSSegmentedControl) {
        for (index, tab) in tabs.enumerated() {
            let shouldSelect = isShown && (selection == tab)
            if control.isSelected(forSegment: index) != shouldSelect {
                control.setSelected(shouldSelect, forSegment: index)
            }
        }
    }

    final class Coordinator: NSObject {
        var parent: PanelTabSwitcher

        init(_ parent: PanelTabSwitcher) {
            self.parent = parent
        }

        @objc func segmentClicked(_ sender: NSSegmentedControl) {
            let clickedIndex = sender.selectedSegment
            guard clickedIndex >= 0, clickedIndex < parent.tabs.count else { return }

            let clickedTab = parent.tabs[clickedIndex]
            let wasAlreadyActive = parent.isShown && (parent.selection == clickedTab)

            withAnimation(.snappy(duration: 0.22)) {
                if wasAlreadyActive {
                    parent.isShown = false
                } else {
                    parent.selection = clickedTab
                    parent.isShown = true
                }
            }

            parent.syncSelection(sender)
        }
    }
}
