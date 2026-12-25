import AudioToolbox
import CoreAudio
import Foundation

/// Control and audio delivery use separate queues so that a synchronous
/// hardware stop can finish draining buffers without blocking the UI.
/// A prepared input owns empty buffers but does not run the device.
public final class Microphone: @unchecked Sendable {
    public struct Device: Identifiable, Sendable {
        public let id: String
        public let name: String
        let object: AudioDeviceID
    }

    private let control = DispatchQueue(label: "Dictator.input.control", qos: .userInteractive)
    private let delivery = DispatchQueue(label: "Dictator.input.buffers", qos: .userInteractive)
    private let lock = NSLock()
    private let path: Path
    private let startupTimeout: TimeInterval
    private var current: Capture?

    public init() {
        startupTimeout = 6
        path = Path(control: control, delivery: delivery, observeRoutes: true, make: Microphone.preferredInput)
    }

    // Tests exercise the same queue scheduling without touching audio hardware.
    init(startupTimeout: TimeInterval = 6, available: @escaping (String) -> Bool = { _ in true }, makeInput: @escaping Factory) {
        self.startupTimeout = startupTimeout
        path = Path(control: control, delivery: delivery, observeRoutes: false, make: makeInput)
        path.available = available
    }

    public static func devices() -> [Device] {
        var address = property(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr, bytes > 0 else {
            return []
        }
        let stride = MemoryLayout<AudioDeviceID>.stride
        var objects = [AudioDeviceID](repeating: 0, count: Int(bytes) / stride)
        let status = objects.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, buffer.baseAddress!)
        }
        guard status == noErr else { return [] }
        return objects.prefix(Int(bytes) / stride).compactMap { id -> Device? in
            var streams = property(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(id: uid, name: name, object: id)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func property(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = property(selector)
        var result: Unmanaged<CFString>?
        var bytes = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }

    static func connected(_ object: AudioDeviceID) -> Bool {
        var address = property(kAudioDevicePropertyDeviceIsAlive)
        var value: UInt32 = 0
        var bytes = UInt32(MemoryLayout.size(ofValue: value))
        return AudioObjectGetPropertyData(object, &address, 0, nil, &bytes, &value) == noErr && value != 0
    }

    /// Route resolution stays off the press path and never changes the
    /// system-wide default. The preferred UID remains saved for reconnect.
    public func configureFallback(_ enabled: Bool, changed: @escaping @Sendable ([Device]) -> Void = { _ in }) {
        control.async { [path] in
            path.changed = changed
            if path.fallback != enabled {
                path.fallback = enabled
                path.stale = true
                path.refreshIfNeeded()
            }
        }
    }

    /// Prepare after authorization. This does not take audio, attach a tap,
    /// start the input queue, or start a polling timer.
    public func prepare(deviceID: String?) {
        control.async { [path] in path.prepare(deviceID ?? "") }
    }

    /// Callbacks run on one serial delivery queue. Keep them short and move
    /// recognition to another queue. The system default route follows macOS.
    public func start(
        deviceID: String?,
        startup: ((Startup) -> Void)? = nil,
        samples: @escaping ([Float]) -> Void,
        failure: @escaping (String) -> Void
    ) {
        let next = Capture(samples: samples, failure: failure)
        if let startup { next.observeStartup(startup) }
        start(deviceID: deviceID, next: next)
    }

    /// Keep hardware timestamps distinct from arrival of the 16 kHz buffer.
    public struct Startup: Sendable {
        public let firstSampleMS: Double?
        public let firstBufferMS: Double
        public let source: String
    }

    public func measureStartup(deviceID: String?, report: @escaping (Startup) -> Void,
                               failure: @escaping (String) -> Void) {
        // No test audio leaves the capture queue.
        start(deviceID: deviceID, startup: report, samples: { _ in }, failure: failure)
    }

    private func start(deviceID: String?, next: Capture) {
        next.interrupted = { [weak self, weak next] message in
            if let next { self?.fail(next, message: message) }
        }
        lock.withLock {
            current?.cancel()
            current = next
            // A Bluetooth connection can stall inside a synchronous driver call.
            // Keep the deadline off the control queue that may be waiting on it.
            let deadline = DispatchWorkItem { [weak next] in
                guard let next, !next.cancelled else { return }
                next.interrupted("Microphone took too long to start. Check the input device and try again.")
            }
            delivery.asyncAfter(deadline: .now() + startupTimeout, execute: deadline)
            control.async { [path] in
                defer { deadline.cancel() }
                guard !next.cancelled else { return }
                do {
                    try path.start(next, deviceID: deviceID ?? "")
                } catch {
                    next.interrupted(error.localizedDescription)
                }
            }
        }
    }

    /// End input immediately, including requests waiting for a Bluetooth route.
    /// The completion is delivered after the last buffer of this recording.
    public func stop(completion: @escaping () -> Void = {}) {
        lock.withLock {
            current?.cancel()
            current = nil
            control.async { [path, delivery] in
                path.stop()
                delivery.async { completion() }
                path.refreshIfNeeded()
            }
        }
    }

    /// Release the hardware configuration and route notifications on sleep,
    /// application shutdown, pause, or permission revocation.
    public func suspend() {
        lock.withLock {
            current?.cancel()
            current = nil
            control.async { [path] in path.suspend() }
        }
    }

    deinit { suspend() }

    private func fail(_ capture: Capture, message: String) {
        lock.withLock {
            guard current === capture else { return }
            current = nil
            capture.cancel()
            // Schedule teardown before any retry while keeping the UI informed
            // even if an audio driver is still unwinding the previous start.
            control.async { [path] in path.discard() }
            delivery.async { capture.failure(message) }
        }
    }

    final class Capture: @unchecked Sendable {
        let samples: ([Float]) -> Void
        // Set before start. Used only on the serialized delivery queue.
        var packetTime: (UInt64?, String) -> Void = { _, _ in }
        func observeStartup(_ report: @escaping (Startup) -> Void) {
            let start = AudioGetCurrentHostTime()
            packetTime = { [weak self] stamp, source in
                let end = AudioGetCurrentHostTime()
                self?.packetTime = { _, _ in }
                let sample = stamp.flatMap { value -> Double? in
                    guard value >= start, value <= end else { return nil }
                    return Double(AudioConvertHostTimeToNanos(value - start)) / 1e6
                }
                report(Startup(firstSampleMS: sample,
                               firstBufferMS: Double(AudioConvertHostTimeToNanos(end - start)) / 1e6,
                               source: source))
            }
        }
        let failure: (String) -> Void
        var interrupted: (String) -> Void = { _ in }
        private let lock = NSLock()
        private var stopped = false
        var cancelled: Bool { lock.withLock { stopped } }
        func cancel() { lock.withLock { stopped = true } }

        init(samples: @escaping ([Float]) -> Void, failure: @escaping (String) -> Void) {
            self.samples = samples
            self.failure = failure
        }
    }

    protocol Input: AnyObject {
        func start(_ capture: Capture) throws
        /// Returns false if this input cannot be reused.
        func stop() -> Bool
        func close()
    }
    typealias Factory = (String, DispatchQueue) throws -> Input

    /// All route state belongs to the control queue. A change while recording
    /// is deferred until stop so it cannot truncate an utterance.
    private final class Path: @unchecked Sendable {
        let control: DispatchQueue
        let delivery: DispatchQueue
        let observeRoutes: Bool
        let make: Factory
        var desired: String?
        var prepared: String?
        var input: Input?
        var running = false
        var stale = false
        var listener: AudioObjectPropertyListenerBlock?
        var fallback = false
        var available: (String) -> Bool = { id in Microphone.devices().contains { $0.id == id } }
        var changed: (@Sendable ([Device]) -> Void)?
        let selectors = [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices]

        init(control: DispatchQueue, delivery: DispatchQueue, observeRoutes: Bool, make: @escaping Factory) {
            self.control = control
            self.delivery = delivery
            self.observeRoutes = observeRoutes
            self.make = make
        }

        func prepare(_ id: String) {
            desired = id
            observe()
            refreshIfNeeded()
        }

        func refreshIfNeeded() {
            guard !running, let desired, stale || prepared != desired else { return }
            // Report preparation errors only on an actual press. A disconnected
            // device can become available again before the next recording.
            try? build(desired)
        }

        private func build(_ id: String) throws {
            discard()
            let resolved = fallback && !id.isEmpty && !available(id) ? "" : id
            input = try make(resolved, delivery)
            prepared = id
        }

        func start(_ capture: Capture, deviceID: String) throws {
            if running { stop() }
            desired = deviceID
            observe()
            let reuse = prepared == deviceID && !stale
            if !reuse { try build(deviceID) }
            guard !capture.cancelled else { return }
            do {
                try input?.start(capture)
            } catch {
                // A disconnected or reconfigured device can invalidate an
                // otherwise matching prepared queue. Recover on this press.
                discard()
                guard reuse, !capture.cancelled else { throw error }
                try build(deviceID)
                guard !capture.cancelled else { return }
                try input?.start(capture)
            }
            running = true
        }

        func stop() {
            guard running else { return }
            running = false
            if input?.stop() != true || stale || prepared != desired { discard() }
        }

        func discard() {
            input?.close()
            input = nil
            running = false
            stale = false
            prepared = nil
        }

        private func observe() {
            guard observeRoutes, listener == nil else { return }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self, self.desired != nil else { return }
                self.stale = true
                self.refreshIfNeeded()
                self.changed?(Microphone.devices())
            }
            listener = block
            for selector in selectors {
                var address = Microphone.property(selector)
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, control, block)
            }
        }

        func suspend() {
            desired = nil
            if let listener {
                for selector in selectors {
                    var address = Microphone.property(selector)
                    AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, control, listener)
                }
                self.listener = nil
            }
            discard()
        }
    }

    static var format: AudioStreamBasicDescription {
        AudioStreamBasicDescription(mSampleRate: 16_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 4,
            mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
    }
}
