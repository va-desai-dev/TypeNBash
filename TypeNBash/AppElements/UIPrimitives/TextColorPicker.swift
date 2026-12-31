//
//  TextColorPicker.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 12/29/26.
//


import SwiftUI
import AppKit
import Observation


struct TextColorPicker: View {
    @Binding var selectedColor: NSColor
    var supportsClear: Bool = false
    let labelStyle: LabelShape
    var selectedMultiple: Bool = false

    enum LabelShape: String, CaseIterable, Identifiable, Sendable {
        case circle, capsule, char
        var id: String { self.rawValue }
    }

    @State private var isPopoverPresented = false
    @State private var panelCoordinator = ColorPanelCoordinator()

    // Curated 6x4 word-processor palette
    // 8 Spectrum Rows (Red -> Neutral) x 5 Brightness Columns (Left: Lightest -> Right: Darkest)
    private let paletteRows: [[NSColor]] = [
        // Row 1: Red
        [
            NSColor(srgbRed: 0.996, green: 0.886, blue: 0.886, alpha: 1.0), // Tint
            NSColor(srgbRed: 0.988, green: 0.647, blue: 0.647, alpha: 1.0), // Pastel
            NSColor(srgbRed: 0.937, green: 0.267, blue: 0.267, alpha: 1.0), // Core
            NSColor(srgbRed: 0.725, green: 0.110, blue: 0.110, alpha: 1.0), // Rich Shade
            NSColor(srgbRed: 0.271, green: 0.039, blue: 0.039, alpha: 1.0)  // Deep Ink
        ],
        // Row 2: Orange
        [
            NSColor(srgbRed: 1.000, green: 0.929, blue: 0.835, alpha: 1.0),
            NSColor(srgbRed: 0.992, green: 0.729, blue: 0.455, alpha: 1.0),
            NSColor(srgbRed: 0.976, green: 0.451, blue: 0.086, alpha: 1.0),
            NSColor(srgbRed: 0.761, green: 0.255, blue: 0.047, alpha: 1.0),
            NSColor(srgbRed: 0.263, green: 0.078, blue: 0.027, alpha: 1.0)
        ],
        // Row 3: Yellow
        [
            NSColor(srgbRed: 0.996, green: 0.953, blue: 0.780, alpha: 1.0),
            NSColor(srgbRed: 0.992, green: 0.878, blue: 0.278, alpha: 1.0),
            NSColor(srgbRed: 0.918, green: 0.702, blue: 0.031, alpha: 1.0),
            NSColor(srgbRed: 0.631, green: 0.384, blue: 0.027, alpha: 1.0),
            NSColor(srgbRed: 0.259, green: 0.125, blue: 0.024, alpha: 1.0)
        ],
        // Row 4: Green
        [
            NSColor(srgbRed: 0.863, green: 0.988, blue: 0.906, alpha: 1.0),
            NSColor(srgbRed: 0.525, green: 0.937, blue: 0.675, alpha: 1.0),
            NSColor(srgbRed: 0.133, green: 0.773, blue: 0.369, alpha: 1.0),
            NSColor(srgbRed: 0.082, green: 0.502, blue: 0.239, alpha: 1.0),
            NSColor(srgbRed: 0.020, green: 0.180, blue: 0.086, alpha: 1.0)
        ],
        // Row 5: Teal
        [
            NSColor(srgbRed: 0.800, green: 0.984, blue: 0.945, alpha: 1.0),
            NSColor(srgbRed: 0.369, green: 0.918, blue: 0.831, alpha: 1.0),
            NSColor(srgbRed: 0.078, green: 0.722, blue: 0.651, alpha: 1.0),
            NSColor(srgbRed: 0.059, green: 0.463, blue: 0.431, alpha: 1.0),
            NSColor(srgbRed: 0.016, green: 0.184, blue: 0.180, alpha: 1.0)
        ],
        // Row 6: Blue
        [
            NSColor(srgbRed: 0.859, green: 0.918, blue: 0.996, alpha: 1.0),
            NSColor(srgbRed: 0.576, green: 0.773, blue: 0.992, alpha: 1.0),
            NSColor(srgbRed: 0.231, green: 0.510, blue: 0.965, alpha: 1.0),
            NSColor(srgbRed: 0.114, green: 0.306, blue: 0.847, alpha: 1.0),
            NSColor(srgbRed: 0.090, green: 0.145, blue: 0.329, alpha: 1.0)
        ],
        // Row 7: Purple
        [
            NSColor(srgbRed: 0.953, green: 0.910, blue: 1.000, alpha: 1.0),
            NSColor(srgbRed: 0.847, green: 0.706, blue: 0.996, alpha: 1.0),
            NSColor(srgbRed: 0.659, green: 0.333, blue: 0.969, alpha: 1.0),
            NSColor(srgbRed: 0.494, green: 0.133, blue: 0.808, alpha: 1.0),
            NSColor(srgbRed: 0.231, green: 0.027, blue: 0.392, alpha: 1.0)
        ],
        // Row 8: Neutral (White -> Black)
        [
            NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0),
            NSColor(srgbRed: 0.886, green: 0.910, blue: 0.941, alpha: 1.0),
            NSColor(srgbRed: 0.580, green: 0.639, blue: 0.722, alpha: 1.0),
            NSColor(srgbRed: 0.278, green: 0.333, blue: 0.412, alpha: 1.0),
            NSColor(srgbRed: 0.000, green: 0.000, blue: 0.000, alpha: 1.0)
        ]
    ]

    var body: some View {
        switch labelStyle {
            case .circle: circularCompact
            case .capsule: inlineCapsule
            case .char: charText
        }
    }

    var charText: some View {
        // 1. Left Side: Active Swatch + Dropdown Chevron
        Button {
            isPopoverPresented.toggle()
        } label: {
            Image(systemName: "character.circle")
                .symbolRenderingMode(.multicolor)
                .tint(Color(nsColor: selectedColor))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            swatchPopoverContent
        }
    }

    var circularCompact: some View {
        Button {
            isPopoverPresented.toggle()
        } label: {
            if (supportsClear && selectedColor == .clear) || selectedMultiple {
                ZStack {
                    Circle()
                        .fill(Color.white)
                    Rectangle()
                        .fill(Color.red)
                        .frame(width: 18, height: 1.5)
                        .rotationEffect(.degrees(-45))
                }
                .frame(width: 18, height: 18)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(
                            selectedColor.alphaComponent < 0.05 ? Color.accentColor : Color.primary.opacity(0.25),
                            lineWidth: selectedColor.alphaComponent < 0.05 ? 2 : 1
                        )
                )
            } else {
                Circle()
                    .fill(Color(nsColor: selectedColor))
                    .frame(width: 18, height: 18)
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            swatchPopoverContent
        }
    }


    var inlineCapsule: some View {
        HStack(spacing: 6) {
            // 1. Left Side: Active Swatch + Dropdown Chevron
            Button {
                isPopoverPresented.toggle()
            } label: {
                if supportsClear, selectedColor == .clear {
                    ZStack {
                        Capsule(style: .continuous)
                            .fill(Color.white)
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 60, height: 1.5)
                            .rotationEffect(.degrees(-45))
                    }
                    .frame(width: 60, height: 22)
                    .clipShape(Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                selectedColor.alphaComponent < 0.05 ? Color.accentColor : Color.primary.opacity(0.25),
                                lineWidth: selectedColor.alphaComponent < 0.05 ? 2 : 1
                            )
                    )
                } else if selectedMultiple {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                startPoint: .bottomLeading,
                                endPoint: .topTrailing
                            )
                        )
                        .frame(width: 60, height: 22)
                } else {
                    Capsule(style: .continuous)
                        .fill(Color(nsColor: selectedColor))
                        .frame(width: 60, height: 22)
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
                swatchPopoverContent
            }
            Divider()
            // 2. Right Side: Static Rainbow Wheel Button (Pages / Keynote Style)
            Button {
                panelCoordinator.openPanel(initialColor: selectedColor) { newColor in
                    selectedColor = newColor
                }
            } label: {
                spectrumWheelIcon
            }
            .buttonStyle(.plain)
            .help("Show Colors")
        }
        .padding(.trailing, 4)
        .background(.quaternary.opacity(0.6))
        .clipShape(
            .rect(
                cornerRadii: .init(topLeading: 12, bottomLeading: 12, bottomTrailing: 6, topTrailing: 6),
                style: .continuous
        ))
        .overlay(
            UnevenRoundedRectangle(
                cornerRadii: .init(
                    topLeading: 12,
                    bottomLeading: 12,
                    bottomTrailing: 6,
                    topTrailing: 6
                ),
                style: .continuous
            )
            .stroke(.primary.opacity(0.15), lineWidth: 0.5)
        )
    }

    // Static multi-color spectrum wheel matching Apple's inspector button
    private var spectrumWheelIcon: some View {
        ZStack {
            Circle()
                .fill(
                    AngularGradient(
                        colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                        center: .center
                    )
                )
                .frame(width: 18, height: 18)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [.white, .white.opacity(0)],
                        center: .center,
                        startRadius: 0,
                        endRadius: 7
                    )
                )
                .frame(width: 18, height: 18)

            Circle()
                .stroke(.primary.opacity(0.25), lineWidth: 0.5)
                .frame(width: 18, height: 18)
        }
    }

    private var swatchPopoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach(0..<paletteRows.count, id: \.self) { rowIndex in
                    GridRow {
                        ForEach(0..<paletteRows[rowIndex].count, id: \.self) { colIndex in
                            let nsColor = paletteRows[rowIndex][colIndex]
                            swatchCell(nsColor)
                        }
                    }
                }
            }
            if supportsClear {
                swatchCell(.clear)
            }
            if selectedMultiple {
                swatchCell(.clear)
            }
        }
        .padding(10)
    }

    private func swatchCell(_ nsColor: NSColor) -> some View {
        let isClearSwatch = nsColor.alphaComponent < 0.05
        let isSelected = isClearSwatch
            ? selectedColor.alphaComponent < 0.05
            : (selectedColor.alphaComponent >= 0.05 && selectedColor.sRGBColorCode == nsColor.sRGBColorCode)
        return Button {
            selectedColor = nsColor
            isPopoverPresented = false
        } label: {
            ZStack {
                if isClearSwatch {
                    if selectedMultiple {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                    startPoint: .bottomLeading,
                                    endPoint: .topTrailing
                                )
                            )
                    } else {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 34, height: 1.5)
                            .rotationEffect(.degrees(-26))
                    }
                } else {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color(nsColor: nsColor))
                }
            }
            .frame(width: 36, height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(.primary.opacity(0.18), lineWidth: 0.5)
            )
            .overlay(
                Group {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(Color.accentColor, lineWidth: 2)
                            .padding(-2)
                    }
                }
            )
        }
        .buttonStyle(.plain)
    }


    private func colorsMatch(_ c1: NSColor, _ c2: NSColor) -> Bool {
        guard let s1 = c1.usingColorSpace(.sRGB),
              let s2 = c2.usingColorSpace(.sRGB) else { return false }
        return abs(s1.redComponent - s2.redComponent) < 0.01 &&
               abs(s1.greenComponent - s2.greenComponent) < 0.01 &&
               abs(s1.blueComponent - s2.blueComponent) < 0.01 &&
               abs(s1.alphaComponent - s2.alphaComponent) < 0.01
    }
}

@MainActor
final class ColorPanelCoordinator: NSObject {
    private var onColorChange: ((NSColor) -> Void)?

    func openPanel(initialColor: NSColor, onChange: @escaping (NSColor) -> Void) {
        self.onColorChange = onChange

        DispatchQueue.main.async {
            let panel = NSColorPanel.shared
            panel.showsAlpha = false
            panel.color = initialColor.withAlphaComponent(1)
            panel.mode = .crayon
            panel.setTarget(self)
            panel.setAction(#selector(self.colorDidChange(_:)))
            panel.orderFront(nil)
        }
    }


    @objc private func colorDidChange(_ sender: NSColorPanel) {
        // Picks are always opaque; translucent slots get their alpha from the theme.
        let normalized = sender.color.usingColorSpace(.sRGB) ?? sender.color
        onColorChange?(normalized.withAlphaComponent(1))
    }
}

