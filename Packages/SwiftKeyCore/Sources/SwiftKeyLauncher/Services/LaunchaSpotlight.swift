import BobukCore
import Foundation
import SwiftKeyCore

struct LaunchaFileResult: Equatable, Sendable {
    var url: URL
    var name: String
}

/// What file search leaves out besides hidden folders and apps: `LaunchaSettings.ignore` and
/// `LaunchaSettings.respectGitignore`.
struct LaunchaFileIgnore: Equatable, Sendable {
    var patterns: [String] = []
    var respectGitignore = false
}

/// Own one instance per panel. Cancel whenever app matches take priority, and `forget` on close.
@MainActor
final class LaunchaSpotlight {
    /// A finished search, remembered until `forget()`.
    private struct Finished {
        let text: String
        let files: [LaunchaFileResult]
        let issues: [LaunchaServiceIssue]
        /// Every match is in `files`: fewer than the cap and nothing skipped or cut off.
        let complete: Bool
    }
    /// The most recent finished searches that `search` answers from without Spotlight.
    static let rememberedLimit = 32
    /// Spotlight results read at most per search, newest first: ~5 µs each on the main thread.
    static let inspectionLimit = 2000

    struct State: Equatable, Sendable {
        enum Status: Equatable, Sendable { case idle, searching, results, empty, error(String) }
        var status: Status = .idle
        var files: [LaunchaFileResult] = []
        /// An empty result with needsConsent is NOT a complete home search.
        var issues: [LaunchaServiceIssue] = []
    }
    typealias Provider = @Sendable (String) async throws -> [URL]
    private(set) var state = State()
    var onChange: ((State) -> Void)?
    private var policy: LaunchaPathPolicy
    /// iCloud Drive is searched too. Changing it forgets the remembered searches.
    var searchesICloudDrive: Bool {
        get { policy.iCloudDrive }
        set {
            guard newValue != policy.iCloudDrive else { return }
            policy.iCloudDrive = newValue
            forget()
        }
    }
    /// File names typed on the other keyboard layout are found too (`launcha.fileLayoutSwap`).
    /// Changing it forgets the remembered searches.
    var layoutSwap = false {
        didSet {
            guard layoutSwap != oldValue else { return }
            forget()
        }
    }
    /// Changing it forgets the remembered searches.
    var ignore = LaunchaFileIgnore() {
        didSet {
            guard ignore != oldValue else { return }
            forget()
        }
    }
    /// Remakes per session, so its folder cache does not grow without end.
    private var patterns: LaunchaIgnorePatterns
    /// Reads .gitignore files once per session: `forget()` drops it, so edits show on the next open.
    private var gitIgnore: GitIgnoreMatcher?
    private let debounce: Duration
    private let timeout: Duration
    private let cap: Int
    private let provider: Provider?
    private var generation = UUID()
    private var work: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    /// Oldest first, at most `rememberedLimit`.
    private var remembered: [Finished] = []

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         protectedFolders: ProtectedFolderPolicy = .needsConsent,
         debounce: Duration = .milliseconds(200), timeout: Duration = .seconds(10),
         cap: Int = 50, provider: Provider? = nil) {
        policy = LaunchaPathPolicy(home: home, protectedFolders: protectedFolders)
        patterns = LaunchaIgnorePatterns(home: home.standardizedFileURL.path)
        self.debounce = debounce
        self.timeout = timeout
        self.cap = max(1, cap)
        self.provider = provider
    }

    func cancel() {
        generation = UUID()
        stop()
        publish(State())
    }

    /// Ends the session: later searches ask Spotlight again, so files changed since show up.
    func forget() {
        remembered.removeAll()
        gitIgnore = nil
        patterns = LaunchaIgnorePatterns(ignore.patterns, home: policy.home.standardizedFileURL.path)
    }

    private func currentGitIgnore() -> GitIgnoreMatcher? {
        guard ignore.respectGitignore else { return nil }
        if let gitIgnore { return gitIgnore }
        let fileSystem = GitIgnoreMatcher.FileSystem.live
        let excludes = GitGlobalExcludes.path(home: policy.home.standardizedFileURL.path,
                                              xdgConfigHome: ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"],
                                              read: fileSystem.read)
        let matcher = GitIgnoreMatcher(globalExcludesFile: excludes, fileSystem: fileSystem)
        gitIgnore = matcher
        return matcher
    }

    /// Spotlight finds no name that contains a text ending in `_` or `.` (`img_` misses
    /// `k_IMG_0548.png`), so it gets each word without trailing punctuation, words joined by one
    /// space. Results are then matched against the full text with `nameContains`.
    nonisolated static func spotlightText(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).compactMap { word -> String? in
            var scalars = word.unicodeScalars
            while let last = scalars.last, !CharacterSet.alphanumerics.contains(last) { scalars.removeLast() }
            return scalars.isEmpty ? nil : String(scalars)
        }.joined(separator: " ")
    }

    /// Characters a space in the typed text stands for in a name.
    nonisolated static let nameSeparators = CharacterSet(charactersIn: "-_.").union(.whitespaces)

    /// The texts file search looks for: `text`, and with `swap` the same keys on the other
    /// keyboard layouts (`KeyboardLayoutSwap`), so `фдищь` also finds `Albom.pdf`.
    nonisolated static func layouts(of text: String, swap: Bool) -> [String] {
        swap ? KeyboardLayoutSwap.variants(of: text) : [text]
    }

    /// Where the first of `layouts` that is in `name` is. See `nameRange(of:in:)` for one text.
    nonisolated static func nameRange(of layouts: [String], in name: String) -> Range<String.Index>? {
        for text in layouts {
            if let range = nameRange(of: text, in: name) { return range }
        }
        return nil
    }

    /// Where `text` is in `name`, ignoring case and diacritics. A space in `text` stands for any
    /// run of spaces, `-`, `_` and `.` in the name, or none: `my scripts` finds `my-scripts`,
    /// `my_scripts` and `MyScripts`.
    nonisolated static func nameRange(of text: String, in name: String) -> Range<String.Index>? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard let first = words.first else { return nil }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var from = name.startIndex
        while let head = name.range(of: first, options: options, range: from..<name.endIndex) {
            if let end = rest(words.dropFirst(), in: name, from: head.upperBound) { return head.lowerBound..<end }
            from = name.index(after: head.lowerBound)
        }
        return nil
    }

    /// End of `words` in `name` from `start`, each after a run of separators or none.
    private nonisolated static func rest(_ words: ArraySlice<Substring>, in name: String, from start: String.Index) -> String.Index? {
        guard let word = words.first else { return start }
        var index = start
        while true {
            if let match = name.range(of: word, options: [.caseInsensitive, .diacriticInsensitive, .anchored],
                                      range: index..<name.endIndex),
               let end = rest(words.dropFirst(), in: name, from: match.upperBound) {
                return end
            }
            guard index < name.endIndex, name[index].unicodeScalars.allSatisfy(nameSeparators.contains) else { return nil }
            index = name.index(after: index)
        }
    }

    /// The local counterpart of the Spotlight predicate (`FSName CONTAINS[cd]` per word).
    nonisolated static func nameContains(_ name: String, _ text: String) -> Bool {
        nameRange(of: text, in: name) != nil
    }

    nonisolated static func nameContains(_ name: String, _ layouts: [String]) -> Bool {
        nameRange(of: layouts, in: name) != nil
    }

    /// The answer of a remembered search: the same text, or more text than a complete one,
    /// whose matches are all in it (`054` answers `0549`).
    private func rememberedAnswer(for text: String) -> (files: [LaunchaFileResult], issues: [LaunchaServiceIssue])? {
        if let same = remembered.last(where: { $0.text.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            return (same.files, same.issues)
        }
        guard let wider = remembered.last(where: {
            $0.complete && Self.nameContains(text, Self.layouts(of: $0.text, swap: layoutSwap))
        }) else { return nil }
        let layouts = Self.layouts(of: text, swap: layoutSwap)
        return (wider.files.filter { Self.nameContains($0.url.lastPathComponent, layouts) }, wider.issues)
    }

    private func remember(_ text: String, files: [LaunchaFileResult], issues: [LaunchaServiceIssue]) {
        let complete = files.count < cap && issues.allSatisfy { $0.kind == .needsConsent }
        remembered.removeAll { $0.text == text }
        remembered.append(Finished(text: text, files: files, issues: issues, complete: complete))
        if remembered.count > Self.rememberedLimit { remembered.removeFirst(remembered.count - Self.rememberedLimit) }
    }

    /// Spotlight results read at most per search of several words, matching or not. One word
    /// reads on until 2000 names match: `img_` must find old `img_` names among new `img` ones.
    static let readLimit = 2000

    func search(_ text: String) {
        cancel()
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let token = generation
        let issues = policy.protectedFolders == .needsConsent ? policy.protectedURLs.map {
            LaunchaServiceIssue(kind: .needsConsent, url: $0, message: "Protected-folder search needs a user action.")
        } : []
        let spotlightText = Self.spotlightText(text)
        // Only punctuation: nothing Spotlight can match.
        guard !spotlightText.isEmpty else { return publish(State(status: .empty, issues: issues)) }
        let layouts = Self.layouts(of: text, swap: layoutSwap)
        // One word as typed on every layout: Spotlight's matches need no local check.
        let exact = layouts.allSatisfy { Self.spotlightText($0) == $0 && !$0.contains(" ") }
        if let answer = rememberedAnswer(for: text) {
            return publish(State(status: answer.files.isEmpty ? .empty : .results, files: answer.files, issues: answer.issues))
        }
        publish(State(status: .searching, issues: issues))
        work = Task { [weak self, debounce] in
            do { try await Task.sleep(for: debounce) } catch { return }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            self.deadline = Task { [weak self, timeout] in
                do { try await Task.sleep(for: timeout) } catch { return }
                guard let self, self.generation == token else { return }
                self.fail("Spotlight search timed out.", token: token)
            }
            if let provider = self.provider {
                do {
                    let urls = try await provider(spotlightText).filter {
                        exact || Self.nameContains($0.lastPathComponent, layouts)
                    }
                    guard !Task.isCancelled, self.generation == token else { return }
                    await self.complete(Array(urls.prefix(Self.inspectionLimit)), text: text, token: token,
                                        truncated: urls.count > Self.inspectionLimit)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.fail(error.localizedDescription, token: token, issue: .access(error, at: self.policy.home))
                }
            } else { self.startQuery(text, layouts: layouts, exact: exact, token: token) }
        }
    }

    /// Names that contain every word of one of `spotlightTexts`, the layouts of the typed text.
    /// Each extra layout costs ~40 ms a search, measured on a home folder: `layoutSwap` is opt-in. Wildcards in the
    /// user's input are literal, not Spotlight pattern operators. Each word on its own:
    /// `my scripts` must find `my-scripts`.
    nonisolated static func predicate(_ spotlightTexts: [String]) -> NSPredicate {
        let layouts = spotlightTexts.map { text in
            let words = text.split(separator: " ").map {
                NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, String($0))
            }
            // NSMetadataQuery throws on an AND or OR of a single predicate.
            return words.count == 1 ? words[0] : NSCompoundPredicate(andPredicateWithSubpredicates: words)
        }
        return layouts.count == 1 ? layouts[0] : NSCompoundPredicate(orPredicateWithSubpredicates: layouts)
    }

    /// Visible top-level folders of home that the policy allows, and iCloud Drive when it is on.
    /// Spotlight then never spends the inspection limit on the rest of `~/Library`, hidden
    /// folders or protected folders. Loose files directly in home are not searched.
    nonisolated static func searchScopes(_ policy: LaunchaPathPolicy) -> [URL] {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: policy.home, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        // iCloud Drive sits in hidden ~/Library, so the listing above never has it.
        let iCloud = policy.iCloudDrive ? [policy.iCloudDriveURL] : []
        return (children + iCloud).filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && policy.searchable(url)
        }.sorted { $0.path < $1.path }
    }

    private func startQuery(_ text: String, layouts: [String], exact: Bool, token: UUID) {
        // A layout that is only punctuation (`б` is `,`) matches nothing.
        let spotlightTexts = layouts.map(Self.spotlightText).filter { !$0.isEmpty }
        let severalWords = spotlightTexts.contains { $0.contains(" ") }
        let scopes = Self.searchScopes(policy)
        // An empty scope list would search the whole Mac.
        guard !scopes.isEmpty else {
            work = Task { [weak self] in await self?.complete([], text: text, token: token) }
            return
        }
        let query = NSMetadataQuery()
        query.predicate = Self.predicate(spotlightTexts)
        query.searchScopes = scopes
        // Recently changed files first, so the inspection limit drops old files, not late names.
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        self.query = query
        observers.append(NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering,
                                                                object: query, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token, let query = self.query else { return }
                query.disableUpdates()
                // Keep only names with the full text, then bound inspection too, not just the number displayed.
                // The name comes from the path: asking Spotlight for FSName costs ~0.3 ms a result.
                var urls: [URL] = []
                var truncated = false
                for index in 0..<query.resultCount {
                    // Short words (`a e`) match most names, and each read costs ~4 µs on the main thread.
                    guard !severalWords || index < Self.readLimit else { truncated = true; break }
                    guard let item = query.result(at: index) as? NSMetadataItem,
                          let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
                    guard exact || Self.nameContains((path as NSString).lastPathComponent, layouts) else { continue }
                    guard urls.count < Self.inspectionLimit else {
                        truncated = true
                        break
                    }
                    urls.append(URL(fileURLWithPath: path))
                }
                self.stopQuery()
                self.work = Task { [weak self] in await self?.complete(urls, text: text, token: token, truncated: truncated) }
            }
        })
        if !query.start() { fail("Spotlight could not start the home search.", token: token) }
    }

    /// `truncated`: Spotlight had more results than `urls`.
    private func complete(_ urls: [URL], text: String, token: UUID, truncated: Bool = false) async {
        let policy = policy
        let cap = cap
        let patterns = patterns
        let gitIgnore = currentGitIgnore()
        let filtered = Task.detached(priority: .userInitiated) { () -> ([LaunchaFileResult], [LaunchaServiceIssue]) in
            var files: [LaunchaFileResult] = []
            var issues: [LaunchaServiceIssue] = []
            var seen: Set<String> = []
            for url in urls {
                guard !Task.isCancelled else { break }
                let isFolder = { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                let path = url.standardizedFileURL.path
                // Patterns first (~1.5 µs a path): the hidden and app check costs ~7 µs.
                guard !patterns.ignores(path, isFolder: isFolder), policy.lexicalSearchable(url),
                      gitIgnore?.ignores(path) != true else { continue }
                guard let real = LaunchaPathPolicy.realURL(url) else {
                    issues.append(.access(NSError(domain: NSPOSIXErrorDomain, code: Int(errno)), at: url))
                    continue
                }
                guard policy.searchable(url), !patterns.ignores(real.path, isFolder: isFolder), gitIgnore?.ignores(real.path) != true else { continue }
                guard seen.insert(real.path).inserted else { continue }
                do {
                    var excluded = false
                    // Finder-hidden directories and extensionless application packages also count.
                    for start in [url.standardizedFileURL, real] {
                        var ancestor = start
                        let home = start == real ? (LaunchaPathPolicy.realURL(policy.home) ?? policy.home) : policy.home.standardizedFileURL
                        // iCloud Drive sits in hidden ~/Library: check only the folders inside it.
                        let iCloud = home.appendingPathComponent(LaunchaPathPolicy.iCloudDrivePath)
                        let root = policy.contains(start, in: iCloud) ? iCloud : home
                        while ancestor.path != root.path && ancestor.path != "/" {
                            if Task.isCancelled { return (files, issues) }
                            let values = try ancestor.resourceValues(forKeys: [.isHiddenKey, .isApplicationKey])
                            if values.isHidden == true || values.isApplication == true { excluded = true; break }
                            ancestor.deleteLastPathComponent()
                        }
                        if excluded { break }
                    }
                    guard !excluded else { continue }
                    let values = try real.resourceValues(forKeys: [.localizedNameKey])
                    files.append(.init(url: real, name: values.localizedName ?? real.lastPathComponent))
                    if files.count == cap { break }
                } catch { issues.append(.access(error, at: real)) }
            }
            // A full list holds the newest matches anyway: the search is only incomplete when it is not.
            if truncated && files.count < cap {
                issues.append(.init(kind: .limit, url: policy.home, message: "Spotlight inspection limit reached."))
            }
            return (files, issues)
        }
        let (files, issues) = await withTaskCancellationHandler {
            await filtered.value
        } onCancel: { filtered.cancel() }
        guard generation == token, !Task.isCancelled else { return }
        let allIssues = state.issues + issues
        stop()
        remember(text, files: files, issues: allIssues)
        publish(State(status: files.isEmpty ? .empty : .results, files: files, issues: allIssues))
    }

    private func fail(_ message: String, token: UUID, issue: LaunchaServiceIssue? = nil) {
        guard generation == token else { return }
        let issues = state.issues + (issue.map { [$0] } ?? [])
        // Invalidate even a provider that ignores cancellation and returns later.
        generation = UUID()
        stop()
        publish(State(status: .error(message), issues: issues))
    }
    private func stopQuery() {
        query?.stop()
        query = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }
    private func stop() {
        work?.cancel(); work = nil
        deadline?.cancel(); deadline = nil
        stopQuery()
    }
    private func publish(_ state: State) { self.state = state; onChange?(state) }
    deinit {
        work?.cancel()
        deadline?.cancel()
        query?.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
