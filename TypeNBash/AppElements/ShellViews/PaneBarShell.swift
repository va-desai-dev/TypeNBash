//
//  PaneBar.swift
//  TypeNBash
//
//  The chrome shared by every pane header and footer. It owns sizing, padding,
//  background and the hairline toward the content; it knows nothing about what
//  sits inside it. Callers wire the items in directly, so a bar never has to
//  branch on what kind of pane it is attached to.
//

import SwiftUI

struct PaneBar<Content: View, Accessory: View>: View {
    /// Row height every bar shares, so headers line up across split panes.
    static var rowHeight: CGFloat { 34 }
    /// Which side of the content the bar sits on; the divider faces the content.
    let edge: VerticalEdge
    let spacing: CGFloat?
    let vspacing: CGFloat?
    let showsDivider: Bool
    let isTransparent: Bool
    var background: BackgroundFill = .main
    let alignment: HorizontalAlignment
    /// Drawn along the divider while non-nil; 0...1.
    let progress: Double?
    let content: Content
    /// Secondary bars stacked under a header, such as a find bar or tab strip.
    /// Each one draws its own trailing divider.
    let accessory: Accessory

    enum BackgroundFill {
        case sidepane, main
    }

    init(
        edge: VerticalEdge = .top,
        spacing: CGFloat? = 8,
        vspacing: CGFloat? = 0,
        showsDivider: Bool = true,
        progress: Double? = nil,
        isTransperent: Bool = false,
        background: BackgroundFill = .main,
        alignment: HorizontalAlignment = .leading,
        @ViewBuilder content: () -> Content,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.edge = edge
        self.spacing = spacing
        self.vspacing = vspacing
        self.showsDivider = showsDivider
        self.isTransparent = isTransperent
        self.background = background
        self.alignment = alignment
        self.progress = progress
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: alignment, spacing: vspacing) {
            if edge == .bottom && showsDivider {
                Divider().opacity(0.5)
            }
            HStack(alignment: .center, spacing: spacing) {
                content
            }
            .padding(.horizontal, 10)
            .frame(
                maxWidth: .infinity,
                minHeight: Self.rowHeight,
                alignment: .init(horizontal: alignment, vertical: .center)
            )
            .overlay(alignment: .bottom) {
                progressLine
            }
            if edge == .top && showsDivider {
                Divider().opacity(0.5)
            }
            accessory
        }
        .background(isTransparent ? Color.clear : backgroundFill(background))
    }

    private func backgroundFill(_ backgroundFill: BackgroundFill) -> Color {
        switch backgroundFill {
            case .sidepane: return AppTheme.shared.sidePaneBackground
            case .main: return AppTheme.shared.card
        }
    }

    @ViewBuilder
    private var progressLine: some View {
        if let progress {
            GeometryReader { proxy in
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: proxy.size.width * max(0.05, progress))
                    .animation(.easeOut(duration: 0.2), value: progress)
            }
            .frame(height: 2)
            .offset(y: 1)
        }
    }
}

extension PaneBar where Accessory == EmptyView {
    init(
        edge: VerticalEdge = .top,
        spacing: CGFloat? = 8,
        vspacing: CGFloat? = 0,
        showsDivider: Bool = true,
        isTransparent: Bool = false,
        background: BackgroundFill = .main,
        alignment: HorizontalAlignment = .leading,
        progress: Double? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(edge: edge,
                  spacing: spacing,
                  vspacing: vspacing,
                  showsDivider: showsDivider,
                  progress: progress,
                  isTransperent: isTransparent,
                  background: background,
                  alignment: alignment,
                  content: content) { EmptyView() }
    }
}

extension View {
    /// Stacks a bar above or below the pane, the way the CSV grid frames its
    /// header — not `safeAreaInset`, which floats the bar *over* the content.
    /// SwiftUI stretches scroll views (`List`, an editor's `NSScrollView`)
    /// under an inset so they can scroll beneath it, and with the gradient on
    /// `paneBackground` is clear, so the rows showed straight through the bar.
    /// Stacked, nothing is ever under the bar and a clear fill reads as solid.
    func paneBar<Bar: View>(_ edge: VerticalEdge, @ViewBuilder bar: () -> Bar) -> some View {
        VStack(spacing: 0) {
            if edge == .top { bar() }
            self.frame(maxHeight: .infinity)
            if edge == .bottom { bar() }
        }
    }
}



/// A borderless icon button sized for a `PaneBar` row.
struct PaneBarButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void

    init(_ systemImage: String, help: String, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}
