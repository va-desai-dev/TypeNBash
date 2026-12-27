import Foundation
import SwiftUI
import QuickLookUI

/// Quick Look needs a local URL. Own an isolated snapshot for both local and SSH
/// files, keeping the source untouched and removing the snapshot on release.
nonisolated final class WordPreviewDocument: Sendable {
    let url: URL
    private let directory: URL

    init(data: Data) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TypeNBash-Word-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("Document.docx")
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        self.directory = directory
        self.url = url
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Embed the system's read-only document preview without an office runtime.
struct WordPreviewView: NSViewRepresentable {
    let document: WordPreviewDocument
    let topInset: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(document: document) }

    func makeNSView(context: Context) -> Preview {
        let view = Preview(frame: .zero, style: .normal)!
        view.shouldCloseWithWindow = false
        view.previewItem = document.url as NSURL
        return view
    }

    func updateNSView(_ view: Preview, context: Context) {
        if view.topInset != topInset {
            view.topInset = topInset
            view.needsLayout = true
        }
        guard context.coordinator.document?.url != document.url else { return }
        view.previewItem = document.url as NSURL
        context.coordinator.document = document
    }

    static func dismantleNSView(_ view: Preview, coordinator: Coordinator) {
        view.close()
        coordinator.document = nil
    }

    final class Preview: QLPreviewView {
        var topInset: CGFloat = 0
        private var attachment: Task<Void, Never>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachment?.cancel()
            guard window != nil else { return }
            // Quick Look can install its page after the last layout pass, with
            // no readiness callback. Stop once attached or if another renderer is used.
            attachment = Task { [weak self] in
                for _ in 0..<100 {
                    guard let self, !Task.isCancelled else { return }
                    if self.applyWebContentInset(top: self.topInset) { return }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }

        override func layout() {
            super.layout()
            applyWebContentInset(top: topInset)
        }
    }

    final class Coordinator {
        // Keep the snapshot alive until Quick Look releases its preview item.
        var document: WordPreviewDocument?
        init(document: WordPreviewDocument) { self.document = document }
    }
}
