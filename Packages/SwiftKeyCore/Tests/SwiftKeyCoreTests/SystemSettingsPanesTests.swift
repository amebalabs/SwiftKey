import Foundation
import Testing
@testable import SwiftKeyCore

struct SystemSettingsPanesTests {
    @Test func panesHaveUniqueIdsAndValidURLs() {
        let panes = SystemSettingsPane.all
        #expect(panes.count == 29)
        #expect(Set(panes.map(\.candidate.id)).count == panes.count)
        #expect(Set(panes.map(\.name)).count == panes.count)
        for pane in panes {
            #expect(URL(string: pane.url)?.scheme == "x-apple.systempreferences", "\(pane.name)")
        }
    }

    @Test func searchNamesFindPanes() {
        let candidates = SystemSettingsPane.all.map(\.candidate)
        func best(_ query: String) -> String? {
            LaunchaSearch.ranked(for: query, in: candidates, history: LaunchHistory(), now: Date(), candidate: { $0 })
                .first?.name
        }
        #expect(best("wifi") == "Wi-Fi")
        #expect(best("dock") == "Desktop & Dock")
        #expect(best("printer") == "Printers & Scanners")
    }
}
