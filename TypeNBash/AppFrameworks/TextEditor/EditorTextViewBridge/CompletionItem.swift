//
//  CompletionItem.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 12/29/26.
//


import AppKit
import StringUtils
import SyntaxFormat

nonisolated struct CompletionItem: Sendable {
    let label: String          // e.g., "print(_:separator:terminator:)"
    let insertText: String     // e.g., "print()"
    let detail: String?        // e.g., "Swift.print"
    let symbolName: String
    var edit: LSPRange?
}

@MainActor
final class CompletionOverlay: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let panel: NSPanel
    private let tableView = NSTableView()
    private(set) var filteredItems: [CompletionItem] = []
    private var replacementRange = NSRange(location: 0, length: 0)
    private weak var targetTextView: NSTextView?

    /// Dismissal hooks, installed only while the panel is on screen.
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?
    private var windowResignObserver: NSObjectProtocol?

    var isVisible: Bool { panel.isVisible }

    /// Whether the user has explicitly picked a row (arrow keys or mouse).
    /// Suggestions start unselected so Return keeps meaning "newline" until then.
    var hasSelection: Bool { tableView.selectedRow >= 0 }

    override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()
        setupUI()
    }

    private func setupUI() {
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear

        let blur = NSVisualEffectView(frame: panel.contentView!.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .popover
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 8
        blur.layer?.masksToBounds = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Item"))
        column.width = 330
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 24
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(acceptSelected)

        let scroll = NSScrollView(frame: blur.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.documentView = tableView

        blur.addSubview(scroll)
        panel.contentView?.addSubview(blur)
    }

    func show(items: [CompletionItem], range: NSRange, in textView: NSTextView) {
        // Results arrive asynchronously; drop them if the caret has moved on
        // (e.g. the user already pressed Return), so a late popup can't hijack the next key.
        let caret = textView.selectedRange()
        guard caret.length == 0,
              caret.location == range.upperBound,
              range.upperBound <= (textView.string as NSString).length else {
            hide()
            return
        }

        self.filteredItems = items
        self.replacementRange = range
        self.targetTextView = textView
        tableView.reloadData()
        tableView.deselectAll(nil)
        if !items.isEmpty { tableView.scrollRowToVisible(0) }

        guard !filteredItems.isEmpty, let window = textView.window else {
            hide()
            return
        }

        let screenRect = textView.firstRect(forCharacterRange: range, actualRange: nil)
        let panelHeight = min(CGFloat(filteredItems.count) * 24 + 8, 220)
        panel.setFrame(
            NSRect(x: screenRect.minX, y: screenRect.minY - panelHeight - 4, width: 340, height: panelHeight),
            display: true
        )
        panel.orderFront(nil)
        installDismissalMonitors(for: window)
    }

    /// Closes the panel when the user clicks or scrolls anywhere outside it, or the editor
    /// window loses focus. Events are passed through untouched, so the click that dismisses
    /// the list still moves the caret / the scroll still scrolls.
    private func installDismissalMonitors(for window: NSWindow) {
        if localEventMonitor == nil {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.isVisible else { return }
                    if event.window !== self.panel {
                        self.hide()
                    }
                }
                return event
            }
        }
        if globalEventMonitor == nil {
            // Clicks in other apps never reach the local monitor.
            globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        }
        if windowResignObserver == nil {
            windowResignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        }
    }

    private func removeDismissalMonitors() {
        if let localEventMonitor { NSEvent.removeMonitor(localEventMonitor) }
        if let globalEventMonitor { NSEvent.removeMonitor(globalEventMonitor) }
        if let windowResignObserver { NotificationCenter.default.removeObserver(windowResignObserver) }
        localEventMonitor = nil
        globalEventMonitor = nil
        windowResignObserver = nil
    }

    func hide() {
        panel.orderOut(nil)
        removeDismissalMonitors()
    }

    func moveSelection(delta: Int) {
        guard !filteredItems.isEmpty else { return }
        let next = max(0, min(filteredItems.count - 1, tableView.selectedRow + delta))
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }

    /// Inserts the explicitly selected suggestion.
    /// - Returns: `false` when nothing is selected, so the caller can handle the key normally.
    @discardableResult
    @objc func acceptSelected() -> Bool {
        let row = tableView.selectedRow
        guard isVisible, row >= 0, row < filteredItems.count, let tv = targetTextView else { return false }
        let item = filteredItems[row]

        guard tv.selectedRange() == NSRange(location: replacementRange.upperBound, length: 0),
              !tv.hasMarkedText() else { hide(); return false }
        var range = replacementRange
        if let span = item.edit {
            guard let scanner = (tv.layoutManager as? LayoutManager)?.lineEndingScanner,
                  let edit = scanner.range(span), edit.location <= replacementRange.upperBound,
                  edit.upperBound >= replacementRange.upperBound else { hide(); return false }
            range = edit
        }
        hide()
        tv.insertText(item.insertText, replacementRange: range)
        return true
    }

    // MARK: - NSTableViewDataSource & Delegate
    func numberOfRows(in tableView: NSTableView) -> Int { filteredItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = filteredItems[row]
        let cell = NSTableCellView()
        cell.toolTip = item.detail
        let icon = NSImageView(image: NSImage(systemSymbolName: item.symbolName, accessibilityDescription: nil) ?? NSImage())
        icon.frame = NSRect(x: 8, y: 4, width: 16, height: 16)
        icon.contentTintColor = .controlAccentColor

        let text = NSTextField(labelWithString: item.label)
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.frame = NSRect(x: 30, y: 3, width: 295, height: 18)

        cell.addSubview(icon)
        cell.addSubview(text)
        return cell
    }
}

extension EditorTextView {
    /// Bound the offline fallback to nearby identifiers even for very large documents.
    override func completions(forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        let source = string as NSString
        guard !range.isEmpty, range.upperBound <= source.length else { return nil }
        let prefix = source.substring(with: range)
        let neighborhood = NSRange(max(0, range.location - 8192)..<min(source.length, range.upperBound + 8192))
        let tokens = source.substring(with: neighborhood).split { !$0.isLetter && !$0.isNumber && $0 != "_" }
        return Set(tokens.map(String.init)).union(syntaxCompletionWords.map(\.text))
            .filter { $0 != prefix && $0.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil }
            .sorted().prefix(40).map { $0 }
    }

    func hideLanguageInfo() {
        languageInfo?.removeFromSuperview()
        languageInfo = nil
    }

    func showLanguageInfo(_ message: String, at offset: Int) {
        guard window?.isKeyWindow == true, offset < (string as NSString).length,
              let rect = boundingRect(for: NSRange(location: offset, length: 1)),
              visibleRect.intersects(rect) else { return }
        hideLanguageInfo()
        guard let canvas = superview as? CodeCanvasView else { return }
        let label = EditorAnnotationLabel(wrappingLabelWithString: String(message.prefix(1800)))
        label.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        label.preferredMaxLayoutWidth = max(1, min(460, visibleRect.width - 24))
        label.maximumNumberOfLines = 16
        label.lineBreakMode = .byTruncatingTail
        label.isSelectable = false
        label.wantsLayer = true
        label.layer?.cornerRadius = 6
        label.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        label.layer?.borderColor = NSColor.separatorColor.cgColor
        label.layer?.borderWidth = 1
        let size = label.fittingSize
        let area = canvas.visibleRect.insetBy(dx: 6, dy: 4)
        let width = min(size.width + 20, area.width)
        let height = min(size.height + 16, area.height)
        let x = min(max(area.minX, rect.minX), area.maxX - width)
        let y = rect.maxY + height + 3 <= area.maxY ? rect.maxY + 3 : max(area.minY, rect.minY - height - 3)
        label.frame = NSRect(x: x, y: y, width: width, height: height)
        languageInfo = label
        canvas.addSubview(label)
    }
}
