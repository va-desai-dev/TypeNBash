import Foundation
import SwiftData

@Model
final class StoredAgentConversation {
    @Attribute(.unique) var id: UUID
    var workspace: String
    var updated: Date
    var snapshot: Data
    init(id: UUID, workspace: String, snapshot: Data) {
        self.id = id; self.workspace = workspace; self.snapshot = snapshot; updated = .now
    }
}

nonisolated struct AgentSessionSnapshot: Identifiable, Codable, Sendable {
    var id = UUID()
    var provider: AgentProviderKind
    var model: String
    var connection: AgentConnection?
    var messages: [ChatMessage] = []
    var conversation = AgentConversation()
    var changes: [AgentFileChange] = []
    var customTitle: String? = nil
    var updatedAt: Date? = nil


    var formattedUpdatedAt: String {
        let date = updatedAt ?? .now
        let calendar = Calendar.current
        let timeString = date.formatted(date: .omitted, time: .shortened)

        if calendar.isDateInToday(date) {
            return "Today, \(timeString)"
        } else if calendar.isDateInYesterday(date) {
            return "Yesterday, \(timeString)"
        } else {
            return date.formatted(.dateTime.month(.abbreviated).day()) + ", \(timeString)"
        }
    }

    var name: String {
        if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customTitle
        }
        guard let firstUserMessage = messages.first(where: { $0.role == .user }) else {
            return "New Conversation"
        }
        return Self.makeTitle(from: firstUserMessage)
    }
}


private extension AgentSessionSnapshot {
    nonisolated static func makeTitle(from message: ChatMessage) -> String {
        // Pull text from blocks (or liveText if blocks is empty)
        let rawText: String = {
            if !message.liveText.isEmpty { return message.liveText }
            for block in message.blocks {
                if case .text(let text) = block.kind, !text.isEmpty {
                    return text
                }
            }
            return ""
        }()

        // 1. Drop fenced code blocks and normalize whitespace
        let withoutCode = rawText
            .components(separatedBy: "```")
            .enumerated()
            .filter { $0.offset.isMultiple(of: 2) }
            .map(\.element)
            .joined(separator: " ")

        var cleaned = withoutCode
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")


        guard !cleaned.isEmpty else { return "New Conversation" }

        // 2. Strip common conversational prefixes (case-insensitive)
        let prefixes = [
            "can you ", "could you ", "please ", "hey ", "hi ",
            "help me ", "i need to ", "i want to ", "how do i ", "how can i "
        ]
        let lower = cleaned.lowercased()
        for prefix in prefixes where lower.hasPrefix(prefix) {
            cleaned = String(cleaned.dropFirst(prefix.count))
            break
        }

        // 3. Cut at first sentence break if early
        if let sentenceEnd = cleaned.firstIndex(where: { $0 == "." || $0 == "?" || $0 == "!" }) {
            let candidate = String(cleaned[..<sentenceEnd]).trimmingCharacters(in: .whitespaces)
            if candidate.count >= 12 {
                cleaned = candidate
            }
        }

        // 4. Capitalize first character and clamp on a word boundary (~52 chars)
        cleaned = cleaned.prefix(1).uppercased() + cleaned.dropFirst()
        let maxLength = 52
        if cleaned.count > maxLength {
            let prefix = cleaned.prefix(maxLength)
            if let lastSpace = prefix.lastIndex(of: " ") {
                cleaned = String(prefix[..<lastSpace]) + "…"
            } else {
                cleaned = String(prefix) + "…"
            }
        }

        return cleaned
    }
}

@MainActor
final class AgentConversationStore {
    static let shared: Result<AgentConversationStore, Error> = Result { try AgentConversationStore() }
    private let container: ModelContainer
    init(inMemory: Bool = false) throws {
        container = try ModelContainer(for: StoredAgentConversation.self,
            configurations: ModelConfiguration("AgentConversations", isStoredInMemoryOnly: inMemory))
    }
    func latest(workspace: String) throws -> AgentSessionSnapshot? {
        var query = FetchDescriptor<StoredAgentConversation>(predicate: #Predicate { $0.workspace == workspace },
            sortBy: [SortDescriptor(\.updated, order: .reverse)])
        query.fetchLimit = 1
        guard let record = try container.mainContext.fetch(query).first else { return nil }
        return try JSONDecoder().decode(AgentSessionSnapshot.self, from: record.snapshot)
    }
    /// Persists the snapshot without touching its recency. `updatedAt` is the
    /// time of the last message (stamped by `AgentSession` when a message is
    /// sent), so opening, switching away from, or checkpointing a chat never
    /// reorders the list.
    func save(_ snapshot: AgentSessionSnapshot, workspace: String) throws {
        let id = snapshot.id
        let query = FetchDescriptor<StoredAgentConversation>(predicate: #Predicate { $0.id == id })
        let existing = try container.mainContext.fetch(query).first
        var stamped = snapshot
        // Legacy snapshots carry no timestamp; inherit the record's so they keep their place.
        if stamped.updatedAt == nil { stamped.updatedAt = existing?.updated ?? .now }
        let activity = stamped.updatedAt ?? .now
        let data = try JSONEncoder().encode(stamped)
        if let record = existing {
            record.snapshot = data
            record.updated = activity
        } else {
            let record = StoredAgentConversation(id: id, workspace: workspace, snapshot: data)
            record.updated = activity
            container.mainContext.insert(record)
        }
        try container.mainContext.save()
    }


    func all(workspace: String) throws -> [AgentSessionSnapshot] {
        let query = FetchDescriptor<StoredAgentConversation>(
            predicate: #Predicate { $0.workspace == workspace },
            sortBy: [SortDescriptor(\.updated, order: .reverse)]
        )
        let records = try container.mainContext.fetch(query)
        return records.compactMap { record in
            guard var snapshot = try? JSONDecoder().decode(AgentSessionSnapshot.self, from: record.snapshot) else {
                return nil
            }
            if snapshot.updatedAt == nil {
                snapshot.updatedAt = record.updated
            }
            return snapshot
        }
    }

    func load(id: UUID) throws -> AgentSessionSnapshot? {
        let query = FetchDescriptor<StoredAgentConversation>(
            predicate: #Predicate { $0.id == id }
        )
        guard let record = try container.mainContext.fetch(query).first else { return nil }
        return try JSONDecoder().decode(AgentSessionSnapshot.self, from: record.snapshot)
    }

    func delete(id: UUID) throws {
        let query = FetchDescriptor<StoredAgentConversation>(
            predicate: #Predicate { $0.id == id }
        )
        if let record = try container.mainContext.fetch(query).first {
            container.mainContext.delete(record)
            try container.mainContext.save()
        }
    }

}

/// Registered models are weak so closing a window releases its editor. All
/// open windows participate in the last-moment conflict check and refresh.
@MainActor
final class AgentEditorCoordinator {
    static let shared = AgentEditorCoordinator()
    private let models = NSHashTable<FileBrowserModel>.weakObjects()
    func register(_ model: FileBrowserModel) { models.add(model) }
    func commit(_ change: AgentFileChange, access: any AgentFileAccess) async throws {
        let url = access.root.appendingPathComponent(change.path).standardizedFileURL
        // Remote paths are the host's, so they are compared only with editors
        // on the same connection and never resolved against this Mac.
        let remote = (access as? AgentRemoteWorkspaceAccess)?.fileSystem
        let open = models.allObjects.filter { model in
            guard let remote else {
                return !(model.fileSystem is SSHWorkspaceFileSystem)
                    && model.selectedFile?.resolvingSymlinksInPath().standardizedFileURL == url
            }
            return model.fileSystem === remote && model.selectedFile?.standardizedFileURL == url
        }
        for model in open {
            guard !model.hasUnsavedChanges, !model.isSaving else { throw AgentFailure("This file has unsaved edits or is being saved in an editor window.") }
            switch model.preview {
            case .text, .markdown: break
            default: throw AgentFailure("Close this file’s preview before allowing the agent to edit it.")
            }
        }
        try await access.commit(change)
        for model in models.allObjects { model.refresh() }
        // A remote commit suspends; never reload over typing that began meanwhile.
        for model in open where !model.hasUnsavedChanges && !model.isSaving {
            model.select(WorkspaceFileEntry(url: url, isDirectory: false, byteCount: nil))
        }
    }
}
