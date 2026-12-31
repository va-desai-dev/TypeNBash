import AppKit
import LineEnding

/// Read-only labels never take the insertion point or handle lookup gestures.
final class EditorAnnotationLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        cell?.draw(withFrame: bounds.insetBy(dx: 10, dy: 8), in: self)
    }
}

/// A sibling of the text view. Only the visible issue controls take part in
/// hit testing. Neither the markers nor their details change TextKit geometry.
final class EditorIssueOverlay: NSView {
    override var isFlipped: Bool { true }
    private var byLine: [Int: [EditorDiagnostic]] = [:]
    private var buttons: [Int: IssueButton] = [:]
    private(set) var expandedLine: Int?
    private let details = NSScrollView()
    var onGenerateFix: ((_ line: Int, _ issues: [EditorDiagnostic]) -> Void)?


    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    func hasIssues(on line: Int) -> Bool { byLine[line] != nil }

    func update(_ diagnostics: [EditorDiagnostic]) {
        collapse()
        buttons.values.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        byLine = Dictionary(grouping: diagnostics, by: \.line)
        followViewport()
    }

    func followViewport() {
        guard !byLine.isEmpty, let canvas = superview, let clip = canvas.superview as? NSClipView else { return }
        let inset = clip.contentInsets
        let bounds = clip.bounds
        let viewport = NSRect(x: bounds.minX + inset.left, y: bounds.minY + inset.top,
                              width: bounds.width - inset.left - inset.right,
                              height: bounds.height - inset.top - inset.bottom)
        let area = canvas.convert(viewport, from: clip).intersection(canvas.bounds)
        guard !area.isEmpty else { isHidden = true; return }
        isHidden = false
        if frame != area { frame = area }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !byLine.isEmpty, let editor = (superview as? CodeCanvasView)?.textView,
              let layout = editor.layoutManager as? LayoutManager, let container = editor.textContainer else { return }
        let origin = editor.textContainerOrigin
        let area = editor.convert(bounds, from: self).offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
        let scanner = layout.lineEndingScanner
        var visible = Set<Int>()

        func place(line: Int, characters: NSRange, row: NSRect, used: NSRect) {
            guard let issues = byLine[line], let first = issues.first, !visible.contains(line),
                  row.intersects(area), row.height > 0,
                  characters.contains(first.range.location) ||
                    (first.range.location == scanner.length && characters.upperBound == scanner.length &&
                     (characters.length == 0 || layout.extraLineFragmentRect.isEmpty)),
                  !layout.foldedRanges.contains(where: { ($0.location...$0.upperBound).contains(first.range.location) })
            else { return }

            visible.insert(line)
            let button: IssueButton
            if let current = buttons[line] {
                button = current
            } else {
                button = IssueButton(issues: issues)
                button.tag = line
                button.target = self
                button.action = #selector(toggle(_:))
                buttons[line] = button
                addSubview(button, positioned: .below, relativeTo: nil)
            }
            let right = bounds.maxX - 3
            let room = min(bounds.width * 0.48, right - (used.maxX - area.minX) - 8)
            let width = room < 78 ? 18 : min(360, room, button.summaryWidth)
            let height = min(row.height - 1, 20)
            button.frame = NSRect(x: right - width, y: row.midY - area.minY - height / 2, width: width, height: height)
        }

        layout.enumerateLineFragments(forGlyphRange: glyphs) { row, used, _, glyphRange, _ in
            let chars = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            place(line: scanner.lineNumber(at: chars.location) - 1, characters: chars, row: row, used: used)
        }
        if !layout.extraLineFragmentRect.isEmpty {
            place(line: scanner.lineEndings.count, characters: NSRange(location: scanner.length, length: 0),
                  row: layout.extraLineFragmentRect, used: layout.extraLineFragmentUsedRect)
        }
        for (line, button) in buttons where !visible.contains(line) {
            button.removeFromSuperview()
            buttons[line] = nil
        }
        if let expandedLine {
            guard let button = buttons[expandedLine] else { collapse(); return }
            positionDetails(nextTo: button)
        }
    }

    @objc private func handleGenerateFix() {
        guard let line = expandedLine, let issues = byLine[line] else { return }
        collapse()
        onGenerateFix?(line, issues)
    }


    @objc private func toggle(_ button: IssueButton) {
        let line = button.tag
        let closing = expandedLine == line
        collapse()
        guard !closing, let issues = byLine[line] else { return }
        (superview as? CodeCanvasView)?.textView.languageService?.dismiss()
        expandedLine = line
        button.setExpanded(true)

        let content = NSMutableAttributedString()
        for issue in issues {
            if content.length > 0 { content.append(NSAttributedString(string: "\n\n")) }
            content.append(NSAttributedString(string: issue.kind + "  ", attributes: [
                .foregroundColor: issue.color, .font: NSFont.systemFont(ofSize: 12, weight: .semibold)
            ]))
            content.append(NSAttributedString(string: issue.message, attributes: [
                .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 12)
            ]))
        }
        let label = EditorAnnotationLabel(wrappingLabelWithString: "")
        label.attributedStringValue = content
        label.isSelectable = false

        details.viewWithTag(999)?.removeFromSuperview()
        #if RUN
        let fixButton = NSButton(title: "Generate Fix", target: self, action: #selector(handleGenerateFix))
        fixButton.tag = 999
        fixButton.bezelStyle = .rounded
        fixButton.controlSize = .small
        fixButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        if let sparkle = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Generate Fix") {
            fixButton.image = sparkle
            fixButton.imagePosition = .imageLeading
        }
        #endif

        details.documentView = label
        details.hasVerticalScroller = true
        details.autohidesScrollers = true
        details.backgroundColor = .controlBackgroundColor
        details.wantsLayer = true
        details.layer?.cornerRadius = 7
        details.layer?.borderWidth = 1
        details.layer?.borderColor = issues.first?.color.withAlphaComponent(0.55).cgColor
        #if RUN
        details.addSubview(fixButton)
        #endif
        addSubview(details)
        positionDetails(nextTo: button)
        label.scroll(.zero)
    }

    private func positionDetails(nextTo button: IssueButton) {
        guard let label = details.documentView as? NSTextField else { return }
        let width = min(420, max(1, bounds.width - 12), max(button.frame.width, 280))
        let available = max(1, width - 24)
        if label.preferredMaxLayoutWidth != available {
            label.preferredMaxLayoutWidth = available
            let size = NSSize(width: available, height: .greatestFiniteMagnitude)
            let text = label.attributedStringValue.boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading])
            label.frame.size = NSSize(width: width, height: ceil(text.height) + 46) // 16 original padding + 30 for button
        }
        let above = button.frame.minY - 4
        let below = bounds.maxY - button.frame.maxY - 4
        let height = min(label.frame.height, max(above, below, 1))
        let y = below >= height ? button.frame.maxY + 2 : button.frame.minY - height - 2
        details.frame = NSRect(x: button.frame.maxX - width, y: y, width: width, height: height)
        // Place right after `details.frame = ...` at the bottom of `positionDetails(nextTo:)`
        if let fixButton = details.viewWithTag(999) as? NSButton {
            fixButton.sizeToFit()
            fixButton.frame = NSRect(
                x: details.bounds.width - fixButton.frame.width - 10,
                y: details.bounds.height - fixButton.frame.height - 8,
                width: fixButton.frame.width,
                height: fixButton.frame.height
            )
        }

    }

    func collapse() {
        guard let line = expandedLine else { return }
        buttons[line]?.setExpanded(false)
        expandedLine = nil
        details.removeFromSuperview()
        details.documentView = nil
    }
}

private final class IssueButton: NSButton {
    let summaryWidth: CGFloat
    private let tint: NSColor
    private let summary: String
    private let heading: String

    init(issues: [EditorDiagnostic]) {
        let first = issues[0]
        tint = first.color
        heading = (issues.count > 1 ? "\(issues.count) issues" : first.kind) + "  ·  Line \(first.line + 1)"
        summary = (issues.count > 1 ? "\(issues.count)  " : "") + (first.message.split(whereSeparator: \.isNewline).first.map(String.init) ?? first.kind)
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        summaryWidth = max(114, ceil((summary as NSString)
            .size(withAttributes: [.font: font]).width) + 31)
        super.init(frame: .zero)
        isBordered = false
        self.font = font
        title = summary
        alignment = .left
        lineBreakMode = .byTruncatingTail
        contentTintColor = tint
        let symbol = first.severity == 1 ? "xmark.octagon.fill" : first.severity == 2 ? "exclamationmark.triangle.fill" : "info.circle.fill"
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        imagePosition = .imageLeading
        setAccessibilityLabel("Line \(first.line + 1), \(first.kind), \(summary)")
        setAccessibilityExpanded(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setExpanded(_ expanded: Bool) {
        state = expanded ? .on : .off
        title = expanded ? heading : summary
        setAccessibilityExpanded(expanded)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        let position: NSControl.ImagePosition = size.width <= 18 ? .imageOnly : .imageLeading
        if imagePosition != position { imagePosition = position }
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4)
        NSColor.controlBackgroundColor.setFill()
        background.fill()
        tint.withAlphaComponent(state == .on || isHighlighted ? 0.26 : 0.13).setFill()
        background.fill()
        cell?.draw(withFrame: bounds.insetBy(dx: imagePosition == .imageOnly ? 0 : 5, dy: 0), in: self)
    }
}
