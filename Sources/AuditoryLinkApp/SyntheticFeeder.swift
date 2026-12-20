import Foundation
import AuditoryLinkCore

/// Feeds a WAV file into `SessionEngine` at 48 kHz in real time (20 ms ticks of 960 frames),
/// simulating the live Core Audio tap. Used by `AUDITORY_LINK_TEST_WAV` and the headless CI self-test.
final class SyntheticFeeder {
    private let engine: SessionEngine
    private let left: [Float]
    private let right: [Float]
    private let frames: Int
    let sourceSampleRate: Int
    private let loop: Bool
    private let queue = DispatchQueue(label: "com.wonheejang.auditorylink.feeder")
    private var timer: DispatchSourceTimer?
    private var position = 0

    init(wavURL: URL, engine: SessionEngine) throws {
        let data = try Data(contentsOf: wavURL)
        let decoded = try WAVDecoder.decode(data)
        let converted = WAVDecoder.resampledTo48k(decoded)
        self.sourceSampleRate = decoded.sampleRate
        self.left = converted.left
        self.right = converted.right
        self.frames = converted.frames
        self.engine = engine
        self.loop = ProcessInfo.processInfo.environment["AUDITORY_LINK_TEST_WAV_LOOP"] == "1"
    }

    func start() {
        stop()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        let n = 960 // 20 ms at 48 kHz
        var l = [Float](repeating: 0, count: n)
        var r = [Float](repeating: 0, count: n)
        if position < frames {
            let count = min(n, frames - position)
            l.replaceSubrange(0..<count, with: left[position..<(position + count)])
            r.replaceSubrange(0..<count, with: right[position..<(position + count)])
            position += n
        } else if loop {
            let count = min(n, frames)
            l.replaceSubrange(0..<count, with: left[0..<count])
            r.replaceSubrange(0..<count, with: right[0..<count])
            position = count
        }
        engine.ingest(left: l, right: r)
    }
}
