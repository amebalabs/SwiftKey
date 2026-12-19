import Testing
@testable import SwiftKeyCore

@Suite struct SettingsCatalogTests {
    @Test func sidebarAndSearchUseTheSameDestinations() {
        #expect(SettingsPage.Group.allCases.flatMap(\.pages) == SettingsPage.allCases)
        #expect(SettingsCatalog.search("hold").first?.page == .general)
        #expect(SettingsCatalog.search("double press").first?.page == .search)
        #expect(SettingsCatalog.search("overlay").first?.page == .appearance)
        #expect(SettingsCatalog.search("menu editor").first?.page == .editor)
        #expect(SettingsPage(rawValue: "bindings") == nil)
        #expect(SettingsCatalog.search("quick menu").first?.page == .editor)
        #expect(SettingsCatalog.search("record sequence").first?.page == .editor)
        #expect(SettingsCatalog.search("beta").first?.page == .about)
        #expect(SettingsCatalog.search("icloud").first?.id == "folders")
        #expect(SettingsCatalog.search("layouts").first?.id == "window-layouts")
    }

    @Test func searchesParametersNotJustPageNames() {
        #expect(SettingsCatalog.search("days").map(\.id) == ["storage"])
        #expect(SettingsCatalog.search("volume").map(\.id) == ["sound"])
        #expect(SettingsCatalog.search("agent prompt").map(\.page) == [.microApps])
        #expect(SettingsCatalog.search("clipboard limit").map(\.id) == ["storage"])
        #expect(SettingsCatalog.search("event duration percentage").map(\.id) == ["schedule-selecta"])
        #expect(SettingsCatalog.search("trueconf").map(\.id) == ["schedule-servers"])
        #expect(SettingsCatalog.search("meeting servers").map(\.id) == ["schedule-servers"])
        #expect(SettingsCatalog.search("respect stage manager").map(\.page) == [.windows])
        #expect(SettingsCatalog.search("UNKNOWN_SETTING").isEmpty)
        #expect(SettingsCatalog.search("LAUNCHA").first?.page == .search)
        #expect(Set(SettingsCatalog.items.map(\.id)).count == SettingsCatalog.items.count)
        #expect(Set(SettingsCatalog.items.map(\.page)) == Set(SettingsPage.allCases))
    }
}
