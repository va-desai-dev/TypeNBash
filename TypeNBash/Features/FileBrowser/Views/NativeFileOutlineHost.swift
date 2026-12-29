//
//  NativeFileOutlineHost.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 12/28/26.
//


import AppKit
import SwiftUI

/// Keep the outline and both bars in one AppKit inset calculation, as in ProjectSplitView.
struct NativeFileOutlineHost<Content: View, TopBar: View, BottomBar: View>: NSViewControllerRepresentable {
    @ViewBuilder let content: Content
    @ViewBuilder let topBar: TopBar
    @ViewBuilder let bottomBar: BottomBar

    func makeNSViewController(context: Context) -> Controller {
        Controller(content: content, topBar: topBar, bottomBar: bottomBar)
    }

    func updateNSViewController(_ controller: Controller, context: Context) {
        controller.content.rootView = content
        controller.top.rootView = topBar
        controller.bottom.rootView = bottomBar
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: Controller, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class Controller: NSSplitViewController {
        let content: NSHostingController<Content>
        let top: NSHostingView<TopBar>
        let bottom: NSHostingView<BottomBar>

        init(content: Content, topBar: TopBar, bottomBar: BottomBar) {
            self.content = NSHostingController(rootView: content)
            top = NSHostingView(rootView: topBar)
            bottom = NSHostingView(rootView: bottomBar)
            super.init(nibName: nil, bundle: nil)

            self.content.sizingOptions = []
            let item = NSSplitViewItem(viewController: self.content)
            addSplitViewItem(item)
            item.addTopAlignedAccessoryViewController(accessory(top))
            item.addBottomAlignedAccessoryViewController(accessory(bottom))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        private func accessory<Bar: View>(_ bar: NSHostingView<Bar>) -> NSSplitViewItemAccessoryViewController {
            bar.sizingOptions = [.intrinsicContentSize]
            let accessory = NSSplitViewItemAccessoryViewController()
            accessory.automaticallyAppliesContentInsets = false
            accessory.view = bar
            if #available(macOS 26.1, *) {
                accessory.preferredScrollEdgeEffectStyle = .soft
            }
            return accessory
        }
    }
}
