import CryptoKit
import Foundation

/// Build a dependency-only SwiftPM target in the app cache. The checkout's
/// manifests, lockfiles and app target remain untouched.
nonisolated struct SwiftEditorDependencies {
    private var packages = [String: String]()
    private var products = [String]()

    init(target: XcodeSwiftBuild.Object, objects: [String: XcodeSwiftBuild.Object], project: URL) throws {
        for id in target["packageProductDependencies"] as? [String] ?? [] {
            guard let product = objects[id], let name = product["productName"] as? String,
                  let key = product["package"] as? String, let package = objects[key] else {
                throw LanguageToolError(message: "Missing Swift package reference")
            }
            let identity: String
            if let path = package["relativePath"] as? String {
                let folder = project.deletingLastPathComponent().appending(path: path).standardized
                identity = folder.lastPathComponent
                packages[key] = ".package(path: \(String(reflecting: folder.path)))"
            } else if let url = package["repositoryURL"] as? String,
                      let repo = URL(string: url), repo.scheme == "https",
                      let rule = package["requirement"] as? [String: String] {
                identity = repo.deletingPathExtension().lastPathComponent
                let constraint: String
                switch (rule["kind"], rule["minimumVersion"]) {
                case ("upToNextMajorVersion", let v?): constraint = "from: \(String(reflecting: v))"
                case ("upToNextMinorVersion", let v?): constraint = ".upToNextMinor(from: \(String(reflecting: v)))"
                case ("versionRange", let v?) where rule["maximumVersion"] != nil:
                    constraint = "\(String(reflecting: v))..<\(String(reflecting: rule["maximumVersion"]!))"
                case ("exactVersion", _): constraint = "exact: \(String(reflecting: rule["version"] ?? ""))"
                case ("branch", _): constraint = "branch: \(String(reflecting: rule["branch"] ?? ""))"
                case ("revision", _): constraint = "revision: \(String(reflecting: rule["revision"] ?? ""))"
                default: throw LanguageToolError(message: "Unsupported Swift package requirement for \(name)")
                }
                packages[key] = ".package(url: \(String(reflecting: url)), \(constraint))"
            } else {
                throw LanguageToolError(message: "Unsupported Swift package source for \(name)")
            }
            products.append(".product(name: \(String(reflecting: name)), package: \(String(reflecting: identity)))")
        }
    }

    func flags(deployment: String, project: URL, targetID: String) async throws -> [String] {
        guard !packages.isEmpty else { return [] }
        let key = SHA256.hash(data: Data((project.path + "/" + targetID).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let root = URL.cachesDirectory.appending(path: "TypeNBash/Swift/\(key)")
        let source = root.appending(path: "Sources/EditorDependencies")
        let manager = FileManager.default
        try manager.createDirectory(at: source, withIntermediateDirectories: true)
        let manifest = """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(name: "EditorDependencies",
            platforms: [.macOS(\(String(reflecting: deployment.isEmpty ? "26.0" : deployment)))],
            dependencies: [\(packages.values.sorted().joined(separator: ", "))],
            targets: [.target(name: "EditorDependencies", dependencies: [\(products.joined(separator: ", "))])])
        """
        let file = root.appending(path: "Package.swift")
        if (try? String(contentsOf: file, encoding: .utf8)) != manifest {
            try manifest.write(to: file, atomically: true, encoding: .utf8)
            try Data().write(to: source.appending(path: "Empty.swift"), options: .atomic)
        }
        var command = ["swift", "build", "--build-system", "swiftbuild", "--target", "EditorDependencies",
                       "--jobs", "4", "--disable-index-store"]
        let pins = project.appending(path: "project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        if let data = try? Data(contentsOf: pins) {
            let lock = root.appending(path: "Package.resolved")
            if (try? Data(contentsOf: lock)) != data { try data.write(to: lock, options: .atomic) }
            command.append("--force-resolved-versions")
        }
        _ = try await LanguageTools.run(command, in: root)
        let debug = root.appending(path: ".build/debug").resolvingSymlinksInPath()
        var result = ["-I", debug.path, "-F", debug.path]
        let maps = root.appending(path: ".build/out/Intermediates.noindex/GeneratedModuleMaps")
        for map in (try? manager.contentsOfDirectory(at: maps, includingPropertiesForKeys: nil)) ?? [] where map.pathExtension == "modulemap" {
            result += ["-Xcc", "-fmodule-map-file=\(map.path)"]
        }
        return result
    }
}
