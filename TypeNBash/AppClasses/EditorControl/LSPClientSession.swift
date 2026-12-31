import Foundation

/// One server per command in a project window. Only the serial queue touches
/// protocol state. A blocked server pipe cannot stall AppKit or response timers.
nonisolated final class LSPClientSession: @unchecked Sendable {
    private typealias Object = [String: Any]
    private let queue = DispatchQueue(label: "TypeNBash.language")
    private let writer = DispatchQueue(label: "TypeNBash.language.stdin")
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var preparation: Task<Void, Never>?
    private var swiftBuild: XcodeSwiftBuild?
    private var buffer = Data()
    private var nextID = 0
    private var pending: [String: (id: Int, reply: (Any?) -> Void)] = [:]
    private var stopped = false
    private let deliver: @MainActor @Sendable (LSPClientSession, LSPEvent) -> Void

    init(deliver: @escaping @MainActor @Sendable (LSPClientSession, LSPEvent) -> Void) {
        self.deliver = deliver
    }

    private func emit(_ event: LSPEvent) {
        DispatchQueue.main.async { self.deliver(self, event) }
    }

    func start(root: URL, config: LSPServerConfig) {
        queue.async { [self] in
            guard !stopped else { return }
            guard config.languageID == "swift" else { launch(root, config); return }
            preparation = Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    let build = try await XcodeSwiftBuild(root: root)
                    try Task.checkCancellation()
                    self?.queue.async { [weak self] in
                        guard let self, !self.stopped else { return }
                        self.swiftBuild = build
                        self.launch(root, config)
                    }
                } catch is CancellationError {
                } catch {
                    self?.queue.async { [weak self] in
                        guard let self, !self.stopped else { return }
                        self.stopped = true
                        self.emit(.failed("Swift project · " + error.localizedDescription))
                    }
                }
            }
        }
    }

    private func launch(_ root: URL, _ config: LSPServerConfig) {
        process.environment = LanguageTools.environment
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        var command = config.command
        command[0] = LanguageServerPackage.executable(command[0])
        process.arguments = command + (swiftBuild?.options ?? [])
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil }
            self?.queue.async { [weak self] in
                if chunk.isEmpty { self?.fail() } else { self?.ingest(chunk) }
            }
        }
        process.terminationHandler = { [weak self] _ in
            self?.queue.async { [weak self] in self?.fail() }
        }
        do { try process.run() } catch { fail(); return }
        let params: Object = [
            "processId": ProcessInfo.processInfo.processIdentifier,
            "rootUri": root.absoluteString,
            "workspaceFolders": [["uri": root.absoluteString, "name": root.lastPathComponent]],
            "capabilities": [
                "general": ["positionEncodings": ["utf-16"]],
                "textDocument": [
                    "completion": ["contextSupport": true, "completionItem": ["snippetSupport": false]],
                    "hover": ["contentFormat": ["plaintext"]],
                    "publishDiagnostics": ["versionSupport": true],
                    "diagnostic": [:] as Object
                ] as Object
            ] as Object
        ]
        request("initialize", params, timeout: 25) { [weak self] result in
            guard let self, let caps = (result as? Object)?["capabilities"] as? Object,
                  (caps["positionEncoding"] as? String ?? "utf-16") == "utf-16" else {
                self?.fail()
                return
            }
            self.notify("initialized", [:])
            self.emit(.ready(LSPCapabilities(caps, xcodeSources: self.swiftBuild?.files)))
        }
    }

    func open(_ url: URL, language: String, version: Int, text: String) {
        queue.async {
            self.notify("textDocument/didOpen", ["textDocument": [
                "uri": url.absoluteString, "languageId": language, "version": version, "text": text
            ] as Object])
        }
    }

    func change(_ url: URL, version: Int, range: LSPRange?, text: String) {
        queue.async {
            var edit: Object = ["text": text]
            edit["range"] = range?.json
            self.notify("textDocument/didChange", [
                "textDocument": ["uri": url.absoluteString, "version": version] as Object,
                "contentChanges": [edit]
            ])
        }
    }

    func save(_ url: URL, text: String?) {
        queue.async {
            var params: Object = ["textDocument": ["uri": url.absoluteString]]
            params["text"] = text
            self.notify("textDocument/didSave", params)
        }
    }

    func close(_ url: URL) {
        queue.async {
            for method in Array(self.pending.keys) where method.hasPrefix("textDocument/") { self.cancel(method) }
            self.notify("textDocument/didClose", ["textDocument": ["uri": url.absoluteString]])
        }
    }

    func query(_ method: String, url: URL, position: LSPPosition?, token: Int,
               trigger: String? = nil, prefix: String = "", retryIfEmpty: Bool = false) {
        queue.async { [self] in
            var params: Object = ["textDocument": ["uri": url.absoluteString]]
            params["position"] = position?.json
            if method == "completion" {
                var context: Object = ["triggerKind": trigger == nil ? 1 : 2]
                context["triggerCharacter"] = trigger
                params["context"] = context
            }
            request("textDocument/" + method, params) { [weak self] result in
                guard let self else { return }
                let object = result as? Object
                switch method {
                case "completion":
                    let list = object?["items"] as? [Object] ?? result as? [Object] ?? []
                    emit(.completion(token, Self.completions(list, prefix: prefix), retryIfEmpty: retryIfEmpty))
                case "hover":
                    let contents = object?["contents"]
                    let parts = contents as? [Any] ?? [contents as Any]
                    let text = parts.compactMap { $0 as? String ?? ($0 as? Object)?["value"] as? String }
                        .joined(separator: "\n")
                    let display = text.components(separatedBy: "\n")
                        .filter { !$0.hasPrefix("```") }.joined(separator: "\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    emit(.hover(token, display.isEmpty ? nil : display))
                case "definition":
                    let location = object ?? (result as? [Object])?.first
                    let uri = location?["uri"] as? String ?? location?["targetUri"] as? String
                    let range = LSPRange(location?["range"] ?? location?["targetSelectionRange"])
                    emit(.definition(token, uri.flatMap(URL.init(string:)), range))
                case "diagnostic":
                    if let items = object?["items"] as? [Object] {
                        emit(.diagnostics(url, token, Self.diagnostics(items)))
                    }
                default: break
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            preparation?.cancel()
            guard process.isRunning else { stopped = true; return }
            pending.removeAll()
            swiftBuild = nil
            request("shutdown", [:], timeout: 2) { [weak self] _ in
                self?.notify("exit", [:])
                self?.stopped = true
            }
            queue.asyncAfter(deadline: .now() + 3) { [self] in
                stopped = true
                output.fileHandleForReading.readabilityHandler = nil
                if process.isRunning { process.terminate() }
            }
        }
    }

    private func fail() {
        guard !stopped else { return }
        stopped = true
        swiftBuild = nil
        output.fileHandleForReading.readabilityHandler = nil
        pending.removeAll()
        if process.isRunning { process.terminate() }
        let command = process.arguments?.prefix(while: { !$0.hasPrefix("-") })
        emit(.failed(command?.last ?? "language server"))
    }

    private func cancel(_ method: String) {
        if let old = pending.removeValue(forKey: method) {
            notify("$/cancelRequest", ["id": old.id])
        }
    }

    private func request(_ method: String, _ params: Object, timeout: Int = 6, reply: @escaping (Any?) -> Void) {
        guard !stopped else { return }
        cancel(method)
        nextID += 1
        let id = nextID
        pending[method] = (id, reply)
        send(["id": id, "method": method, "params": params])
        queue.asyncAfter(deadline: .now() + .seconds(timeout)) { [weak self] in
            guard let self, let entry = self.pending[method], entry.id == id else { return }
            self.cancel(method)
            entry.reply(nil)
        }
    }

    private func notify(_ method: String, _ params: Object) {
        send(["method": method, "params": params])
    }

    private func send(_ fields: Object) {
        guard !stopped else { return }
        var json = fields
        json["jsonrpc"] = "2.0"
        guard let body = try? JSONSerialization.data(withJSONObject: json) else { fail(); return }
        let packet = Data("Content-Length: \(body.count)\r\n\r\n".utf8) + body
        writer.async { [weak self] in
            do { try self?.input.fileHandleForWriting.write(contentsOf: packet) }
            catch { self?.queue.async { [weak self] in self?.fail() } }
        }
    }

    private func ingest(_ chunk: Data) {
        guard !stopped else { return }
        buffer.append(chunk)
        let separator = Data("\r\n\r\n".utf8)
        while let header = buffer.range(of: separator) {
            let lines = String(decoding: buffer[..<header.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            guard let field = lines.first(where: { $0.lowercased().hasPrefix("content-length:") }),
                  let size = Int(field.dropFirst(15).trimmingCharacters(in: .whitespaces)),
                  (0...16_777_216).contains(size) else { fail(); return }
            let end = header.upperBound + size
            guard buffer.endIndex >= end else { return }
            let data = buffer[header.upperBound..<end]
            buffer.removeSubrange(buffer.startIndex..<end)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? Object else { fail(); return }
            if let method = json["method"] as? String {
                let params = json["params"] as? Object
                if let id = json["id"] {
                    if method == "workspace/configuration" {
                        let count = (params?["items"] as? [Any])?.count ?? 0
                        send(["id": id, "result": Array(repeating: NSNull(), count: count)])
                    } else {
                        send(["id": id, "error": ["code": -32601, "message": "Unsupported request"] as Object])
                    }
                } else if method == "textDocument/publishDiagnostics",
                          let uri = params?["uri"] as? String, let url = URL(string: uri),
                          let items = params?["diagnostics"] as? [Object] {
                    emit(.diagnostics(url, params?["version"] as? Int, Self.diagnostics(items)))
                }
            } else if let id = json["id"] as? Int, let key = pending.first(where: { $0.value.id == id })?.key {
                pending.removeValue(forKey: key)?.reply(json["result"])
            }
        }
        if buffer.count > 8192 { fail() }
    }

    private static func diagnostics(_ list: [Object]) -> [LSPDiagnostic] {
        list.prefix(500).compactMap {
            guard let range = LSPRange($0["range"]), let message = $0["message"] as? String else { return nil }
            return LSPDiagnostic(range: range, message: message, severity: $0["severity"] as? Int ?? 1)
        }
    }

    private static func completions(_ list: [Object], prefix: String) -> [CompletionItem] {
        let matches = list.compactMap { item -> (String, CompletionItem)? in
            guard let label = item["label"] as? String, item["insertTextFormat"] as? Int != 2 else { return nil }
            let filter = item["filterText"] as? String ?? label
            guard prefix.isEmpty || filter.localizedCaseInsensitiveContains(prefix) else { return nil }
            let edit = item["textEdit"] as? Object
            let range = LSPRange(edit?["range"] ?? edit?["replace"])
            guard edit == nil || range != nil else { return nil }
            let insert = edit?["newText"] as? String ?? item["insertText"] as? String ?? label
            let symbol = switch item["kind"] as? Int {
            case 2, 3, 4: "f.cursive"
            case 5, 6, 10: "cube"
            case 7, 22: "square.stack.3d.up"
            case 14: "k.square"
            default: "textformat"
            }
            return (item["sortText"] as? String ?? label,
                    CompletionItem(label: label, insertText: insert, detail: item["detail"] as? String,
                                   symbolName: symbol, edit: range))
        }
        return matches.sorted { $0.0 < $1.0 }.prefix(500).map(\.1)
    }
}
