//
//  BrowserView.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 10/5/26.
//

import SwiftUI
import WebKit
import Foundation

struct BrowserView: View {
    @State private var model: BrowserModel
    @State private var addressSelection: TextSelection?
    /// Spans the header and the page, so it lives here rather than in either.
    @FocusState private var focus: BrowserFocusTarget?
    @State private var theme = AppTheme.shared

    private var activeTab: BrowserTab? { model.activeTab }

    init(model: BrowserModel? = nil) {
        _model = State(initialValue: model ?? BrowserModel())
    }

    var body: some View {
        content
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .background(theme.windowBackground)
        .onChange(of: model.activeTabID) {
            addressSelection = nil
            let target: BrowserFocusTarget = activeTab?.addressText.isEmpty == true ? .address : .page
            activeTab?.isEditingAddress = target == .address
            focus = target
        }
        .onChange(of: activeTab?.page.url) { activeTab?.syncAddress() }
        .onChange(of: focus) { _, target in
            let wasEditing = activeTab?.isEditingAddress == true
            activeTab?.isEditingAddress = target == .address
            if wasEditing && target != .address { activeTab?.syncAddress() }
        }
    }

    // MARK: - Header

    private var loadingProgress: Double? {
        guard let page = activeTab?.page, page.isLoading else { return nil }
        return page.estimatedProgress
    }

    private var header: some View {
        PaneBar(progress: loadingProgress, isTransperent: true) {
            Group {
                BrowserHistoryMenu(direction: .back, page: activeTab?.page, onSelect: navigate(to:))
                BrowserHistoryMenu(direction: .forward, page: activeTab?.page, onSelect: navigate(to:))
                BrowserReloadButton(page: activeTab?.page)
                BrowserAddressField(
                    tab: activeTab,
                    focus: $focus,
                    selection: $addressSelection,
                    onSubmit: submitAddress,
                    onCancel: cancelAddressEdit,
                    onFocusRequest: focusAddress
                )
                PaneBarButton("house", help: "Home") { navigate(to: BrowserModel.homeURL) }
                PaneBarButton("arrow.up.forward.app", help: "Open in Default Browser") {
                    model.openInDefaultBrowser()
                }
                .disabled(activeTab?.page.url?.scheme?.hasPrefix("http") != true)
            }
            .disabled(activeTab == nil)
        } accessory: {
            PaneBar(isTransparent: true) {
                BrowserTabStrip(model: model, onNewTab: addNewTab)
            }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let tab = activeTab {
            GeometryReader { geometry in
                BrowserPage(topInset: geometry.safeAreaInsets.top) {
                    WebView(tab.page)
                        .webViewBackForwardNavigationGestures(.enabled)
                        .webViewMagnificationGestures(.enabled)
                        .webViewLinkPreviews(.enabled)
                        .webViewElementFullscreenBehavior(.enabled)
                        .focused($focus, equals: .page)
                }
                .ignoresSafeArea(.container, edges: .top)
                .id(tab.id)
            }
            .background(AppTheme.shared.card.ignoresSafeArea(edges: .top))
        } else {
            ScrollView {
                ContentUnavailableView {
                    Label("No Open Tabs", systemImage: "globe")
                } actions: {
                    Button("New Tab", action: addNewTab)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .background(AppTheme.shared.card.ignoresSafeArea())
            }
        }
    }

    // MARK: - Actions

    private func addNewTab() {
        model.open(URLRequest(url: BrowserModel.homeURL))
        focusAddress()
    }

    private func focusAddress() {
        guard let tab = activeTab else { return }
        tab.isEditingAddress = true
        focus = .address
        // Select only the address field, never the web page's first responder.
        addressSelection = TextSelection(range: tab.addressText.startIndex..<tab.addressText.endIndex)
    }

    private func cancelAddressEdit() {
        activeTab?.isEditingAddress = false
        activeTab?.syncAddress()
        addressSelection = nil
        focus = .page
    }

    private func submitAddress() {
        guard let tab = activeTab, let url = BrowserModel.resolve(tab.addressText) else { return }
        tab.isEditingAddress = false
        addressSelection = nil
        focus = .page
        tab.load(URLRequest(url: url))
    }

    private func navigate(to url: URL) {
        activeTab?.isEditingAddress = false
        focus = .page
        activeTab?.load(URLRequest(url: url))
    }

    private func navigate(to item: WebPage.BackForwardList.Item) {
        activeTab?.isEditingAddress = false
        focus = .page
        activeTab?.page.load(item)
    }
}

/// WebKit accounts for the window toolbar automatically, but the address and
/// tab bars also obscure the page. Keep WebPage in charge of scrolling.
private struct BrowserPage<Content: View>: NSViewRepresentable {
    let topInset: CGFloat
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> Host {
        let host = Host(rootView: content)
        host.safeAreaRegions = []
        host.sizingOptions = []
        return host
    }

    func updateNSView(_ host: Host, context: Context) {
        host.rootView = content
        host.topInset = topInset
        host.needsLayout = true
    }

    final class Host: NSHostingView<Content> {
        var topInset: CGFloat = 0

        override func layout() {
            super.layout()
            applyWebContentInset(top: topInset)
        }
    }
}

extension NSView {
    /// WebKit reserves the title bar automatically. Include any pane controls
    /// covering the page, including when Quick Look hosts the web view.
    @discardableResult
    func applyWebContentInset(top: CGFloat) -> Bool {
        func webView(in view: NSView) -> WKWebView? {
            if let webView = view as? WKWebView { return webView }
            for child in view.subviews {
                if let webView = webView(in: child) { return webView }
            }
            return nil
        }

        guard let webView = webView(in: self), webView.bounds.height > 0 else { return false }
        let inset = min(webView.bounds.height, max(0, top))
        if webView.obscuredContentInsets.top != inset {
            webView.obscuredContentInsets.top = inset
        }
        return true
    }
}
