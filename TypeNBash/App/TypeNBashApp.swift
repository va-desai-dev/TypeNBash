//
//  TypeNBashApp.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 9/12/26.
//

import Defaults
import SwiftUI

// 1. This reads your Xcode Organizer version automatically
public struct AppVersion {
    public static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
    }

    public static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
    }
}


@main
struct TypeNBashApp: App {
    @State private var windows = WorkspaceWindows()

    init() {
        AppDefaults.register()
        _ = AppUpdater.controller  // starts Sparkle's scheduled checks at launch
    }

    var body: some Scene {
        Window("TypeNBash", id: WorkspaceWindows.welcomeID) {
            EntryView(windows: windows)
                .tint(Color.accentColor)
        }
        .commandsRemoved()
        .windowLevel(.floating)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                WelcomeWindowCommand()
            }
            CommandGroup(after: .newItem, addition: {
                SSHOpenCommand(windows: windows)
            })
            CommandGroup(after: .newItem, addition: {
                ProjectNewCommand(windows: windows)
            })
        }
        WindowGroup(
            id: WorkspaceWindows.workspaceID,
            for: UUID.self
        ) { $id in
            if let id, let router = windows.sessions[id] {
                ContentView(router: router)
                    .tint(Color.accentColor)
                    .foregroundStyle(Color.foreground)
                    .onDisappear { windows.close(id) }
                    .navigationTitle(windows.workspaceName(router))
            }
        }
        .commands {
            TextEditingCommands()
        }
        .defaultSize(width: 1100, height: 720)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands { ProjectCommands() }
        // The bundled website's guide; its own styles set the look.
        Window(HelpView.menuTitle, id: HelpView.windowID) {
            HelpView()
        }
        .defaultSize(width: 920, height: 640)
        .restorationBehavior(.disabled)
        .commands {
            HelpCommands()
            UpdateCommands()
        }
        Settings {
            IDESettingsView()
                .background(AppTheme.shared.windowBackground)
                .toolbar(removing: .title)
                .tint(Color.accentColor)
        }
        .windowLevel(.floating)
        // Standard titlebar on purpose: `.hiddenTitleBar` makes the content view
        // full-size, which slides the panes' NSScrollViews under the titlebar and
        // AppKit then draws its hard scroll-edge pocket over them — something
        // `.scrollEdgeEffectHidden`/`.soft` can't reach.
    }
}

private struct WelcomeWindowCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Window") {
            openWindow(id: WorkspaceWindows.welcomeID)
        }
        .keyboardShortcut("n", modifiers: .command)
    }
}

private struct SSHOpenCommand: View {
    @Environment(\.openWindow) private var openWindow
    let windows: WorkspaceWindows

    var body: some View {
        Button("New SSH Host...") {
            windows.pendingSSHSetup = true
            openWindow(id: WorkspaceWindows.welcomeID)
        }
        .keyboardShortcut("h", modifiers: .command)
    }
}
private struct ProjectNewCommand: View {
    @Environment(\.openWindow) private var openWindow
    let windows: WorkspaceWindows

    var body: some View {
        Button("New Project...") {
            windows.creatingNewProject = true
            openWindow(id: WorkspaceWindows.welcomeID)
        }
        .keyboardShortcut("p", modifiers: .command)
    }
}
