import SwiftKeyCore
import SwiftKeyLauncher

extension Launcher: MicroAppRunning {
    func run(id: String, path: [String]) async -> MicroAppOutcome { await outcome(.id(id)) }
    func run(file: String) async -> MicroAppOutcome { await outcome(.file(file)) }

    private func outcome(_ start: LaunchaMicroStart) async -> MicroAppOutcome {
        switch await runMicroApp(start) {
        case .notRun: .notRun
        case .ran(let succeeded): .ran(succeeded: succeeded)
        }
    }
}

extension LauncherAction {
    @MainActor func run() {
        guard let launcher = Launcher.current else { return }
        switch self {
        case .panel(let panel): launcher.open(panel)
        case .legacyMenuImport: launcher.settings(.editor)
        case .window(let command): launcher.moveWindow(command)
        case .layout(let name): launcher.restoreLayout(name)
        }
    }
}
