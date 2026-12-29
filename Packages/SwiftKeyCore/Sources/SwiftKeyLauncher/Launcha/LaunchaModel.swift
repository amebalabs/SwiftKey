import SwiftUI
import BobukCore
// State and logic of the launcha panel: name search over the app index and shortcuts, the value of a
// calculation or a conversion, a Spotlight file search only when no app matches, protected-folder consent and
// launch history.
// No AppKit windows here, so it can be tested without a panel.
import AppKit
import Foundation
import Observation
import SwiftKeyCore

/// One line in the launcha list.
struct LaunchaRow: Identifiable, Equatable {
    enum Kind: Equatable {
        /// An indexed app. `candidateID` is the launch-history identity.
        case menu(LaunchaMenuCandidate, URL?)
        case app(URL)
        case file(URL)
        case clipbawd
        case schedule
        case chatta
        case emojja
        /// The Switch Window panel.
        case windowSwitch
        /// An open window of another app (`launcha.windows`). Return switches to it; it never
        /// goes into the launch history.
        case window(OpenWindow)
        case lowkeySite(URL)
        /// A System Settings pane, by its `x-apple.systempreferences:` URL.
        case settingsPane(URL)
        /// A shortcut of the Shortcuts app, by its identifier.
        case shortcut(id: String)
        /// A micro-app or a broken micro-app file. A start goes to the micro-app flow.
        case micro(file: URL, start: LaunchaMicroStart, isWorking: Bool)
        /// The value of the query as a calculation or a conversion. Return copies it; the row
        /// name may show more, such as `4.572 m` for the value `4.572`.
        case calculation(value: String)
        /// A quicklink from Settings and its index in `LauncherConfig.quicklinks`: opens its link, with
        /// its app when it has one.
        case quicklink(Quicklink, index: Int)
    }

    static let calculationID = "calculation"

    var id: String
    var kind: Kind
    var name: String
    /// The retained app bundle URL, the file URL, or the micro-app file URL.
    var url: URL? {
        switch kind {
        case .menu(_, let url): url
        case .app(let url), .file(let url), .lowkeySite(let url), .micro(let url, _, _): url
        case .clipbawd, .schedule, .chatta, .emojja, .windowSwitch, .window, .calculation, .settingsPane, .shortcut, .quicklink: nil
        }
    }
    /// Only local apps, files and micro-apps can be revealed in Finder.
    var revealURL: URL? {
        switch kind {
        case .menu(_, let url): url
        case .app(let url), .file(let url), .micro(let url, _, _): url
        case .quicklink(let link, _): link.url.flatMap { $0.isFileURL ? $0 : nil }
        case .clipbawd, .schedule, .chatta, .emojja, .windowSwitch, .window, .lowkeySite, .calculation, .settingsPane, .shortcut: nil
        }
    }

    var isFile: Bool { if case .file = kind { true } else { false } }
    var isWindow: Bool { if case .window = kind { true } else { false } }
    /// Secondary text: the folder of a file, with `~` for the home folder, or the
    /// description of a micro-app, or why a micro-app file does not work.
    var detail: String
    /// The icon of a micro-app; `nil` shows the default one.
    var microIcon: MicroIcon?

    var isApp: Bool {
        if case .app = kind { return true }
        return false
    }

    var isMicro: Bool {
        if case .micro = kind { return true }
        return false
    }

    var isLowkeySite: Bool {
        if case .lowkeySite = kind { return true }
        return false
    }

    var isSettingsPane: Bool {
        if case .settingsPane = kind { return true }
        return false
    }

    var isShortcut: Bool {
        if case .shortcut = kind { return true }
        return false
    }

    var isCalculation: Bool {
        if case .calculation = kind { return true }
        return false
    }

    var isQuicklink: Bool {
        if case .quicklink = kind { return true }
        return false
    }

    /// What a global shortcut of this row starts; nil when the row cannot have one.
    var shortcutTarget: LaunchaShortcutTarget? {
        switch kind {
        case .app: .app(id: id)
        case .micro(_, .id(let micro), true): .micro(micro)
        case .clipbawd: .launcher(.clipbawd)
        case .chatta: .launcher(.chatta)
        case .emojja: .launcher(.emojja)
        case .windowSwitch: .launcher(.windowSwitch)
        case .schedule: .launcher(.schedule)
        case .quicklink(_, let index): .quicklink(index)
        case .menu, .file, .window, .lowkeySite, .micro, .calculation, .settingsPane, .shortcut: nil
        }
    }

    /// False only for a broken micro-app file.
    var isWorking: Bool {
        if case .micro(_, _, let working) = kind { return working }
        return true
    }
}

/// A searchable source retains everything its row needs after ranking, including the exact bundle or file.
private enum LaunchaEntry {
    case menu(LaunchaMenuCandidate, URL?)
    case app(IndexedLaunchaApp)
    case micro(LaunchaMicroCandidate)
    case site(LowkeySite)
    case settingsPane(SystemSettingsPane)
    case shortcut(AppleShortcut)
    case quicklink(Quicklink, index: Int)
    case clipbawd
    case schedule
    case chatta
    case emojja
    case windowSwitch

    var candidate: LaunchaCandidate {
        switch self {
        case .menu(let item, _): item.candidate
        case .app(let app): app.candidate
        case .micro(let micro): micro.candidate
        case .site(let site): site.candidate
        case .settingsPane(let pane): pane.candidate
        case .shortcut(let shortcut): shortcut.candidate
        case .quicklink(let link, _): link.candidate
        case .clipbawd: LaunchaCandidate(id: "swiftkey:clipbawd", name: "Clipboard History", target: .url("swiftkey:clipbawd"), searchNames: ["clipbawd", "pasteboard"])
        case .schedule: LaunchaCandidate(id: "swiftkey:schedule", name: "My Schedule", target: .url("swiftkey:schedule"),
                                         searchNames: ["calendar", "events", "agenda", "availability", "daily plan", "today"])
        case .chatta: LaunchaCandidate(id: "swiftkey:chatta", name: "Chat", target: .url("swiftkey:chatta"),
                                       searchNames: ["chatta", "agent", "ai"])
        case .emojja: LaunchaCandidate(id: "swiftkey:emojja", name: "Emoji & Symbols", target: .url("swiftkey:emojja"),
                                       searchNames: ["emoji", "emojja", "symbols", "smiley", "characters"])
        case .windowSwitch: LaunchaCandidate(id: "swiftkey:windows", name: "Switch Window", target: .url("swiftkey:windows"),
                                             searchNames: ["windows", "open windows", "window list"])
        }
    }

    func row(microFolder: URL) -> LaunchaRow {
        let kind: LaunchaRow.Kind
        let detail: String
        switch self {
        case .menu(let item, let url):
            kind = .menu(item, url)
            detail = item.breadcrumb.joined(separator: " › ")
        case .app(let app):
            kind = .app(app.url)
            detail = ""
        case .micro(let micro):
            kind = .micro(file: microFolder.appendingPathComponent(micro.file), start: micro.start, isWorking: micro.isWorking)
            detail = micro.problem.map { "Not working: \($0)" } ?? micro.description
        case .site(let site):
            kind = .lowkeySite(site.url())
            detail = "lowkey · \(site.alias) · \(site.startURL.host ?? "")"
        case .settingsPane(let pane):
            // Every pane URL in the list is valid; the fallback only keeps this total.
            kind = .settingsPane(URL(string: pane.url) ?? URL(fileURLWithPath: "/"))
            detail = "System Settings"
        case .shortcut(let shortcut):
            kind = .shortcut(id: shortcut.id)
            detail = "Shortcut"
        case .quicklink(let link, let index):
            kind = .quicklink(link, index: index)
            let alias = link.alias.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = link.url.map { $0.isFileURL ? ($0.path as NSString).abbreviatingWithTildeInPath : link.link } ?? link.link
            detail = alias.isEmpty ? "Quicklink · \(target)" : "Quicklink · \(alias) · \(target)"
        case .clipbawd:
            kind = .clipbawd
            detail = "Search copied items"
        case .schedule:
            kind = .schedule
            detail = "Upcoming events and availability"
        case .chatta:
            kind = .chatta
            detail = "AI agent chat"
        case .emojja:
            kind = .emojja
            detail = "Find and paste a character"
        case .windowSwitch:
            kind = .windowSwitch
            detail = "Search and switch open windows"
        }
        let match = candidate
        var row = LaunchaRow(id: match.id, kind: kind, name: match.name, detail: detail)
        if case .micro(let micro) = self { row.microIcon = micro.icon }
        return row
    }
}

@MainActor
@Observable
final class LaunchaModel {
    struct Services {
        var index: LaunchaAppIndex
        var spotlight: LaunchaSpotlight
    }
    typealias ServiceFactory = @MainActor (ProtectedFolderPolicy) -> Services
    typealias FolderAccess = @MainActor ([URL]) -> Void

    enum Message: Equatable {
        case info(String)
        case problem(String)

        var text: String {
            switch self {
            case .info(let text), .problem(let text): text
            }
        }
    }

    /// The text in the search field.
    var query = "" {
        didSet { if query != oldValue { queryChanged() } }
    }
    private(set) var rows: [LaunchaRow] = []
    /// Bumped only when `rows` actually changes, so views do not re-map row IDs on every body pass.
    private(set) var rowsVersion = 0
    private(set) var selection = 0
    private(set) var spotlight = LaunchaSpotlight.State()
    private(set) var indexIssues: [LaunchaServiceIssue] = []
    private(set) var isIndexing = false
    private(set) var hasIndex = false
    private(set) var isOpen = false
    private(set) var protectedFolders: ProtectedFolderPolicy
    /// iCloud Drive is searched too: its own opt-in, off by default.
    private(set) var searchesICloudDrive: Bool
    /// The explanation of protected-folder access is shown.
    var isExplainingConsent = false
    private(set) var consentError: String?
    private(set) var historyIssue: String?
    /// Bumped on every open.
    private(set) var generation = 0

    /// Asks the owner to hide the panel. The owner then calls `close()`.
    @ObservationIgnored var onRequestClose: (() -> Void)?
    /// Starts the micro-app flow for a micro-app or a broken file, after the panel closed.
    @ObservationIgnored var onStartMicro: ((LaunchaMicroStart) async -> LauncherRunResult)?
    /// Copies the value of a calculation, after the panel closed.
    @ObservationIgnored var onCopyValue: ((String) -> Void)?
    @ObservationIgnored var onOpenClipbawd: (() -> Void)?
    @ObservationIgnored var onOpenSchedule: (() -> Void)?
    @ObservationIgnored var onOpenChatta: (() -> Void)?
    @ObservationIgnored var onOpenEmojja: (() -> Void)?
    @ObservationIgnored var onOpenWindowSwitch: (() -> Void)?
    var clipbawdEnabled = false {
        didSet { if clipbawdEnabled != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    var scheduleEnabled = false {
        didSet { if scheduleEnabled != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    var chattaEnabled = false {
        didSet { if chattaEnabled != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    var emojjaEnabled = false {
        didSet { if emojjaEnabled != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    var windowSwitchEnabled = false {
        didSet { if windowSwitchEnabled != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    /// Open windows matching the query are listed below the apps (`launcha.windows`). Only with
    /// Accessibility: without it launcha never asks the window source, nor for the permission.
    var windowsEnabled = true {
        didSet {
            guard windowsEnabled != oldValue else { return }
            if !windowsEnabled { forgetWindows() }
            if isOpen { recompute(keepSelection: true) }
        }
    }
    /// A query of digits and an operator shows its value first (`launcha.calculator`).
    var calculator = true {
        didSet { if calculator != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    /// Rank apps also by switching to them outside launcha (`launcha.appSwitching`). Turning it on
    /// starts watching which app comes to the front; turning it off stops and deletes that record.
    var appSwitching = false {
        didSet {
            guard appSwitching != oldValue else { return }
            if appSwitching { startWatchingApps() } else { stopWatchingApps() }
            refreshRunning()
            if isOpen { recompute(keepSelection: true) }
        }
    }
    /// Running apps first, last or anywhere (`launcha.runningApps`); only with `appSwitching`.
    var runningApps: RunningAppsOrder = .any {
        didSet {
            guard runningApps != oldValue else { return }
            refreshRunning()
            if isOpen { recompute(keepSelection: true) }
        }
    }
    /// A conversion such as `5 yd to m` or `now + 2 days` shows its value first (`launcha.converter`).
    var converter = true {
        didSet { if converter != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    /// File search also finds names typed on the other keyboard layout (`launcha.fileLayoutSwap`).
    var fileLayoutSwap = false {
        didSet { if fileLayoutSwap != oldValue { services.spotlight.layoutSwap = fileLayoutSwap } }
    }
    /// The texts file search looks for, see `LaunchaSpotlight.layouts(of:swap:)`.
    func fileLayouts(of text: String) -> [String] {
        LaunchaSpotlight.layouts(of: text, swap: fileLayoutSwap)
    }
    /// Files that file search leaves out (`launcha.ignore`, `launcha.respectGitignore`).
    var fileIgnore = LaunchaFileIgnore() {
        didSet { if fileIgnore != oldValue { services.spotlight.ignore = fileIgnore } }
    }
    /// Quicklinks from Settings (`quicklinks`).
    var quicklinks: [Quicklink] = [] {
        didSet { if quicklinks != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    /// The basic System Settings panes are listed (`launcha.systemSettings`).
    var systemSettings = false {
        didSet { if systemSettings != oldValue, isOpen { recompute(keepSelection: true) } }
    }
    /// The shortcuts of the Shortcuts app are listed (`launcha.shortcuts`). Off, the list is
    /// never read and a list already read is dropped.
    var shortcutsEnabled = false {
        didSet {
            guard shortcutsEnabled != oldValue else { return }
            if shortcutsEnabled {
                if isOpen { refreshShortcuts() }
            } else {
                shortcutSerial += 1
                shortcuts = []
                if isOpen { recompute(keepSelection: true) }
            }
        }
    }

    @ObservationIgnored private let makeServices: ServiceFactory
    @ObservationIgnored private var services: Services
    @ObservationIgnored private let opener: LaunchaOpening
    @ObservationIgnored let historyStore: LaunchaHistoryStore
    /// Apps brought to the front outside launcha, only while `appSwitching` is on.
    @ObservationIgnored let usageStore: LaunchaHistoryStore
    @ObservationIgnored private var usage = LaunchHistory()
    @ObservationIgnored private var usageSerial = 0
    @ObservationIgnored private var appliedUsage = 0
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    /// Candidate ids of the running apps; read on open and on every scan.
    @ObservationIgnored private let runningAppIDs: () -> LaunchaRunningApps
    /// Running apps, menu bar apps included, get a dot in the list.
    private(set) var running: Set<String> = []
    /// Running regular apps: what ranking counts, only with `appSwitching`.
    @ObservationIgnored private var rankedRunning: Set<String> = []
    @ObservationIgnored private let consent: LaunchaConsentStore
    @ObservationIgnored private let requestFolderAccess: FolderAccess
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let refreshInterval: Duration
    @ObservationIgnored private var apps: [IndexedLaunchaApp] = []
    @ObservationIgnored private var menu: [LaunchaMenuCandidate] = []
    @ObservationIgnored private var menuURL: URL?
    @ObservationIgnored var runMenu: (([String]) -> Void)?
    @ObservationIgnored var menuIcon: ((String) -> Image?)?

    func setMenu(_ items: [Item], url: URL?) {
        menu = LaunchaMenuCandidate.from(items)
        menuURL = url
        if isOpen { recompute(keepSelection: true) }
    }

    @ObservationIgnored private var microApps: [LaunchaMicroCandidate] = []
    @ObservationIgnored private var microFolder: URL?
    @ObservationIgnored private var lowkeySites: [LowkeySite] = []
    @ObservationIgnored private let loadLowkeySites: () -> [LowkeySite]
    @ObservationIgnored private var shortcuts: [AppleShortcut] = []
    @ObservationIgnored private let loadShortcuts: @Sendable () async -> [AppleShortcut]
    @ObservationIgnored private var shortcutSerial = 0
    @ObservationIgnored private var history = LaunchHistory()
    @ObservationIgnored private var spotlightQuery: String?
    /// The user put the selection on a file (⌘↓, arrows): it stays on files while the query changes.
    @ObservationIgnored private var followsFiles = false
    /// The last finished file results, shown narrowed to the current query until Spotlight
    /// answers it, so file rows do not vanish on every keystroke.
    @ObservationIgnored private var pendingFiles: [LaunchaFileResult] = []
    @ObservationIgnored private var scanSerial = 0
    @ObservationIgnored private var appliedScan = 0
    @ObservationIgnored private var historySerial = 0
    @ObservationIgnored private var appliedHistory = 0
    @ObservationIgnored private var refreshLoop: Task<Void, Never>?
    @ObservationIgnored let windowSource: OpenWindowsSource
    /// Whether SwiftKey may use Accessibility; read once per open, on the first typed query.
    @ObservationIgnored private let windowsAccess: () -> Bool
    /// The windows of this open, in memory only; dropped on close.
    @ObservationIgnored private var openWindows: [OpenWindow] = []
    @ObservationIgnored private var windowCollection: Task<Void, Never>?
    /// This open already asked for windows, or found no Accessibility.
    @ObservationIgnored private var windowsRequested = false

    init(opener: LaunchaOpening, historyStore: LaunchaHistoryStore, consent: LaunchaConsentStore,
         usageStore: LaunchaHistoryStore? = nil,
         home: URL = FileManager.default.homeDirectoryForCurrentUser,
         refreshInterval: Duration = .seconds(15),
         lowkeySites: @escaping () -> [LowkeySite] = { [] },
         shortcuts: @escaping @Sendable () async -> [AppleShortcut] = { [] },
         runningAppIDs: @escaping () -> LaunchaRunningApps = { LaunchaRunningApps() },
         windows: OpenWindowsSource? = nil,
         windowsAccess: @escaping () -> Bool = { false },
         makeServices: ServiceFactory? = nil,
         requestFolderAccess: @escaping FolderAccess = LaunchaModel.readFolders) {
        self.opener = opener
        self.historyStore = historyStore
        self.usageStore = usageStore ?? LaunchaHistoryStore(
            url: historyStore.url.deletingLastPathComponent().appendingPathComponent("app-usage.json"))
        self.runningAppIDs = runningAppIDs
        self.consent = consent
        self.requestFolderAccess = requestFolderAccess
        self.home = home
        self.refreshInterval = refreshInterval
        self.loadLowkeySites = lowkeySites
        self.loadShortcuts = shortcuts
        self.windowSource = windows ?? NoOpenWindows()
        self.windowsAccess = windowsAccess
        let factory = makeServices ?? { policy in
            Services(index: LaunchaAppIndex(home: home, protectedFolders: policy),
                     spotlight: LaunchaSpotlight(home: home, protectedFolders: policy))
        }
        self.makeServices = factory
        protectedFolders = consent.policy
        searchesICloudDrive = consent.iCloudDrive
        consentError = consent.error
        services = factory(consent.policy)
        wireSpotlight()
        // Also for consent saved by a version that never asked macOS.
        if consent.policy == .allowed { requestProtectedFolderAccess() }
        if consent.iCloudDrive { requestICloudDriveAccess() }
    }

    // MARK: Session

    /// Scans the apps in the background before the first open, so the list is ready.
    func prewarm() {
        startScan(onOpen: true)
        loadHistory()
    }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        generation += 1
        isExplainingConsent = false
        followsFiles = false
        query = ""
        selection = 0
        lowkeySites = loadLowkeySites()
        refreshShortcuts()
        refreshRunning()
        recompute(keepSelection: false)
        loadHistory()
        startScan(onOpen: true, refreshContext: false)
        let interval = refreshInterval
        let token = generation
        refreshLoop?.cancel()
        refreshLoop = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, self.isOpen, self.generation == token else { return }
                self.startScan(onOpen: false, refreshContext: true)
            }
        }
    }

    /// Ends the session: stops Spotlight and the refresh loop. Late results are ignored.
    func close() {
        guard isOpen else { return }
        isOpen = false
        generation += 1
        refreshLoop?.cancel()
        refreshLoop = nil
        stopSpotlight()
        services.spotlight.forget()
        forgetWindows()
        isExplainingConsent = false
        followsFiles = false
        query = ""
        if !rows.isEmpty {
            rows = []
            rowsVersion += 1
        }
        selection = 0
    }

    /// The micro-apps to list, with the folder their files are in. Redraws an open list.
    func setMicroApps(_ candidates: [LaunchaMicroCandidate], folder: URL) {
        guard candidates != microApps || folder != microFolder else { return }
        microApps = candidates
        microFolder = folder
        if isOpen { recompute(keepSelection: true) }
    }

    // MARK: Selection and actions

    var selectedRow: LaunchaRow? { rows.indices.contains(selection) ? rows[selection] : nil }

    func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        selection = PickerSelection.move(selection, by: delta, count: rows.count) ?? 0
        followsFiles = selectedRow?.isFile == true
    }

    private var firstFileIndex: Int? { rows.firstIndex(where: \.isFile) }

    /// ⌘↓ can do something: there is a query, and the first row is not already a file.
    var canJumpToFiles: Bool {
        !rows.isEmpty && firstFileIndex != 0 && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// ⌘↓: select the first file and keep the selection on files while typing. Without files
    /// yet, it starts the file search; the selection moves to the first file when it arrives.
    func selectFirstFile() {
        guard isOpen, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        followsFiles = true
        if let index = firstFileIndex {
            selection = index
        } else {
            recompute(keepSelection: true)
        }
    }

    func select(_ id: LaunchaRow.ID) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        selection = index
        followsFiles = rows[index].isFile
    }

    /// Opens the selected row, or reveals it in Finder. The panel closes first.
    /// Only a successful app open or activation is counted, once.
    @discardableResult
    func activateSelection(reveal: Bool = false) async -> LaunchOutcome? {
        guard isOpen, let row = selectedRow else { return nil }
        let revealURL = row.revealURL
        if reveal, revealURL == nil { return nil }
        // Resolve a window switch before close(): it forgets the elements the switch needs.
        var switchToWindow: WindowSwitchAction?
        if !reveal, case .window(let window) = row.kind { switchToWindow = windowSource.switcher(for: window) }
        onRequestClose?()
        close()
        if reveal, let revealURL { return opener.reveal(revealURL) }
        let outcome: LaunchOutcome
        switch row.kind {
        case .menu(let item, _):
            runMenu?(item.path)
            return nil
        case .calculation(let value):
            onCopyValue?(value)
            return nil
        case .clipbawd:
            onOpenClipbawd?()
            return nil
        case .schedule:
            onOpenSchedule?()
            return nil
        case .chatta:
            onOpenChatta?()
            return nil
        case .emojja:
            onOpenEmojja?()
            return nil
        case .windowSwitch:
            onOpenWindowSwitch?()
            return nil
        case .window:
            // A switch is no launch: no history, no ranking.
            await switchToWindow?()
            return nil
        case .lowkeySite(let url):
            outcome = await opener.openLowkeySite(url, name: row.name)
        case .settingsPane(let url):
            outcome = await opener.openSettingsPane(url, name: row.name)
        case .shortcut(let id):
            outcome = await opener.runShortcut(id: id, name: row.name)
        case .quicklink(let link, _):
            outcome = await opener.openQuicklink(link)
        case .app(let url):
            outcome = await opener.openApp(at: url, name: row.name)
        case .file(let url):
            return await opener.openFile(url, name: row.name)
        case .micro(_, let start, let isWorking):
            guard await onStartMicro?(start) == .ran(true), isWorking else { return .failed }
            outcome = .opened
        }
        await record(outcome, id: row.id)
        return outcome
    }

    /// Records a launch through selecta or launcha. Failed opens and reveals are not counted.
    func record(_ outcome: LaunchOutcome, id: String) async {
        guard outcome.counts else { return }
        historySerial += 1
        let serial = historySerial
        let snapshot = await historyStore.record(outcome, id: id)
        applyHistory(snapshot, serial: serial)
    }

    // MARK: Protected folders

    /// The user read the explanation and allowed Desktop, Documents and Downloads.
    func allowProtectedFolders() {
        setProtectedFolders(.allowed)
    }

    func revokeProtectedFolders() {
        setProtectedFolders(.needsConsent)
    }

    private func setProtectedFolders(_ policy: ProtectedFolderPolicy) {
        isExplainingConsent = false
        guard consent.set(policy) else {
            consentError = consent.error
            return
        }
        consentError = nil
        guard policy != protectedFolders else { return }
        protectedFolders = policy
        stopSpotlight()
        services.spotlight.onChange = nil
        services = makeServices(policy)
        wireSpotlight()
        if policy == .allowed { requestProtectedFolderAccess() }
        if policy == .needsConsent {
            // Drop apps found in folders that are no longer allowed.
            let gate = LaunchaPathPolicy(home: home, protectedFolders: .needsConsent)
            apps.removeAll { gate.needsConsent($0.url) }
        }
        // Results of the old index must not land after this.
        appliedScan = scanSerial
        if isOpen { recompute(keepSelection: true) }
        startScan(onOpen: true)
    }

    /// Call only after the user read that macOS may ask about iCloud Drive.
    func setICloudDrive(_ allowed: Bool) {
        guard consent.setICloudDrive(allowed) else {
            consentError = consent.error
            return
        }
        consentError = nil
        guard allowed != searchesICloudDrive else { return }
        searchesICloudDrive = allowed
        stopSpotlight()
        services.spotlight.searchesICloudDrive = allowed
        if allowed { requestICloudDriveAccess() }
        if isOpen { recompute(keepSelection: true) }
    }

    /// Like the protected folders, macOS asks about iCloud Drive only when the app reads it.
    private func requestICloudDriveAccess() {
        requestFolderAccess([LaunchaPathPolicy(home: home).iCloudDriveURL])
    }

    /// macOS asks about a protected folder only when the app reads it, and Spotlight drops results
    /// from folders the app cannot read, so read each one: macOS then asks about every folder once.
    private func requestProtectedFolderAccess() {
        requestFolderAccess(LaunchaPathPolicy(home: home).protectedURLs)
    }

    /// Reads the folders one after another off the main thread; each read waits for its prompt.
    nonisolated static func readFolders(_ urls: [URL]) {
        Task.detached(priority: .utility) {
            for url in urls { _ = try? FileManager.default.contentsOfDirectory(atPath: url.path) }
        }
    }

    // MARK: Messages

    /// Why the list is empty, or nil when it has rows.
    var statusMessage: Message? {
        guard rows.isEmpty else { return nil }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasIndex { return .info("Indexing apps…") }
        guard spotlightQuery != nil else {
            return .info(trimmed.isEmpty ? "No apps found." : "No apps match “\(trimmed)”.")
        }
        switch spotlight.status {
        case .idle, .searching: return .info("No apps match. Searching files…")
        case .results, .empty: return .info("No apps or files match “\(trimmed)”.")
        case .error(let message): return .problem("File search failed: \(message)")
        }
    }

    /// Set when a search skipped something other than protected folders.
    var incompleteMessage: String? {
        if spotlightQuery != nil, let issue = spotlight.issues.first(where: { $0.kind != .needsConsent }) {
            return issue.kind == .limit ? "Search incomplete: \(issue.message)"
                : "Search incomplete: some files could not be checked (\(issue.message))."
        }
        if let issue = indexIssues.first(where: { $0.kind != .needsConsent }) {
            return "App list may be incomplete: \(issue.message)"
        }
        return nil
    }

    /// Protected folders were skipped for this query. Never shown as a complete search.
    var showsConsentNotice: Bool {
        protectedFolders == .needsConsent && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Private

    private func queryChanged() {
        guard isOpen else { return }
        isExplainingConsent = false
        recompute(keepSelection: false)
    }

    private func wireSpotlight() {
        services.spotlight.layoutSwap = fileLayoutSwap
        services.spotlight.searchesICloudDrive = searchesICloudDrive
        services.spotlight.ignore = fileIgnore
        services.spotlight.onChange = { [weak self] state in
            guard let self, self.isOpen, self.spotlightQuery != nil else { return }
            self.spotlight = state
            self.recompute(keepSelection: true)
        }
    }

    private func stopSpotlight() {
        spotlightQuery = nil
        services.spotlight.cancel()
        spotlight = LaunchaSpotlight.State()
        pendingFiles = []
    }

    /// Rebuilds the rows for the current query: apps first, then files from Spotlight
    /// (see `wantsFiles`). Cancels Spotlight as soon as the query no longer wants files.
    private func recompute(keepSelection: Bool) {
        guard isOpen else { return }
        let previous = keepSelection ? selectedRow?.id : nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var entries = menu.map { LaunchaEntry.menu($0, menuURL) }
        if clipbawdEnabled { entries.append(.clipbawd) }
        if scheduleEnabled { entries.append(.schedule) }
        if chattaEnabled { entries.append(.chatta) }
        if emojjaEnabled { entries.append(.emojja) }
        if windowSwitchEnabled { entries.append(.windowSwitch) }
        entries.append(contentsOf: quicklinks.enumerated().map { LaunchaEntry.quicklink($1, index: $0) })
        entries.append(contentsOf: microApps.map(LaunchaEntry.micro))
        entries.append(contentsOf: lowkeySites.map(LaunchaEntry.site))
        if systemSettings { entries.append(contentsOf: SystemSettingsPane.all.map(LaunchaEntry.settingsPane)) }
        entries.append(contentsOf: shortcuts.map(LaunchaEntry.shortcut))
        entries.append(contentsOf: apps.map(LaunchaEntry.app))
        let ranking = LaunchaRanking(history: history, usage: appSwitching ? usage : LaunchHistory(),
                                     running: ranksRunning ? rankedRunning : [], runningOrder: ranksRunning ? runningApps : .any)
        let matches = LaunchaSearch.ranked(for: trimmed, in: entries, ranking: ranking, now: Date(), candidate: \.candidate)
        let appRows = matches.map { $0.row(microFolder: microFolder ?? home) }
        if trimmed.isEmpty { followsFiles = false }
        // Open windows: one block below apps, quicklinks and the other rows, above files.
        let windowRows = windowsEnabled ? windowMatches(trimmed) : []
        var nextRows = appRows + windowRows
        if wantsFiles(trimmed, appsMatch: !appRows.isEmpty) {
            if spotlightQuery != trimmed {
                // Finished results become the base; while a search is still running, keep the older base.
                if spotlight.status != .searching && spotlight.status != .idle { pendingFiles = spotlight.files }
                spotlightQuery = trimmed
                spotlight = LaunchaSpotlight.State()
                services.spotlight.search(trimmed)
            }
            let files = spotlight.status == .searching || spotlight.status == .idle
                ? pendingFiles.filter { Self.fileName($0.url, contains: fileLayouts(of: trimmed)) }
                : spotlight.files
            // Files go below apps, so the best app stays selected while they arrive.
            nextRows += files.map { file in
                LaunchaRow(id: "file:" + file.url.path, kind: .file(file.url), name: file.name,
                           detail: displayFolder(of: file.url))
            }
        } else if spotlightQuery != nil {
            stopSpotlight()
        }
        // ISO date differences also parse as a sequence of integer subtractions.
        if converter, let result = Converter.evaluate(trimmed) {
            nextRows.insert(LaunchaRow(id: LaunchaRow.calculationID, kind: .calculation(value: result.value),
                                       name: result.display, detail: result.detail), at: 0)
        } else if calculator, let value = Calculator.evaluate(trimmed) {
            nextRows.insert(LaunchaRow(id: LaunchaRow.calculationID, kind: .calculation(value: value), name: value,
                                       detail: "Return copies the result"), at: 0)
        }
        if rows != nextRows {
            rows = nextRows
            rowsVersion += 1
        }
        let nextSelection: Int
        if let previous, let index = rows.firstIndex(where: { $0.id == previous }), !followsFiles || rows[index].isFile {
            nextSelection = index
        } else if followsFiles, let firstFile = firstFileIndex {
            nextSelection = firstFile
        } else {
            nextSelection = 0
        }
        if selection != nextSelection { selection = nextSelection }
    }

    /// The best open windows for the query, at most `WindowSwitch.launchaLimit`. The first query
    /// of an open starts the collection when SwiftKey has Accessibility; rows come as apps answer.
    private func windowMatches(_ trimmed: String) -> [LaunchaRow] {
        guard !trimmed.isEmpty else { return [] }
        if !windowsRequested {
            windowsRequested = true
            if windowsAccess() { collectWindows() }
        }
        return WindowSwitch.launchaMatches(openWindows, query: trimmed).map { window in
            LaunchaRow(id: "window:" + window.id, kind: .window(window), name: window.displayTitle, detail: window.appName)
        }
    }

    private func collectWindows() {
        let stream = windowSource.windows()
        let token = generation
        windowCollection = Task { [weak self] in
            for await windows in stream {
                guard let self, self.isOpen, self.generation == token, self.windowsEnabled else { return }
                self.openWindows = windows
                self.recompute(keepSelection: true)
            }
        }
    }

    /// Window titles live only while launcha is open.
    private func forgetWindows() {
        windowsRequested = false
        openWindows = []
        guard let windowCollection else { return }
        windowCollection.cancel()
        self.windowCollection = nil
        windowSource.forget()
    }

    /// Minimum query length that searches files while apps also match; shorter queries
    /// match too much of the home folder to be worth a Spotlight query per keystroke.
    static let filesBesideAppsMinLength = 3

    /// Files are searched when no app matches, while the selection follows files, or below
    /// the apps for a longer query. A query without letters or digits lists every app, so it
    /// never searches files on its own.
    private func wantsFiles(_ trimmed: String, appsMatch: Bool) -> Bool {
        guard !trimmed.isEmpty, hasIndex else { return false }
        guard appsMatch, !followsFiles else { return true }
        return trimmed.count >= Self.filesBesideAppsMinLength
            && trimmed.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    /// The local counterpart of the Spotlight predicate.
    static func fileName(_ url: URL, contains layouts: [String]) -> Bool {
        LaunchaSpotlight.nameContains(url.lastPathComponent, layouts)
    }

    private func displayFolder(of url: URL) -> String {
        let folder = url.deletingLastPathComponent().path
        let base = home.standardizedFileURL.path
        let real = LaunchaPathPolicy.realURL(home)?.path ?? base
        for prefix in [real, base] {
            let iCloud = prefix + "/" + LaunchaPathPolicy.iCloudDrivePath
            if folder == iCloud || folder.hasPrefix(iCloud + "/") {
                return "iCloud Drive" + folder.dropFirst(iCloud.count)
            }
        }
        for prefix in [real, base] where folder == prefix || folder.hasPrefix(prefix + "/") {
            return "~" + folder.dropFirst(prefix.count)
        }
        return folder
    }

    private func startScan(onOpen: Bool, refreshContext: Bool = true) {
        if refreshContext {
            let nextSites = loadLowkeySites()
            let previousRanked = rankedRunning
            refreshRunning()
            let contextChanged = nextSites != lowkeySites || (ranksRunning && rankedRunning != previousRanked)
            lowkeySites = nextSites
            if isOpen && contextChanged { recompute(keepSelection: true) }
        }
        scanSerial += 1
        let serial = scanSerial
        let index = services.index
        isIndexing = true
        Task { [weak self] in
            let snapshot = onOpen ? await index.refreshOnOpen() : await index.refreshIfNeeded()
            self?.applyScan(snapshot, serial: serial, index: index)
        }
    }

    /// Late or replaced scans never overwrite newer data; a closed session is not redrawn.
    private func applyScan(_ snapshot: LaunchaAppIndex.Snapshot, serial: Int, index: LaunchaAppIndex) {
        if serial == scanSerial { isIndexing = false }
        guard serial > appliedScan, index === services.index else { return }
        appliedScan = serial
        let changed = !hasIndex || apps != snapshot.apps || indexIssues != snapshot.issues
        apps = snapshot.apps
        if indexIssues != snapshot.issues { indexIssues = snapshot.issues }
        if !hasIndex { hasIndex = true }
        if changed { recompute(keepSelection: true) }
    }

    /// Lists the shortcuts in the background, once per open; the last list stays until the new one comes,
    /// and an older answer never replaces a newer one.
    private func refreshShortcuts() {
        guard shortcutsEnabled else { return }
        shortcutSerial += 1
        let serial = shortcutSerial
        let load = loadShortcuts
        Task { [weak self] in
            let next = await load()
            guard let self, self.shortcutsEnabled, serial == self.shortcutSerial, next != self.shortcuts else { return }
            self.shortcuts = next
            if self.isOpen { self.recompute(keepSelection: true) }
        }
    }

    private func loadHistory() {
        if appSwitching { loadUsage() }
        historySerial += 1
        let serial = historySerial
        let store = historyStore
        Task { [weak self] in
            let snapshot = await store.load()
            self?.applyHistory(snapshot, serial: serial)
        }
    }

    private func applyHistory(_ snapshot: LaunchaHistoryStore.Snapshot, serial: Int) {
        guard serial > appliedHistory else { return }
        appliedHistory = serial
        let nextIssue = snapshot.issues.first.map { "Launch history: \($0.message)" }
        let changed = history != snapshot.history || historyIssue != nextIssue
        history = snapshot.history
        if historyIssue != nextIssue { historyIssue = nextIssue }
        if changed { recompute(keepSelection: true) }
    }

    // MARK: App use outside launcha

    /// The running apps, as launcha candidates, in one pass. Background agents (prohibited) are left out.
    static func runningAppIDs(_ workspace: NSWorkspace = .shared) -> LaunchaRunningApps {
        var apps = LaunchaRunningApps()
        for app in workspace.runningApplications where app.activationPolicy != .prohibited {
            guard let bundleID = app.bundleIdentifier else { continue }
            let id = LaunchaCandidate.app(bundleID: bundleID, name: "").id
            apps.all.insert(id)
            if app.activationPolicy == .regular { apps.regular.insert(id) }
        }
        return apps
    }

    /// An app came to the front. SwiftKey itself is not counted.
    func noteActivation(bundleID: String, at time: Date = Date()) {
        guard appSwitching, bundleID.lowercased() != Bundle.main.bundleIdentifier?.lowercased() else { return }
        let id = LaunchaCandidate.app(bundleID: bundleID, name: "").id
        usageSerial += 1
        let serial = usageSerial
        let store = usageStore
        Task { [weak self] in
            let snapshot = await store.recordUse(id: id, at: time)
            self?.applyUsage(snapshot, serial: serial)
        }
    }

    private func startWatchingApps() {
        loadUsage()
        guard activationObserver == nil else { return }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let bundleID = app?.bundleIdentifier else { return }
                MainActor.assumeIsolated { self?.noteActivation(bundleID: bundleID) }
            }
    }

    /// Stops watching and deletes the record of app use.
    private func stopWatchingApps() {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        usage = LaunchHistory()
        usageSerial += 1
        let serial = usageSerial
        let store = usageStore
        Task { [weak self] in
            let snapshot = await store.clear()
            self?.applyUsage(snapshot, serial: serial)
        }
    }

    private func loadUsage() {
        usageSerial += 1
        let serial = usageSerial
        let store = usageStore
        Task { [weak self] in
            await store.reopen()
            let snapshot = await store.load()
            self?.applyUsage(snapshot, serial: serial)
        }
    }

    private func applyUsage(_ snapshot: LaunchaHistoryStore.Snapshot, serial: Int) {
        guard serial > appliedUsage else { return }
        appliedUsage = serial
        let changed = usage != snapshot.history
        usage = snapshot.history
        if isOpen && changed { recompute(keepSelection: true) }
    }

    private var ranksRunning: Bool { appSwitching && runningApps != .any }

    /// `running` is assigned only on a change, so the list redraws only when an app starts or quits.
    private func refreshRunning() {
        let next = runningAppIDs()
        if next.all != running { running = next.all }
        rankedRunning = next.regular
    }
}

/// Running apps as launcha candidate ids.
struct LaunchaRunningApps: Equatable {
    /// Dock apps: ranking with `appSwitching` counts only these.
    var regular: Set<String> = []
    /// Dock and menu bar apps: these get the dot.
    var all: Set<String> = []
}
