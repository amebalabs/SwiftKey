import AppKit
import os
import SwiftUI
import SwiftKeyLauncher

@main
struct SwiftKeyApp: App {
    @Environment(\.openSettings) private var openSettings
    @State private var destination = SettingsDestination()
    private let logger = AppLogger.app

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate: AppDelegate

    var container: DependencyContainer {
        return appDelegate.container
    }

    init() {
        let container = DependencyContainer()
        AppDelegate.initialContainer = container

        logger.notice("SwiftKey starting with dependency container initialized")
    }

    var body: some Scene {
        let _ = Launcher.routeSettings { [destination, openSettings] page in
            destination.select(page)
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        MenuBarExtra("SwiftKey", systemImage: "command", isInserted: Binding(
            get: { appDelegate.showsLauncherIcon },
            set: { Launcher.current?.showsMenuBarIcon = $0 }
        )) {
            Button("Open SwiftKey Menu") { Task { await appDelegate.toggleSession() } }
            Button("Search…") { appDelegate.launcher?.openSearch() }
            Divider()
            Button("Clipboard History") { appDelegate.launcher?.open(.clipbawd) }
            Button("Chat") { appDelegate.launcher?.open(.chatta) }
            Button("My Schedule") { appDelegate.launcher?.open(.schedule) }
            Button("Emoji & Symbols") { appDelegate.launcher?.open(.emojja) }
            Button("Switch Window") { appDelegate.launcher?.open(.windows) }
            Divider()
            Button("Window Layouts…") {
                appDelegate.launcher?.closePickers()
                destination.select(.windows, section: "window-layouts")
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            Button("Quicklinks…") { appDelegate.launcher?.settings(.quicklinks) }
            Button("Micro-apps…") { appDelegate.launcher?.settings(.microApps) }
            SettingsLink { Text("Settings…") }.keyboardShortcut(",")
            Divider()
            Button(appDelegate.launcher?.isPaused == true ? "Resume Hotkeys" : "Pause Hotkeys") {
                appDelegate.launcher?.togglePause()
            }
            Button("Quit SwiftKey") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }

        Settings {
            SettingsView(destination: destination)
                .environmentObject(container.settingsStore)
                .environmentObject(container.menuState)
                .environmentObject(container.configManager)
                .environmentObject(container.sparkleUpdater)
                .environmentObject(container.hotkeyCenter)
                .environmentObject(container.approvalGate)
                .environmentObject(container.microAppDirectory)
                .environment(container.accessibilityWindow.access)
                .onAppear {
                    // Show dock icon when settings window opens
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    // Hide dock icon when settings window closes
                    NSApp.setActivationPolicy(.accessory)
                }
        }
        .defaultSize(width: 1000, height: 700)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
    }
}
