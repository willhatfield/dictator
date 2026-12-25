import CoreAudio
import Foundation
import Synchronization

extension Microphone {
    /// Follow the system route through Audio Queue. Only an explicit selection
    /// can use the direct input path. Both paths stay stopped until a press.
    static func preferredInput(_ id: String, _ delivery: DispatchQueue) throws -> Input {
        if !id.isEmpty, let device = devices().first(where: { $0.id == id }),
           let native = NativeInput(device, delivery) { return native }
        return try QueueInput(deviceID: id, delivery: delivery)
    }

    private final class NativeInput: Input, @unchecked Sendable {
        private let device: Device
        private let delivery: DispatchQueue
        private let ring = NativeRing()
        private let wakeup: DispatchSourceUserDataAdd
        private var proc: AudioDeviceIOProcID?
        private var running = false
        private var fallback: QueueInput?
        // Only the serial delivery queue touches these fields.
        private var capture: Capture?
        private var converter = Decimator()
        private var last: TimeInterval?

        // A failed driver must not keep failing on each subsequent press.
        private static let failed = Mutex<Set<String>>([])

        init?(_ device: Device, _ delivery: DispatchQueue) {
            guard !Self.failed.withLock({ $0.contains(device.id) }),
                  Self.supported(device.object) else { return nil }
            self.device = device
            self.delivery = delivery
            wakeup = DispatchSource.makeUserDataAddSource(queue: delivery)
            wakeup.setEventHandler { [weak self] in self?.drain() }
            wakeup.activate()
            // Register without starting I/O or modifying any device property.
            // Capture the preallocated ring, never the owner or recording.
            let result = AudioDeviceCreateIOProcIDWithBlock(&proc, device.object, nil) {
                [ring, wakeup] _, input, time, _, _ in
                guard input.pointee.mNumberBuffers == 1 else {
                    ring.invalid.store(true, ordering: .releasing)
                    wakeup.add(data: 1)
                    return
                }
                let buffer = input.pointee.mBuffers
                guard buffer.mDataByteSize > 0 else { return }
                guard buffer.mNumberChannels == 1, let data = buffer.mData, buffer.mDataByteSize % 4 == 0 else {
                    ring.invalid.store(true, ordering: .releasing)
                    wakeup.add(data: 1)
                    return
                }
                ring.write(data.assumingMemoryBound(to: Float.self), Int(buffer.mDataByteSize) / 4,
                           host: time.pointee.mFlags.contains(.hostTimeValid) ? time.pointee.mHostTime : nil)
                wakeup.add(data: 1)
            }
            guard result == noErr, proc != nil else {
                wakeup.cancel()
                return nil
            }
        }

        private static func supported(_ id: AudioDeviceID) -> Bool {
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var transport: UInt32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: transport))
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &transport) == noErr,
                  transport == kAudioDeviceTransportTypeBuiltIn else { return false }
            address.mSelector = kAudioDevicePropertyStreams
            address.mScope = kAudioDevicePropertyScopeOutput
            guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size == 0 else { return false }
            address.mScope = kAudioDevicePropertyScopeInput
            var stream: AudioStreamID = 0
            guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
                  size == MemoryLayout.size(ofValue: stream),
                  AudioObjectGetPropertyData(id, &address, 0, nil, &size, &stream) == noErr else { return false }
            address.mSelector = kAudioStreamPropertyVirtualFormat
            address.mScope = kAudioObjectPropertyScopeGlobal
            var format = AudioStreamBasicDescription()
            size = UInt32(MemoryLayout.size(ofValue: format))
            guard AudioObjectGetPropertyData(stream, &address, 0, nil, &size, &format) == noErr else { return false }
            return format.mFormatID == kAudioFormatLinearPCM && format.mSampleRate == 48_000
                && format.mChannelsPerFrame == 1 && format.mBitsPerChannel == 32 && format.mBytesPerFrame == 4
                && format.mFormatFlags & (kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsBigEndian)
                    == kAudioFormatFlagsNativeFloatPacked
        }

        func start(_ next: Capture) throws {
            guard !next.cancelled else { return }
            if let fallback { try fallback.start(next); return }
            if let proc, Self.supported(device.object) {
                delivery.sync { capture = next; last = nil }
                if AudioDeviceStart(device.object, proc) == noErr {
                    running = true
                    watch(next, since: ProcessInfo.processInfo.systemUptime)
                    return
                }
                delivery.sync { capture = nil }
                Self.failed.withLock { _ = $0.insert(device.id) }
            }
            close()
            guard !next.cancelled else { return }
            let other = try QueueInput(deviceID: device.id, delivery: delivery)
            fallback = other
            try other.start(next)
        }

        private func drain(final: Bool = false) {
            guard let capture else { return }
            if ring.invalid.load(ordering: .acquiring) {
                fail(capture)
                return
            }
            let input = ring.take()
            guard !input.isEmpty || final else { return }
            let frames = converter.process(input, final: final)
            guard !frames.isEmpty else { return }
            if last == nil { capture.packetTime(ring.firstHostTime, "Core Audio") }
            last = ProcessInfo.processInfo.systemUptime
            capture.samples(frames)
        }

        private func fail(_ session: Capture) {
            Self.failed.withLock { _ = $0.insert(device.id) }
            capture = nil
            session.interrupted("Microphone interrupted. Try again to use Audio Queue.")
        }

        private func watch(_ session: Capture, since start: TimeInterval) {
            delivery.asyncAfter(deadline: .now() + 0.75) { [weak self, weak session] in
                guard let self, let session, self.capture === session, !session.cancelled else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - (self.last ?? start)
                guard elapsed < 2, Microphone.connected(self.device.object), Self.supported(self.device.object) else {
                    self.fail(session)
                    return
                }
                self.watch(session, since: start)
            }
        }

        func stop() -> Bool {
            if let fallback { return fallback.stop() }
            guard running, let proc else { return true }
            let stopped = AudioDeviceStop(device.object, proc) == noErr
            running = false
            if !stopped { unregister() }
            delivery.sync {
                drain(final: true)
                capture = nil
                converter = Decimator()
                if stopped { ring.reset() }
            }
            return stopped
        }

        private func unregister() {
            if let proc {
                AudioDeviceDestroyIOProcID(device.object, proc)
                self.proc = nil
            }
            wakeup.cancel()
        }

        func close() {
            if running { _ = stop() }
            unregister()
            fallback?.close()
            fallback = nil
        }
    }

    /// Single HAL writer and single delivery reader. Publish samples only after
    /// copying them. An overrun interrupts dictation instead of splicing audio.
    final class NativeRing: @unchecked Sendable {
        private static let capacity = 65_536
        private let storage = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        private let read = Atomic<Int>(0)
        private let written = Atomic<Int>(0)
        let invalid = Atomic<Bool>(false)
        private(set) var firstHostTime: UInt64?

        init() { storage.initialize(repeating: 0, count: Self.capacity) }
        deinit { storage.deallocate() }

        func write(_ source: UnsafePointer<Float>, _ count: Int, host: UInt64?) {
            let cursor = written.load(ordering: .relaxed)
            guard count <= Self.capacity - (cursor - read.load(ordering: .acquiring)) else {
                invalid.store(true, ordering: .releasing)
                return
            }
            if cursor == 0 { firstHostTime = host }
            let index = cursor % Self.capacity
            let first = min(Self.capacity - index, count)
            storage.advanced(by: index).update(from: source, count: first)
            if count > first { storage.update(from: source.advanced(by: first), count: count - first) }
            written.store(cursor + count, ordering: .releasing)
        }

        func take() -> [Float] {
            let cursor = read.load(ordering: .relaxed)
            let end = written.load(ordering: .acquiring)
            let index = cursor % Self.capacity
            let count = end - cursor
            let first = min(Self.capacity - index, count)
            var values = Array(UnsafeBufferPointer(start: storage.advanced(by: index), count: first))
            if count > first { values.append(contentsOf: UnsafeBufferPointer(start: storage, count: count - first)) }
            read.store(end, ordering: .releasing)
            return values
        }

        /// Only after AudioDeviceStop, serialized with the delivery reader.
        func reset() {
            storage.update(repeating: 0, count: Self.capacity)
            firstHostTime = nil
            invalid.store(false, ordering: .relaxed)
            written.store(0, ordering: .relaxed)
            read.store(0, ordering: .relaxed)
        }
    }

    /// 48 to 16 kHz. A Blackman-windowed low-pass at 7 kHz rejects aliases
    /// above the new Nyquist frequency. Keep the 1.5 ms lookahead across
    /// callbacks, then flush with zeros so the beginning and end stay aligned.
    struct Decimator {
        private static let radius = 72
        private static let taps: [Float] = {
            let r = radius
            let cutoff = 7000.0 / 48_000
            let weights = (-r...r).map { i -> Double in
                let x = Double.pi * Double(i)
                let window = 0.42 + 0.5 * cos(x / Double(r)) + 0.08 * cos(2 * x / Double(r))
                return window * (i == 0 ? 2 * cutoff : sin(2 * cutoff * x) / x)
            }
            let gain = weights.reduce(0, +)
            return weights.map { Float($0 / gain) }
        }()
        private var pending = [Float](repeating: 0, count: radius)

        mutating func process(_ input: [Float], final: Bool = false) -> [Float] {
            pending.append(contentsOf: input)
            if final { pending.append(contentsOf: repeatElement(0, count: Self.radius)) }
            let kernel = Self.taps
            var frames = [Float]()
            frames.reserveCapacity((input.count + Self.radius + 2) / 3)
            var offset = 0
            while offset + kernel.count <= pending.count {
                var sum = kernel[Self.radius] * pending[offset + Self.radius]
                for i in 0..<Self.radius {
                    sum += kernel[i] * (pending[offset + i] + pending[offset + kernel.count - 1 - i])
                }
                frames.append(sum)
                offset += 3
            }
            pending.removeFirst(offset)
            return frames
        }
    }
}
