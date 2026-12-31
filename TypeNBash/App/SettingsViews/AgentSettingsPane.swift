import SwiftUI

struct AgentSettingsPane: View {
    @Bindable private var settings = AgentSettings.shared
    var body: some View {
        Form {
            Section {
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
                if settings.connection.authentication != .chatGPT, settings.connection.authentication != .none {
                    SecureField(settings.hasKey ? "Replace saved API key" : (settings.preset.isCustom ? "API key (optional)" : "API key"), text: $settings.apiKey)
                }
                modelPicker
            } header: {
                HStack {
                    Text("Connection")
                    Spacer()
                    InfoButton("Use a model and endpoint that can support tool calling. Changes apply to new conversations.")
                }
            } footer: {
                if settings.connection.authentication != .none {
                    HStack {
                        if !settings.status.isEmpty { Text(settings.status).font(.caption).textSelection(.enabled)
                        }
                        Spacer()
                        if settings.connection.authentication == .chatGPT {
                            if settings.isSigningIn {
                                ProgressView().controlSize(.small)
                                Button("Cancel Sign-In", action: settings.cancelChatGPTSignIn)
                            } else {
                                Button(settings.hasKey ? "Sign In Again" : "Continue with ChatGPT", action: settings.signInWithChatGPT)
                                    .tint(.primary)
                                if settings.hasKey {
                                    Button("Sign Out", role: .destructive, action: settings.forgetKey)
                                        .tint(.primary)
                                }
                            }
                        } else {
                            Button("Save Key", action: settings.saveKey)
                                .tint(.primary)
                                .disabled(settings.apiKey.isEmpty)
                            if settings.hasKey {
                                Button("Forget Key", role: .destructive, action: settings.forgetKey)
                                    .tint(.primary)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaBar(edge: .bottom) {
            PaneBar(edge: .bottom, showsDivider: true, isTransparent: true) {
                Text(settings.endpointDescription)
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .task { settings.refresh() }
        .onDisappear { settings.apiKey = "" }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private var modelPicker: some View {
        HStack {
            TextField("Model ID", text: $settings.connection.model)
                .autocorrectionDisabled()

            if !settings.availableModels.isEmpty {
                Menu {
                    ForEach(settings.availableModels, id: \.self) { modelID in
                        Button(modelID) {
                            settings.connection.model = modelID
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Button {
                Task { await settings.fetchModels() }
            } label: {
                if settings.isFetchingModels {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(settings.connection.baseURL.isEmpty || settings.isFetchingModels)
        }
        .task(id: settings.connection.baseURL) {
            await settings.fetchModels()
        }

    }
}
