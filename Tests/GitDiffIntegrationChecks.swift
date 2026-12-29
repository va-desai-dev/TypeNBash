import Foundation
import AppKit
import SwiftUI
@testable import TypeNBash

@main
struct GitDiffIntegrationChecks {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("centcom-diff-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ args: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = args
            process.currentDirectoryURL = root
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
        }
        try git(["init", "-b", "main"])
        try git(["config", "user.name", "Fixture"])
        try git(["config", "user.email", "fixture@example.invalid"])
        let path = "example [1] café.txt"
        let file = root.appendingPathComponent(path)
        let service = GitDiffService()
        try "first\nold\nlast\n".write(to: file, atomically: true, encoding: .utf8)
        var result = try await service.load(directory: root, scope: .uncommitted, selectedPath: file.path)
        precondition(result.selectedPath == path && result.rows.contains { $0.right?.text == "old" && $0.right?.changed == true })
        precondition(result.rows.filter { !$0.isHeader }.allSatisfy { $0.left == nil })
        try git(["add", "--", path])
        result = try await service.load(directory: root, scope: .uncommitted, selectedPath: path)
        precondition(result.files.first.map { $0.staged && !$0.unstaged } == true)
        try git(["commit", "-m", "Fixture"])
        try "first\nnew staged\nlast\n".write(to: file, atomically: true, encoding: .utf8)
        try git(["add", "--", path])
        try "first\nnew unstaged\nlast\n".write(to: file, atomically: true, encoding: .utf8)
        // No upstream: nothing is waiting to be pushed.
        let noCommits = try await service.unpushedCommits(directory: root)
        precondition(noCommits.isEmpty)
        result = try await service.load(directory: root, scope: .uncommitted, selectedPath: path)
        precondition(!result.hasUpstream)
        precondition(result.files.first.map { $0.staged && $0.unstaged } == true)
        let combinedRemoved = result.rows.firstIndex { $0.left?.text == "old" && $0.left?.changed == true }!
        let combinedAdded = result.rows.firstIndex { $0.right?.text == "new unstaged" && $0.right?.changed == true }!
        precondition(combinedRemoved < combinedAdded)
        precondition(result.rows.contains { $0.left?.number == 2 && $0.right == nil })
        precondition(result.rows.contains { $0.right?.number == 2 && $0.left == nil })
        try FileManager.default.removeItem(at: file)
        result = try await service.load(directory: root, scope: .uncommitted, selectedPath: path)
        precondition(result.files.first?.status == .deleted)
        precondition(result.rows.filter { !$0.isHeader }.allSatisfy { $0.right == nil })
        let binary = root.appendingPathComponent("binary.dat")
        try Data([0, 1, 2, 3]).write(to: binary)
        result = try await service.load(directory: root, scope: .uncommitted, selectedPath: "binary.dat")
        precondition(result.rows.isEmpty && result.message != nil)
        let large = root.appendingPathComponent("large.txt")
        try Data(repeating: 65, count: 2 * 1024 * 1024 + 1).write(to: large)
        result = try await service.load(directory: root, scope: .uncommitted, selectedPath: "large.txt")
        precondition(result.rows.isEmpty && result.message != nil)
        try git(["reset", "--hard", "HEAD"])
        try FileManager.default.removeItem(at: binary)
        try FileManager.default.removeItem(at: large)
        try git(["mv", path, "renamed.txt"])
        result = try await service.load(directory: root, scope: .uncommitted, selectedPath: "renamed.txt")
        precondition(result.files.contains { $0.status == .renamed && $0.oldPath == path })
        try git(["commit", "-m", "Rename"])
        result = try await service.load(directory: root, scope: .uncommitted, selectedPath: nil)
        precondition(result.files.isEmpty && result.rows.isEmpty)
        // Track a bare upstream; each local commit is listed until pushed.
        let upstream = root.deletingLastPathComponent().appendingPathComponent("\(root.lastPathComponent)-upstream.git")
        defer { try? FileManager.default.removeItem(at: upstream) }
        try git(["init", "--bare", "-b", "main", upstream.path])
        try git(["remote", "add", "origin", upstream.path])
        try git(["push", "-u", "origin", "main"])
        try "first\nunpushed\nlast\n".write(to: root.appendingPathComponent("renamed.txt"), atomically: true, encoding: .utf8)
        try git(["commit", "-am", "Unpushed"])
        try "second\n".write(to: root.appendingPathComponent("second.txt"), atomically: true, encoding: .utf8)
        try git(["add", "second.txt"])
        try git(["commit", "-m", "Second unpushed"])
        // Newest first, each diffed against its own parent rather than the upstream.
        var commits = try await service.unpushedCommits(directory: root)
        precondition(commits.map(\.summary) == ["Second unpushed", "Unpushed"])
        result = try await service.load(directory: root, scope: .commit(commits[1].id), selectedPath: "renamed.txt")
        precondition(result.hasUpstream && result.files.map(\.path) == ["renamed.txt"])
        precondition(result.files.allSatisfy { $0.staged && !$0.unstaged })
        precondition(result.rows.contains { $0.right?.text == "unpushed" && $0.right?.changed == true })
        result = try await service.load(directory: root, scope: .commit(commits[0].id), selectedPath: nil)
        precondition(result.files.map(\.path) == ["second.txt"] && result.files.first?.status == .added)
        try git(["push"])
        commits = try await service.unpushedCommits(directory: root)
        precondition(commits.isEmpty)
        try FileManager.default.removeItem(at: root.appendingPathComponent("second.txt"))
        try git(["commit", "-am", "Remove second"])
        try git(["push"])
        let renamed = root.appendingPathComponent("renamed.txt")
        try "first\nupdated line\nadditional line\nlast\n".write(to: renamed, atomically: true, encoding: .utf8)
        let longer = root.appendingPathComponent("long.txt")
        let patch = String(repeating: "wide line ", count: 30) + "\n" + String(repeating: "diff row\n", count: 199)
        try patch.write(to: longer, atomically: true, encoding: .utf8)
        try Data([0, 1, 2, 3]).write(to: binary)
        let model = GitDiffModel(directory: root, selectedFile: renamed)
        // The absolute opening file never stands in for a repository-relative key.
        precondition(model.selectedPath == nil && model.url(for: "renamed.txt") == nil)
        await model.refresh()
        precondition(model.selectedPath == "renamed.txt")
        precondition(model.url(for: "renamed.txt") == renamed.standardizedFileURL)
        precondition(model.expandedPaths == ["renamed.txt"])
        precondition(GitDiffResult.relativePath(root.path + "/./sub/../renamed.txt", in: root) == "renamed.txt")
        precondition(GitDiffResult.relativePath(root.path + "/", in: root) == root.path + "/")
        precondition(GitDiffResult.relativePath("/elsewhere/renamed.txt", in: root) == "/elsewhere/renamed.txt")
        precondition(GitDiffResult.relativePath("dir/file.txt", in: root) == "dir/file.txt")
        model.collapse("renamed.txt")
        precondition(model.expandedPaths.isEmpty)
        model.select("renamed.txt")
        model.select("long.txt")
        model.select("binary.dat")
        async let text: Void = model.loadPreview(for: "long.txt")
        async let bytes: Void = model.loadPreview(for: "binary.dat")
        _ = await (text, bytes)
        precondition(model.expandedPaths.count == 3)
        precondition(model.previews["binary.dat"]?.message != nil)
        let preview = model.previews["long.txt"]!
        precondition(preview.rows.count == 201 && preview.rows.first?.isHeader == true)
        precondition(preview.initialRows.last?.right?.number == 199)
        precondition(preview.remainingRows.count == 1 && preview.remainingRows.first?.right?.number == 200)
        for count in [199, 200] {
            let short = GitDiffPreview(rows: Array(preview.rows.prefix(count)), message: nil)
            precondition(short.initialRows.count == count && short.remainingRows.isEmpty)
        }
        model.select("renamed.txt")
        try "first\nnew content\nadditional line\nlast\n".write(to: renamed, atomically: true, encoding: .utf8)
        await model.refresh()
        precondition(model.previews["renamed.txt"]!.rows.contains { $0.right?.text == "new content" })
        precondition(model.previews["long.txt"] == nil)
        precondition(model.expandedPaths.count == 3)
        if ProcessInfo.processInfo.environment["CENTCOM_DIFF_PREVIEW"] == "1" {
            _ = NSApplication.shared
            AppDefaults.register()
            model.collapse("long.txt")
            let host = NSHostingView(rootView: GitDiffView(model: model).background(Color.card))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFront(nil)
            try await Task.sleep(for: .seconds(2))
            host.layoutSubtreeIfNeeded()
            func descendants(_ view: NSView) -> [NSView] {
                [view] + view.subviews.flatMap { descendants($0) }
            }
            let views = descendants(host)
            precondition(views.filter { $0 is NSScrollView }.count == 1, "Only the comparison should scroll")
            precondition(!views.contains { $0 is EditorTextView })
            precondition(model.previews["binary.dat"]?.message != nil)
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/centcom-diff-preview.png"))

            let scroll = views.compactMap { $0 as? NSScrollView }.first!
            model.select("long.txt")
            try await Task.sleep(for: .milliseconds(600))
            let height = scroll.documentView!.frame.height
            precondition(height > scroll.bounds.height)
            window.setContentSize(NSSize(width: 440, height: 500))
            try await Task.sleep(for: .milliseconds(500))
            precondition(scroll.documentView!.frame.height > height, "Long lines wrap as the pane narrows")
            model.collapse("long.txt")
            try await Task.sleep(for: .milliseconds(500))
            precondition(scroll.documentView!.frame.height < height && model.expandedPaths.count == 2)
            window.orderOut(nil)
        }
        print("Diff checks passed: initial/untracked files, stacked removals before additions, per-file staged state, no-upstream fallback, unpushed commits, deletion, binary/large files, renames, and clean repository.")
    }
}
