# Source organization
`TypeNBash` contains app sources and bundled resources. Development notes and test harnesses live outside that directory. Xcode **synchronizes** the source folder, so moving Swift files inside it does not require individual project references.
| Folder | Responsibility |
| --- | --- |
| `App` | App entry point, window composition, toolbar and presentation state |
| `Workspace` | Window session, backend transitions, filesystem abstraction |
| `Projects` | Saved project persistence, selection and opening |
| `SSH` | Connection profiles, authentication, transport and remote filesystem |
| `Terminal` | Native terminal bridge, controller and shell integration |
| `FileBrowser` | Directory browsing and file preview; `CSV` owns the grid |
| `Analysis` | CSV parsing, storage and arrangement, and the immutable snapshots the grid hands out |
| `Editor` | Text editor bridge, session, syntax, text system and find UI |
| `SourceControl` | Git service, observable model and UI; `Diff` and `GitHub` own their features |
| `Telemetry` | System monitoring, remote telemetry and inspector rows |
| `Agents` | Native BYOK provider adapters, tool runner, workspace tools, approvals, conversations, and chat presentation |
| `Resources`, `Assets.xcassets` | Bundled syntax definitions and visual assets |
| Keep operational work in the existing models and services. Views own presentation state and forward actions to those objects. Editor text-system extensions remain together under `Editor`, separate from workspace and Git operations. |  |
## Package layout
Open `TypeNBash.xcworkspace` or `TypeNBash.xcodeproj` and select the `TypeNBash` scheme. Both link the local `TypeNBashPackages` product once. Its manifest resolves the local `swift-markdown-engine` directory beside `TypeNBashPackages` at the repository root.
`TypeNBashPackages/Sources` contains the selected CotEditor modules and WFColorCode sources. Their upstream revisions are in [THIRDPARTYNOTICES.md](THIRDPARTYNOTICES.md). The app builds independently of the upstream CotEditor checkout and its build plugins. The app bundle carries `Syntaxes` and `SyntaxMap.json`. The SyntaxParsers resource bundle carries the Tree-sitter queries.
When updating grammars, check their revisions against the queries and run the [native editor checks](Tests/TESTS.md#native-editor-integration-checks). Keep the project, workspace and standalone package lockfiles in sync.
## Startup routing
The app has two native scenes: a fixed-size Welcome `Window` with a system background and hidden title bar, and a resizable workspace `WindowGroup` with its own default size and canvas styling. File → Welcome to TypeNBash (Command-N) reopens the startup window without changing existing workspaces. `EntryView` owns a fresh `AppRouter` each time Welcome opens. Home prepares a local workspace; New Project replaces the dashboard with an inline project form at the same welcome-window size. Its saved-project section is omitted because the dashboard already provides that list. Cancel returns to the dashboard. Selecting SSH replaces the project list with saved connection profiles. New Connection opens the shared SSH form inline in Welcome; selecting a saved connection prefills that form. Cancel returns to the SSH list, and successful connection transfers the session to a workspace window. The workspace toolbar retains the modal SSH form. Open Project uses the selected saved project, or presents the picker when nothing is selected. Cancellation and failed opens retain Welcome. On success, `WorkspaceWindows` retains the prepared router by UUID, the app opens a separate workspace window, and Welcome closes without disconnecting the transferred session. Closing a workspace releases only its session. These transient window IDs are not restored across app launches; launch starts at Welcome. `ContentView` routes project sessions to `ProjectWorkspaceView`, keyed by project identity, and unscoped Home/SSH sessions to `FreeWorkspaceView`. Each owns its terminal controller and feature presentation state. Project mode always mounts a native vertical split with editor/comparison above and console below. Changing files or opening Git changes does not replace the console. `CanvasView` shares only window chrome, sidebar, and telemetry; editor UI state lives in `WorkspaceEditorPane`. Leaving a project releases its UI state. The project's `WindowSession` owns its backend, root, and file browser. Console PWD reports are recorded as `consoleDirectory` but never navigate the project browser, and a local console restart replaces only the terminal generation, preserving the editor's draft. Home/SSH browsing continues to follow shell directories. This is workspace state isolation, not an OS security sandbox for executed commands. Terminal/editor selection is independent of startup routing. Project validation, credentials, and persistence remain in `ProjectPickerModel` and the existing SSH flow. See `Tests/TESTS.md` for the build and integration harnesses.
## Console cells
`EditorSession` resolves the `# %%` cell around the caret so the editor can send it, or the selection, to the project console. That hand-off is one way: nothing reads the console's output back. Statistics live in WriterTex, which shares the original kernel; TypeNBash keeps only the CSV grid. See `CSV_ANALYSIS.md`.
## Editor language services

The mounted AppKit text storage owns the live buffer. The SwiftUI binding keeps
the file browser's draft current for saves, search and unsaved-change guards.
The coordinator records character edits, coalesces fold scans and Git comparisons,
and snapshots text after the typing delay. Syntax highlighting stays independent
of server availability.

Each window's `EditorSession` owns an `EditorLanguageService` with weak links to
the mounted editor and browser. In a local DMG project, Editor Actions → Enable
Language Servers asks for project trust. External language tools can download
dependencies and execute project code. `ProjectStore` records the approved
folder's volume UUID and file identifier in the saved project's UserDefaults
record. Workspace windows observe that record and restore approval only for the
same local directory. Disabling language servers revokes the grant across
windows. Home, SSH, truncated previews and App Store builds do not launch servers.

Settings → Editor → Language Servers and Editor Actions → Manage Language
Servers use the same catalog. Node.js and npm are prerequisites for installing
JavaScript and TypeScript, Pyright, HTML/CSS/JSON, Bash and YAML servers.
The installer stages pinned top-level npm packages with install scripts disabled,
checks for their executables and moves them under
`~/Library/Application Support/TypeNBash/Language Servers`. The client prefers
these copies and falls back to PATH. Removing a managed package leaves system
installs alone. Installation and project trust are independent.

Swift uses `xcrun sourcekit-lsp`. SwiftPM roots, build servers and explicit
compilation databases use native SourceKit discovery. For macOS Xcode projects
at the checkout root, `XcodeSwiftBuild` reads Debug settings, explicit source
phases, synchronized groups and membership exceptions from the project file.
It writes a temporary compilation database per session. The first matching
target supplies a shared source file's settings. Complex workspace schemes,
xcconfig expansion, generated sources and dependencies between app targets
are outside this resolver's scope.

`SwiftEditorDependencies` generates a dependency-only SwiftPM package under
`~/Library/Caches/TypeNBash/Swift` for each checkout and target with package
products. It uses the project's Package.resolved when provided and passes
the resulting modules, frameworks and module maps to SourceKit. This work
runs off the main thread, requires the Swift toolchain and macOS SDK, and
does not read DerivedData or build the app. The first run can take minutes
and use several GB for a large dependency graph. Editor Actions → Restart
Language Servers refreshes target membership and package settings.

A server is reused by command within the trusted root. Document opens, UTF-16
edits, saves and closes flow through a serial queue. Incremental ranges use the
line break index before the edit notification updates it. Full-sync servers get
a debounced snapshot that flushes before queries. A changed selection or draft
invalidates pending interactions. Versioned diagnostics are checked against the
live document. Unversioned push notifications can only be matched by server
and document URI. Definition navigation uses the search reader's size, symlink
and project boundary checks and refuses to replace an unsaved draft.

`EditorIssueOverlay` groups diagnostics by source line and places a button
beside the visible text fragment containing the highest-severity issue. Wrapped
editors reserve 14 extra points while language services are enabled so arriving
diagnostics never change line breaks. Expanded messages and symbol hover labels
stay inside the canvas. The editor suppresses symbol hover on lines with issues
and while any issue is expanded.

## Editor viewport
AppKit lays out the scroll view, text and ruler on the main thread. Fold scanning
and indexing run on immutable snapshots off the main thread. The ruler uses
opening offsets and parent links to look up visible folds. Pending edits shift
the old markers until the new index arrives. Editing before a collapsed block
keeps it collapsed. The pinned header keeps its previous outline while parsing.
`ProjectSplitView` hosts `FilePathBar` and its Find controls in the editor split item’s native top accessory. The split and source editor extend under the window toolbar. AppKit adjusts the scroll and clip insets as the toolbar and accessory change height.
`FilePathBar` pins one declaration when the first visible line is inside a type whose name has scrolled out of view. Tree-sitter supplies the enclosing range separately from the symbol name used for navigation. The pinned row shares the editor's syntax colors and ruler metrics. It collapses outside a type.
The scroll view’s document is `CodeCanvasView`. It sets the text container’s wrapping width from the available viewport and follows TextKit’s document growth. CotEditor’s `EditorTextView` handles text input, selection and rendering. The editor disables pinch gestures. The text size commands adjust native scroll view magnification in steps and the line ruler follows it.
## Git comparison
One SwiftUI scroll view hosts the file disclosures. Each open card displays selectable patch rows with old and new line numbers, change markers and wrapping. The first 200 rows include hunk headers and context. Expanding a longer patch reveals the remaining rows in the same scroll view. `GitDiffModel` keeps previews by repository-relative path and invalidates them on refresh or scope change.
## Project footer divider
`ProjectSplitView` accepts editor, header, footer and console content. Its native split subclass reserves the footer's height as divider thickness, draws the separator edges, and positions a non-arranged hosting view inside that gap. The split controller makes the status area the effective drag area. Passive status content passes pointer events to AppKit while retaining accessibility labels. The footer and the console button sit in that gap as non-arranged subviews, and `NSSplitView` hit-tests only its arranged panes, so both are offered a point before the divider claims it. The hosting view declines anything that is not one of its own AppKit-backed controls, which keeps a status label passive while letting a footer text field or button work. The native footer button toggles the console split item's `isCollapsed` state. Divider drags update the button and binding through the same state. The console starts at 260 points and has a higher holding priority than the editor, so the editor absorbs window resizes. The console stays mounted while hidden and AppKit restores its height when shown. The divider remains visible while collapsed, so the Show Console action stays reachable. SwiftUI's binding can request visibility changes, including revealing the console for Open in Terminal. Editor and Git comparison footers supply their own contents; project mode omits their in-pane footer to avoid duplication. Home/SSH keep the ordinary editor footer. Divider movement stays in AppKit and does not write SwiftUI geometry state.
## Project folders
`ProjectPickerModel` creates or opens a folder through the selected local or SSH `WorkspaceFileSystem`. It resolves the root before looking up the project by path and SSH profile. `ProjectStore` saves the ID, display name, directory path, optional SSH profile ID and last-opened date in UserDefaults. Project setup writes no metadata into the folder. See `PROJECTS.md` for details.
## BYOK workspace agents
`AgentSession` owns observable chat state and user decisions; `AgentRunner` owns the bounded provider/tool loop. `AgentHTTPProvider` maps Anthropic Messages, OpenAI Responses, and OpenAI Chat Completions to common events while retaining provider continuation items. `AgentChatCompletionStream` assembles interleaved tool names/arguments by index and preserves reasoning fields used by local models. Raw SSE framing handles fragmented UTF-8 and requires a complete response before any tool executes. Model IDs are explicit settings, not hard-coded aliases.
`AgentConnection` separates API format, Base URL, and authentication. Settings retain independent ENGRAISERVER/custom, local Ollama, Ollama Cloud, and official API connections. ENGRAISERVER defaults to `https://llm.engrai.app/v1` with Chat Completions and a bearer credential; its model ID is user-selected. Local Ollama defaults to `http://localhost:11434/v1` with Responses and no credential. A signed-in local Ollama server can route cloud models; direct Ollama Cloud uses `https://ollama.com/v1` and an Ollama bearer key. The app does not start model servers or perform subscription OAuth. OpenAI/Anthropic API connections remain optional.
An origin URL gets `/v1`; an explicit base path is retained. A pasted full endpoint is normalized without doubling the suffix. Credentials live in Keychain scoped to the normalized API base and authentication mode. Existing official-provider key accounts remain usable. URL credentials, query strings and fragments are rejected. Requests do not follow redirects or use shared credential/cookie storage. HTTPS is required for remote hosts; local HTTP is allowed with `NSAllowsLocalNetworking` and a local-network usage description, without an arbitrary-loads ATS exception. Ollama/custom Responses requests omit OpenAI-only encrypted-reasoning and strict schema options. Chat Completions uses `role: tool` results and requires a finish reason plus `[DONE]`; incomplete, truncated or duplicate calls cannot execute.
`AgentWorkspaceTools` reads and searches on an actor. Its descriptor-relative local access rejects traversal, symlinks, hard links, known credential paths, nonregular files and oversized/binary content. This specialized access layer avoids reopening unchecked paths through the general browsing filesystem. Changes carry content revisions and exact-match edits. `AgentEditorCoordinator` checks every registered editor for unsaved changes immediately before a bounded atomic file commit, then refreshes the relevant windows. The chat exposes before/after review and conditional revert of existing-file edits. New files/directories are retained when stopping a run.
`AgentConversationStore` uses a dedicated SwiftData configuration for transcripts, provider continuation state, pending tool calls and completed results. Recovery settles uncertain calls as interrupted rather than replaying side effects. Provider or model changes take effect in a new conversation. Each new conversation also freezes its endpoint, API format and authentication method, so changing settings does not send existing history to a different server. Legacy snapshots retain their original official endpoint. Context is bounded to 2 MB, turns to 20 model rounds, and provider output to 8 MB; automatic compaction is not implemented. Tools are advertised and checked at dispatch against build capabilities.
Debug/Release are DMG configurations with `DIRECT_DISTRIBUTION`. The `TypeNBash-AppStore` scheme uses AppStoreDebug/AppStoreRelease, `APP_STORE`, its own bundle identifier, sandbox entitlements and user-selected folder bookmarks. `AgentLocalCommand` is compiled only with `DIRECT_DISTRIBUTION && !APP_STORE`. Commands require individual approval, capture bounded stdout/stderr, and use their own process group with a 120-second maximum. The working directory is not a security boundary for commands. The agent never writes commands into the interactive terminal.
The App Store variant does not instantiate the terminal pane; its terminal launch call is also compiled out. Its project picker uses NSOpenPanel and holds a security scope for the workspace/session lifetime. SSH agents and App Store SSH workspaces are not implemented yet. This configuration is a sandbox development target; the rest of the app still needs signed sandbox acceptance and distribution review.
