//
//  LineNumberView.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by nakamuxu on 2005-03-30.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
//  © 2014-2026 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import Combine
import CoreText.CTFont
import LineEnding
import StringUtils
import SwiftUI
import ValueRange

final class LineNumberView: NSRulerView {
    var lineChanges = EditorLineChanges() {
        didSet {
            guard lineChanges != oldValue else { return }
            if let editor = textView as? EditorTextView, !editor.inlineChanges.isEmpty {
                editor.inlineChanges = editor.inlineChanges.filter { lineChanges.hunk(at: $0.key) == $0.value.hunk }
            }
            needsDisplay = true
        }
    }
    /// The added and deleted change colors, shared with the diff pane.
    var diffColors = AppTheme.shared.diffColors {
        didSet {
            if diffColors != oldValue {
                needsDisplay = true
                textView?.needsDisplay = true
            }
        }
    }
    var showsChanges = false {
        didSet {
            guard showsChanges != oldValue else { return }
            if !showsChanges { (textView as? EditorTextView)?.inlineChanges = [:] }
            updateRuleThickness()
            needsDisplay = true
        }
    }
    var showsNumbers = true {
        didSet { if showsNumbers != oldValue { updateRuleThickness(); needsDisplay = true } }
    }

    private var foldingWidth: CGFloat { showsNumbers ? 14 : 0 }

    var folds = FoldIndex() {
        didSet { needsDisplay = true }
    }

    func noteFoldEdit(_ edit: FoldEdit) {
        folds.note(edit)
        hoveredFoldRange = hoveredFoldRange.flatMap { edit.applying(to: $0) }
    }

    func foldableRange(at line: Int) -> NSRange? {
        guard let scanner = (textView?.layoutManager as? LayoutManager)?.lineEndingScanner,
              line > 0, line <= scanner.lineEndings.count else { return nil }
        let start = line == 1 ? 0 : scanner.lineEndings[line - 2].upperBound
        let row = NSRange(start..<scanner.lineEndings[line - 1].lowerBound)
        return folds.ranges(intersecting: row).first { NSLocationInRange($0.location - 1, row) }
    }

    /// The fold whose header/footer row is under the pointer; both ends highlight together.
    private var hoveredFoldRange: NSRange?
    private var hoveredChangeLine: Int?

    var onToggleFold: ((NSRange) -> Void)?

    var onRevertChange: ((ClosedRange<Int>) -> Void)?
    var onStageChange: ((ClosedRange<Int>) -> Void)?

    func changeMenu(at point: NSPoint) -> NSMenu? {
        guard let line = changeLine(at: point), let hunk = lineChanges.hunk(at: line) else { return nil }
        let lines = line...(hunk.newLines.last ?? line)
        let menu = NSMenu()
        menu.autoenablesItems = false

        let expanded = (textView as? EditorTextView)?.inlineChanges[line] != nil
        let showItem = NSMenuItem(title: expanded ? "Hide Change" : "Show Change", action: #selector(handleShowChange(_:)), keyEquivalent: "")
        showItem.target = self
        showItem.representedObject = lines
        showItem.image = NSImage(systemSymbolName: expanded ? "eye.slash" : "eye", accessibilityDescription: nil)
        menu.addItem(showItem)

        return menu
    }

    @objc private func handleShowChange(_ sender: NSMenuItem) {
        guard let lines = sender.representedObject as? ClosedRange<Int> else { return }
        toggleChange(at: lines.lowerBound)
    }

    func toggleChange(at line: Int) {
        guard showsChanges, let editor = textView as? EditorTextView,
              let hunk = lineChanges.hunk(at: line)
        else { return }
        let anchor = hunk.newLines.lowerBound
        if editor.inlineChanges[anchor] != nil {
            editor.inlineChanges[anchor] = nil
        } else {
            editor.inlineChanges[anchor] = EditorTextView.InlineChange(hunk)
        }
    }

    @objc private func handleStageChange(_ sender: NSMenuItem) {
        guard let lines = sender.representedObject as? ClosedRange<Int> else { return }
        onStageChange?(lines)
    }

    @objc private func handleRevertChange(_ sender: NSMenuItem) {
        guard let lines = sender.representedObject as? ClosedRange<Int> else { return }
        onRevertChange?(lines)
    }


    private struct DrawingInfo: Equatable {
        
        var fontSize: CGFloat
        var charWidth: CGFloat
        var digitGlyphs: [CGGlyph]
        var tickLength: CGFloat
        
        
        init(font: CGFont, fontSize: CGFloat, scale: CGFloat) {
            
            self.fontSize = scale * fontSize
            
            let ctFont = CTFontCreateWithGraphicsFont(font, self.fontSize, nil, nil)
            self.digitGlyphs = (0...9).map { ctFont.glyph(for: Character(String($0))) }
            self.charWidth = ctFont.advance(for: self.digitGlyphs[8]).width  // use '8' to get width
            
            self.tickLength = self.fontSize / 3
        }
    }
    
    
    private enum ColorStrength: Double {
        
        case normal = 0.6
        case bold = 1.0
        case stroke = 0.4
        
        static let highContrastCoefficient = 0.4
    }
    
    
    // MARK: Private Properties
    
    private let lineNumberFont: CGFont = NSFont.lineNumberFont().cgFont
    private let boldLineNumberFont: CGFont = NSFont.lineNumberFont(weight: .medium).cgFont
    private lazy var highContrastBoldLineNumberFont: CGFont = NSFont.lineNumberFont(weight: .semibold).cgFont
    
    private let minimumNumberOfDigits = 3
    
    private var drawingInfo: DrawingInfo?
    private var needsUpdateDrawingInfo = false
    @Invalidating(.display) private var textColor: NSColor = .textColor

    // Idle vs. hovered Xcode-style muted rose tint
    let foldColor = NSColor(AppTheme.shared.secondary)
    let chevronColor = NSColor(AppTheme.shared.foreground)


    private var textViewObservers: Set<AnyCancellable> = []
    
    private var draggingInfo: DraggingInfo?
    
    
    // MARK: Lifecycle
    
    init(textView: NSTextView, scrollView: NSScrollView, orientation: NSRulerView.Orientation) {
        
        super.init(scrollView: scrollView, orientation: orientation)
        
        self.reservedThicknessForMarkers = 0
        // Views stopped clipping by default in macOS 14, and the rect a ruler is
        // asked to draw reaches past its frame — so the number and change capsule
        // of a line scrolled half out of view painted over the pane header above.
        // The CSV grid's index gutter opts in the same way.
        self.clipsToBounds = true
        
        self.clientView = textView
        self.updateDrawingInfo()
        self.observeTextView(textView)
    }
    
    
    required init(coder: NSCoder) {
        
        fatalError("init(coder:) has not been implemented")
    }
    
    
    // MARK: View Methods
    
    override func accessibilityLabel() -> String? {
        
        String(localized: "Line Numbers", table: "Document", comment: "accessibility label")
    }
    
    
    override var isFlipped: Bool {
        
        false
    }
    
    
    override func viewWillDraw() {
        
        super.viewWillDraw()
        
        if self.needsUpdateDrawingInfo {
            self.updateDrawingInfo()
            self.needsUpdateDrawingInfo = false
        }
    }
    
    
    override func draw(_ dirtyRect: NSRect) {
        
        self.drawHashMarksAndLabels(in: dirtyRect)
    }
    
    
    override func drawHashMarksAndLabels(in rect: NSRect) {
        
        NSGraphicsContext.saveGraphicsState()
        
        // workaround opaque background (2026-08, macOS 27 SDK)
        if let textView, textView.isOpaque {
            textView.backgroundColor.setFill()
            rect.intersection(self.bounds).fill()
        }
        
        if showsNumbers {
            NSGraphicsContext.saveGraphicsState()
            self.drawNumbers(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            self.drawFolding()
        }
        if showsChanges { self.drawChanges() }
        
        NSGraphicsContext.restoreGraphicsState()
    }

    /// One fold's clickable rows in ruler coordinates.
    private struct FoldMarker {
        let range: NSRange
        /// The row holding the opening brace.
        let header: NSRect
        /// The row holding the closing brace; nil while folded (it merges into the header row).
        let footer: NSRect?
        let isFolded: Bool
    }

    private struct ChangeCapsule {
        let kind: EditorLineChanges.Kind?
        let line: Int
        var rect: NSRect
        var isNotch = false
    }

    private enum Chevron { case down, up, right }

    /// The gutter slot for the first row of the line containing `index`.
    private func foldSlot(forLineContaining index: Int) -> NSRect? {
        guard let textView, let layoutManager = textView.layoutManager as? LayoutManager else { return nil }
        let lineStart = layoutManager.lineEndingScanner.lineStartIndex(at: index)
        let glyph = layoutManager.glyphIndexForCharacter(at: lineStart)
        var lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
        guard lineRect.height > 0 else { return nil }
        lineRect.origin.y += textView.textContainerOrigin.y
        let converted = convert(lineRect, from: textView)
        return NSRect(x: bounds.maxX - foldingWidth, y: converted.minY, width: foldingWidth, height: converted.height)
    }

    /// Markers for folds that touch the visible text and aren't swallowed by another fold.
    /// Sorted by location so iteration (and thus hit-testing) is deterministic.
    private func visibleFoldMarkers() -> [FoldMarker] {
        guard showsNumbers,
              let textView,
              let visible = textView.range(for: textView.visibleRect) else { return [] }
        let length = textView.textStorage?.length ?? 0
        let folded = (textView.layoutManager as? LayoutManager)?.foldedRanges ?? []

        func isHidden(_ index: Int, except range: NSRange) -> Bool {
            folded.contains { $0 != range && NSLocationInRange(index, $0) }
        }

        return folds.ranges(intersecting: visible)
            .compactMap { range -> FoldMarker? in
                let open = range.location - 1          // the `{`
                let close = NSMaxRange(range)          // the `}`
                guard open >= 0, close < length,
                      open <= NSMaxRange(visible), close >= visible.location,
                      !isHidden(open, except: range),
                      let header = foldSlot(forLineContaining: open) else { return nil }
                let isFolded = folded.contains(range)
                let footer = isFolded ? nil : foldSlot(forLineContaining: close)
                return FoldMarker(range: range, header: header, footer: footer, isFolded: isFolded)
            }
    }

    /// Resolves a click/hover to exactly one fold: a header row beats a footer row
    /// (so `} else {` toggles the `else`), and among footers the innermost wins.
    private func foldMarker(at point: NSPoint) -> FoldMarker? {
        guard point.x >= bounds.maxX - foldingWidth else { return nil }
        let markers = visibleFoldMarkers()

        // 1. Opening chevron row wins (so '} else {' toggles the 'else')
        if let header = markers.last(where: { $0.header.minY <= point.y && point.y < $0.header.maxY }) {
            return header
        }

        // 2. Closing chevron row wins (innermost first via .last)
        if let footer = markers.last(where: {
            guard let footer = $0.footer else { return false }
            return footer.minY <= point.y && point.y < footer.maxY
        }) {
            return footer
        }

        // 3. Anywhere along the unfolded vertical bar between header and footer (innermost first via .last)
        return markers.last { marker in
            guard !marker.isFolded else { return false }
            let startY = isFlipped ? marker.header.minY : marker.header.maxY
            let endY = marker.footer.map { isFlipped ? $0.maxY : $0.minY }
                ?? (isFlipped ? visibleRect.maxY : visibleRect.minY)
            return min(startY, endY) <= point.y && point.y <= max(startY, endY)
        }
    }


    private func drawFolding() {
        let markers = visibleFoldMarkers()
        guard !markers.isEmpty else { return }
        let hovered = markers.first { $0.range == hoveredFoldRange }
        // A closing row that also opens a block (`} else {`) shows only the opening chevron.
        let headerRows = Set(markers.map(\.header.minY))

        // Every expanded block is bracketed at all times: ⌄ on its opening row, ⌃ on its
        // closing row, joined by a faint bar. Hover brightens the one block a click would toggle.
        for marker in markers where marker.range != hovered?.range {
            drawFoldBracket(
                marker,
                ruleAlpha: 0.2,
                strokeAlpha: 0,
                chevronAlpha: 0,
                headerRows: headerRows,
                width: 6,
                strokeWidth: 0
            )
        }
        if let hovered {
            drawFoldBracket(
                hovered,
                ruleAlpha: 0.08,
                strokeAlpha: 1,
                chevronAlpha: 0.72,
                headerRows: headerRows,
                width: 8.5,
                strokeWidth: 2
            )
        }
    }

    private func drawFoldBracket(
        _ marker: FoldMarker,
        ruleAlpha: CGFloat,
        strokeAlpha: CGFloat,
        chevronAlpha: CGFloat,
        headerRows: Set<CGFloat>,
        width: CGFloat,
        strokeWidth: CGFloat
    ) {
        if marker.isFolded {
            drawChevron(.right, in: marker.header, alpha: max(chevronAlpha, 0.85))
            return
        }
        let direction: CGFloat = isFlipped ? 1 : -1
        let lineStart = marker.header.midY - 2 * direction
        let lineEnd: CGFloat
        if let footer = marker.footer {
            lineEnd = footer.midY + 2 * direction
        } else {
            lineEnd = isFlipped ? visibleRect.maxY : visibleRect.minY
        }

        if (lineEnd - lineStart) * direction > 0 {
            let radius = width / 2
            let pillRect = NSRect(
                x: marker.header.midX - radius,
                y: min(lineStart, lineEnd) - radius,
                width: width,
                height: abs(lineEnd - lineStart) + width
            )
            let rule = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
            rule.lineWidth = strokeWidth
            foldColor.withAlphaComponent(ruleAlpha).setFill()
            rule.fill()
            foldColor.withAlphaComponent(strokeAlpha).setStroke()
            rule.stroke()
        }

        drawChevron(.down, in: marker.header, alpha: chevronAlpha)
        if let footer = marker.footer, chevronAlpha >= 1 || !headerRows.contains(footer.minY) {
            drawChevron(.up, in: footer, alpha: chevronAlpha)
        }
    }


    private func drawChevron(_ chevron: Chevron, in rect: NSRect, alpha: CGFloat) {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let half: CGFloat = 1.6
        let depth: CGFloat = 0.85
        // Ruler coordinates may be flipped; "down" always points toward later text.
        let s: CGFloat = isFlipped ? 1 : -1
        let points: [NSPoint]
        switch chevron {
        case .down:
            points = [NSPoint(x: center.x - half, y: center.y - depth * s),
                      NSPoint(x: center.x, y: center.y + depth * s),
                      NSPoint(x: center.x + half, y: center.y - depth * s)]
        case .up:
            points = [NSPoint(x: center.x - half, y: center.y + depth * s),
                      NSPoint(x: center.x, y: center.y - depth * s),
                      NSPoint(x: center.x + half, y: center.y + depth * s)]
        case .right:
            points = [NSPoint(x: center.x - depth, y: center.y - half),
                      NSPoint(x: center.x + depth, y: center.y),
                      NSPoint(x: center.x - depth, y: center.y + half)]
        }
        let path = NSBezierPath()
        path.move(to: points[0])
        points.dropFirst().forEach { path.line(to: $0) }
        path.lineWidth = 1.0
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        chevronColor.withAlphaComponent(alpha).setStroke()
        path.stroke()
    }


    func drawPinnedLine(_ line: Int, in rect: NSRect) {
        guard showsNumbers, let layout = textView?.layoutManager as? LayoutManager else { return }
        drawLineLabel(line, in: rect)
        if !layout.foldedRanges.isEmpty, let range = foldableRange(at: line), layout.foldedRanges.contains(range) {
            let control = NSRect(x: rect.maxX - foldingWidth, y: rect.minY, width: foldingWidth, height: rect.height)
            drawChevron(.right, in: control, alpha: 0.85)
        }
    }

    private func drawLineLabel(_ line: Int, in rect: NSRect) {
        guard showsNumbers, let drawingInfo else { return }
        let label = String(line) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.lineNumberFont(ofSize: drawingInfo.fontSize),
            .foregroundColor: foregroundColor()
        ]
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: rect.maxX - foldingWidth - drawingInfo.charWidth - size.width,
                               y: rect.midY - size.height / 2), withAttributes: attributes)
    }

    // MARK: Private Methods

    private func changeLine(at point: NSPoint) -> Int? {
        guard showsChanges, point.x <= changeGutterWidth else { return nil }
        return visibleChanges().first { $0.rect.insetBy(dx: -3, dy: $0.isNotch ? -3 : 0).contains(point) }?.line
    }

    private func visibleChanges() -> [ChangeCapsule] {
        guard let textView = textView as? EditorTextView, textView.layoutOrientation == .horizontal,
              let layout = textView.layoutManager as? LayoutManager,
              let range = textView.range(for: textView.visibleRect) else { return [] }

        let scale = textView.scale
        let origin = convert(.zero, from: textView).y - scale * textView.textContainerOrigin.y
        let barWidth: CGFloat = 4
        let x = bounds.minX + 4
        let length = (textView.string as NSString).length
        let lastLine = textView.lineNumber(at: length)

        var capsules: [ChangeCapsule] = []
        func deletion(at line: Int, y: CGFloat) {
            guard textView.inlineChanges[line] == nil else { return }
            let rect = NSRect(x: x - 2, y: y - 1.5, width: barWidth + 4, height: 3)
            capsules.append(ChangeCapsule(kind: nil, line: line, rect: rect, isNotch: true))
        }

        func collect(_ rect: NSRect, line: Int, firstFragment: Bool, lastFragment: Bool) {
            let top = origin - scale * rect.minY
            let bottom = origin - scale * rect.maxY
            if let kind = lineChanges.lines[line], let hunk = lineChanges.hunk(at: line) {
                let anchor = hunk.newLines.lowerBound
                let bar = NSRect(x: x, y: bottom, width: barWidth, height: top - bottom)
                if let last = capsules.last, last.line == anchor, abs(last.rect.minY - top) < 0.5 {
                    capsules[capsules.count - 1].rect = last.rect.union(bar)
                } else {
                    capsules.append(ChangeCapsule(kind: kind, line: anchor, rect: bar))
                }
            }
            if firstFragment && lineChanges.deletions.contains(line) { deletion(at: line, y: top) }
            if lastFragment && line == lastLine && lineChanges.deletions.contains(line + 1) { deletion(at: line + 1, y: bottom) }
        }

        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, glyphRange, _ in
            let characters = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let line = layout.lineEndingScanner.lineNumber(at: characters.location)
            let logical = layout.lineEndingScanner.lineRange(at: characters.location)
            collect(rect, line: line, firstFragment: characters.location == logical.location,
                    lastFragment: NSMaxRange(characters) >= NSMaxRange(logical))
        }
        if NSMaxRange(range) == length, !layout.extraLineFragmentRect.isEmpty {
            collect(layout.extraLineFragmentRect, line: lastLine, firstFragment: true, lastFragment: true)
        }
        // Expanded removals have real rows to mark in place of the boundary notch.
        for (line, change) in textView.inlineChanges {
            guard let block = change.removed, !block.isHidden else { continue }
            let area = convert(block.bounds, from: block)
            let bar = NSRect(x: x, y: area.minY, width: barWidth, height: area.height)
            capsules.append(ChangeCapsule(kind: nil, line: line, rect: bar))
        }
        return capsules
    }

    private func drawChanges() {
        guard let editor = textView as? EditorTextView else { return }
        for capsule in visibleChanges() {
            let isHovered = capsule.line == hoveredChangeLine
            if editor.inlineChanges[capsule.line] != nil {
                let tint = capsule.kind == nil ? diffColors.removed : diffColors.added
                tint.withAlphaComponent(GitDiffColors.washAlpha).setFill()
                NSRect(x: 0, y: capsule.rect.minY, width: bounds.width, height: capsule.rect.height).fill()
            }
            let rect = capsule.isNotch ? capsule.rect : capsule.rect.insetBy(dx: 0, dy: 1)
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            let baseColor: NSColor = switch capsule.kind {
                case .added: diffColors.added
                case .modified: .systemBlue
                case nil: diffColors.removed
            }
            baseColor.withAlphaComponent(isHovered ? 1 : 0.85).setFill()
            path.fill()
            if isHovered {
                path.lineWidth = 1
                baseColor.setStroke()
                path.stroke()
            }
        }

        // Baseline rows keep their original Git numbers in the editor's number column.
        for change in editor.inlineChanges.values {
            guard let block = change.removed, !block.isHidden, let visible = block.range(for: block.visibleRect),
                  let first = change.hunk.removed.first?.number else { continue }
            block.enumerateLineFragments(in: visible) { row, number, _ in
                let rect = self.convert(row.offsetBy(dx: 0, dy: block.textContainerOrigin.y), from: block)
                self.drawLineLabel(first + number - 1, in: NSRect(x: 0, y: rect.minY, width: self.bounds.width, height: rect.height))
            }
        }
    }


    /// Horizontal space reserved to the left of the numbers for the change capsule.
    private var changeGutterWidth: CGFloat {

        self.showsChanges ? 12 : 0
    }
    
    /// The client text view.
    private var textView: NSTextView? {
        
        self.clientView as? NSTextView
    }
    
    
    /// The total number of lines in the text view.
    private var numberOfLines: Int {
        
        guard let textView else { return 0 }
        
        if let layout = textView.layoutManager as? LayoutManager { return layout.lineEndingScanner.lineEndings.count + 1 }
        return textView.lineNumber(at: textView.string.length)
    }
    
    
    /// Returns line number font for selected lines by considering the current accessibility setting.
    private var effectiveBoldLineNumberFont: CGFont {
        
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            ? self.highContrastBoldLineNumberFont
            : self.boldLineNumberFont
    }
    
    
    /// Draws line numbers.
    ///
    /// - Parameter rect: The drawing rectangle.
    private func drawNumbers(in rect: NSRect) {
        
        guard
            let drawingInfo,
            let textView,
            let layoutManager = textView.layoutManager as? LayoutManager
        else { return }
        
        guard
            let range = textView.range(for: textView.visibleRect),
            let context = NSGraphicsContext.current?.cgContext
        else { return assertionFailure() }
        
        context.textMatrix = .identity
        context.setFont(self.lineNumberFont)
        context.setFontSize(drawingInfo.fontSize)
        context.setFillColor(self.foregroundColor().cgColor)
        context.setStrokeColor(self.foregroundColor(.stroke).cgColor)
        
        let isVerticalText = textView.layoutOrientation == .vertical
        let scale = textView.scale
        
        // adjust drawing coordinate
        let relativePoint = self.convert(NSPoint.zero, from: textView)
        let originOffset = scale * textView.textContainerOrigin.y
        let lineOffset = scale * layoutManager.baselineOffset(for: textView.layoutOrientation)
        switch textView.layoutOrientation {
            case .horizontal:
                context.translateBy(x: self.bounds.maxX - foldingWidth, y: relativePoint.y - originOffset)
            case .vertical:
                context.translateBy(x: relativePoint.x - originOffset, y: 0)
            @unknown default: fatalError()
        }
        
        // draw labels
        let options: NSTextView.LineEnumerationOptions = isVerticalText ? .onlySelectionBoundary : []
        textView.enumerateLineFragments(in: range, options: options) { lineRect, lineNumber, isSelected in
            let y = (scale * -lineRect.minY) - lineOffset
            
            // draw tick
            if isVerticalText {
                let rect = CGRect(x: y.rounded() + 0.5, y: 1, width: 0, height: drawingInfo.tickLength)
                context.stroke(rect, width: scale)
            }
            
            // skip intermediate lines by vertical orientation
            let drawsNumber = !isVerticalText || lineNumber.isMultiple(of: 5) || lineNumber == 1 || lineNumber == self.numberOfLines
            guard isSelected || drawsNumber else { return }
            
            let digits = lineNumber.digits
            
            // calculate base position
            let basePosition = isVerticalText
                ? CGPoint(x: y + drawingInfo.charWidth * Double(digits.count) / 2, y: drawingInfo.fontSize)
                : CGPoint(x: -drawingInfo.charWidth, y: y)
            
            // get glyphs and positions
            let positions: [CGPoint] = digits.indices
                .map { basePosition.offsetBy(dx: -Double($0 + 1) * drawingInfo.charWidth) }
            let glyphs: [CGGlyph] = digits
                .map { drawingInfo.digitGlyphs[$0] }
            
            // draw number
            if isSelected {
                context.setFillColor(self.foregroundColor(.bold).cgColor)
                context.setFont(self.effectiveBoldLineNumberFont)
            }
            context.showGlyphs(glyphs, at: positions)
            if isSelected {
                context.setFillColor(self.foregroundColor().cgColor)
                context.setFont(self.lineNumberFont)
            }
        }
    }
    
    
    /// Returns foreground color by considering the current accessibility setting.
    ///
    /// - Parameter strength: The color strength.
    /// - Returns: The foreground color adjusted for the current accessibility setting.
    private func foregroundColor(_ strength: ColorStrength = .normal) -> NSColor {
        
        let fraction = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            ? strength.rawValue + ColorStrength.highContrastCoefficient
            : strength.rawValue
        
        return fraction < 1
            ? self.textColor.withAlphaComponent(1 - fraction)
            : self.textColor
    }
    
    
    /// Updates parameters related to drawing and layout based on textView's status.
    private func updateDrawingInfo() {
        
        guard
            let textView,
            let editorFont = textView.font
        else { return assertionFailure() }
        
        let drawingInfo = DrawingInfo(font: self.lineNumberFont, fontSize: editorFont.pointSize, scale: textView.scale)
        
        guard self.drawingInfo != drawingInfo else { return }
        
        self.drawingInfo = drawingInfo
        self.needsDisplay = true
        
        self.updateRuleThickness()
    }
    
    
    /// Updates receiver's rule thickness based on drawingInfo and textView's status.
    private var displayedDigits = 0

    private func updateRuleThickness() {
        
        guard let drawingInfo else { return }
        
        var ruleThickness: CGFloat
        switch self.orientation {
            case .verticalRuler:
                let numberOfDigits = max(self.numberOfLines.digits.count, self.minimumNumberOfDigits)
                displayedDigits = numberOfDigits
                ruleThickness = showsNumbers ? max(CGFloat(numberOfDigits + 2) * drawingInfo.charWidth, 32) : 0
                ruleThickness += self.changeGutterWidth
                ruleThickness += foldingWidth
            case .horizontalRuler:
                ruleThickness = max(2 * drawingInfo.fontSize + drawingInfo.tickLength, 20)
            @unknown default:
                fatalError()
        }
        
        ruleThickness.round(.up)
        
        guard ruleThickness != self.ruleThickness else { return }
        
        self.ruleThickness = ruleThickness
    }
    
    
    /// Observes textView's update to update line number drawing.
    ///
    /// - Parameter textView: The text view to observe.
    private func observeTextView(_ textView: NSTextView) {
        
        guard let scrollView = textView.enclosingScrollView else { return assertionFailure() }
        
        self.textViewObservers = [
            NotificationCenter.default.publisher(for: NSTextStorage.didProcessEditingNotification, object: textView.textStorage)
                .map { $0.object as! NSTextStorage }
                .filter { $0.editedMask.contains(.editedCharacters) }
                .sink { [weak self] _ in
                    // -> The digit of the line numbers affect the rule thickness.
                    if self?.orientation == .verticalRuler {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.showsNumbers,
                                  max(self.numberOfLines.digits.count, self.minimumNumberOfDigits) != self.displayedDigits else { return }
                            self.updateRuleThickness()
                        }
                    }
                    self?.needsDisplay = true
                },
            
            NotificationCenter.default.publisher(for: EditorTextView.DidLiveChangeSelectionMessage.name, object: textView)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: textView)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: scrollView.contentView)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            textView.publisher(for: \.defaultParagraphStyle?.lineHeightMultiple)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            textView.publisher(for: \.textColor, options: [.initial, .new])
                .compactMap(\.self)
                .sink { [weak self] in self?.textColor = $0 },
            
            textView.publisher(for: \.font)
                .sink { [weak self] _ in self?.needsUpdateDrawingInfo = true },
            
            scrollView.publisher(for: \.magnification)
                .sink { [weak self] _ in self?.needsUpdateDrawingInfo = true },
        ]
    }
}


// MARK: - Controlling Text View

extension LineNumberView {
    
    private struct DraggingInfo {
        
        var index: Int
        var selectedRanges: [NSRange]
    }
    
    
    // MARK: View Methods
    
    /// Scrolls parent textView with scroll event.
    override func scrollWheel(with event: NSEvent) {
        
        self.textView?.scrollWheel(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hoveredFold = foldMarker(at: point)?.range
        let hoveredChange = changeLine(at: point)

        if hoveredFoldRange != hoveredFold || hoveredChangeLine != hoveredChange {
            hoveredFoldRange = hoveredFold
            hoveredChangeLine = hoveredChange
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredFoldRange != nil || hoveredChangeLine != nil {
            hoveredFoldRange = nil
            hoveredChangeLine = nil
            needsDisplay = true
        }
    }

    
    /// Starts selecting correspondent lines in text view with a dragging / clicking event.
    override func mouseDown(with event: NSEvent) {

        guard
            let textView = self.textView,
            let window = self.window
        else { return assertionFailure() }

        let pointInRuler = convert(event.locationInWindow, from: nil)
        // Toggle the same fold the hover highlighted; rows without a marker fall through to line selection.
        // 1. Toggle fold if clicking a fold bracket
        if let marker = foldMarker(at: pointInRuler) {
            onToggleFold?(marker.range)
            hoveredFoldRange = marker.range
            needsDisplay = true
            return
        }

        if let menu = changeMenu(at: pointInRuler) {
            let anchor = NSPoint(x: changeGutterWidth, y: pointInRuler.y)
            menu.popUp(positioning: nil, at: anchor, in: self)

            // Clear hover state once the menu closes if the cursor moved away
            hoveredChangeLine = nil
            needsDisplay = true
            return
        }


        // get start point
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let index = textView.characterIndex(for: point)

        let selectedRanges = textView.selectedRanges.map(\.rangeValue)

        self.draggingInfo = DraggingInfo(index: index, selectedRanges: selectedRanges)

        // for single click event
        self.selectLines(with: event)
    }

    
    
    /// Selects lines while dragging event.
    override func mouseDragged(with event: NSEvent) {
        // A click on a fold control doesn't begin a line selection.
        guard draggingInfo != nil else { return }
        self.selectLines(with: event)
    }
    
    
    /// Ends selecting correspondent lines in text view with drag event.
    override func mouseUp(with event: NSEvent) {
        
        self.draggingInfo = nil
    }
    
    
    // MARK: Private Methods
    
    /// Selects lines while dragging event.
    ///
    /// - Parameter event: The dragging event.
    private func selectLines(with event: NSEvent) {
        
        guard
            let textView,
            let window,
            let draggingInfo
        else { return assertionFailure() }
        
        // scroll text view if needed
        let point = textView.convert(event.locationInWindow, from: nil)  // textView-based
        textView.scrollToVisible(NSRect(origin: point, size: .zero))
        
        // move focus to textView
        window.makeFirstResponderDiscardingMarkedText(textView)
        
        // select lines
        let pointInScreen = window.convertPoint(toScreen: event.locationInWindow)
        let currentIndex = textView.characterIndex(for: pointInScreen)
        let clickedIndex = draggingInfo.index
        let string = textView.string as NSString
        let currentLineRange = string.lineRange(at: currentIndex)
        let clickedLineRange = string.lineRange(at: clickedIndex)
        var range = currentLineRange.union(clickedLineRange)
        
        let affinity: NSSelectionAffinity = (currentIndex < clickedIndex) ? .upstream : .downstream
        
        // with Command key (add selection)
        if event.modifierFlags.contains(.command) {
            var selectedRanges: [NSRange] = []
            var intersects = false
            
            for selectedRange in draggingInfo.selectedRanges {
                if selectedRange.lowerBound <= range.lowerBound, range.upperBound <= selectedRange.upperBound {  // exclude
                    let range1 = NSRange(selectedRange.lowerBound..<range.lowerBound)
                    let range2 = NSRange(range.upperBound..<selectedRange.upperBound)
                    
                    if !range1.isEmpty {
                        selectedRanges.append(range1)
                    }
                    if !range2.isEmpty {
                        selectedRanges.append(range2)
                    }
                    
                    intersects = true
                    continue
                }
                
                // add
                selectedRanges.append(selectedRange)
            }
            
            if !intersects {  // add current dragging selection
                selectedRanges.append(range)
            }
            
            textView.setSelectedRanges(selectedRanges as [NSValue], affinity: affinity, stillSelecting: false)
            
            return
        }
        
        // with Shift key (expand selection)
        if event.modifierFlags.contains(.shift) {
            let selectedRange = textView.selectedRange
            
            if selectedRange.contains(currentIndex) {  // reduce
                let inUpperSelection = (currentIndex - selectedRange.lowerBound) < selectedRange.length / 2
                range = inUpperSelection  // clicked upper half section of selected range
                    ? NSRange(currentIndex..<selectedRange.upperBound)
                    : NSRange(selectedRange.lowerBound..<currentLineRange.upperBound)
                
            } else {  // expand
                range.formUnion(selectedRange)
            }
        }
        
        textView.setSelectedRange(range, affinity: affinity, stillSelecting: false)
    }
}
