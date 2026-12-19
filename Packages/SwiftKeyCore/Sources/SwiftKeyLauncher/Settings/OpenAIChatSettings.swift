import BobukCore
import SwiftUI
import SwiftKeyCore

struct OpenAIChatSettings: View {
    @Environment(AppModel.self) private var app
    @State private var baseURL = ""
    @State private var modelID = ""
    @State private var apiKey = ""
    @State private var hasKey = false
    @State private var error: String?

    private var connection: ChattaSettings.OpenAICompatible? { app.config.chatta.openAICompatible }

    private var hasEdits: Bool {
        baseURL != (connection?.baseURL ?? "") || modelID != (connection?.model ?? "")
    }

    var body: some View {
        Section {
            TextField("Base URL", text: $baseURL, prompt: Text("http://localhost:11434/v1"))
            TextField("Model ID", text: $modelID)
            SecureField("API Key", text: $apiKey,
                        prompt: Text(hasKey && baseURL == connection?.baseURL ? "Saved in Keychain" : "If required by your provider"))
            HStack {
                Button("Save Connection", action: saveConnection)
                    .disabled(!hasEdits && apiKey.isEmpty)
                if hasKey && !hasEdits { Button("Remove API Key", action: removeKey) }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Text("Include the API version path, such as /v1. SwiftKey stores the API key in Keychain. Use HTTPS when possible to encrypt your key and messages in transit.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: { SettingsSectionTitle("OpenAI-compatible API") }
        .onAppear(perform: loadConnection)
        .onChange(of: connection) { _, _ in
            if hasEdits { loadConnection() }
        }
    }

    private func loadConnection() {
        baseURL = connection?.baseURL ?? ""
        modelID = connection?.model ?? ""
        apiKey = ""
        error = nil
        hasKey = false
        do {
            hasKey = try app.openAIConnectionHasKey()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func saveConnection() {
        do {
            try app.saveOpenAIConnection(baseURL: baseURL, model: modelID, apiKey: apiKey)
            loadConnection()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func removeKey() {
        guard !hasEdits else { return }
        do {
            try app.removeOpenAIKey()
            loadConnection()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
