import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct WakeRepairTests {
    @Test func wakeUnlockAndScreenChangesTriggerOneDelayedRepair() {
        #expect(Set(WakeRepairTrigger.allCases) == [.didWake, .screenUnlocked, .screenParametersChanged])
        #expect(WakeRepairTrigger.delay == 1)
    }

    @Test func wakeForgetsAHeldLeaderSoTheNextPressOpensTheMenu() {
        var tap = LeaderDoubleTap()
        var machine = LeaderMachine(items: [.app("s", "Safari", "com.apple.Safari")])
        #expect(tap.press(at: 100, machine: machine) == .single)
        #expect(machine.handle(.leader) == .open)
        // The release is lost while the Mac sleeps; quick presses after wake stay ignored.
        #expect(tap.isHeld)
        #expect(tap.press(at: 101, machine: machine) == .ignored)
        // The repair after wake.
        tap.forgetKeys()
        machine.reset()
        #expect(!tap.isHeld)
        #expect(tap.press(at: 101.5, machine: machine) == .single)
        #expect(machine.handle(.leader) == .open)
    }

    @Test func wakeForgetsAPendingDoubleTap() {
        var tap = LeaderDoubleTap()
        #expect(tap.press(at: 0, menuOpen: false, menuOpenAtRoot: false) == .single)
        tap.release()
        tap.forgetKeys()
        // Within the double tap window, but the first press was before the repair.
        #expect(tap.press(at: 0.2, menuOpen: true, menuOpenAtRoot: true) == .single)
    }
}
