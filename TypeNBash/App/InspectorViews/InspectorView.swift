//
//  WritingInspectorSubtabs.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 10/24/26.
//

import SwiftUI


/// Sampling is active only while the inspector is mounted.
struct WorkspaceInspector: View {
    let session: WindowSession
    @State private var monitor: SystemMonitor?
    @Binding var selection: InspectorTabs
    @State private var editingSnippet: Snippet?
    /// Sends a snippet to the console of the workspace hosting this inspector.
    let onRunSnippet: (String) -> Void

    var body: some View {
        // A real container, not a Group: Group forwards its modifiers to its
        // children, so while `monitor` is still nil the telemetry/process cases
        // have no children, nothing mounts, and the `.task` that creates the
        // monitor never runs.
        ZStack {
            switch selection {
                case .telemtry:
                    if let monitor {
                        ScrollView {
                            VStack {
                                TelemetryInspector(monitor: monitor)
                            }
                        }
                    }
                case .process:
                    if let monitor {
                        ScrollView {
                            VStack {
                                TopProcessesView(monitor: monitor)
                            }
                        }
                    }
                case .snippets:
                    SnippetsTab(store: session.storedSnippets, onRun: onRunSnippet, editing: $editingSnippet)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: session.terminalGeneration) {
            let monitor = monitor ?? SystemMonitor()
            self.monitor = monitor
            await session.streamTelemetry(to: monitor)
        }
        .safeAreaBar(edge: .top) {
            HStack(spacing: selection == .snippets ? 6 : 0) {
                InspectorTabPicker(selection: $selection)
                if selection == .snippets {
                    Button {
                        editingSnippet = Snippet(id: UUID(), name: "", code: "", isSudo: false)
                    } label: {
                        Label("New Snippet", systemImage: "plus")
                            .padding(1)
                            .labelStyle(.iconOnly)
                    }
                    .tint(Color(NSColor.darkGray))
                    .help("New snippet")
                    .buttonBorderShape(.circle)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }
}

struct InspectorTabPicker: View {
    @Binding var selection: InspectorTabs

    var body: some View {
        if #available(macOS 27.0, *) {
            Picker("Inspector Tabs", selection: $selection) {
                ForEach(InspectorTabs.allCases) { tab in
                    Label(tab.title, systemImage: tab.icon)
                        .labelStyle(.iconOnly)
                        .help(tab.rawValue)
                        .tag(tab)
                }
            }
            .pickerStyle(.tabs)
            .labelsHidden()
            .controlSize(.large)
            .buttonSizing(.flexible)
        } else {
            Picker("Inspector Tabs", selection: $selection) {
                ForEach(InspectorTabs.allCases) { tab in
                    Label(tab.title, systemImage: tab.icon)
                        .labelStyle(.iconOnly)
                        .help(tab.rawValue)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .buttonSizing(.flexible)
        }
    }
}


enum InspectorTabs: String, CaseIterable, Identifiable {
    case telemtry, process, snippets
    var id: String { rawValue }
    var title: String {
        switch self {
            case .telemtry: return "Telemetry"
            case .process: return "Processes"
            case .snippets: return "Snippets"
        }
    }
    var icon: String {
        switch self {
            case .telemtry: return "gauge.with.dots.needle.33percent"
            case .process: return "list.bullet.circle"
            case .snippets: return "apple.terminal.circle"
        }
    }
    var nsImage: NSImage? {
        switch self {
            case .telemtry: NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: nil)
            case .process: NSImage(systemSymbolName: "list.bullet.circle", accessibilityDescription: nil)
            case .snippets: NSImage(systemSymbolName: "apple.terminal.circle", accessibilityDescription: nil)
        }
    }
}

