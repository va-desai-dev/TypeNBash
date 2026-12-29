import SwiftUI

/// AppKit owns divider geometry; SwiftUI only supplies each pane's content.
struct ProjectSplitView<Editor: View, Header: View, Footer: View, Console: View>: NSViewControllerRepresentable {
    @Binding var hideConsole: Bool
    @ViewBuilder let editor: Editor
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer
    @ViewBuilder let console: Console

    func makeNSViewController(context: Context) -> Controller {
        Controller(editor: editor, header: header, footer: footer, console: console)
    }

    func updateNSViewController(_ controller: Controller, context: Context) {
        controller.editor.rootView = editor
        controller.header.rootView = header
        controller.console.rootView = console
        controller.footerSplit.updateFooter(footer)
        controller.onConsoleHiddenChange = { [binding = $hideConsole] hidden in
            if binding.wrappedValue != hidden { binding.wrappedValue = hidden }
        }
        controller.setConsoleHidden(hideConsole)
    }

    /// Always take the space SwiftUI offers. Left to the default, SwiftUI sizes
    /// this view from the split's Auto Layout fitting size, and a divider drag
    /// with the console collapsed shrinks that to editor + divider — so the
    /// whole split squeezed toward the centre of its column mid-drag.
    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: Controller, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }


    final class Controller: NSSplitViewController {
        let editor: NSHostingController<Editor>
        let header: NSHostingView<Header>
        let console: NSHostingController<Console>
        let footerSplit: FooterSplitView<Footer>
        private var collapseObservation: NSKeyValueObservation?
        var onConsoleHiddenChange: ((Bool) -> Void)?

        init(editor: Editor, header: Header, footer: Footer, console: Console) {
            footerSplit = FooterSplitView(footer: footer)
            self.editor = NSHostingController(rootView: editor)
            self.header = NSHostingView(rootView: header)
            self.console = NSHostingController(rootView: console)
            super.init(nibName: nil, bundle: nil)
            // Pane contents must not propose a new split size when a file changes.
            self.editor.sizingOptions = []
            self.console.sizingOptions = []
            splitView = footerSplit
            splitView.isVertical = false
            splitView.dividerStyle = .paneSplitter
            let editorItem = NSSplitViewItem(viewController: self.editor)
            editorItem.minimumThickness = 0
            let consoleItem = NSSplitViewItem(viewController: self.console)
            // Let the editor absorb window resizes. A positive minimum lets
            // AppKit collapse a dragged pane instead of leaving it at zero.
            consoleItem.minimumThickness = 36
            consoleItem.canCollapse = true
            consoleItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
            consoleItem.holdingPriority = .init(rawValue: 260)
            addSplitViewItem(editorItem)
            addSplitViewItem(consoleItem)
            // The accessory participates in AppKit's toolbar and scroll insets.
            // Its intrinsic height follows Find/Replace and collapses for other previews.
            self.header.sizingOptions = [.intrinsicContentSize]
            let accessory = NSSplitViewItemAccessoryViewController()
            accessory.automaticallyAppliesContentInsets = false
            accessory.view = self.header
            editorItem.addTopAlignedAccessoryViewController(accessory)

            // The shell needs a usable initial size even when launched collapsed.
            // AppKit owns all subsequent sizing and divider restoration.
            self.console.view.setFrameSize(NSSize(width: CanvasColumns.contentMinimum, height: 260))
            collapseObservation = consoleItem.observe(\.isCollapsed, options: [.new]) { [weak self] item, _ in
                MainActor.assumeIsolated {
                    self?.footerSplit.updateConsoleButton(hidden: item.isCollapsed)
                    self?.onConsoleHiddenChange?(item.isCollapsed)
                }
            }
            footerSplit.onToggleConsole = { [weak consoleItem] in
                consoleItem?.isCollapsed.toggle()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect,
                                forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
            NSRect(x: drawnRect.minX, y: drawnRect.minY,
                   width: max(0, drawnRect.width - FooterSplitView<Footer>.controlsWidth),
                   height: drawnRect.height)
        }

        func setConsoleHidden(_ hidden: Bool) {
            let item = splitViewItems[1]
            if item.isCollapsed != hidden { item.isCollapsed = hidden }
        }

        override func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
            false
        }
    }
}

/// Status content lives inside the divider gap, never as a third split pane.
final class FooterSplitView<Footer: View>: NSSplitView {
    private let footer: DividerContentView<Footer>
    private var footerHeight: CGFloat = 0
    static var controlsWidth: CGFloat { 36 }
    private let consoleButton = NSButton()
    var onToggleConsole: (() -> Void)?

    init(footer: Footer) {
        self.footer = DividerContentView(rootView: footer)
        super.init(frame: .zero)
        arrangesAllSubviews = false
        addSubview(self.footer)
        consoleButton.setButtonType(.pushOnPushOff)
        consoleButton.isBordered = false
        consoleButton.image = NSImage(systemSymbolName: "inset.filled.bottomthird.square", accessibilityDescription: nil)
        consoleButton.imagePosition = .imageOnly
        consoleButton.target = self
        consoleButton.action = #selector(toggleConsole)
        consoleButton.identifier = NSUserInterfaceItemIdentifier("project.console.toggle")
        addSubview(consoleButton)
        updateConsoleButton(hidden: false)
        updateFooter(footer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var dividerThickness: CGFloat { footerHeight + 2 }

    func updateFooter(_ content: Footer) {
        footer.rootView = content
        let height = ceil(footer.fittingSize.height)
        if footerHeight != height {
            footerHeight = height
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        guard let upper = arrangedSubviews.first, arrangedSubviews.count == 2 else { return }
        footer.frame = NSRect(x: bounds.minX, y: upper.frame.maxY + 1,
                              width: max(0, bounds.width - Self.controlsWidth), height: footerHeight)
        consoleButton.frame = NSRect(x: bounds.maxX - Self.controlsWidth + 4,
                                     y: upper.frame.maxY + 1, width: Self.controlsWidth - 8,
                                     height: footerHeight)
    }

    func updateConsoleButton(hidden: Bool) {
        consoleButton.state = hidden ? .off : .on
        consoleButton.toolTip = hidden ? "Show Console" : "Hide Console"
        consoleButton.setAccessibilityLabel(consoleButton.toolTip)
    }

    @objc private func toggleConsole() {
        onToggleConsole?()
    }

    /// The footer and the button sit in the divider gap as non-arranged subviews,
    /// and `NSSplitView` hit-tests only its arranged panes — a point in the gap
    /// is the divider as far as it is concerned. So both are offered the point
    /// first; the footer declines anything that is not one of its own controls.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        if consoleButton.frame.contains(localPoint) { return consoleButton }
        if footer.frame.contains(localPoint), let control = footer.hitTest(localPoint) { return control }
        return super.hitTest(point)
    }

    override func drawDivider(in rect: NSRect) {
        NSColor(AppTheme.shared.paneBackground).setFill()
        rect.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1).fill()
        NSRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()
    }
}

/// Footer status labels remain accessible, while pointer events reach the native divider.
///
/// Passive content is why: SwiftUI draws a label without any AppKit view of its
/// own, so a hit that lands on this hosting view *is* the footer's background
/// and belongs to the divider. A control is the other case — a text field or a
/// stepper backs onto a real view in this subtree — and handing that hit to the
/// divider is what made the control unclickable. So the pass-through is now
/// "nothing of mine was hit" rather than "never".
private final class DividerContentView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        return target === self ? nil : target
    }
}

/// Column floors, shared by the split items and the window's minimum size.
private enum CanvasColumns {
    static let sidebarMinimum: CGFloat = 250
    static let contentMinimum: CGFloat = 400
    static let inspectorMinimum: CGFloat = 260
    static let minimumHeight: CGFloat = 560
}
