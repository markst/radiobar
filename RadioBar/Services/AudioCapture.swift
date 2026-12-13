import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

/// A source of the audio RadioBar is playing, for song recognition.
protocol RecognitionAudioSource: AnyObject {
    /// Starts capturing. `onBuffer` runs on a private serial queue with mono Float32 PCM at a rate ShazamKit accepts.
    func start(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws
    func stop()
}

/// Listens to this process's own output with a Core Audio process tap, without muting it.
final class ProcessTapAudioSource: RecognitionAudioSource {

    struct Failure: LocalizedError, Equatable {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    // MARK: - State

    private static let supportedRates: [Double] = [48_000, 44_100, 32_000, 16_000]
    private static let fallbackRate: Double = 48_000
    private static let drainInterval: DispatchTimeInterval = .milliseconds(250)

    private let queue = DispatchQueue(label: "dev.markturnip.radiobar.capture")
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var timer: DispatchSourceTimer?
    private var ring: MonoRing?
    private var stopped = false

    deinit { stop() }

    // MARK: - Start and stop

    func start(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let process = try Self.processObject(for: getpid())

        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.uuid = UUID()
        try Self.check(AudioHardwareCreateProcessTap(description, &tapID), "create the audio tap")

        do {
            let format = try Self.property(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription())
            guard format.mFormatID == kAudioFormatLinearPCM,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32 else {
                throw Failure("The audio tap delivered an unsupported format.")
            }
            let outputDevice = try Self.property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice, AudioObjectID(kAudioObjectUnknown))
            let outputUID = try Self.property(outputDevice, kAudioDevicePropertyDeviceUID, "" as CFString) as String
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "RadioBar listening",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            try Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "create the capture device")

            let rate = format.mSampleRate
            let ring = MonoRing(capacity: Int(rate) * 2)
            self.ring = ring
            let mixer = MonoMixer(capacityFrames: 8192)
            try Self.check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil) { _, input, _, _, _ in
                mixer.mix(input) { ring.append($0, count: $1) }
            }, "attach to the capture device")
            guard let ioProcID else { throw Failure("Couldn't attach to the capture device.") }
            try Self.check(AudioDeviceStart(aggregateID, ioProcID), "start capturing")

            startDraining(rate: rate, onBuffer: onBuffer)
        } catch {
            teardown()
            throw error
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        timer?.cancel()
        timer = nil
        teardown()
    }

    private func teardown() {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Draining

    /// Moves what the real-time callback collected into PCM buffers, off the audio thread.
    private func startDraining(rate: Double, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) {
        guard let ring else { return }
        let inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let needsConversion = !Self.supportedRates.contains(rate)
        let outputFormat = needsConversion
            ? AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.fallbackRate, channels: 1, interleaved: false)!
            : inputFormat
        let converter = needsConversion ? AVAudioConverter(from: inputFormat, to: outputFormat) : nil
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: Int(rate) * 2)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.drainInterval, repeating: Self.drainInterval)
        timer.setEventHandler {
            let frames = ring.drain(into: scratch, max: Int(rate) * 2)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames)) else { return }
            buffer.floatChannelData![0].update(from: scratch, count: frames)
            buffer.frameLength = AVAudioFrameCount(frames)
            guard let converter else {
                onBuffer(buffer)
                return
            }
            let capacity = AVAudioFrameCount(Double(frames) * Self.fallbackRate / rate) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
            var supplied = false
            converter.convert(to: converted, error: nil) { _, status in
                if supplied {
                    status.pointee = .noDataNow
                    return nil
                }
                supplied = true
                status.pointee = .haveData
                return buffer
            }
            if converted.frameLength > 0 { onBuffer(converted) }
        }
        timer.setCancelHandler { scratch.deallocate() }
        timer.resume()
        self.timer = timer
    }

    // MARK: - Mixdown

    /// Averages interleaved channels into mono. Returns the frames written, limited by `output`'s size.
    static func mixToMono(_ samples: UnsafeBufferPointer<Float>, channels: Int, into output: UnsafeMutableBufferPointer<Float>) -> Int {
        guard channels > 0 else { return 0 }
        let frames = min(samples.count / channels, output.count)
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels { sum += samples[frame * channels + channel] }
            output[frame] = sum / Float(channels)
        }
        return frames
    }

    // MARK: - Core Audio helpers

    private static func processObject(for pid: pid_t) throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        guard status == noErr, object != kAudioObjectUnknown else {
            throw Failure("RadioBar isn't playing any audio yet.")
        }
        return object
    }

    private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        try check(status, "read audio device properties")
        return value
    }

    private static func check(_ status: OSStatus, _ action: String) throws {
        guard status == noErr else { throw Failure("Couldn't \(action) (Core Audio error \(status)).") }
    }
}

// MARK: - Real-time pieces

/// Mixes Core Audio float buffers (interleaved or not) down to mono in a preallocated scratch buffer,
/// so the real-time callback never allocates.
private final class MonoMixer {
    private let capacityFrames: Int
    private let scratch: UnsafeMutablePointer<Float>

    init(capacityFrames: Int) {
        self.capacityFrames = capacityFrames
        scratch = .allocate(capacity: capacityFrames)
    }

    deinit { scratch.deallocate() }

    func mix(_ list: UnsafePointer<AudioBufferList>, deliver: (UnsafePointer<Float>, Int) -> Void) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, first.mNumberChannels > 0,
              buffers.allSatisfy({ $0.mData != nil }) else { return }
        let channels = Int(first.mNumberChannels)
        let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels)

        var start = 0
        while start < frames {
            let count = min(capacityFrames, frames - start)
            let output = UnsafeMutableBufferPointer(start: scratch, count: count)
            if buffers.count == 1 {
                let samples = first.mData!.assumingMemoryBound(to: Float.self) + start * channels
                _ = ProcessTapAudioSource.mixToMono(UnsafeBufferPointer(start: samples, count: count * channels), channels: channels, into: output)
            } else {
                for i in 0..<count {
                    var sum: Float = 0
                    for buffer in buffers { sum += buffer.mData!.assumingMemoryBound(to: Float.self)[start + i] }
                    output[i] = sum / Float(buffers.count)
                }
            }
            deliver(scratch, count)
            start += count
        }
    }
}

/// A fixed-size mono ring that keeps the newest samples. Appending only copies under a lock, so it is safe
/// to call from the real-time thread.
private final class MonoRing {
    private let capacity: Int
    private let storage: UnsafeMutablePointer<Float>
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var writeIndex = 0
    private var stored = 0

    init(capacity: Int) {
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        storage.deallocate()
        lock.deallocate()
    }

    func append(_ samples: UnsafePointer<Float>, count: Int) {
        os_unfair_lock_lock(lock)
        for i in 0..<count {
            storage[writeIndex] = samples[i]
            writeIndex = (writeIndex + 1) % capacity
        }
        stored = min(capacity, stored + count)
        os_unfair_lock_unlock(lock)
    }

    /// Copies up to `max` of the oldest stored samples into `destination` and removes them. Returns the count.
    func drain(into destination: UnsafeMutablePointer<Float>, max: Int) -> Int {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        let count = min(stored, max)
        var readIndex = (writeIndex - stored + capacity) % capacity
        for i in 0..<count {
            destination[i] = storage[readIndex]
            readIndex = (readIndex + 1) % capacity
        }
        stored -= count
        return count
    }
}
