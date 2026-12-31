//
//  FileViewer.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 10/24/26.
//
import AppKit
import Defaults
import SwiftUI


struct FileViewer: View {
    @Bindable var model: FileBrowserModel
    /// Owned by the enclosing SwiftUI view and shared with the header and
    /// footer, which drive and read this editor's text view.
    let session: EditorSession
    @State private var editorIsFocused = true

    @AppStorage(.editorShowsInvisibles) private var showsInvisibles: Bool
    @AppStorage(.editorShowsIndentGuides) private var showsIndentGuides: Bool
    @AppStorage(.editorShowsLineNumbers) private var showsLineNumbers: Bool
    @AppStorage(.editorShowsChanges) private var showsChanges: Bool
    @AppStorage(.editorWrapsLines) private var wrapsLines: Bool
    @AppStorage(.editorAutomaticCompletion) private var automaticCompletion: Bool
    @AppStorage(.editorUsesSpaces) private var usesSpaces: Bool
    @AppStorage(.editorTabWidth) private var tabWidth: Int
    



    var body: some View {
        previewContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .overlay { canvasEmptyOverlay }
            #if DIRECT_DISTRIBUTION && !APP_STORE
            .onChange(of: LanguageServerStore.shared.managed) { old, new in
                let changed = old.symmetricDifference(new)
                for item in LanguageServerPackage.catalog where changed.contains(item.id) {
                    session.language.restart(package: item)
                }
            }
            #endif
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refreshEditorGitBaseline()
            }
            .onReceive(NotificationCenter.default.publisher(for: .editorGitBaselineDidChange)) { _ in
                model.refreshEditorGitBaseline()
            }
    }

    private var options: EditorOptions {
        EditorOptions(showsInvisibles: showsInvisibles, showsIndentGuides: showsIndentGuides,
                      showsLineNumbers: showsLineNumbers, wrapsLines: wrapsLines,
                      automaticCompletion: automaticCompletion, usesSpaces: usesSpaces,
                      tabWidth: [2, 4, 8].contains(tabWidth) ? tabWidth : 4, showsChanges: showsChanges)
    }

    @ViewBuilder private var canvasEmptyOverlay: some View {
        switch model.preview {
            case .none:
                ContentUnavailableView("No File Selected", systemImage: "doc",
                                       description: Text("Select a file to preview."))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            case .unsupported(let message):
                ContentUnavailableView("Preview Unavailable", systemImage: "eye.slash",
                                       description: Text(message))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            case .failed(let error):
                ContentUnavailableView("Couldn’t Open File", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            default:
                EmptyView()
        }
    }

    @ViewBuilder private var previewContent: some View {
        switch model.preview {
            case .markdown(let text) where session.mdViewSelection == .fancy:
                MarkdownEditor(
                    mdText: Binding(
                        get: { text },
                        set: { model.updatePreviewText($0) }
                    ),
                    editorIsFocused: $editorIsFocused,
                    session: session)
                .ignoresSafeArea(.container, edges: .top)
                .id(model.selectedFile)
            case .text(let contents), .markdown(let contents):
                CodeEditorTextView(
                    text: Binding(
                        get: { contents },
                        set: { model.updatePreviewText($0) }
                    ),
                    fileURL: model.selectedFile, options: options, session: session,
                    savedText: model.editorGitBaseline ?? model.savedPreviewText,
                    comparesWithGit: model.comparesEditorWithGit,
                    sourceNavigationID: session.sourceNavigation?.id, browser: model,
                    languageRoot: model.languageRoot == session.language.trustedRoot ? model.languageRoot : nil,
                    saveRevision: model.saveRevision)
                .ignoresSafeArea(.container, edges: .top)
                // Each file gets a fresh editor, grammar, and undo stack.
                .id(model.selectedFile)

            case .table(let dataset):
                CSVPreviewView(dataset: dataset, session: session)
                    .id(ObjectIdentifier(dataset))
            case .none, .unsupported, .failed:
                // The split view only keeps its toolbar translucent over a
                // scroll view, so an empty one backs `canvasEmptyOverlay`.
                ScrollView {}
                    .scrollContentBackground(.hidden)
            case .document(let data):
                DocumentPreviewView(data: data)
                    .ignoresSafeArea(.container, edges: .top)
                    .id(model.selectedFile)
            case .word(let document):
                GeometryReader { geometry in
                    WordPreviewView(document: document, topInset: geometry.safeAreaInsets.top)
                        .ignoresSafeArea(.container, edges: .top)
                        .id(document.url)
                }
            case .image(let data):
                ImagePreviewView(data: data)
                    .ignoresSafeArea(.container, edges: .top)
                    .id(model.selectedFile)
        }
    }
}
import MarkdownEngine
import MarkdownEngineLatex


// MARK: - Formatted Markdown

struct MarkdownEditor: View {
    @Binding var mdText: String

    @Binding var editorIsFocused: Bool
    let session: EditorSession
    @State private var finder = MarkdownFindController()
    @Environment(\.colorScheme) private var colorScheme

    /// Built once: the engine only reads its services when the view is made,
    /// and a bridge built per body pass would be thrown away on every keystroke.
    private static let latex = SwiftMathBridge()

    private var configuration: MarkdownEditorConfiguration {
        var config = MarkdownEditorConfiguration.default

        config.services.syntaxHighlighter = MarkdownEngineCodeHighlighter.shared
        config.services.latex = Self.latex

        config.extensions = [HighlightExtension(), StrikethroughExtension()]
        config.directives = [FontDirective(), ColorDirective()]
        config.usesNativeScrolling = true
        config.scrollers.hasHorizontalScroller = false
        config.spellChecking = SpellCheckingPolicy(
            continuousSpellChecking: false,
            grammarChecking: false,
            automaticSpellingCorrection: false,
            automaticQuoteSubstitution: false
        )
        config.paragraph = ParagraphStyle(spacingFactor: 1.15)
        config.theme = AppTheme.shared.markdownTheme
        config.overscroll.maxPoints = 100
        config.textInsets = TextInsets(horizontal: 60, vertical: 12)
        // Typed syntax settles into rich text, as in Notes or Ulysses.
        config.revealsFormattingAtCaret = false
        return config
    }
    var body: some View {
        NativeTextViewWrapper(
            text: $mdText,
            configuration: configuration,
            fontSize: 14,
            isFocused: $editorIsFocused
        )
        .background(MarkdownFindBridge(finder: finder, session: session))
        // The engine doesn't follow the caret at full width; see the follower.
        .background(MarkdownEngineCaretFollower())
        // Code blocks take the code editor's colors, which the engine's own
        // theme doesn't carry; restyle when they change.
        .onChange(of: AppTheme.shared.editorTheme(colorScheme)) {
            MarkdownEngineCodeHighlighter.shared.paletteDidChange()
        }
    }
}

extension AppTheme {
    /// The engine's text colors. The Markdown editor sits straight on the
    /// pane, so it takes the chrome's foreground rather than the code
    /// editor's, which assumes its own background in light mode.
    var markdownTheme: MarkdownEditorTheme {
        MarkdownEditorTheme(
            bodyText: NSColor(foreground),
            mutedText: NSColor(secondary),
            link: NSColor(accent),
            incompleteLink: NSColor(Color.red.opacity(0.5)),
            findMatchHighlight: NSColor.unemphasizedSelectedTextBackgroundColor,
            findCurrentMatchHighlight: NSColor.textHighlighterColor,
            latexLightModeText: NSColor(foreground),
            latexDarkModeText: NSColor(foreground),
            highlightColor: NSColor.systemYellow.withAlphaComponent(0.32)
        )
    }
}
