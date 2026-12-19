import BobukCore
// Plays SwiftKey's "ting" off the main thread. Starting audio output can block the caller for
// hundreds of milliseconds; on the main thread that held launcha and selecta on screen until
// after the opened app was already in front.
import AVFoundation
import CoreAudio
import SwiftKeyCore

final class SoundPlayer: @unchecked Sendable {
    /// How long the output stays awake after a panel closes, so the ting that follows is on time.
    static let coolDownDelay: TimeInterval = 2

    private let queue = DispatchQueue(label: "com.ameba.SwiftKey.sound", qos: .userInitiated)
    // Only used on `queue`.
    /// Loaded players by name; nil marks a name that cannot be loaded.
    private var players: [String: AVAudioPlayer?] = [:]
    /// Renders silence to keep the output awake; created on the first warm-up.
    private var engine: AVAudioEngine?
    /// Bumped by every warm-up, so an older pending cool-down does nothing.
    private var warmth = 0

    /// Plays `name` from the start at `volume` (0...1). A name that cannot be loaded plays the
    /// default sound. Nothing when the system output is muted.
    func play(_ name: String, volume: Float) {
        queue.async { [self] in
            guard !Self.systemOutputIsSilent(),
                  let player = player(name) ?? player(SystemSounds.defaultName) else { return }
            player.volume = volume
            player.currentTime = 0
            player.play()
        }
    }

    /// Wakes the audio output by rendering silence until `coolDown()`. Bluetooth outputs take
    /// 300-500 ms to wake. Nothing when the system output is muted.
    func warmUp() {
        queue.async { [self] in
            warmth += 1
            guard !Self.systemOutputIsSilent() else { return }
            let engine = engine ?? makeEngine()
            guard !engine.isRunning else { return }
            try? engine.start()
        }
    }

    /// Lets the output sleep again after `coolDownDelay`, unless a warm-up comes first.
    func coolDown() {
        queue.async { [self] in
            let token = warmth
            queue.asyncAfter(deadline: .now() + Self.coolDownDelay) { [self] in
                guard token == warmth, let engine, engine.isRunning else { return }
                engine.stop()
            }
        }
    }

    private func makeEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        // Touching the main mixer connects it to the output; never touch `inputNode` (microphone).
        engine.mainMixerNode.outputVolume = 0
        self.engine = engine
        return engine
    }

    private func player(_ name: String) -> AVAudioPlayer? {
        if let cached = players[name] { return cached }
        let player = SystemSounds.url(named: name).flatMap { try? AVAudioPlayer(contentsOf: $0) }
        player?.prepareToPlay()
        players[name] = player
        return player
    }

    /// True when the default output is muted or at zero volume.
    static func systemOutputIsSilent() -> Bool {
        var device = AudioObjectID(kAudioObjectUnknown)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard read(AudioObjectID(kAudioObjectSystemObject), &address, into: &device) else { return false }
        address.mScope = kAudioDevicePropertyScopeOutput
        address.mSelector = kAudioDevicePropertyMute
        var muted: UInt32 = 0
        if read(device, &address, into: &muted), muted != 0 { return true }
        address.mSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        var volume: Float32 = 1
        return read(device, &address, into: &volume) && volume <= 0
    }

    private static func read<Value: BitwiseCopyable>(_ object: AudioObjectID, _ address: inout AudioObjectPropertyAddress,
                                    into value: inout Value) -> Bool {
        guard AudioObjectHasProperty(object, &address) else { return false }
        var size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
    }
}
