import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct WindowGeometryTests {
    private let screen = WindowRect(originX: 0, originY: 0, width: 1000, height: 800)
    private let current = WindowRect(originX: 100, originY: 120, width: 300, height: 200)

    @Test func halvesQuartersAndThirdsHonorOneGap() throws {
        let left = try #require(WindowGeometry.frame(for: .leftHalf, current: current, visibleFrame: screen, gap: 10))
        let right = try #require(WindowGeometry.frame(for: .rightHalf, current: current, visibleFrame: screen, gap: 10))
        #expect(left == WindowRect(originX: 10, originY: 10, width: 485, height: 780))
        #expect(right == WindowRect(originX: 505, originY: 10, width: 485, height: 780))
        #expect(right.minX - left.maxX == 10)

        let topLeft = try #require(WindowGeometry.frame(for: .topLeftQuarter, current: current,
                                                        visibleFrame: screen, gap: 10))
        #expect(topLeft == WindowRect(originX: 10, originY: 405, width: 485, height: 385))
        let bottomRight = try #require(WindowGeometry.frame(for: .bottomRightQuarter, current: current,
                                                            visibleFrame: screen, gap: 10))
        #expect(bottomRight == WindowRect(originX: 505, originY: 10, width: 485, height: 385))

        let thirds = [WindowCommand.firstThird, .centerThird, .lastThird].compactMap {
            WindowGeometry.frame(for: $0, current: current, visibleFrame: screen, gap: 10)
        }
        #expect(thirds == [
            WindowRect(originX: 10, originY: 10, width: 320, height: 780),
            WindowRect(originX: 340, originY: 10, width: 320, height: 780),
            WindowRect(originX: 670, originY: 10, width: 320, height: 780),
        ])
    }

    @Test func twoThirdsShareOneWidthAndHonorTheGap() {
        let frames = [WindowCommand.firstTwoThirds, .centerTwoThirds, .lastTwoThirds].compactMap {
            WindowGeometry.frame(for: $0, current: current, visibleFrame: screen, gap: 10)
        }
        #expect(frames == [
            WindowRect(originX: 10, originY: 10, width: 650, height: 780),
            WindowRect(originX: 175, originY: 10, width: 650, height: 780),
            WindowRect(originX: 340, originY: 10, width: 650, height: 780),
        ])
    }

    @Test(arguments: [WindowCommand.leftHalf, .rightHalf])
    func repeatingSideHalfKeepsTheSameFrame(_ command: WindowCommand) throws {
        let half = try #require(WindowGeometry.frame(for: command, current: current, visibleFrame: screen, gap: 10))
        #expect(WindowGeometry.frame(for: command, current: half, visibleFrame: screen, gap: 10) == half)
    }

    @Test(arguments: [WindowCommand.cycleLeftWidth, .cycleRightWidth])
    func sideCyclesKeepTheirEdgeAndWrap(_ command: WindowCommand) throws {
        let left = command == .cycleLeftWidth
        let expected = [
            WindowRect(originX: left ? 10 : 505, originY: 10, width: 485, height: 780),
            WindowRect(originX: left ? 10 : 340, originY: 10, width: 650, height: 780),
            WindowRect(originX: left ? 10 : 670, originY: 10, width: 320, height: 780),
        ]
        var frame = current
        for destination in expected + [expected[0]] {
            frame = try #require(WindowGeometry.frame(for: command, current: frame, visibleFrame: screen, gap: 10))
            #expect(frame == destination)
        }
    }

    @Test func sideCycleToleratesAccessibilityRounding() {
        let roundedLeftHalf = WindowRect(originX: 10.5, originY: 9.5, width: 484, height: 781)
        #expect(WindowGeometry.frame(for: .cycleLeftWidth, current: roundedLeftHalf, visibleFrame: screen, gap: 10)
                == WindowRect(originX: 10, originY: 10, width: 650, height: 780))
    }

    @Test func maximizeAndCenterStayInsideTheUsableFrame() throws {
        #expect(WindowGeometry.frame(for: .maximize, current: current, visibleFrame: screen, gap: 12)
                == WindowRect(originX: 12, originY: 12, width: 976, height: 776))
        #expect(WindowGeometry.frame(for: .center, current: current, visibleFrame: screen, gap: 0)
                == WindowRect(originX: 350, originY: 300, width: 300, height: 200))

        let oversized = WindowRect(originX: -100, originY: -100, width: 1400, height: 900)
        #expect(WindowGeometry.frame(for: .center, current: oversized, visibleFrame: screen, gap: 10)
                == WindowRect(originX: 10, originY: 10, width: 980, height: 780))
    }

    @Test func maximizeHeightKeepsTheColumn() {
        #expect(WindowGeometry.frame(for: .maximizeHeight, current: current, visibleFrame: screen, gap: 10)
                == WindowRect(originX: 100, originY: 10, width: 300, height: 780))
        // A window sticking out on the right stays inside the usable width.
        let outside = WindowRect(originX: 900, originY: 120, width: 300, height: 200)
        #expect(WindowGeometry.frame(for: .maximizeHeight, current: outside, visibleFrame: screen, gap: 10)
                == WindowRect(originX: 690, originY: 10, width: 300, height: 780))
    }

    @Test func maximizeWidthKeepsTheRow() {
        #expect(WindowGeometry.frame(for: .maximizeWidth, current: current, visibleFrame: screen, gap: 10)
                == WindowRect(originX: 10, originY: 120, width: 980, height: 200))
        // A window sticking out at the top stays inside the usable height.
        let outside = WindowRect(originX: 100, originY: 700, width: 300, height: 200)
        #expect(WindowGeometry.frame(for: .maximizeWidth, current: outside, visibleFrame: screen, gap: 10)
                == WindowRect(originX: 10, originY: 590, width: 980, height: 200))
    }

    @Test func stageManagerUsesSystemPreferencesAndDockSide() {
        #expect(StageManagerLayout.layout(enabled: false, autoHide: false, dockOrientation: "bottom", rightToLeft: false) == nil)
        #expect(StageManagerLayout.layout(enabled: true, autoHide: true, dockOrientation: "bottom", rightToLeft: false) == nil)
        #expect(StageManagerLayout.layout(enabled: true, autoHide: false, dockOrientation: "left", rightToLeft: false) == .right)
        #expect(StageManagerLayout.layout(enabled: true, autoHide: false, dockOrientation: "right", rightToLeft: true) == .left)
        #expect(StageManagerLayout.layout(enabled: true, autoHide: false, dockOrientation: "bottom", rightToLeft: false) == .left)
        #expect(StageManagerLayout.layout(enabled: true, autoHide: false, dockOrientation: nil, rightToLeft: true) == .right)
    }

    @Test func displayMovementPreservesSizeAndRelativeCenter() {
        let destination = WindowRect(originX: 1000, originY: 100, width: 800, height: 600)
        let moved = WindowGeometry.movedFrame(current, from: screen, to: destination, gap: 10)
        #expect(moved.width == current.width)
        #expect(moved.height == current.height)
        #expect(moved.minX >= 1010 && moved.maxX <= 1790)
        #expect(moved.minY >= 110 && moved.maxY <= 690)

        let tiny = WindowRect(originX: -500, originY: 0, width: 200, height: 150)
        let reduced = WindowGeometry.movedFrame(current, from: screen, to: tiny, gap: 10)
        #expect(reduced == WindowRect(originX: -490, originY: 10, width: 180, height: 130))
    }

    @Test func cycleThirdsGoesFirstCenterLastThenFirstAgain() throws {
        var frame = current
        var visited: [WindowRect] = []
        for _ in 0..<4 {
            frame = try #require(WindowGeometry.frame(for: .cycleThirds, current: frame, visibleFrame: screen, gap: 10))
            visited.append(frame)
        }
        let thirds = [WindowCommand.firstThird, .centerThird, .lastThird].compactMap {
            WindowGeometry.frame(for: $0, current: current, visibleFrame: screen, gap: 10)
        }
        #expect(visited == thirds + [thirds[0]])

        // A third the app kept a point narrower and lower still counts as that third.
        let roughCenter = WindowRect(originX: 341, originY: 40, width: 319, height: 700)
        #expect(WindowGeometry.frame(for: .cycleThirds, current: roughCenter, visibleFrame: screen, gap: 10) == thirds[2])

        // An app that keeps a wider minimum still moves on; a maximized window starts at the first third.
        let wideFirst = WindowRect(originX: 10, originY: 10, width: 400, height: 780)
        #expect(WindowGeometry.frame(for: .cycleThirds, current: wideFirst, visibleFrame: screen, gap: 10) == thirds[1])
        let maximized = WindowRect(originX: 10, originY: 10, width: 980, height: 780)
        #expect(WindowGeometry.frame(for: .cycleThirds, current: maximized, visibleFrame: screen, gap: 10) == thirds[0])
    }

    @Test func widthCommandsKeepTheTouchedEdgeAndNeverChangeHeight() throws {
        func frame(_ command: WindowCommand, _ x: Double, _ width: Double, gap: Double = 0) -> WindowRect? {
            WindowGeometry.frame(for: command, current: WindowRect(originX: x, originY: 200, width: width, height: 300),
                                 visibleFrame: screen, gap: gap)
        }
        func rect(_ x: Double, _ width: Double) -> WindowRect {
            WindowRect(originX: x, originY: 200, width: width, height: 300)
        }
        // Touching neither edge: both sides move around the center.
        #expect(frame(.largerWidth, 300, 400) == rect(285, 430))
        #expect(frame(.smallerWidth, 300, 400) == rect(315, 370))
        // Touching the left edge: it stays, the right side moves. Same for the right edge.
        #expect(frame(.largerWidth, 0, 400) == rect(0, 430))
        #expect(frame(.smallerWidth, 0, 400) == rect(0, 370))
        #expect(frame(.largerWidth, 600, 400) == rect(570, 430))
        #expect(frame(.smallerWidth, 600, 400) == rect(630, 370))
        // With a gap the edge is the gap's line.
        #expect(frame(.largerWidth, 10, 400, gap: 10)?.minX == 10)
        // Touching both: never wider than the screen; smaller leaves both edges.
        #expect(frame(.largerWidth, 0, 1000) == rect(0, 1000))
        #expect(frame(.smallerWidth, 0, 1000) == rect(15, 970))
        // Growing near an edge stays inside the screen.
        #expect(frame(.largerWidth, 900, 95) == rect(875, 125))
        // Smaller stops at a quarter of the usable width; a narrower window keeps its width.
        #expect(frame(.smallerWidth, 100, 260) == rect(105, 250))
        #expect(frame(.smallerWidth, 100, 240) == rect(100, 240))
    }

    @Test func statefulCommandsDoNotInventAFrame() {
        for command in [WindowCommand.restore, .previousDisplay, .nextDisplay] {
            #expect(WindowGeometry.frame(for: command, current: current, visibleFrame: screen, gap: 0) == nil)
        }
    }

    @Test func appMinimumWidthKeepsTheRequestedRightEdgeWithoutChangingSize() throws {
        let fullScreen = WindowRect(originX: 0, originY: 0, width: 1680, height: 1025)
        let leavingStrip = WindowRect(originX: 240, originY: 0, width: 1440, height: 1025)
        let on = try #require(WindowGeometry.frame(for: .rightHalf, current: current,
                                                   visibleFrame: leavingStrip, gap: 18))
        let off = try #require(WindowGeometry.frame(for: .rightHalf, current: current,
                                                    visibleFrame: fullScreen, gap: 18))
        var actual = on
        actual.width = 760
        let fitted = WindowGeometry.fittedOrigin(for: actual, requested: on, visibleFrame: leavingStrip, gap: 18)
        #expect(fitted == WindowRect(originX: 902, originY: 18, width: 760, height: 989))
        #expect(WindowGeometry.fittedOrigin(for: on, requested: on, visibleFrame: leavingStrip, gap: 18) == on)
        var widerThanSlotButInside = off
        widerThanSlotButInside.width = 760
        #expect(WindowGeometry.fittedOrigin(for: widerThanSlotButInside, requested: off,
                                            visibleFrame: fullScreen, gap: 18) == widerThanSlotButInside)
        actual = off
        actual.width = 900
        #expect(WindowGeometry.fittedOrigin(for: actual, requested: off, visibleFrame: fullScreen, gap: 18)
                == WindowRect(originX: 762, originY: 18, width: 900, height: 989))
    }

    @Test func oversizedWindowKeepsItsTitleReachableOnTheDestinationDisplay() {
        let display = WindowRect(originX: -1000, originY: 200, width: 1000, height: 800)
        let requested = WindowRect(originX: -490, originY: 605, width: 480, height: 385)
        let actual = WindowRect(originX: -490, originY: 505, width: 1200, height: 900)
        #expect(WindowGeometry.fittedOrigin(for: actual, requested: requested, visibleFrame: display, gap: 10)
                == WindowRect(originX: -990, originY: 90, width: 1200, height: 900))
    }

    @Test(arguments: [WindowCommand.leftHalf, .rightHalf, .topHalf, .bottomHalf,
                      .topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter,
                      .firstThird, .centerThird, .lastThird, .cycleThirds,
                      .firstTwoThirds, .centerTwoThirds, .lastTwoThirds,
                      .smallerWidth, .largerWidth, .cycleLeftWidth, .cycleRightWidth, .center, .maximize])
    func appMinimumSizeCannotPushAWindowOutOfTheUsableFrame(_ command: WindowCommand) throws {
        // Secondary display with Stage Manager on its right, and a gap on all four edges.
        let visible = WindowRect(originX: -1680, originY: 200, width: 1440, height: 1025)
        let current = WindowRect(originX: -1280, originY: 550, width: 300, height: 250)
        let gap: Double = 18
        let requested = try #require(WindowGeometry.frame(for: command, current: current,
                                                          visibleFrame: visible, gap: gap))
        let width = max(requested.width, 900)
        let height = max(requested.height, 650)
        // AX position is the top-left; a rejected height grows down from the requested top.
        let actual = WindowRect(originX: requested.minX, originY: requested.maxY - height,
                                width: width, height: height)
        let fitted = WindowGeometry.fittedOrigin(for: actual, requested: requested, visibleFrame: visible, gap: gap)
        #expect(fitted.width == width)
        #expect(fitted.height == height)
        #expect(fitted.minX >= visible.minX + gap && fitted.maxX <= visible.maxX - gap)
        #expect(fitted.minY >= visible.minY + gap && fitted.maxY <= visible.maxY - gap)
        if actual.minX >= visible.minX + gap && actual.maxX <= visible.maxX - gap {
            #expect(fitted.minX == actual.minX)
        }
        if actual.minY >= visible.minY + gap && actual.maxY <= visible.maxY - gap {
            #expect(fitted.minY == actual.minY)
        }
    }

    @Test func displayMoveUsesTheDestinationUsableFrameAfterTheAppResizes() {
        let destination = WindowRect(originX: -1680, originY: 200, width: 1440, height: 1025)
        let nearRight = WindowRect(originX: 800, originY: 350, width: 200, height: 200)
        let requested = WindowGeometry.movedFrame(nearRight, from: screen, to: destination, gap: 18)
        let actual = WindowRect(originX: requested.minX, originY: requested.minY, width: 760, height: requested.height)
        let fitted = WindowGeometry.fittedOrigin(for: actual, requested: requested, visibleFrame: destination, gap: 18)
        #expect(fitted.maxX == destination.maxX - 18)
        #expect(fitted.minY == actual.minY)
        #expect(fitted.width == 760)
    }
}

@Suite struct WindowManagementConfigTests {
    private func key(_ value: String) -> Hotkey { Hotkey(string: value)! }

    @Test func oldConfigDefaultsAndNewConfigRoundTrips() throws {
        let old = try LauncherConfigCodec.decode(Data("{}".utf8))
        #expect(old.windowManagement == WindowManagementSettings())
        let oldWindowSettings = try LauncherConfigCodec.decode(Data(#"{"windowManagement":{"gap":12}}"#.utf8))
        #expect(!oldWindowSettings.windowManagement.respectStageManager)

        var config = LauncherConfig()
        config.windowManagement.gap = 14
        config.windowManagement.respectStageManager = true
        config.windowManagement.shortcuts = [
            WindowShortcut(command: .leftHalf, hotkey: key("option+cmd+left")),
            WindowShortcut(command: .rightHalf, hotkey: key("option+cmd+right")),
        ]
        config.items = [.window("h", "Left Half", .leftHalf)]
        let decoded = try LauncherConfigCodec.decode(LauncherConfigCodec.encode(config))
        #expect(decoded == config)
        #expect(decoded.items == [.window("h", "Left Half", .leftHalf)])
    }

    @Test func widthCyclesAreUnboundUnlessConfigured() throws {
        let defaults = try LauncherConfigCodec.decode(Data("{}".utf8))
        #expect(defaults.items.isEmpty)
        #expect(defaults.windowManagement.shortcuts.isEmpty)

        let config = try LauncherConfigCodec.decode(Data("""
        {
          "items": [{"key": "w", "label": "Cycle Left", "window": "cycle-left-width"}],
          "windowManagement": {"shortcuts": [{"command": "cycle-right-width", "hotkey": "option+cmd+right"}]}
        }
        """.utf8))
        #expect(config.items == [.window("w", "Cycle Left", .cycleLeftWidth)])
        let shortcut = WindowShortcut(command: .cycleRightWidth, hotkey: key("option+cmd+right"))
        #expect(config.windowManagement.shortcuts == [shortcut])
        #expect(try LauncherConfigCodec.decode(LauncherConfigCodec.encode(config)) == config)
    }

    @Test func gapClampsAndUnknownCommandIsKept() throws {
        let low = try LauncherConfigCodec.decode(Data(#"{"windowManagement":{"gap":-4}}"#.utf8))
        let high = try LauncherConfigCodec.decode(Data(#"{"windowManagement":{"gap":1000}}"#.utf8))
        #expect(low.windowManagement.gap == WindowManagementSettings.gapRange.lowerBound)
        #expect(high.windowManagement.gap == WindowManagementSettings.gapRange.upperBound)
        // A command from a newer Ting loads as unsupported (#68).
        let newer = try LauncherConfigCodec.decode(Data(#"{"items":[{"key":"w","window":"sideways"}]}"#.utf8))
        #expect(newer.items == [PanelItem(key: "w", label: "", action: .unsupported(field: "window", value: "sideways"))])
    }

    @Test func shortcutAssignmentProtectsEveryExistingOwner() throws {
        var config = LauncherConfig()
        config.leader = key("home")
        config.launcha.hotkey = key("cmd+space")
        config.appHotkeys = [.init(id: "app:Editor", name: "Editor", path: "/Applications/Editor.app",
                                    hotkey: key("cmd+f12"))]
        try WindowShortcutRules.assign(command: .leftHalf, hotkey: key("cmd+f13"), in: &config)
        let saved = config
        for hotkey in [key("home"), key("cmd+space"), key("cmd+f12")] {
            #expect(throws: (any Error).self) {
                try WindowShortcutRules.assign(command: .rightHalf, hotkey: hotkey, in: &config)
            }
            #expect(config == saved)
        }
        try WindowShortcutRules.assign(command: .leftHalf, hotkey: nil, in: &config)
        #expect(config.windowManagement.shortcuts.isEmpty)
    }

    @Test func importedAssignmentsGiveWindowsPrecedenceOverApps() {
        var config = LauncherConfig()
        config.leader = key("home")
        config.windowManagement.shortcuts = [
            .init(command: .leftHalf, hotkey: key("cmd+f12")),
            .init(command: .rightHalf, hotkey: key("cmd+f12")),
            .init(command: .leftHalf, hotkey: key("cmd+f13")),
        ]
        config.appHotkeys = [
            .init(id: "app:One", name: "One", path: "/Applications/One.app", hotkey: key("cmd+f12")),
            .init(id: "app:Two", name: "Two", path: "/Applications/Two.app", hotkey: key("cmd+f14")),
        ]
        let assignments = HotkeyAssignments(config)
        #expect(assignments.windows == [.init(command: .leftHalf, hotkey: key("cmd+f12"))])
        #expect(assignments.applications.map(\.name) == ["Two"])
        #expect(assignments.issues.filter { $0.kind == .windowHotkey }.count == 2)
        #expect(assignments.issues.filter { $0.kind == .appHotkey }.count == 1)
    }

    @Test func microAppAndWindowHotkeysRefuseEachOtherAndMicroAppsWin() throws {
        var config = LauncherConfig()
        config.leader = key("home")
        config.microHotkeys = [MicroShortcut(micro: "sort-selection", hotkey: key("cmd+f15"))]
        // The window editor refuses the micro-app's key and keeps the config.
        let saved = config
        #expect(throws: WindowShortcutRules.Problem.micro("sort-selection")) {
            try WindowShortcutRules.assign(command: .leftHalf, hotkey: key("cmd+f15"), in: &config)
        }
        #expect(config == saved)
        // The micro-app editor refuses a window command's key.
        try WindowShortcutRules.assign(command: .maximize, hotkey: key("cmd+f16"), in: &config)
        #expect(MicroShortcutRules.problem(for: key("cmd+f16"), micro: "other", in: config)?.contains("Maximize") == true)

        // A hand-written clash: the micro-app keeps the key, the window command reports why.
        config.windowManagement.shortcuts.append(.init(command: .center, hotkey: key("cmd+f15")))
        let assignments = HotkeyAssignments(config)
        #expect(assignments.micros.map(\.hotkey) == [key("cmd+f15")])
        #expect(assignments.windows.map(\.command) == [.maximize])
        #expect(assignments.windowProblems[.center]?.contains("micro-app") == true)
    }
}
