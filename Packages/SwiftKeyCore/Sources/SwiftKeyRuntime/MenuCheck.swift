import Foundation
import SwiftKeyCore
import Yams

extension MicroAppCLI {
    /// The CLI understands the persisted menu without loading AppKit or creating an app container.
    private struct MenuEntry: Decodable {
        let key: String
        let title: String
        let hotkey: String?
        let submenu: [MenuEntry]?
        let action: String?
        let icon: String?
        let sticky, notify, batch, hidden: Bool?
    }

    static func catalog(in folder: URL, limit: Int) -> MicroAppCatalog {
        let libraries = MicroAppLibraries.read(folder: folder.appendingPathComponent(MicroAppLibraries.folderName))
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".yaml") && !$0.hasPrefix(".") }.sorted()
            .compactMap { name -> (String, String)? in
                let url = folder.appendingPathComponent(name)
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return (name, text)
            }
        return MicroAppCatalog.load(files, libraries: libraries, maxTimeLimit: limit)
    }

    static func checkMenu(_ data: Data, path: String) -> Int32 {
        do {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let override = ProcessInfo.processInfo.environment["SWIFTKEY_CONFIG"]
            let isOverride = override.map { URL(fileURLWithPath: $0).standardizedFileURL == url } ?? false
            let folder = isOverride ? url.appendingPathExtension("micro")
                : url.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("micro")
            let launcher = URL(fileURLWithPath: defaultConfigPath())
            let config: LauncherConfig
            if FileManager.default.fileExists(atPath: launcher.path) {
                do {
                    config = try LauncherConfigCodec.decode(Data(contentsOf: launcher))
                } catch {
                    out("\(launcher.path): cannot check layout and shortcut references: \(error)\n")
                    return 1
                }
            } else {
                config = LauncherConfig()
            }
            let issues = try menuIssues(data, folder: folder, config: config)
            if issues.isEmpty { out("\(path): ok\n"); return 0 }
            issues.forEach { out("\(path): \($0)\n") }
        } catch {
            out("\(path): \(error)\n")
        }
        return 1
    }

    static func menuIssues(_ data: Data, folder: URL, config: LauncherConfig) throws -> [String] {
        let items = try YAMLDecoder().decode([MenuEntry].self, from: data)
        guard !items.isEmpty else { return ["Empty menu"] }
        var problems: [String] = []
        let assignments = HotkeyAssignments(config)
        var owners: [Hotkey: String] = [:]
        let catalog = catalog(in: folder, limit: config.microApps.maxTimeout)
        func walk(_ level: [MenuEntry], parent: [String]) {
            var keys = Set<String>()
            for item in level {
                let path = parent + [item.title]
                let label = path.joined(separator: " › ")
                func report(_ reason: String) { problems.append("\(label): \(reason)") }
                if item.title.isEmpty { report("Missing title") }
                if let key = SequenceKey.normalize(item.key) {
                    if !keys.insert(key).inserted { report("Duplicate key \(key)") }
                } else { report("Invalid key \(item.key)") }
                if let text = item.hotkey {
                    if let key = Hotkey(string: text), key.isValid {
                        if let conflict = assignments.conflict(for: key) { report(conflict) }
                        if let owner = owners[key] { report("\(key.display) already used by \(owner)") }
                        else { owners[key] = label }
                    } else { report("Invalid hotkey \(text)") }
                }
                if let children = item.submenu { walk(children, parent: path) }
                if let action = item.action {
                    if action.hasPrefix("micro://") {
                        let id = String(action.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                        if let problem = catalog.resolve(id).problem(id: id, folder: folder.path) { report(problem) }
                    } else if case .layout(let name) = LauncherAction(action),
                              config.windowManagement.layout(named: name) == nil {
                        report(WindowLayoutRules.Problem.notFound(name).description)
                    } else if LauncherAction(action) == nil,
                              !["launch://", "open://", "shortcut://", "shell://", "dynamic://"].contains(where: {
                                  action.hasPrefix($0) && action.count > $0.count
                              }) { report("Invalid action \(action)") }
                } else if item.submenu == nil { report("Missing action or submenu") }
            }
        }
        walk(items, parent: [])
        return problems
    }
}
