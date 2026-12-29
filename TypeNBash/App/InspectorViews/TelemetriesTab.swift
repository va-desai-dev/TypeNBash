//
//  ContentView.swift
//  SysCOM
//
//  Created by Vedant A. Desai on 9/7/26.
//
import SwiftUI
import Charts

struct TelemetryInspector: View {
    @ObservedObject var monitor: SystemMonitor
    @State private var showProcesses: Bool = false


    var body: some View {
        LazyVStack(spacing: 12) {
            CPUMonitorView(monitor: monitor)
            GPUMonitorView(monitor: monitor)
            RAMBreakdownView(monitor: monitor)
            StorageMonitorView(monitor: monitor)
            NetworkMonitorView(monitor: monitor)
        }
        .padding(16)
    }
}

struct ProcessInspector: View {
    @ObservedObject var monitor: SystemMonitor
    var body: some View {
        LazyVStack(spacing: 12) {
            TopProcessesView(monitor: monitor)
        }
    }
}


//MARK: COMPONENTS AND ASSETS DOWN BELOW

enum TelemetryGeometry {
    static func nonnegative(_ value: Double) -> Double {
        value.isFinite ? max(value, 0) : 0
    }

    static func segmentWidth(value: Double, total: Double, availableWidth: CGFloat) -> CGFloat {
        guard availableWidth.isFinite, availableWidth > 0,
              total.isFinite, total > 0 else { return 0 }
        return availableWidth * CGFloat(min(nonnegative(value) / total, 1))
    }
}

struct TopProcessesView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("TOP PROCESSES", systemImage: "list.bullet.rectangle.fill")
                .font(.subheadline)
                .bold()
            LazyVStack(spacing: 4) {
                ForEach(monitor.topProcesses) { process in
                    HStack {
                        Text(process.name)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(formattedFootprint(process.footprintMB))
                            .font(.caption.monospacedDigit())
                            .bold()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formattedFootprint(_ mb: Double) -> String {
        mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}

struct NetworkMonitorView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("NETWORK", systemImage: monitor.isConnected ? "network" : "network.slash")
                    .font(.subheadline)
                    .bold()
                Spacer()
                Text(statusText)
                    .font(.subheadline)
                    .bold()
                    .foregroundStyle(monitor.isConnected ? .green : .red)
            }
            HStack(alignment: .center) {
                NetworkSpeedPill(
                    symbolName: "arrow.down",
                    value: monitor.downloadSpeedString,
                    color: .blue
                )
                Spacer()
                NetworkSpeedPill(
                    symbolName: "arrow.up",
                    value: monitor.uploadSpeedString,
                    color: .orange
                )
            }
        }
    }

    private var statusText: String {
        guard monitor.isConnected else { return "OFFLINE" }
        return monitor.isWifi ? "WI-FI" : "ONLINE"
    }
}

struct NetworkSpeedPill: View {
    let symbolName: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbolName)
                .font(.caption)
                .foregroundStyle(color)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }
}

struct StorageMonitorView: View {
    @ObservedObject var monitor: SystemMonitor

    private var usedPercentageText: String {
        String(format: "%.0f%%", monitor.storageUsedPercentage * 100)
    }

    private var tintColor: Color {
        switch monitor.storageUsedPercentage {
        case ..<0.75:
            return .green
        case ..<0.9:
            return .yellow
        default:
            return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("STORAGE", systemImage: "internaldrive.fill")
                    .font(.subheadline)
                    .bold()
                Spacer()
                Text("\(monitor.storageFreeString) FREE")
                    .font(.subheadline)
                    .bold()
                    .foregroundStyle(tintColor)
            }

            ProgressView(value: monitor.storageUsedPercentage)
                .tint(tintColor)
        }
    }

    private var formattedTotalStorage: String {
        if monitor.storageTotalGB >= 1024 {
            return String(format: "%.1f TB", monitor.storageTotalGB / 1024)
        }

        return String(format: "%.0f GB", monitor.storageTotalGB)
    }
}

struct CPUMonitorView: View {
    @ObservedObject var monitor: SystemMonitor
    var graphHeight: CGFloat = 96

    private var currentUsage: Double {
        let raw = monitor.history.first?.usage ?? Double(monitor.cpuUsage)
        return raw.isFinite ? min(max(raw, 0), 100) : 0
    }

    private var statusColor: Color {
        switch monitor.cpuUsage {
        case ..<10: return .blue
        case 10..<30: return .green
        case 30..<70: return .yellow
        case 70..<90: return .orange
        default: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top Header
            HStack(alignment: .firstTextBaseline) {
                Label("PROCESSOR", systemImage: "cpu")
                    .font(.subheadline)
                    .bold()

                Spacer()

                Text(String(format: "%.1f%%", currentUsage))
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
            }

            // Graph + Y-Axis Row
            HStack(alignment: .top, spacing: 6) {
                // Y-Axis pinned to exact top, center, and bottom of graphHeight
                ZStack(alignment: .trailing) {
                    Text("100%")
                        .frame(maxHeight: .infinity, alignment: .top)
                    Text("50%")
                        .frame(maxHeight: .infinity, alignment: .center)
                    Text("0%")
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .frame(height: graphHeight)

                // Graph + X-Axis Column
                VStack(spacing: 4) {
                    SmoothTelemetryGraph(
                        samples: monitor.history.reversed().map(\.usage),
                        accent: statusColor
                    )
                    .frame(height: graphHeight)

                    // X-Axis Seconds Elapsed Labels
                    HStack {
                        Text("-9s")
                        Spacer()
                        Text("-6s")
                        Spacer()
                        Text("-3s")
                        Spacer()
                        Text("Now")
                    }
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                }
            }
        }
    }
}



struct SmoothTelemetryGraph: View {
    let samples: [Double]
    let accent: Color

    var body: some View {
        Canvas { context, size in
            let valid = samples.map { $0.isFinite ? min(max($0, 0), 100) : 0 }
            guard size.width > 0, size.height > 0 else { return }

            // 1. Subtle 50% center reference line
            var midGrid = Path()
            midGrid.move(to: CGPoint(x: 0, y: size.height * 0.5))
            midGrid.addLine(to: CGPoint(x: size.width, y: size.height * 0.5))
            context.stroke(
                midGrid,
                with: .color(.white.opacity(0.08)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )

            guard valid.count > 1 else { return }

            // 2. Compute points with minimal padding so 0% and 100% align with labels
            let padY: CGFloat = 2
            let usableH = size.height - (padY * 2)
            let stepX = size.width / CGFloat(valid.count - 1)

            let points: [CGPoint] = valid.enumerated().map { idx, val in
                CGPoint(
                    x: CGFloat(idx) * stepX,
                    y: padY + usableH * (1 - CGFloat(val / 100.0))
                )
            }

            // 3. Smooth cubic Bezier path
            var linePath = Path()
            linePath.move(to: points[0])
            for i in 1..<points.count {
                let prev = points[i - 1]
                let curr = points[i]
                let midX = (prev.x + curr.x) / 2
                linePath.addCurve(
                    to: curr,
                    control1: CGPoint(x: midX, y: prev.y),
                    control2: CGPoint(x: midX, y: curr.y)
                )
            }

            // 4. Gradient area under curve
            var fillPath = linePath
            fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
            fillPath.addLine(to: CGPoint(x: 0, y: size.height))
            fillPath.closeSubpath()

            context.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.35), accent.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )

            // 5. Crisp line + live endpoint indicator dot
            context.stroke(
                linePath,
                with: .color(accent),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )

            if let last = points.last {
                let glowRect = CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10)
                let dotRect = CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: glowRect), with: .color(accent.opacity(0.35)))
                context.fill(Path(ellipseIn: dotRect), with: .color(.white))
            }
        }
    }
}



struct RAMBreakdownView: View {
    @ObservedObject var monitor: SystemMonitor

    private func freeMemory(monitor: SystemMonitor) -> Double {
        let total = monitor.totalMemoryGB
        let used = monitor.ramUsage
        return TelemetryGeometry.nonnegative(total - used)
    }

    /// Segment colors keyed by platform-neutral role, so both the macOS and Linux
    /// breakdowns stay visually consistent without the view knowing the taxonomy.
    private func color(for role: MemoryRole) -> Color {
        switch role {
        case .app, .used: return .blue
        case .wired: return .purple
        case .compressed: return .orange
        case .cached, .buffers: return .green
            case .free: return .gray
        }
    }

    var segments: [MemorySegment] { monitor.memorySegments }

    var total: Double { segments.reduce(0) { $0 + TelemetryGeometry.nonnegative($1.value) } }

    var body: some View {
        let freeMemoryGBRounded = Int(exactly: freeMemory(monitor: monitor).rounded()) ?? 0
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("MEMORY", systemImage: "memorychip.fill")
                    .font(.subheadline)
                    .bold()
                Spacer()
                if freeMemoryGBRounded > 10 {
                    Text("\(freeMemoryGBRounded) GB FREE")
                        .font(.subheadline)
                        .bold()
                        .foregroundStyle(.green)
                }
                else if freeMemoryGBRounded > 5 {
                    Text("\(freeMemoryGBRounded) GB FREE")
                        .font(.subheadline)
                        .bold()
                        .foregroundStyle(.orange)
                }
                else {
                    Text("\(freeMemoryGBRounded) GB FREE")
                        .font(.subheadline)
                        .bold()
                        .foregroundStyle(.red)
                }
            }

            // The Consolidated Bar
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(color(for: segment.role))
                            .frame(width: TelemetryGeometry.segmentWidth(
                                value: segment.value, total: total, availableWidth: geo.size.width
                            ))
                            .frame(height: 8)
                    }
                }
                .clipShape(.rect(cornerRadius: 8))
            }

            Grid(alignment: .leading) {
                ForEach(segments) { segment in
                    GridRow {
                        HStack(spacing: 6) {
                            Circle().fill(color(for: segment.role)).frame(width: 8, height: 8)
                            Text(segment.name).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.1f GB", segment.value))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

struct GPUMonitorView: View {
    @ObservedObject var monitor: SystemMonitor

    func gpuUsageColor(for percentage: Double) -> Color {
        if percentage < 20 {
            return .green
        } else if percentage < 40 {
            return .yellow
        } else {
            return .red
        }
    }

    private func vramColor(for fraction: Double) -> Color {
        switch fraction {
        case ..<0.75: return .green
        case ..<0.9: return .yellow
        default: return .red
        }
    }

    private func vramText(usedMB: Double, totalMB: Double) -> String {
        func format(_ mb: Double) -> String {
            mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
        }
        return "\(format(usedMB)) / \(format(totalMB))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("CORE GRAPHICS", systemImage: "display")
                    .font(.subheadline)
                    .bold()
                Spacer()
                Text("\(monitor.gpuDevices.count)")
                    .font(.subheadline)
                    .bold()
                    .foregroundStyle(.secondary)
            }

            if monitor.gpuDevices.isEmpty {
                Text("No GPU devices reported")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(monitor.gpuDevices) { gpu in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(gpu.name)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.0f%%", gpu.usagePercentage))
                                .font(.caption.monospacedDigit())
                                .bold()
                                .foregroundStyle(gpuUsageColor(for: gpu.usagePercentage))
                        }

                        ProgressView(value: gpu.usagePercentage, total: 100)
                            .tint(gpuUsageColor(for: gpu.usagePercentage))

                        // Discrete GPUs report VRAM — the figure that actually
                        // matters on a remote box. Unified-memory Macs report nil.
                        if let usedMB = gpu.vramUsedMB,
                           let totalMB = gpu.vramTotalMB,
                           let fraction = gpu.vramUsedFraction,
                           totalMB > 0 {
                            HStack(spacing: 8) {
                                Text("VRAM")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(vramText(usedMB: usedMB, totalMB: totalMB))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(value: fraction)
                                .tint(vramColor(for: fraction))
                        }
                    }
                }
            }
        }
    }
}
