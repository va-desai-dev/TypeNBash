import AppKit
import LineEnding
import ValueRange

extension EditorTextView {
    /// Only the old side needs a separate text system. Keep selection, syntax and undo
    /// on the live side in the editor's original character space.
    struct InlineChange {
        let hunk: EditorLineChanges.Hunk
        let removed: NSTextView?

        init(_ hunk: EditorLineChanges.Hunk) {
            self.hunk = hunk
            guard !hunk.removed.isEmpty else {
                removed = nil
                return
            }
            let storage = NSTextStorage(string: hunk.removed.map(\.text).joined(separator: "\n"))
            let layout = LayoutManager(lineEndingScanner: LineEndingScanner(textStorage: storage, lineEnding: .lf))
            storage.addLayoutManager(layout)
            let container = TextContainer()
            layout.addTextContainer(container)
            let view = NSTextView(frame: .zero, textContainer: container)
            view.isEditable = false
            view.isSelectable = true
            view.isVerticallyResizable = false
            view.drawsBackground = false
            view.clipsToBounds = true
            container.widthTracksTextView = false
            removed = view
        }
    }

    func layoutInlineChanges() {
        guard let layout = layoutManager as? LayoutManager,
              let ruler = enclosingScrollView?.verticalRulerView as? LineNumberView else { return }
        let scanner = layout.lineEndingScanner
        var heights: [Int: CGFloat] = [:]
        var blocks: [(start: Int, view: NSTextView, height: CGFloat)] = []
        for (line, change) in inlineChanges {
            guard let block = change.removed, let oldLayout = block.layoutManager as? LayoutManager,
                  let container = block.textContainer else { continue }
            guard line <= scanner.lineEndings.count + 1 else {
                block.isHidden = true
                continue
            }
            let start = line == 1 ? 0 : scanner.lineEndings[line - 2].upperBound
            block.isHidden = layout.foldedRanges.contains { ($0.location...$0.upperBound).contains(start) }
            guard !block.isHidden else { continue }

            if block.superview == nil {
                block.textContainerInset = NSSize(width: textContainerInset.width, height: 0)
                addSubview(block)
            }
            let width = max(1, bounds.width - 2 * textContainerInset.width)
            if container.size.width != width {
                container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
            }
            if oldLayout.textFont != layout.textFont || oldLayout.lineHeightMultiple != layout.lineHeightMultiple {
                oldLayout.textFont = layout.textFont
                oldLayout.lineHeightMultiple = layout.lineHeightMultiple
                block.font = layout.textFont
            }
            if block.textColor != textColor { block.textColor = textColor }
            if let style = defaultParagraphStyle, block.defaultParagraphStyle != style, let storage = block.textStorage {
                block.defaultParagraphStyle = style
                storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
            }
            oldLayout.ensureLayout(for: container)
            let height = max(oldLayout.usedRect(for: container).maxY, oldLayout.extraLineFragmentRect.maxY)
            heights[start] = height
            blocks.append((start, block, height))
        }

        if heights != layout.inlineHeights {
            // Invalidate the terminating newline too when the change precedes the extra fragment.
            let start = min(heights.keys.min() ?? scanner.length, layout.inlineHeights.keys.min() ?? scanner.length,
                            max(0, scanner.length - 1))
            layout.inlineHeights = heights
            layout.invalidateLayout(forCharacterRange: NSRange(start..<scanner.length), actualCharacterRange: nil)
            sizeToFit()
            needsUpdateLineHighlight = true
        }
        for (start, block, height) in blocks {
            let row = start == scanner.length ? layout.extraLineFragmentRect
                : layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
            block.frame = NSRect(x: 0, y: textContainerOrigin.y + row.minY - height, width: bounds.width, height: height)
        }
        issueOverlay?.needsLayout = true
        ruler.needsDisplay = true
        needsDisplay = true
    }

    func drawInlineChanges(in rect: NSRect) {
        guard !inlineChanges.isEmpty, let layout = layoutManager as? LayoutManager, let textContainer,
              let ruler = enclosingScrollView?.verticalRulerView as? LineNumberView else { return }
        ruler.diffColors.removed.withAlphaComponent(GitDiffColors.washAlpha).setFill()
        for change in inlineChanges.values {
            if let block = change.removed, !block.isHidden, block.frame.intersects(rect) { block.frame.fill() }
        }
        ruler.diffColors.added.withAlphaComponent(GitDiffColors.washAlpha).setFill()
        let glyphs = layout.glyphRange(forBoundingRect: rect.offsetBy(dx: 0, dy: -textContainerOrigin.y), in: textContainer)
        layout.enumerateLineFragments(forGlyphRange: glyphs) { row, _, _, range, _ in
            let line = layout.lineEndingScanner.lineNumber(at: layout.characterIndexForGlyph(at: range.location))
            if self.inlineChanges.values.contains(where: { $0.hunk.newLines.contains(line) }) {
                NSRect(x: rect.minX, y: self.textContainerOrigin.y + row.minY, width: rect.width, height: row.height).fill()
            }
        }
    }
}
