//
//  SettingsView.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 9/25/26.
//

import SwiftUI

enum IDESettingsTab: String, CaseIterable, Identifiable {
    case themes = "Theme"
    case projects = "Projects"
    case editor = "Editor"
    case connections = "Remotes"
    case sourceControl = "Source Control"
    case agents = "Agents"

    var id: String { self.rawValue }

    var iconName: String {
        switch self {
        case .editor: return "doc.text.magnifyingglass"
        case .connections: return "network"
        case .projects: return "folder"
        case .sourceControl: return "arrow.triangle.branch"
        case .agents: return "sparkles"
        case .themes: return "paintpalette.fill"
        }
    }
}


/// The master settings window. Every pane works on the same user defaults and
/// stores the in-window menus and welcome window already use, so the two stay
/// in step.
struct IDESettingsView: View {
    @State private var selectedTab: IDESettingsTab = .themes

    var body: some View {
        tabContent
            .safeAreaBar(edge: .top) {
                header
            }
            .foregroundStyle(AppTheme.shared.foreground)
            .tint(AppTheme.shared.accent)
            .background(AppTheme.shared.sidePaneBackground)
            .frame(width: 720, height: 520)
    }

    @ViewBuilder
    private var header: some View {
        PaneBar(edge: .top, showsDivider: true, isTransparent: true, alignment: .center) {
            if #available(macOS 27.0, *) {
                Picker("Settings Tabs", selection: $selectedTab) {
                    ForEach(IDESettingsTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.iconName)
                            .labelStyle(.iconOnly)
                            .tag(tab)
                            .accessibilityLabel(tab.rawValue)
                            .help(tab.rawValue)
                    }
                }
                .buttonSizing(.flexible)
                .padding(.horizontal, 150)
                .padding(.vertical, 8)
                .labelsHidden()
                .pickerStyle(.tabs)
                .controlSize(.extraLarge)
            } else {
                Picker("Settings Tabs", selection: $selectedTab) {
                    ForEach(IDESettingsTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.iconName)
                            .labelStyle(.iconOnly)
                            .tag(tab)
                            .accessibilityLabel(tab.rawValue)
                            .help(tab.rawValue)
                    }
                }
                .buttonSizing(.flexible)
                .padding(.horizontal, 150)
                .padding(.vertical, 8)
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.extraLarge)
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        Group {
            switch selectedTab {
                case .editor:
                    EditorOptionsControls()
                case .connections:
                    SSHConnectionsSettingsPane()
                        .scrollContentBackground(.hidden)
                case .projects:
                    ProjectsSettingsPane()
                        .scrollContentBackground(.hidden)
                case .agents:
                    AgentSettingsPane()
                case .sourceControl:
                    SourceControlSettingsPane()
                        .scrollContentBackground(.hidden)
                case .themes:
                    EditorThemeControls()
                        .scrollContentBackground(.hidden)
            }
        }
    }
}
