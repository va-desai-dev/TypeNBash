import SwiftUI

/// The sidebar's Agents panel: the project agent's conversations.
struct AgentsSidebar: View {
    let agent: AgentSession?
    let onOpenChat: () -> Void

    var body: some View {
        if let agent {
            AgenticChatList(session: agent) { _ in onOpenChat() }
                .id(ObjectIdentifier(agent))
                .safeAreaBar(edge: .top) {
                    PaneBar(showsDivider: false, isTransparent: true) {
                        Button { agent.startNewChat() } label: {
                            Text("New Conversation")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .tint(.clear)
                        .buttonStyle(.glass(.regular))
                        .controlSize(.large)
                    }
                }
        } else {
            ContentUnavailableView(
                "No Project Open",
                systemImage: "folder",
                description: Text("Agents work inside a project's folder.")
            )
        }
    }
}
