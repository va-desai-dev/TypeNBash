//
//  MarkdownEditorTheme.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 16.03.26.
//
//  Color palette for the Markdown editor engine.
//
//  All user-visible colors used by the engine are routed through this
//  struct. Defaults map to system colors so the editor adapts to light/
//  dark mode automatically. Embedders that want a custom palette (for
//  example, a sepia or high-contrast preset) can replace any subset of
//  the colors without touching engine source files.
//

import AppKit
import Foundation
public struct MarkdownEditorTheme: Sendable, Equatable {

    // MARK: Text colors
    public var bodyText: NSColor
    public var mutedText: NSColor
    public var disabledText: NSColor
    public var headingMarker: NSColor

    // MARK: Links
    public var link: NSColor
    public var incompleteLink: NSColor

    // MARK: Find / search highlights
    public var findMatchHighlight: NSColor
    public var findCurrentMatchHighlight: NSColor

    // MARK: LaTeX rendering
    public var latexLightModeText: NSColor
    public var latexDarkModeText: NSColor

    // MARK: Strikethrough / decoration
    public var strikethroughColor: NSColor

    // MARK: Highlight
    public var highlightColor: NSColor

    // MARK: Init

    public init(
        bodyText: NSColor = .labelColor,
        mutedText: NSColor = .secondaryLabelColor,
        disabledText: NSColor = .tertiaryLabelColor,
        headingMarker: NSColor = .gray,
        link: NSColor = .linkColor,
        incompleteLink: NSColor = .systemBlue,
        findMatchHighlight: NSColor = .systemYellow,
        findCurrentMatchHighlight: NSColor = .systemYellow,
        latexLightModeText: NSColor = .black,
        latexDarkModeText: NSColor = .white,
        strikethroughColor: NSColor = .labelColor,
        highlightColor: NSColor = .systemOrange.withAlphaComponent(0.4)
    ) {
        self.bodyText = bodyText
        self.mutedText = mutedText
        self.disabledText = disabledText
        self.headingMarker = headingMarker
        self.link = link
        self.incompleteLink = incompleteLink
        self.findMatchHighlight = findMatchHighlight
        self.findCurrentMatchHighlight = findCurrentMatchHighlight
        self.latexLightModeText = latexLightModeText
        self.latexDarkModeText = latexDarkModeText
        self.strikethroughColor = strikethroughColor
        self.highlightColor = highlightColor
    }
    public static let `default` = MarkdownEditorTheme()
}
