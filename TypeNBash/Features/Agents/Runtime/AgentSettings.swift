import Foundation
import Observation
import Security

nonisolated struct AgentCredentialStore {
    var service = "com.TypeNBash.agent-api-keys"
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
    func read(_ account: String) throws -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            throw AgentFailure("Cannot read the credential from Keychain (\(status)).")
        }
        return value
    }
    func save(_ key: String, for account: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else { throw AgentFailure("Enter a credential without spaces or line breaks.") }
        let value: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(query(account) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(account).merging(value) { _, new in new }
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AgentFailure("Cannot save credential (\(status)).") }
    }
    func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AgentFailure("Cannot remove credential (\(status)).") }
    }
}

@MainActor @Observable
final class AgentSettings {
    static let shared = AgentSettings()
    private let defaults: UserDefaults
    private let credentials: AgentCredentialStore
    private var connections: [String: AgentConnection]
    var preset: AgentConnectionPreset {
        didSet { defaults.set(preset.rawValue, forKey: "agent.connection.preset"); refresh() }
    }
    var connection: AgentConnection {
        get { Self.resolve(preset, connections[preset.rawValue]) }
        set {
            let previous = connection
            connections[preset.rawValue] = Self.resolve(preset, newValue)
            // Keep invalid URL drafts in memory, not persisted with embedded secrets.
            if (try? newValue.apiBaseURL()) != nil,
               let data = try? JSONEncoder().encode(connections.filter { (try? $0.value.apiBaseURL()) != nil }) {
                defaults.set(data, forKey: "agent.connections")
            }
            if previous.baseURL != newValue.baseURL || previous.authentication != newValue.authentication { refresh() }
        }
    }
    var apiKey = ""
    private(set) var status = ""
    private(set) var hasKey = false
    private(set) var isSigningIn = false
    private var signIn: Task<Void, Never>?
    var endpointDescription: String { (try? connection.endpoint().absoluteString) ?? "Enter a valid Base URL." }

    var availableModels: [String] = []
    var isFetchingModels = false

    init(defaults: UserDefaults = .standard, credentials: AgentCredentialStore = .init()) {
        self.defaults = defaults; self.credentials = credentials
        var saved = defaults.data(forKey: "agent.connections")
            .flatMap { try? JSONDecoder().decode([String: AgentConnection].self, from: $0) } ?? [:]
        // The former "engrai" server preset was just a custom Chat Completions endpoint.
        if saved[AgentConnectionPreset.custom.rawValue] == nil, let legacy = saved.removeValue(forKey: "engrai") {
            saved[AgentConnectionPreset.custom.rawValue] = legacy
        }
        connections = saved
        let stored = defaults.string(forKey: "agent.connection.preset")
        preset = stored == "engrai" ? .custom : AgentConnectionPreset(rawValue: stored ?? "")
            ?? AgentConnectionPreset(rawValue: defaults.string(forKey: "agent.provider") ?? "") ?? .custom
        for (preset, key) in [(AgentConnectionPreset.openAI, "agent.openai.model"), (.anthropic, "agent.anthropic.model")] {
            if connections[preset.rawValue] == nil, let model = defaults.string(forKey: key) {
                var connection = preset.connection; connection.model = model
                connections[preset.rawValue] = connection
            }
        }
    }

    func fetchModels() async {
        struct ModelItem: Decodable {
            let id: String?
            let slug: String?
            let name: String?
            let model: String?
            let visibility: String?

            var resolvedID: String? {
                if let visibility, visibility != "list" { return nil }
                return slug ?? id ?? model ?? name
            }
        }

        struct ModelsWrapper: Decodable {
            let data: [ModelItem]?
            let models: [ModelItem]?
        }

        let url: URL
        let token: String

        if connection.authentication == .chatGPT {
            url = URL(string: "https://api.openai.com/v1/models")!
            do {
                token = try await ChatGPTAuth.shared.accessToken()
            } catch {
                status = error.localizedDescription
                return
            }
        } else {
            guard let baseURL = try? connection.apiBaseURL() else {
                status = "Invalid Base URL"
                return
            }
            url = baseURL.appendingPathComponent("models")
            let trimmedDraft = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let savedToken = (try? credentials.read(connection.credentialAccount())) ?? ""
            token = !trimmedDraft.isEmpty ? trimmedDraft : savedToken
        }

        isFetchingModels = true
        defer { isFetchingModels = false }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15

        if connection.authentication == .anthropicKey {
            request.setValue(token, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        print(request.allHTTPHeaderFields as Any)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return }

            guard (200...299).contains(http.statusCode) else {
                status = Self.cleanHTTPError(statusCode: http.statusCode, data: data)
                return
            }

            if let wrapper = try? JSONDecoder().decode(ModelsWrapper.self, from: data),
               let items = wrapper.models ?? wrapper.data {
                availableModels = items.compactMap(\.resolvedID)
            } else if let rawList = try? JSONDecoder().decode([ModelItem].self, from: data) {
                availableModels = rawList.compactMap(\.resolvedID)
            } else if let rawStrings = try? JSONDecoder().decode([String].self, from: data) {
                availableModels = rawStrings
            } else {
                status = "Could not read the model list from this server."
                return
            }

            status = "Loaded \(availableModels.count) models"
            if connection.model.isEmpty, let first = availableModels.first {
                connection.model = first
            }
        } catch let urlError as URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                status = "No internet connection."
            case .timedOut:
                status = "Connection timed out."
            case .cannotFindHost, .cannotConnectToHost:
                status = "Could not reach the server."
            case .secureConnectionFailed, .serverCertificateUntrusted:
                status = "Secure connection failed."
            default:
                status = "Network error while loading models."
            }
        } catch {
            status = "Could not load models."
        }
    }

    private static func cleanHTTPError(statusCode: Int, data: Data) -> String {
        struct APIErrorEnvelope: Decodable {
            struct Detail: Decodable { let message: String? }
            let error: Detail?
            let message: String?
        }

        if let decoded = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data),
           let msg = (decoded.error?.message ?? decoded.message)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !msg.isEmpty {
            return msg
        }

        switch statusCode {
        case 401, 403:
            return "Authentication failed. Check your API key or sign-in."
        case 404:
            return "Models endpoint not found at this URL."
        case 429:
            return "Rate limited by server. Try again shortly."
        case 500...599:
            return "Server error (\(statusCode))."
        default:
            return "Request failed (\(statusCode))."
        }
    }


    /// Fixed presets keep only the user's model; their endpoint always comes
    /// from the preset. Custom keeps everything, with the authentication header
    /// implied by the format.
    private static func resolve(_ preset: AgentConnectionPreset, _ stored: AgentConnection?) -> AgentConnection {
        var resolved = preset.connection
        guard let stored else { return resolved }
        if preset.isCustom {
            resolved = stored
            resolved.name = preset.title
            resolved.authentication = stored.kind == .anthropic ? .anthropicKey : .bearer
        } else if !stored.model.isEmpty {
            resolved.model = stored.model
        }
        return resolved
    }
    func refresh() {
        apiKey = ""; status = ""; hasKey = false
        guard connection.authentication != .none else { return }
        if connection.authentication == .chatGPT {
            do {
                let account = try ChatGPTAccount.load(from: credentials)
                hasKey = account?.isSignedIn ?? false
                if let account, hasKey { status = Self.describe(account) }
            } catch { status = error.localizedDescription }
            return
        }
        do { hasKey = try credentials.read(connection.credentialAccount()) != nil }
        catch { status = error.localizedDescription }
    }
    func saveKey() {
        do {
            try credentials.save(apiKey, for: connection.credentialAccount())
            apiKey = ""
            Task {
                await fetchModels()
            }
            hasKey = true
            status = "Credential saved in Keychain for this endpoint."
        } catch { status = error.localizedDescription }
    }
    func signInWithChatGPT() {
        guard !isSigningIn else { return }
        isSigningIn = true; status = "Finish signing in with ChatGPT in your browser."
        signIn = Task {
            do {
                let account = try await ChatGPTAuth.shared.signIn()
                hasKey = account.isSignedIn; status = Self.describe(account)
            } catch is CancellationError { status = "ChatGPT sign-in cancelled." }
            catch { status = error.localizedDescription }
            isSigningIn = false; signIn = nil
        }
    }
    func cancelChatGPTSignIn() { signIn?.cancel() }
    private static func describe(_ account: ChatGPTAccount) -> String {
        account.canUsePlan
            ? "Signed in as \(account.email). Eligible agent requests use your ChatGPT plan, separate from any TypeNBash charges. Manage usage in ChatGPT settings."
            : "Signed in as \(account.email), but ChatGPT plan usage wasn’t granted. Sign in again to enable it, or use an API key."
    }
    func forgetKey() {
        if connection.authentication == .chatGPT {
            Task {
                do { status = try await ChatGPTAuth.shared.signOut(); hasKey = false }
                catch { status = error.localizedDescription }
            }
            return
        }
        do { try credentials.delete(connection.credentialAccount()); apiKey = ""; hasKey = false; status = "Credential removed." }
        catch { status = error.localizedDescription }
    }
    /// ChatGPT access tokens expire hourly, so callers pass a fresh one in.
    func makeProvider(connection: AgentConnection, token: String? = nil) throws -> AgentHTTPProvider {
        let key = try token ?? (connection.authentication == .none || connection.authentication == .chatGPT ? ""
            : credentials.read(connection.credentialAccount()) ?? "")
        let provider = AgentHTTPProvider(connection: connection, key: key)
        _ = try provider.request(history: [], tools: [])
        return provider
    }
}
