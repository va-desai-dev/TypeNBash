import Foundation

nonisolated struct LSPServerConfig: Sendable {
    let languageID: String
    let command: [String]

    static func forExtension(_ ext: String) -> Self? {
        switch ext.lowercased() {
        case "swift": return Self(languageID: "swift", command: ["/usr/bin/xcrun", "sourcekit-lsp"])
        case "html", "htm": return Self(languageID: "html", command: ["vscode-html-language-server", "--stdio"])
        case "css": return Self(languageID: "css", command: ["vscode-css-language-server", "--stdio"])
        case "ts", "tsx", "mts", "cts", "js", "jsx", "mjs", "cjs":
            let id = switch ext.lowercased() {
            case "jsx": "javascriptreact"
            case "tsx": "typescriptreact"
            case "js", "mjs", "cjs": "javascript"
            default: "typescript"
            }
            return Self(languageID: id, command: ["typescript-language-server", "--stdio"])
        case "json", "jsonc": return Self(languageID: ext.lowercased(), command: ["vscode-json-language-server", "--stdio"])
        case "yaml", "yml": return Self(languageID: "yaml", command: ["yaml-language-server", "--stdio"])
        case "java": return Self(languageID: "java", command: ["jdtls"])
        case "py": return Self(languageID: "python", command: ["pyright-langserver", "--stdio"])
        case "r": return Self(languageID: "r", command: ["R", "--slave", "-e", "languageserver::run()"])
        case "sh", "zsh", "bash": return Self(languageID: "shellscript", command: ["bash-language-server", "start"])
        default: return nil
        }
    }
}

nonisolated struct LSPPosition: Sendable, Equatable {
    let line: Int
    let character: Int
    var json: [String: Int] { ["line": line, "character": character] }

    init(_ line: Int, _ character: Int) {
        self.line = line
        self.character = character
    }

    init?(_ value: Any?) {
        guard let dict = value as? [String: Int], let line = dict["line"], let character = dict["character"],
              line >= 0, character >= 0 else { return nil }
        self.init(line, character)
    }
}

nonisolated struct LSPRange: Sendable, Equatable {
    let start: LSPPosition
    let end: LSPPosition
    var json: [String: [String: Int]] { ["start": start.json, "end": end.json] }

    init(_ start: LSPPosition, _ end: LSPPosition) {
        self.start = start
        self.end = end
    }

    init?(_ value: Any?) {
        guard let dict = value as? [String: Any], let start = LSPPosition(dict["start"]),
              let end = LSPPosition(dict["end"]) else { return nil }
        self.init(start, end)
    }
}

nonisolated struct LSPDiagnostic: Sendable {
    let range: LSPRange
    let message: String
    let severity: Int
}

nonisolated struct LSPCapabilities: Sendable {
    let incremental: Bool
    let save: Bool
    let includeText: Bool
    let triggers: [String]
    let completion: Bool
    let hover: Bool
    let definition: Bool
    let pullDiagnostics: Bool
    let xcodeSources: Set<String>?

    init(_ caps: [String: Any], xcodeSources: Set<String>? = nil) {
        self.xcodeSources = xcodeSources
        let sync = caps["textDocumentSync"] as? [String: Any]
        let saveOptions = sync?["save"] as? [String: Any]
        incremental = (sync?["change"] as? Int ?? caps["textDocumentSync"] as? Int) == 2
        save = saveOptions != nil || sync?["save"] as? Bool == true
        includeText = saveOptions?["includeText"] as? Bool == true
        let provider = caps["completionProvider"] as? [String: Any]
        completion = provider != nil
        triggers = provider?["triggerCharacters"] as? [String] ?? []
        hover = caps["hoverProvider"] as? Bool == true || caps["hoverProvider"] is [String: Any]
        definition = caps["definitionProvider"] as? Bool == true || caps["definitionProvider"] is [String: Any]
        pullDiagnostics = caps["diagnosticProvider"] is [String: Any]
    }
}

nonisolated enum LSPEvent: Sendable {
    case ready(LSPCapabilities)
    case failed(String)
    case diagnostics(URL, Int?, [LSPDiagnostic])
    case completion(Int, [CompletionItem], retryIfEmpty: Bool)
    case hover(Int, String?)
    case definition(Int, URL?, LSPRange?)
}
