import AppKit
import AudioToolbox
import CoreAudio

struct OutputRoute: Equatable {
    let object: AudioDeviceID
    let uid: String
}

protocol VolumeDevice {
    func current() -> OutputRoute?
    func read(_ device: OutputRoute) -> Float?
    func set(_ level: Float, on device: OutputRoute) -> Bool
}

/// Do not change mute, balance, output selection or input gain. Fixed-level
/// devices have no writable virtual main volume and are left alone.
private struct MacOutput: VolumeDevice {
    private func address(_ selector: AudioObjectPropertySelector, output: Bool = false) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: output ? kAudioDevicePropertyScopeOutput :
                                    kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func uid(_ id: AudioDeviceID) -> String? {
        var property = address(kAudioDevicePropertyDeviceUID)
        var raw: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: raw))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &raw) == noErr else { return nil }
        return raw?.takeRetainedValue() as String?
    }

    func current() -> OutputRoute? {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: id))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr,
              id != 0, let name = uid(id) else { return nil }
        return OutputRoute(object: id, uid: name)
    }

    func read(_ device: OutputRoute) -> Float? {
        guard uid(device.object) == device.uid else { return nil }
        var property = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, output: true)
        var value: Float = 0
        var size = UInt32(MemoryLayout<Float>.size)
        guard AudioObjectGetPropertyData(device.object, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    func set(_ level: Float, on device: OutputRoute) -> Bool {
        guard uid(device.object) == device.uid, (0...1).contains(level) else { return false }
        var property = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, output: true)
        var writable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device.object, &property, &writable) == noErr, writable.boolValue else { return false }
        var value = level
        return AudioObjectSetPropertyData(device.object, &property, 0, nil,
                                          UInt32(MemoryLayout<Float>.size), &value) == noErr
    }
}

/// Confined to RecordingFeedback.queue, including the synchronous quit drain.
final class VolumeSession: @unchecked Sendable {
    private let output: any VolumeDevice
    private var lowered: (route: OutputRoute, prior: Float, applied: Float)?
    init(output: any VolumeDevice) { self.output = output }

    func begin() {
        guard lowered == nil, let route = output.current(), let original = output.read(route),
              original > 0.08, original <= 1 else { return }
        let reduced = max(0.05, original * 0.35)
        guard output.set(reduced, on: route) else { return }
        let measured = output.read(route) ?? reduced
        lowered = (route, original, abs(measured - reduced) <= 0.025 ? measured : reduced)
    }

    func end() {
        defer { lowered = nil }
        guard let snapshot = lowered, let value = output.read(snapshot.route),
              abs(value - snapshot.applied) <= 0.002 else { return }
        // A manual volume change during recording always wins.
        _ = output.set(snapshot.prior, on: snapshot.route)
    }
}

@MainActor final class RecordingFeedback {
    private var playing: NSSound?
    private let volume = VolumeSession(output: MacOutput())
    private let queue = DispatchQueue(label: "Dictator.output.volume", qos: .userInitiated)
    private var active: RecordingPreferences?

    func started(_ settings: RecordingPreferences) {
        guard active == nil else { return }
        active = settings
        if settings.lowerVolume { queue.async { [volume] in volume.begin() } }
        play(settings.start)
    }

    func ended(cancelled: Bool, silently: Bool = false) {
        guard let settings = active else { return }
        active = nil
        if settings.lowerVolume { queue.async { [volume] in volume.end() } }
        if !silently { play(cancelled ? settings.cancel : settings.stop) }
    }

    func shutdown() {
        ended(cancelled: true, silently: true)
        queue.sync { volume.end() }
        playing?.stop()
        playing = nil
    }

    private func play(_ sound: FeedbackSound) {
        guard sound != .off else { return }
        // Use the existing macOS alert library. No audio generation or files.
        playing?.stop()
        let url = URL(fileURLWithPath: "/System/Library/Sounds/" + sound.rawValue + ".aiff")
        playing = NSSound(contentsOf: url, byReference: true)
        playing?.volume = 0.22
        playing?.play()
    }
}
