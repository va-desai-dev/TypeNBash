import AppKit

/// AppKit scrolls this document. TextKit grows the text view inside it as
/// lines are laid out, including horizontally when wrapping is disabled.
final class CodeCanvasView: NSView {
    let textView: EditorTextView
    let issues = EditorIssueOverlay(frame: .zero)
    var reservesIssueSpace = false {
        didSet { if oldValue != reservesIssueSpace { needsLayout = true } }
    }

    override var isFlipped: Bool { true }

    init(textView: EditorTextView) {
        self.textView = textView
        super.init(frame: .zero)
        textView.autoresizingMask = []
        textView.textContainer?.widthTracksTextView = false
        addSubview(textView)
        addSubview(issues)
        textView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(textFrameChanged),
                                               name: NSView.frameDidChangeNotification, object: textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setWrapping(_ wraps: Bool) {
        guard wraps != textView.wrapsLines, let container = textView.textContainer else { return }
        let anchor = textView.visibleRange?.location
        textView.isHorizontallyResizable = !wraps
        if !wraps { container.size = textView.infiniteSize }
        enclosingScrollView?.hasHorizontalScroller = !wraps
        fitViewport()
        textView.sizeToFit()
        if let anchor {
            textView.scrollRangeToVisible(NSRange(location: anchor, length: 0))
        }
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        super.viewWillMove(toSuperview: newSuperview)
        let center = NotificationCenter.default
        let clip = newSuperview as? NSClipView
        clip?.postsFrameChangedNotifications = true
        clip?.postsBoundsChangedNotifications = true
        for name in [NSView.frameDidChangeNotification, NSView.boundsDidChangeNotification] {
            if let superview { center.removeObserver(self, name: name, object: superview) }
            if let clip { center.addObserver(self, selector: #selector(viewportChanged), name: name, object: clip) }
        }
        needsLayout = true
    }

    // Magnification and ruler/accessory insets can change the usable area
    // without resizing the clip view. Ignore ordinary scrolling.
    @objc private func viewportChanged() {
        if viewportSize != textView.minSize { needsLayout = true }
        if textView.languageInfo != nil { textView.languageService?.cancelHover() }
        issues.followViewport()
    }

    private var viewportSize: NSSize {
        guard let clip = superview as? NSClipView else { return .zero }
        let insets = clip.contentInsets
        return NSSize(width: clip.bounds.width - insets.left - insets.right,
                      height: clip.bounds.height - insets.top - insets.bottom)
    }

    override func layout() {
        super.layout()
        fitViewport()
        issues.followViewport()
    }

    private func fitViewport() {
        let minimum = viewportSize
        let width = minimum.width, height = minimum.height
        guard width > 0, height > 0 else { return }
        let previous = textView.minSize
        // Set the line width independently of the view frame, as in a page
        // canvas. TextKit can reflow without scrolling to a different glyph.
        if textView.wrapsLines, let container = textView.textContainer {
            // Keep the compact issue icon clear of wrapped code. Receiving
            // diagnostics never changes the wrapping width.
            let lineWidth = max(1, width - 2 * textView.textContainerInset.width - (reservesIssueSpace ? 14 : 0))
            if container.size.width != lineWidth { container.size.width = lineWidth }
        }
        if previous != minimum { textView.minSize = minimum }
        var size = textView.frame.size
        if textView.wrapsLines || size.width <= previous.width || size.width < width { size.width = width }
        if size.height <= previous.height || size.height < height { size.height = height }
        if size != textView.frame.size { textView.setFrameSize(size) }
        if !textView.inlineChanges.isEmpty { textView.layoutInlineChanges() }
    }

    // Publish growth before the editor asks AppKit to reveal a new caret.
    @objc private func textFrameChanged() {
        if textView.frame.origin != .zero { textView.setFrameOrigin(.zero) }
        if frame.size != textView.frame.size { setFrameSize(textView.frame.size) }
        issues.followViewport()
    }
}
