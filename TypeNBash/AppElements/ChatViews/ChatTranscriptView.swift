import SwiftUI
import SwiftData

/// Owns the transcript's bottom-pinned presentation invariant.
/// The screen supplies rows; this view keeps the semantic tail visible whenever
/// content, the keyboard viewport, or the native composer bar changes.
struct ChatTranscriptView<RowContent: View>: View {
    let messages: [ChatMessage]
    let isWaiting: Bool? = false
    let barHeight: CGFloat
    @ViewBuilder let rowContent: (ChatMessage) -> RowContent



    // The eager VStack lays out every row it holds, so only the newest page is
    // built. Streaming stayed smooth at 300 seeded turns and fell to ~22 fps at
    // 1,000 (ChatLayoutLab bench). Resets per session via the caller's .id.
    private static var pageSize: Int { 150 }
    @State private var visibleCount = Self.pageSize
    // The row that was oldest before a page load. The bottom anchor does not
    // hold a reader parked at the top, so the scroll is restored to this row.
    @State private var pageAnchor: ChatMessage.ID?
    @State private var showScrollToBottom = false


    var body: some View {
            assistantTranscript
    }

    private var assistantTranscript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(messages.suffix(visibleCount)) { message in
                        rowContent(message)
                    }
                    if isWaiting ?? false {
                        WaitingForModelRow()
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("assistant-bottom")
                }
                .padding(.horizontal, 16)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .safeAreaInset(edge: .top, alignment: .center) {
                if messages.count > visibleCount {
                    Button("Load earlier messages") {
                        pageAnchor = messages.suffix(visibleCount).first?.id
                        visibleCount += Self.pageSize
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityHint("Shows up to \(Self.pageSize) older messages")
                }
            }
            .onChange(of: visibleCount) {
                guard let pageAnchor else { return }
                proxy.scrollTo(pageAnchor, anchor: .top)
            }
            .onAppear {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(30))
                    proxy.scrollTo("assistant-bottom", anchor: .bottom)
                }
            }
        }
    }
}


private struct WaitingForModelRow: View {

    var body: some View {
        HStack(spacing: 4) {
            ProgressView()
                .controlSize(.mini)
            Text("Waiting for model…")
                .font(.caption)
                .foregroundStyle(Color(NSColor.secondaryLabelColor))
        }
    }
}
