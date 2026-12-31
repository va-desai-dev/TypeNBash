import Foundation

/// Read source membership from the checkout. No Xcode build products or logs
/// are required. Explicit workspace configurations belong to SourceKit itself.
nonisolated final class XcodeSwiftBuild: Sendable {
    typealias Object = [String: Any]
    private let directory = FileManager.default.temporaryDirectory.appending(path: "TypeNBash-\(UUID())")
    let files: Set<String>
    let options: [String]

    init?(root: URL) async throws {
        let manager = FileManager.default
        let root = root.standardized
        let names = Set(try manager.contentsOfDirectory(atPath: root.path))
        let projects = names.filter { $0.hasSuffix(".xcodeproj") }.sorted()
        let explicit = ["Package.swift", "buildServer.json", ".bsp", "compile_commands.json", "compile_flags.txt"]
        guard !projects.isEmpty, names.isDisjoint(with: explicit),
              !manager.fileExists(atPath: root.appending(path: "build/compile_commands.json").path) else { return nil }

        var sources = Set<String>()
        var commands = [Object]()
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            for name in projects {
                try Task.checkCancellation()
                let project = root.appending(path: name)
                let graph = try Data(contentsOf: project.appending(path: "project.pbxproj"))
                guard let plist = try PropertyListSerialization.propertyList(from: graph, format: nil) as? Object,
                      let objects = plist["objects"] as? [String: Object],
                      let projectID = plist["rootObject"] as? String, let info = objects[projectID] else { continue }
                let paths = Self.paths(info: info, objects: objects, root: root)
                for id in info["targets"] as? [String] ?? [] {
                    guard let target = objects[id], target["isa"] as? String == "PBXNativeTarget",
                          let name = target["name"] as? String else { continue }
                    let files = Self.members(id, target, objects, paths).subtracting(sources).sorted()
                    guard !files.isEmpty else { continue }
                    let base = Self.settings(info, objects)
                    let settings = base.merging(Self.settings(target, objects)) { old, new in
                        new.replacing("$(inherited)", with: old)
                    }
                    let sdk = settings["SDKROOT"] ?? "macosx"
                    guard sdk == "macosx" else { continue }
                    let sdkPath = try await LanguageTools.run(["/usr/bin/xcrun", "--sdk", sdk, "--show-sdk-path"], in: root)
                    let deployment = settings["MACOSX_DEPLOYMENT_TARGET"] ?? ""
                    let module = (settings["PRODUCT_MODULE_NAME"].flatMap { $0.contains("$") ? nil : $0 } ?? name)
                        .map { $0.isLetter || $0.isNumber ? $0 : "_" }
                    #if arch(arm64)
                    let arch = "arm64"
                    #else
                    let arch = "x86_64"
                    #endif
                    var flags = ["-module-name", String(module), "-sdk", sdkPath, "-target", "\(arch)-apple-macosx\(deployment)"]
                    if let version = settings["SWIFT_VERSION"] {
                        flags += ["-swift-version", version.hasSuffix(".0") ? String(version.dropLast(2)) : version]
                    }
                    if let isolation = settings["SWIFT_DEFAULT_ACTOR_ISOLATION"] { flags.append("-default-isolation=" + isolation) }
                    for symbol in (settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] ?? "").split(whereSeparator: \.isWhitespace)
                    where !symbol.contains("$") { flags.append("-D" + symbol) }
                    if settings["ENABLE_TESTABILITY"] == "YES" { flags.append("-enable-testing") }
                    if settings["SWIFT_APPROACHABLE_CONCURRENCY"] == "YES" {
                        for feature in ["DisableOutwardActorInference", "InferSendableFromCaptures",
                                        "GlobalActorIsolatedTypesUsability", "InferIsolatedConformances", "NonisolatedNonsendingByDefault"] {
                            flags += ["-enable-upcoming-feature", feature]
                        }
                    }
                    if settings["SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY"] == "YES" {
                        flags += ["-enable-upcoming-feature", "MemberImportVisibility"]
                    }
                    let dependencies = try SwiftEditorDependencies(target: target, objects: objects, project: project)
                    flags += try await dependencies.flags(deployment: deployment, project: project, targetID: id)
                    let response = directory.appending(path: "\(commands.count).resp")
                    let text = (flags + files).map { "\"" + $0.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\"" }
                        .joined(separator: "\n")
                    try text.write(to: response, atomically: true, encoding: .utf8)
                    for path in files {
                        commands.append(["directory": root.path, "file": path, "arguments": ["swiftc", "@" + response.path]])
                    }
                    sources.formUnion(files)
                }
            }
            try JSONSerialization.data(withJSONObject: commands).write(to: directory.appending(path: "compile_commands.json"))
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
        files = sources
        let up = String(repeating: "../", count: root.pathComponents.count - 1)
        options = sources.isEmpty ? [] : ["--compilation-db-search-path", up + directory.path.dropFirst()]
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private static func settings(_ object: Object, _ objects: [String: Object]) -> [String: String] {
        guard let id = object["buildConfigurationList"] as? String,
              let ids = objects[id]?["buildConfigurations"] as? [String] else { return [:] }
        let configs = ids.compactMap { objects[$0] }
        let config = configs.first { $0["name"] as? String == "Debug" } ?? configs.first
        let values = config?["buildSettings"] as? Object ?? [:]
        return values.compactMapValues { ($0 as? [String])?.joined(separator: " ") ?? $0 as? String }
    }

    private static func paths(info: Object, objects: [String: Object], root: URL) -> [String: URL] {
        var paths = [String: URL]()
        func visit(_ id: String, in parent: URL) {
            guard paths[id] == nil, let object = objects[id] else { return }
            let base = object["sourceTree"] as? String == "SOURCE_ROOT" ? root : parent
            let path = (object["path"] as? String).map { base.appending(path: $0).standardized } ?? base
            guard path.pathComponents.starts(with: root.pathComponents),
                  path.resolvingSymlinksInPath().pathComponents.starts(with: root.resolvingSymlinksInPath().pathComponents) else { return }
            paths[id] = path
            for child in object["children"] as? [String] ?? [] { visit(child, in: path) }
        }
        if let group = info["mainGroup"] as? String { visit(group, in: root) }
        return paths
    }

    private static func members(_ id: String, _ target: Object, _ objects: [String: Object], _ paths: [String: URL]) -> Set<String> {
        var files = Set<String>()
        for phase in target["buildPhases"] as? [String] ?? [] where objects[phase]?["isa"] as? String == "PBXSourcesBuildPhase" {
            for entry in objects[phase]?["files"] as? [String] ?? [] {
                guard let ref = objects[entry]?["fileRef"] as? String, let url = paths[ref], url.pathExtension == "swift" else { continue }
                files.insert(url.path)
            }
        }
        for groupID in target["fileSystemSynchronizedGroups"] as? [String] ?? [] {
            guard let group = objects[groupID], let folder = paths[groupID],
                  let entries = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                               options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            var excluded = Set(group["explicitFolders"] as? [String] ?? [])
            for exception in group["exceptions"] as? [String] ?? [] where objects[exception]?["target"] as? String == id {
                excluded.formUnion(objects[exception]?["membershipExceptions"] as? [String] ?? [])
            }
            for case let file as URL in entries {
                guard let info = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      info.isSymbolicLink != true else { continue }
                if excluded.contains(String(file.path.dropFirst(folder.path.count + 1))) {
                    if info.isDirectory == true { entries.skipDescendants() }
                } else if file.pathExtension == "swift", info.isDirectory == false { files.insert(file.path) }
            }
        }
        return files
    }
}
