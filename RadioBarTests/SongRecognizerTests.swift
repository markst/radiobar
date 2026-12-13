import AVFoundation
import XCTest
@testable import RadioBar

// MARK: - Mixdown

final class MonoMixdownTests: XCTestCase {
    func testMixToMonoAveragesInterleavedChannels() {
        let input: [Float] = [1, 0, 0.5, 0.5]
        var output = [Float](repeating: 0, count: 4)
        let frames = input.withUnsafeBufferPointer { samples in
            output.withUnsafeMutableBufferPointer { out in
                ProcessTapAudioSource.mixToMono(samples, channels: 2, into: out)
            }
        }
        XCTAssertEqual(frames, 2)
        XCTAssertEqual(Array(output.prefix(2)), [0.5, 0.5])
    }
}

// MARK: - Session lifecycle

@MainActor
final class SongRecognizerTests: XCTestCase {

    /// A stand-in for the process tap: fails to start, or delivers silence until stopped.
    private final class StubSource: RecognitionAudioSource {
        var startError: Error?
        private let lock = NSLock()
        private var stops = 0
        private var timer: DispatchSourceTimer?

        var stopCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return stops
        }

        func start(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
            if let startError { throw startError }
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
            let timer = DispatchSource.makeTimerSource(queue: .global())
            timer.schedule(deadline: .now(), repeating: .milliseconds(50))
            timer.setEventHandler {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800)!
                buffer.frameLength = 4_800
                onBuffer(buffer)
            }
            timer.resume()
            self.timer = timer
        }

        func stop() {
            lock.lock()
            stops += 1
            lock.unlock()
            timer?.cancel()
        }
    }

    private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 2) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func testStartFailureIsReported() async {
        let source = StubSource()
        source.startError = ProcessTapAudioSource.Failure("RadioBar isn't playing any audio yet.")
        let recognizer = SongRecognizer(makeSource: { source })

        recognizer.toggle()
        await waitUntil { recognizer.state != .listening }

        XCTAssertEqual(recognizer.state, .failed("RadioBar isn't playing any audio yet."))
    }

    func testSilenceTimesOutWithPermissionHint() async {
        let source = StubSource()
        let recognizer = SongRecognizer(makeSource: { source }, timeout: .milliseconds(300))

        recognizer.toggle()
        await waitUntil { recognizer.state != .listening }

        XCTAssertEqual(recognizer.state, .failed("Couldn't capture RadioBar's audio. Check System Audio Recording in System Settings → Privacy & Security."))
        XCTAssertEqual(source.stopCount, 1)
    }

    func testSilenceWhileAirPlayingBlamesAirPlay() async {
        let recognizer = SongRecognizer(makeSource: { StubSource() }, timeout: .milliseconds(300), isExternalPlayback: { true })

        recognizer.toggle()
        await waitUntil { recognizer.state != .listening }

        XCTAssertEqual(recognizer.state, .failed("Identifying doesn't work while AirPlaying."))
    }

    func testCancelStopsCapture() async {
        let source = StubSource()
        let recognizer = SongRecognizer(makeSource: { source })

        recognizer.toggle()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(recognizer.state, .listening)
        recognizer.toggle()

        XCTAssertEqual(recognizer.state, .idle)
        XCTAssertEqual(source.stopCount, 1)
    }
}
