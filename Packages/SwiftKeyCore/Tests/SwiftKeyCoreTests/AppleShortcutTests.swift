import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct AppleShortcutTests {
    @Test func parsesNamesAndIdentifiers() {
        let output = """
        Звони Маме (439DEA38-B004-47EE-9654-1BDDDF3F25C8)
        Resize (2x) (C2686F12-77FB-499F-B28A-8680F09CBD60)
        No identifier
        Broken (not-a-uuid)
        Again (439dea38-b004-47ee-9654-1bdddf3f25c8)
         (E6B6B92E-745F-4BD1-A1E0-7F4888DEBDF0)

        """
        #expect(AppleShortcut.parse(output) == [
            AppleShortcut(id: "439DEA38-B004-47EE-9654-1BDDDF3F25C8", name: "Звони Маме"),
            AppleShortcut(id: "C2686F12-77FB-499F-B28A-8680F09CBD60", name: "Resize (2x)"),
        ])
    }

    @Test func searchesByNameAndTheWordShortcut() {
        let call = AppleShortcut(id: "439DEA38-B004-47EE-9654-1BDDDF3F25C8", name: "Звони Маме")
        let standUp = AppleShortcut(id: "59F5C79E-C0BD-4AB9-A15A-41F2EA4F263D", name: "stand up")
        #expect(call.candidate.id == "shortcut:439dea38-b004-47ee-9654-1bdddf3f25c8")
        let candidates = [call.candidate, standUp.candidate]
        let byName = LaunchaSearch.results(for: "звони", in: candidates, history: LaunchHistory(), now: Date())
        #expect(byName.map(\.candidate.id) == [call.candidate.id])
        let all = LaunchaSearch.results(for: "shortcut", in: candidates, history: LaunchHistory(), now: Date())
        #expect(Set(all.map(\.candidate.id)) == Set(candidates.map(\.id)))
    }
}
