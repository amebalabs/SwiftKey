// Chatta: general chat and SwiftKey's ACP configuration workspace.
import AppKit
import BobukCore
import BobukSystem
import Observation
import SwiftUI
import SwiftKeyCore

@MainActor
@Observable
final class ChattaController: NSObject, NSWindowDelegate {
    var mode: ChattaMode = .chat
    var selectedAgent: ACPAgentPreset
    var sandboxed = true
    var allowToolsPermanently = false
    /// From `chatta.textScale`; ⌘+ / ⌘− / ⌘0 change it here at once and save it through `onTextScale`.
    var textScale = ChatTextScale.standard
    var sendKey = ChatSendKey.commandReturn
    @ObservationIgnored private let onTextScale: ((Double) -> Void)?
    var toolsOverrideForSession: Bool? = nil
    private(set) var chatProvider: ChattaSettings.ChatProvider = .acp
    private(set) var openAIConnection: ChattaSettings.OpenAICompatible?
    /// Chat mode over an OpenAI-compatible API (Configure SwiftKey and micro-apps stay on ACP).
    let openAIChat: OpenAIChatSession

    var usesOpenAIChat: Bool { mode == .chat && chatProvider == .openAICompatible }

    var effectiveAllowTools: Bool {
        toolsOverrideForSession ?? allowToolsPermanently
    }

    @ObservationIgnored private let presentsWindow: Bool
    @ObservationIgnored var configURL: URL {
        didSet {
            guard oldValue != configURL, mode == .configure else { return }
            setMode(.chat, reconnect: false)
        }
    }
    @ObservationIgnored private let microAppsFolderURL: () -> URL
    @ObservationIgnored private let setupPromptProvider: () -> String
    @ObservationIgnored let openSettings: () -> Void
    @ObservationIgnored private let onAllowToolsPermanently: (() -> Void)?
    @ObservationIgnored private let customClientFactory: ((ChattaMode, ACPAgentPreset, Bool, ACPAccessPolicy) throws -> ACPClient)?
    @ObservationIgnored let preferences: AgentChatPreferences

    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var injectedSetupPrompt = false
    @ObservationIgnored private var configuredAgentID: String?
    @ObservationIgnored private var configuredModel: String?
    @ObservationIgnored private var configuredEffort: String?
    @ObservationIgnored private var isSwitchingProgrammatically = false

    @ObservationIgnored private(set) lazy var session: AgentChatSession = AgentChatSession(
        makeClient: { [weak self] in
            guard let self else { throw ACPError.disconnected }
            self.injectedSetupPrompt = false
            let access = self.currentAccessPolicy()
            if let custom = self.customClientFactory {
                return try custom(self.mode, self.selectedAgent, self.sandboxed, access)
            }
            return try self.makeDefaultClient(access: access)
        },
        preparePrompt: { [weak self] text in
            guard let self else { return text }
            let first = !self.injectedSetupPrompt
            let prepared = ChattaPrompt.prepare(
                userMessage: text,
                mode: self.mode,
                isFirstMessage: first,
                setupPrompt: self.setupPromptProvider
            )
            if self.mode == .configure && first {
                self.injectedSetupPrompt = true
            }
            return prepared
        },
        missingModelsMessage: "The agent did not return any models. Check your connection, then reconnect.",
        requiresModelCatalog: { [weak self] in
            self?.selectedAgent.requiresModelCatalog ?? false
        },
        idleTimeout: ChattaSettings().idleTimeout,
        onToolAccessChoice: { [weak self] choice in
            guard let self else { return }
            switch choice {
            case .allowAlways:
                self.allowToolsPermanently = true
                self.toolsOverrideForSession = nil
                self.onAllowToolsPermanently?()
            case .allowForSession:
                self.toolsOverrideForSession = true
            case .deny:
                break
            }
        }
    )

    var configDirectory: URL { microAppsFolderURL() }
    var isVisible: Bool { window?.isVisible ?? false }

    init(
        configURL: URL,
        microAppsFolderURL: @escaping () -> URL,
        presentsWindow: Bool = true,
        defaults: UserDefaults = .standard,
        setupPromptProvider: (() -> String)? = nil,
        openSettings: (() -> Void)? = nil,
        onAllowToolsPermanently: (() -> Void)? = nil,
        onTextScale: ((Double) -> Void)? = nil,
        preferences: AgentChatPreferences? = nil,
        installedAgents: (() -> [ACPAgentPreset])? = nil,
        customClientFactory: ((ChattaMode, ACPAgentPreset, Bool, ACPAccessPolicy) throws -> ACPClient)? = nil,
        openAIChat: OpenAIChatSession? = nil
    ) {
        // Without a window (tests) API keys stay in memory, never in the Keychain.
        self.openAIChat = openAIChat
            ?? OpenAIChatSession(credentials: presentsWindow ? OpenAIChatKeychain() : OpenAIChatMemoryCredentials())
        self.presentsWindow = presentsWindow
        self.configURL = configURL
        self.microAppsFolderURL = microAppsFolderURL
        self.setupPromptProvider = setupPromptProvider ?? {
            "Configure SwiftKey."
        }
        self.openSettings = openSettings ?? { SettingsOpener.open(page: .chatta) }
        self.onAllowToolsPermanently = onAllowToolsPermanently
        self.onTextScale = onTextScale
        self.customClientFactory = customClientFactory
        let detected = installedAgents?() ?? ACPAgentPreset.detectInstalled().map(\.preset)
        let defaultAgent = ChattaPrompt.resolveAgent(configuredID: nil, installed: detected)
        let resolvedPreferences: AgentChatPreferences = if let preferences {
            preferences
        } else {
            AgentChatPreferences(
                defaults: presentsWindow
                    ? defaults
                    : (UserDefaults(suiteName: "com.ameba.SwiftKey.chatta.ephemeral." + UUID().uuidString) ?? .standard),
                keys: .init(agentID: "tingChattaAgentID", model: "tingChattaModel", effort: "tingChattaEffort"),
                agents: ACPAgentPreset.all,
                defaultAgent: defaultAgent
            )
        }
        self.preferences = resolvedPreferences
        if detected.isEmpty || detected.contains(resolvedPreferences.agent) {
            self.selectedAgent = resolvedPreferences.agent
        } else {
            self.selectedAgent = defaultAgent
        }
        super.init()
        self.session.initialModel = resolvedPreferences.model
        self.session.initialEffort = resolvedPreferences.effort
    }

    func configure(_ settings: ChattaSettings) {
        let providerChanged = chatProvider != settings.chatProvider
        if providerChanged || openAIConnection != settings.openAICompatible {
            openAIChat.reset()
        }
        chatProvider = settings.chatProvider
        openAIConnection = settings.openAICompatible
        if providerChanged && mode == .chat {
            session.disconnect()
            toolsOverrideForSession = nil
        }
        session.idleTimeout = settings.idleTimeout
        if textScale != settings.textScale { textScale = settings.textScale }
        if sendKey != settings.sendKey { sendKey = settings.sendKey }
        configuredModel = settings.model
        configuredEffort = settings.effort
        session.initialModel = settings.model ?? preferences.model
        session.initialEffort = settings.effort ?? preferences.effort
        let toolsChanged = allowToolsPermanently != settings.allowTools
        allowToolsPermanently = settings.allowTools
        if toolsChanged {
            toolsOverrideForSession = nil
            if mode == .chat && !usesOpenAIChat && session.phase == .ready && session.messages.isEmpty {
                session.reconnectKeepingTranscript()
            }
        }
        if settings.agent != configuredAgentID {
            configuredAgentID = settings.agent
            if session.phase == .disconnected && session.messages.isEmpty {
                let installed = ACPAgentPreset.detectInstalled().map(\.preset)
                isSwitchingProgrammatically = true
                if let explicit = settings.agent {
                    selectedAgent = ChattaPrompt.resolveAgent(configuredID: explicit, installed: installed)
                } else if installed.isEmpty || installed.contains(preferences.agent) {
                    selectedAgent = preferences.agent
                } else {
                    selectedAgent = ChattaPrompt.resolveAgent(configuredID: nil, installed: installed)
                }
                isSwitchingProgrammatically = false
            }
        }
        if providerChanged && mode == .chat && isVisible && !usesOpenAIChat { session.connect() }
    }

    func recordPreferences() {
        preferences.record(from: session)
        session.initialModel = configuredModel ?? preferences.model
        session.initialEffort = configuredEffort ?? preferences.effort
    }

    /// Opens the Chatta window (optionally switching mode) and auto-connects when disconnected.
    func open(mode requestedMode: ChattaMode? = nil, autoConnect: Bool = true) {
        if let requestedMode, requestedMode != mode {
            setMode(requestedMode, reconnect: false)
        }
        if presentsWindow {
            let win = ensureWindow()
            AppActivation.activate()
            win.makeKeyAndOrderFront(nil)
            win.orderFrontRegardless()
            requestComposerFocus()
            DispatchQueue.main.async { [weak self, weak win] in
                guard let self, let win, win.isVisible else { return }
                if !NSApp.isActive || !win.isKeyWindow {
                    AppActivation.activate()
                    win.makeKeyAndOrderFront(nil)
                }
                self.requestComposerFocus()
            }
        }
        guard !usesOpenAIChat else { return }
        if autoConnect && session.phase == .disconnected {
            session.connect()
        } else if session.phase == .ready {
            session.noteActivity()
        }
    }

    /// Toggles visibility of the Chatta window from a global hotkey.
    func toggle() {
        if let win = window, win.isVisible && win.isKeyWindow {
            win.orderOut(nil)
        } else {
            open()
        }
    }

    /// Switches between Chat (text-only / optional tools) and Configure SwiftKey (config workspace).
    func setMode(_ next: ChattaMode, reconnect: Bool = true) {
        guard next != mode else { return }
        if usesOpenAIChat { openAIChat.reset() }
        if session.phase != .disconnected || !session.messages.isEmpty {
            session.disconnect()
        }
        mode = next
        toolsOverrideForSession = nil
        injectedSetupPrompt = false
        if reconnect && !usesOpenAIChat && (presentsWindow || customClientFactory != nil) {
            session.connect()
        }
        if presentsWindow { requestComposerFocus() }
    }

    /// Starts a clean session in the current mode.
    /// ⌘+ / ⌘− (`steps` 1 or -1); ⌘0 (`nil`) returns to 100%.
    func zoom(by steps: Int?) {
        let next = steps.map { ChatTextScale.stepped(textScale, by: $0) } ?? ChatTextScale.standard
        guard next != textScale else { return }
        textScale = next
        onTextScale?(next)
    }

    func newChat() {
        if usesOpenAIChat {
            openAIChat.reset()
            if presentsWindow { requestComposerFocus() }
            return
        }
        session.disconnect()
        toolsOverrideForSession = nil
        injectedSetupPrompt = false
        if presentsWindow || customClientFactory != nil {
            session.connect()
        }
        if presentsWindow { session.requestComposerFocus() }
    }

    private func requestComposerFocus() {
        if usesOpenAIChat {
            openAIChat.requestComposerFocus()
        } else {
            session.requestComposerFocus()
        }
    }

    /// Toggles agent tools for the current Chat session and reconnects if active.
    func toggleChatTools() {
        guard mode == .chat, !usesOpenAIChat else { return }
        guard session.phase == .ready || session.phase == .disconnected else { return }
        let next = !effectiveAllowTools
        toolsOverrideForSession = (next == allowToolsPermanently) ? nil : next
        if session.phase == .ready {
            session.reconnectKeepingTranscript()
        }
    }

    /// Called by the view when the user picks a different agent from the composer menu.
    func agentSelectionChanged() {
        guard !isSwitchingProgrammatically else { return }
        preferences.agent = selectedAgent
        session.initialModel = configuredModel ?? preferences.model
        session.initialEffort = configuredEffort ?? preferences.effort
        injectedSetupPrompt = false
        if customClientFactory == nil, case .needsACPAdapter = selectedAgent.detectAvailability() {
            return
        }
        if !usesOpenAIChat && (isVisible || customClientFactory != nil) && session.phase == .disconnected {
            session.connect()
        }
    }

    func shutdown() async {
        openAIChat.reset()
        preferences.record(from: session)
        await session.shutdown()
    }

    // MARK: - Window

    /// Builds the window without putting it on screen (for layout tests).
    func prepareWindow() -> NSWindow {
        ensureWindow()
    }

    private static let frameAutosaveName = "com.ameba.SwiftKey.chatta"
    private static let defaultBodySize = NSSize(width: 520, height: 600)
    private static let minimumBodySize = NSSize(width: 400, height: 420)

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let size = Self.defaultBodySize
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "SwiftKey Chat"
        win.contentMinSize = Self.minimumBodySize
        win.isReleasedWhenClosed = false
        win.delegate = self
        let hosting = NSHostingView(rootView: ChattaView(controller: self, onSettings: openSettings))
        // Keep SwiftUI layout updates (mode/agent switches, error banners, transcript growth)
        // from pushing Auto Layout size constraints into the NSWindow frame.
        hosting.sizingOptions = []
        win.contentView = hosting
        if !win.setFrameUsingName(Self.frameAutosaveName) {
            win.center()
        } else if let screen = win.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            if win.frame.height > visible.height + 1 || win.frame.width > visible.width + 1 {
                win.setContentSize(size)
                win.center()
            } else {
                win.setFrame(win.constrainFrameRect(win.frame, to: screen), display: false)
            }
        }
        win.setFrameAutosaveName(Self.frameAutosaveName)
        window = win
        return win
    }

    /// Closing hides the window while keeping the session alive until idleTimeout or Quit.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        preferences.record(from: session)
        sender.orderOut(nil)
        return false
    }

    // MARK: - ACP Launch

    private func currentAccessPolicy() -> ACPAccessPolicy {
        switch mode {
        case .chat:
            return effectiveAllowTools ? .tools(autoApproveTools: true) : .textOnly
        case .configure:
            let additional = ChattaPrompt.configureAdditionalRoots(menu: configURL, microAppsFolder: configDirectory)
            return .workspace(allowWrite: true, autoApproveTools: true, additionalRoots: additional)
        }
    }

    private func makeDefaultClient(access: ACPAccessPolicy) throws -> ACPClient {
        let directory: URL
        switch mode {
        case .chat:
            let scratch = FileManager.default.temporaryDirectory
                .appendingPathComponent("com.ameba.SwiftKey.chatta", isDirectory: true)
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            directory = scratch
        case .configure:
            let dir = configDirectory
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            directory = dir
        }
        let launch = try selectedAgent.launch(
            in: directory,
            sandboxed: sandboxed,
            access: access,
            clientName: "swiftkey"
        )
        return ACPClient(launch: launch)
    }
}
