import AudioToolbox
import CoreAudio
import Foundation

extension Microphone {
    /// Audio Queue Services performs hardware channel and rate conversion. The
    /// input is allocated and enqueued while stopped. AudioQueueStart is the
    /// only point that can start hardware and is called only for a live press.
    final class QueueInput: Input, @unchecked Sendable {
        private let delivery: DispatchQueue
        private let object: AudioDeviceID?
        private var queue: AudioQueueRef?
        private var buffers: [AudioQueueBufferRef] = []
        private var running = false                 // control queue only
        private var capture: Capture?               // delivery queue only
        private var lastBuffer: TimeInterval?       // delivery queue only

        init(deviceID: String, delivery: DispatchQueue) throws {
            self.delivery = delivery
            if deviceID.isEmpty {
                object = nil
            } else {
                guard let selected = Microphone.devices().first(where: { $0.id == deviceID }) else {
                    throw InputError("Selected microphone is disconnected. Reconnect it or choose System Default.")
                }
                object = selected.object
            }
            do {
                try configure(deviceID)
            } catch {
                close()
                throw error
            }
        }

        private func configure(_ deviceID: String) throws {
            var format = Microphone.format
            let status = AudioQueueNewInputWithDispatchQueue(&queue, &format, 0, delivery) {
                [weak self] audioQueue, buffer, start, _, _ in
                self?.receive(audioQueue, buffer, start.pointee)
            }
            guard status == noErr, let queue else {
                throw InputError("Cannot open microphone (\(status)). Check Microphone permission and input device.")
            }
            if !deviceID.isEmpty {
                let uid = deviceID as CFString
                var pointer = Unmanaged.passUnretained(uid)
                let result = withExtendedLifetime(uid) {
                    AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice,
                                          &pointer, UInt32(MemoryLayout<Unmanaged<CFString>>.size))
                }
                try check(result, "select microphone")
            }
            // Cycle one 5 ms buffer and three 20 ms buffers. Hardware
            // activation and the device's own quantum are additional latency.
            for frames: UInt32 in [80, 320, 320, 320] {
                var buffer: AudioQueueBufferRef?
                let result = AudioQueueAllocateBuffer(queue, frames * format.mBytesPerFrame, &buffer)
                guard result == noErr, let buffer else {
                    throw InputError("Cannot allocate microphone buffer (\(result)).")
                }
                buffers.append(buffer)
            }
            try enqueue(queue)
        }

        private func enqueue(_ queue: AudioQueueRef) throws {
            for buffer in buffers {
                buffer.pointee.mAudioDataByteSize = 0
                try check(AudioQueueEnqueueBuffer(queue, buffer, 0, nil), "prepare microphone")
            }
        }

        func start(_ next: Capture) throws {
            guard let queue else { throw InputError("Microphone unavailable.") }
            delivery.sync {
                capture = next
                lastBuffer = nil
            }
            guard !next.cancelled else {
                delivery.sync { capture = nil }
                return
            }
            try check(AudioQueueStart(queue, nil), "start microphone")
            running = true
            watch(next, since: ProcessInfo.processInfo.systemUptime)
        }

        private func receive(_ audioQueue: AudioQueueRef, _ buffer: AudioQueueBufferRef, _ start: AudioTimeStamp) {
            guard let capture else { return }
            let count = Int(buffer.pointee.mAudioDataByteSize) / MemoryLayout<Float>.size
            if count > 0 {
                let floats = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
                let frames = Array(UnsafeBufferPointer(start: floats, count: count))
                lastBuffer = ProcessInfo.processInfo.systemUptime
                capture.packetTime(start.mFlags.contains(.hostTimeValid) ? start.mHostTime : nil, "Audio Queue")
                capture.samples(frames)
            }
            guard !capture.cancelled else { return }
            buffer.pointee.mAudioDataByteSize = 0
            let status = AudioQueueEnqueueBuffer(audioQueue, buffer, 0, nil)
            if status != noErr && !capture.cancelled {
                capture.interrupted("Microphone interrupted (\(status)). Try recording again.")
            }
        }

        private func watch(_ session: Capture, since start: TimeInterval) {
            delivery.asyncAfter(deadline: .now() + 0.75) { [weak self, weak session] in
                guard let self, let session, self.capture === session, !session.cancelled else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - (self.lastBuffer ?? start)
                if let object = self.object, !Microphone.connected(object) {
                    session.interrupted("Microphone disconnected. Reconnect it or choose System Default.")
                } else if elapsed > (self.lastBuffer == nil ? 5 : 2) {
                    session.interrupted("No audio received. Check the microphone and try again.")
                } else {
                    self.watch(session, since: start)
                }
            }
        }

        /// A synchronous input stop resets the queue, returns its pending
        /// buffers, and stops hardware. Drain delivery before clearing the
        /// session, wipe residual samples, then prepare for the next press.
        func stop() -> Bool {
            guard running, let queue else { return true }
            let status = AudioQueueStop(queue, true)
            running = false
            delivery.sync { capture = nil }
            guard status == noErr else { return false }
            for buffer in buffers {
                memset(buffer.pointee.mAudioData, 0, Int(buffer.pointee.mAudioDataBytesCapacity))
            }
            do {
                try enqueue(queue)
                return true
            } catch {
                return false
            }
        }

        func close() {
            guard let queue else { return }
            if running { AudioQueueStop(queue, true) }
            // A pending callback must finish using the borrowed buffer before
            // disposal frees the queue's storage.
            delivery.sync { capture = nil }
            AudioQueueDispose(queue, true)
            buffers.removeAll()
            self.queue = nil
            running = false
        }

        private func check(_ status: OSStatus, _ action: String) throws {
            guard status == noErr else {
                throw InputError("Cannot \(action) (\(status)). Check microphone access and input device.")
            }
        }

        private struct InputError: LocalizedError {
            let errorDescription: String?
            init(_ message: String) { errorDescription = message }
        }
    }
}
