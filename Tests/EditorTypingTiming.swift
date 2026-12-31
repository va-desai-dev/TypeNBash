import AppKit
import SwiftUI
@testable import TypeNBash

/// Isolate synchronous input work from syntax setup, servers and frame scheduling.
@main struct EditorTypingTiming {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        var contents = String(repeating: "func foo() {\n    let exampleValue = 1234567\n}\n", count: 10_000)
        let binding = Binding(get: { contents }, set: { contents = $0 })
        let session = EditorSession()
        let host = NSHostingView(rootView: CodeEditorTextView(text: binding, fileURL: nil,
                                                             options: EditorOptions(), session: session))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        let view = session.textView!
        view.setSelectedRange(NSRange(location: 15, length: 0))
        var times = [Double]()
        for _ in 0..<25 {
            let start = CFAbsoluteTimeGetCurrent()
            view.insertText("x", replacementRange: view.selectedRange())
            times.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        precondition(view.string == contents && view.selectedRange().location == 40)
        times.sort()
        print("30k lines: synchronous insert median ms", times[12], "p95", times[23])
    }
}
