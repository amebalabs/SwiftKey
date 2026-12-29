import Foundation

/// These actions are local to an installed menu. They never dispatch an arbitrary URL.
public enum LauncherAction: Equatable, Sendable {
    case panel(TingPanel)
    case legacyMenuImport
    case window(WindowCommand)
    case layout(String)

    public init?(_ action: String) {
        guard let separator = action.range(of: "://") else { return nil }
        let name = String(action[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        switch action[..<separator.lowerBound] {
        case "panel":
            if name == "selecta" { self = .legacyMenuImport }
            else if let panel = TingPanel(rawValue: name) { self = .panel(panel) }
            else { return nil }
        case "window":
            guard let command = WindowCommand(rawValue: name) else { return nil }
            self = .window(command)
        case "layout": self = .layout(name)
        default: return nil
        }
    }

}
