import Foundation

nonisolated struct LanguageToolError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

nonisolated enum LanguageTools {
    static let directory = URL.applicationSupportDirectory.appending(path: "TypeNBash/Language Servers")
    static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        let paths = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:/usr/bin:/bin"
        env["PATH"] = paths + ":" + (env["PATH"] ?? "")
        return env
    }()

    static func available(_ executable: String) -> Bool {
        environment["PATH"]!.split(separator: ":").contains {
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: "\($0)/\(executable)")
        }
    }

    // Keep potentially large compiler and installer output off the UI and out of pipes.
    @concurrent static func run(_ command: [String], in directory: URL) async throws -> String {
        let log = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: log)
        defer { try? FileManager.default.removeItem(at: log) }
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.environment = environment
        process.arguments = command
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        try Task.checkCancellation()
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        while process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        let input = try FileHandle(forReadingFrom: log)
        defer { try? input.close() }
        let length = try input.seekToEnd()
        try input.seek(toOffset: length - min(length, 4096))
        let result = String(decoding: try input.readToEnd() ?? Data(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw LanguageToolError(message: result.isEmpty ? "\(command[0]) exited with code \(process.terminationStatus)" : result)
        }
        return result
    }
}

nonisolated struct LanguageServerPackage: Identifiable, Sendable {
    let title: String
    let packages: [String]
    let commands: [String]
    var id: String { commands[0] }

    static let catalog = [
        Self(title: "JavaScript & TypeScript", packages: ["typescript-language-server@4.3.4", "typescript@5.9.3"],
             commands: ["typescript-language-server"]),
        Self(title: "Python", packages: ["pyright@1.1.407"], commands: ["pyright-langserver"]),
        Self(title: "HTML, CSS & JSON", packages: ["vscode-langservers-extracted@4.10.0"],
             commands: ["vscode-html-language-server", "vscode-css-language-server", "vscode-json-language-server"]),
        Self(title: "Bash", packages: ["bash-language-server@5.6.0"], commands: ["bash-language-server"]),
        Self(title: "YAML", packages: ["yaml-language-server@1.19.2"], commands: ["yaml-language-server"])
    ]

    static func executable(_ command: String, in directory: URL = LanguageTools.directory) -> String {
        guard let package = catalog.first(where: { $0.commands.contains(command) }) else { return command }
        let path = directory.appending(path: "\(package.id)/node_modules/.bin/\(command)").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : command
    }

    @concurrent func install(in directory: URL) async throws {
        let staging = directory.appending(path: UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        _ = try await LanguageTools.run(["npm", "install", "--prefix", staging.path, "--ignore-scripts",
                                         "--registry=https://registry.npmjs.org", "--no-save", "--no-audit",
                                         "--no-fund", "--engine-strict", "--fetch-retries=1"] + packages, in: staging)
        try Task.checkCancellation()
        guard commands.allSatisfy({ manager.isExecutableFile(atPath: staging.appending(path: "node_modules/.bin/\($0)").path) })
        else { throw LanguageToolError(message: "npm did not provide the expected language server.") }
        try manager.moveItem(at: staging, to: directory.appending(path: id))
    }
}

@MainActor @Observable final class LanguageServerStore {
    static let shared = LanguageServerStore()
    private(set) var managed = Set<String>()
    private(set) var active: String?
    var failure: String?
    let hasNPM = LanguageTools.available("npm") && LanguageTools.available("node")
    private let directory: URL
    private var task: Task<Void, Never>?

    init(directory: URL = LanguageTools.directory) {
        self.directory = directory
        for item in LanguageServerPackage.catalog where LanguageServerPackage.executable(item.id, in: directory) != item.id {
            managed.insert(item.id)
        }
    }

    func cancel() { task?.cancel() }

    func change(_ item: LanguageServerPackage) {
        guard active == nil else { return }
        active = item.id
        failure = nil
        task = Task { [directory] in
            defer {
                active = nil
                task = nil
            }
            do {
                if managed.contains(item.id) {
                    try await Task.detached {
                        try FileManager.default.removeItem(at: directory.appending(path: item.id))
                    }.value
                    managed.remove(item.id)
                } else {
                    try await item.install(in: directory)
                    managed.insert(item.id)
                }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
