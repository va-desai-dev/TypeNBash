import SwiftUI

struct AgentSettingsPane: View {
    @Bindable private var settings = AgentSettings.shared
    var body: some View {
        Form {
            Section("Connection") {
                Picker("Server", selection: $settings.preset) {
                    ForEach(AgentConnectionPreset.allCases) {
                        Label($0.title, image: $0.icon)
                            .labelStyle(.titleAndIcon)
                            .tag($0)
                    }
                }
                .tint(Color.primary)
                .pickerStyle(.menu)
                if settings.preset.isCustom {
                    Picker("Format", selection: $settings.connection.kind) {
                        ForEach(AgentProviderKind.allCases) {
                            Label($0.title, image: $0.icon)
                                .labelStyle(.titleAndIcon)
                                .tag($0)
                        }
                    }
                    .tint(Color.primary)
                    .pickerStyle(.menu)
                    TextField("Base URL", text: $settings.connection.baseURL, prompt: Text("https://example.com/v1"))
                        .autocorrectionDisabled()
                }
                Text(settings.endpointDescription).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                TextField("Model ID", text: $settings.connection.model).autocorrectionDisabled()
                Text("Use a model that supports tools. Changes apply to new conversations.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Authentication") {
                if settings.connection.authentication == .chatGPT {
                    HStack {
                        if settings.isSigningIn {
                            ProgressView().controlSize(.small)
                            Button("Cancel Sign-In", action: settings.cancelChatGPTSignIn)
                        } else {
                            Button(settings.hasKey ? "Sign In Again" : "Continue with ChatGPT", action: settings.signInWithChatGPT)
                            if settings.hasKey { Button("Sign Out", role: .destructive, action: settings.forgetKey) }
                        }
                    }
                } else if settings.connection.authentication == .none {
                    Text("No API key needed.").foregroundStyle(.secondary)
                } else {
                    SecureField(settings.hasKey ? "Replace saved API key" : (settings.preset.isCustom ? "API key (optional)" : "API key"),
                                text: $settings.apiKey)
                    HStack {
                        Button("Save Key", action: settings.saveKey).disabled(settings.apiKey.isEmpty)
                        if settings.hasKey { Button("Forget Key", role: .destructive, action: settings.forgetKey) }
                    }
                }
                if !settings.status.isEmpty { Text(settings.status).font(.caption).textSelection(.enabled) }
            }
            Section {
                Text("Prompts and files read by the agent go to the selected server. Local models need no paid API account. API keys stay in Keychain and are scoped to the endpoint.")
                Text("Local commands are available only in the DMG edition and require approval. They run with the app’s operating-system privileges; the working directory does not confine them.")
            }.font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .task { settings.refresh() }
        .onDisappear { settings.apiKey = "" }
        .scrollContentBackground(.hidden)
    }
}
