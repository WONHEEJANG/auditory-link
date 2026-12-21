import XCTest
@testable import AuditoryLinkCore

final class RingBufferTests: XCTestCase {
    func testDefaultCapacityIs30Seconds() {
        let buffer = RingBuffer()
        XCTAssertEqual(buffer.capacity, 1_440_000)
    }

    func testAppendAndOverwriteKeepsNewest() {
        let buffer = RingBuffer(capacity: 100)
        let l = (0..<150).map { Float($0) }
        let r = (0..<150).map { Float($0) * -1 }
        buffer.append(left: l, right: r)
        XCTAssertEqual(buffer.framesInBuffer, 100)
        XCTAssertEqual(buffer.totalFramesAppended, 150)
        XCTAssertEqual(buffer.oldestAbsoluteFrame, 50)
        let last = buffer.readLast(100)
        XCTAssertNotNil(last)
        XCTAssertEqual(last?.left.first, 50)
        XCTAssertEqual(last?.left.last, 149)
        XCTAssertEqual(last?.right.first, -50)
    }

    func testBlockLargerThanCapacityKeepsTail() {
        let buffer = RingBuffer(capacity: 10)
        let l = (0..<25).map { Float($0) }
        buffer.append(left: l, right: l)
        XCTAssertEqual(buffer.framesInBuffer, 10)
        let last = buffer.readLast(10)
        XCTAssertEqual(last?.left.first, 15)
        XCTAssertEqual(last?.left.last, 24)
    }

    func testWraparoundRead() {
        let buffer = RingBuffer(capacity: 10)
        buffer.append(left: Array(0..<8).map { Float($0) }, right: Array(0..<8).map { Float($0) })
        buffer.append(left: Array(8..<16).map { Float($0) }, right: Array(8..<16).map { Float($0) })
        XCTAssertEqual(buffer.framesInBuffer, 10)
        let all = buffer.readLast(10)
        XCTAssertEqual(all?.left, (6..<16).map { Float($0) })
        let mid = buffer.read(startAbsolute: 8, count: 4)
        XCTAssertEqual(mid?.left, [8, 9, 10, 11])
    }

    func testTruncateTail() {
        let buffer = RingBuffer(capacity: 10)
        buffer.append(left: Array(0..<8).map { Float($0) }, right: Array(0..<8).map { Float($0) })
        buffer.truncateTail(3)
        XCTAssertEqual(buffer.framesInBuffer, 5)
        XCTAssertEqual(buffer.totalFramesAppended, 5)
        XCTAssertEqual(buffer.readLast(5)?.left, [0, 1, 2, 3, 4])
    }

    func testReadOutsideBufferReturnsNil() {
        let buffer = RingBuffer(capacity: 10)
        buffer.append(left: [1, 2, 3], right: [1, 2, 3])
        XCTAssertNil(buffer.readLast(4))
        XCTAssertNil(buffer.read(startAbsolute: 5, count: 1))
    }
}

final class AnalyzerTests: XCTestCase {
    func testQA03SinePeakAndRmsAccuracy() {
        // Left full-scale, right at half amplitude → -6.02 dB.
        let frames = 48000
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            let v = Float(sin(2.0 * Double.pi * 1000.0 * Double(i) / 48000.0))
            l[i] = v
            r[i] = v * 0.5
        }
        let windows = Analyzer.measureWindows(left: l, right: r)
        XCTAssertEqual(windows.count, 4)
        for (i, w) in windows.enumerated() {
            XCTAssertEqual(w.startMs, i * 250)
            XCTAssertFalse(w.silent)
            let peak = w.peakDbfs ?? []
            let rms = w.rmsDbfs ?? []
            XCTAssertEqual(peak.count, 2)
            XCTAssertEqual(rms.count, 2)
            // QA-03: left 0 dB, right -6.02 dB (±0.2)
            XCTAssertEqual(peak[0] ?? 99, 0.0, accuracy: 0.2)
            XCTAssertEqual(peak[1] ?? 99, -6.02, accuracy: 0.2)
            // RMS of a full-scale sine is -3.01 dB; half amplitude is -9.03 dB.
            XCTAssertEqual(rms[0] ?? 99, -3.01, accuracy: 0.2)
            XCTAssertEqual(rms[1] ?? 99, -9.03, accuracy: 0.2)
        }
    }

    func testSilenceReturnsNulls() {
        let zeros = [Float](repeating: 0, count: 12000)
        let windows = Analyzer.measureWindows(left: zeros, right: zeros)
        XCTAssertEqual(windows.count, 1)
        let w = windows[0]
        XCTAssertTrue(w.silent)
        XCTAssertNil(w.rmsDbfs)
        XCTAssertNil(w.peakDbfs)
        let json = w.jsonObject
        XCTAssertTrue(json["rms_dbfs"] is NSNull)
        XCTAssertTrue(json["peak_dbfs"] is NSNull)
        XCTAssertEqual(json["silent"] as? Bool, true)
        XCTAssertNil(w.maxPeakDbfs)
    }

    func testOneChannelSilentGivesPerChannelNull() {
        let l = makeSineChunk(frames: 12000, startFrame: 0, frequency: 1000, leftAmp: 1.0, rightAmp: 0.0).0
        let r = [Float](repeating: 0, count: 12000)
        let w = Analyzer.measureWindow(left: l[0..<12000], right: r[0..<12000], startMs: 0)
        XCTAssertFalse(w.silent)
        XCTAssertNotNil(w.rmsDbfs?[0])
        XCTAssertNil(w.rmsDbfs?[1])
        XCTAssertNil(w.peakDbfs?[1])
    }

    func testDbfsMath() {
        XCTAssertEqual(Analyzer.dbfs(1.0) ?? 99, 0.0, accuracy: 0.001)
        XCTAssertEqual(Analyzer.dbfs(0.5) ?? 99, -6.02, accuracy: 0.01)
        XCTAssertNil(Analyzer.dbfs(0.0))
    }

    func testThirtySecondsIsMax120Windows() {
        let frames = ALMaxBufferFrames
        var l = [Float](repeating: 0, count: frames)
        for i in stride(from: 0, to: frames, by: 24) { l[i] = 0.5 }
        let r = l
        let windows = Analyzer.measureWindows(left: l, right: r)
        XCTAssertEqual(windows.count, 120)
        XCTAssertEqual(windows.last?.startMs, 29750)
    }
}

final class WAVCodecTests: XCTestCase {
    func testQA04HeaderAndEightSecondFrameCount() throws {
        let frames = 384000 // 8 s at 48 kHz
        let l = [Float](repeating: 0.5, count: frames)
        let r = [Float](repeating: -0.5, count: frames)
        let wav = WAVEncoder.encode16(left: l, right: r)
        XCTAssertEqual(wav.count, 44 + frames * 4)
        XCTAssertEqual(wav.count, 1_536_044)
        let bytes = [UInt8](wav)
        XCTAssertEqual(String(bytes: bytes[0..<4], encoding: .ascii), "RIFF")
        XCTAssertEqual(String(bytes: bytes[8..<12], encoding: .ascii), "WAVE")
        XCTAssertEqual(String(bytes: bytes[12..<16], encoding: .ascii), "fmt ")
        XCTAssertEqual(String(bytes: bytes[36..<40], encoding: .ascii), "data")
        func u16(_ o: Int) -> UInt16 { UInt16(bytes[o]) | (UInt16(bytes[o + 1]) << 8) }
        func u32(_ o: Int) -> UInt32 { UInt32(bytes[o]) | (UInt32(bytes[o + 1]) << 8) | (UInt32(bytes[o + 2]) << 16) | (UInt32(bytes[o + 3]) << 24) }
        XCTAssertEqual(u32(4), UInt32(wav.count - 8))
        XCTAssertEqual(u16(20), 1)            // PCM
        XCTAssertEqual(u16(22), 2)            // stereo
        XCTAssertEqual(u32(24), 48000)        // sample rate
        XCTAssertEqual(u32(28), 192000)       // byte rate
        XCTAssertEqual(u16(32), 4)            // block align
        XCTAssertEqual(u16(34), 16)           // bits
        XCTAssertEqual(u32(40), UInt32(frames * 4))
        let decoded = try WAVDecoder.decode(wav)
        XCTAssertEqual(decoded.frames, 384000)
        XCTAssertEqual(decoded.sampleRate, 48000)
        XCTAssertEqual(decoded.channels, 2)
        XCTAssertEqual(decoded.left[0], 16384.0 / 32768.0, accuracy: 0.0001)
        XCTAssertEqual(decoded.right[0], -16384.0 / 32768.0, accuracy: 0.0001)
        // base64 payload stays under ~2.1 MB (8 s option discussed for client size limits)
        let b64 = wav.base64EncodedString()
        XCTAssertLessThan(b64.count, 2_100_000)
        XCTAssertGreaterThan(b64.count, 2_000_000)
    }

    func testQuantizeClipping() {
        XCTAssertEqual(WAVEncoder.quantize(1.5), 32767)
        XCTAssertEqual(WAVEncoder.quantize(-1.5), -32768)
        XCTAssertEqual(WAVEncoder.quantize(1.0), 32767)
        XCTAssertEqual(WAVEncoder.quantize(-1.0), -32768)
        XCTAssertEqual(WAVEncoder.quantize(0.0), 0)
        XCTAssertEqual(WAVEncoder.quantize(Float.nan), 0)
    }

    func testHalfSecondFrameCount() {
        let frames = 24000
        let wav = WAVEncoder.encode16(left: [Float](repeating: 0, count: frames), right: [Float](repeating: 0, count: frames))
        XCTAssertEqual(wav.count, 44 + frames * 4)
    }
}

final class SessionEngineTests: XCTestCase {
    func testMeasureReturnsWindowsAndRangeIds() throws {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        XCTAssertEqual(sid, "s1")
        feedSine(engine: engine, seconds: 2.0, startAt: 0)
        clock.now = 2.0

        let measured = try engine.measureRange(sessionId: sid, durationMs: 500, recipient: "tester", now: 2.0)
        XCTAssertEqual(measured.record.rangeId, "r1")
        XCTAssertEqual(measured.record.passId, "p1")
        XCTAssertEqual(measured.windows.count, 2)
        XCTAssertEqual(measured.windows[0].startMs, 0)
        XCTAssertEqual(measured.windows[1].startMs, 250)
        XCTAssertEqual(measured.windows[0].peakDbfs?[0] ?? 99, 0.0, accuracy: 0.2)
        XCTAssertEqual(measured.windows[0].peakDbfs?[1] ?? 99, -6.02, accuracy: 0.2)

        let longer = try engine.measureRange(sessionId: sid, durationMs: 1750, recipient: "tester", now: 2.0)
        XCTAssertEqual(longer.windows.count, 7)
        XCTAssertEqual(longer.windows.map { $0.startMs }, [0, 250, 500, 750, 1000, 1250, 1500])
        XCTAssertEqual(longer.record.rangeId, "r2")
    }

    func testRecentLoudnessForMainWindowDashboard() {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        _ = engine.beginSession()
        // Empty buffer: no loudness, no crash.
        XCTAssertNil(engine.recentLoudness().integrated)
        feedSine(engine: engine, seconds: 2.0, startAt: 0)
        clock.now = 2.0
        let loud = engine.recentLoudness()
        // feedSine: L full-scale, R -6.02 dB sine → integrated LUFS near -2 (dual-mono FS = 0).
        XCTAssertNotNil(loud.integrated)
        XCTAssertEqual(loud.integrated ?? 99, -2.0, accuracy: 1.5)
        XCTAssertNotNil(loud.momentaryMax)
    }

    func testNotEnoughAudioReportsAvailableLength() {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        XCTAssertThrowsError(try engine.measureRange(sessionId: sid, durationMs: 250, recipient: "t", now: 0)) { error in
            guard let alError = error as? ALError else { return XCTFail("wrong error") }
            XCTAssertEqual(alError.code, .notEnoughAudio)
            XCTAssertEqual(alError.details["available_ms"] as? Int, 0)
        }
        feedSine(engine: engine, seconds: 0.8, startAt: 0)
        clock.now = 0.8
        XCTAssertThrowsError(try engine.measureRange(sessionId: sid, durationMs: 1000, recipient: "t", now: 0.8)) { error in
            guard let alError = error as? ALError else { return XCTFail("wrong error") }
            XCTAssertEqual(alError.code, .notEnoughAudio)
            XCTAssertEqual(alError.details["available_ms"] as? Int ?? 0, 800, "available length must be reported (800 ms)")
            XCTAssertEqual(alError.details["requested_ms"] as? Int, 1000)
        }
    }

    func testStopKeepsTrimmedBufferAndNewPassInvalidatesRanges() throws {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        feedSine(engine: engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let measured = try engine.measureRange(sessionId: sid, durationMs: 500, recipient: "tester", now: 1.0)
        let rid = measured.record.rangeId

        // 1.2 s of silence → transport stops after 1.0 s grace; trailing silence is trimmed.
        feedSilence(engine: engine, seconds: 1.2, startAt: 1.0)
        clock.now = 2.2
        engine.maintenance(now: 2.2)
        let snap = engine.stateSnapshot()
        XCTAssertEqual(snap.transport, .stopped)
        XCTAssertEqual(snap.availableFrames, 48000, "buffer should keep exactly the 1 s of playback, not the silence after stop")

        // Stopped buffer is still readable within 60 s (PRD scenario: ask about the last 8 s after stopping).
        let afterStop = try engine.measureRange(sessionId: sid, durationMs: 500, recipient: "tester", now: 2.2)
        XCTAssertEqual(afterStop.windows.count, 2)
        XCTAssertEqual(afterStop.record.passId, "p1")

        // New playback opens pass p2 and makes every earlier range_id stale.
        feedSine(engine: engine, seconds: 0.5, startAt: 2.2)
        clock.now = 2.7
        XCTAssertThrowsError(try engine.validateRange(sessionId: sid, rangeId: rid, recipient: "tester", now: 2.7)) { error in
            XCTAssertEqual((error as? ALError)?.code, .staleRange)
        }
        XCTAssertThrowsError(try engine.validateRange(sessionId: sid, rangeId: afterStop.record.rangeId, recipient: "tester", now: 2.7)) { error in
            XCTAssertEqual((error as? ALError)?.code, .staleRange)
        }
        let newPass = try engine.measureRange(sessionId: sid, durationMs: 250, recipient: "tester", now: 2.7)
        XCTAssertEqual(newPass.record.passId, "p2")
    }

    func testSixtySecondsAfterStopDiscardsBuffer() throws {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        feedSine(engine: engine, seconds: 0.5, startAt: 0)
        feedSilence(engine: engine, seconds: 1.2, startAt: 0.5) // stop at ~1.5
        clock.now = 1.7
        engine.maintenance(now: 1.7)
        XCTAssertEqual(engine.stateSnapshot().transport, .stopped)
        XCTAssertGreaterThan(engine.stateSnapshot().availableFrames, 0)

        clock.now = 62.5
        engine.maintenance(now: 62.5)
        let snap = engine.stateSnapshot()
        XCTAssertEqual(snap.transport, .idle)
        XCTAssertEqual(snap.availableFrames, 0, "buffer must be discarded 60 s after stop")
        XCTAssertThrowsError(try engine.measureRange(sessionId: sid, durationMs: 250, recipient: "t", now: 62.5)) { error in
            XCTAssertEqual((error as? ALError)?.code, .notEnoughAudio)
        }
    }

    func testStopAndClearThenNewSession() throws {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        feedSine(engine: engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let measured = try engine.measureRange(sessionId: sid, durationMs: 500, recipient: "tester", now: 1.0)

        engine.endAll()
        XCTAssertEqual(engine.stateSnapshot().availableFrames, 0)
        XCTAssertThrowsError(try engine.measureRange(sessionId: sid, durationMs: 250, recipient: "t", now: 1.0)) { error in
            XCTAssertEqual((error as? ALError)?.code, .noSignal)
        }
        XCTAssertThrowsError(try engine.validateRange(sessionId: sid, rangeId: measured.record.rangeId, recipient: "tester", now: 1.0)) { error in
            XCTAssertEqual((error as? ALError)?.code, .staleRange)
        }

        let sid2 = engine.beginSession()
        XCTAssertEqual(sid2, "s2")
        XCTAssertThrowsError(try engine.measureRange(sessionId: sid, durationMs: 250, recipient: "t", now: 1.0)) { error in
            XCTAssertEqual((error as? ALError)?.code, .staleRange)
        }
    }

    func testRangeIsBoundToRecipientAndSession() throws {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        feedSine(engine: engine, seconds: 1.0, startAt: 0)
        clock.now = 1.0
        let measured = try engine.measureRange(sessionId: sid, durationMs: 500, recipient: "alice", now: 1.0)
        XCTAssertThrowsError(try engine.validateRange(sessionId: sid, rangeId: measured.record.rangeId, recipient: "bob", now: 1.0)) { error in
            let alError = error as? ALError
            XCTAssertEqual(alError?.code, .staleRange)
            XCTAssertEqual(alError?.details["reason"] as? String, "recipient_mismatch")
        }
        XCTAssertNoThrow(try engine.validateRange(sessionId: sid, rangeId: measured.record.rangeId, recipient: "alice", now: 1.0))
        XCTAssertThrowsError(try engine.validateRange(sessionId: "s999", rangeId: measured.record.rangeId, recipient: "alice", now: 1.0)) { error in
            XCTAssertEqual((error as? ALError)?.code, .staleRange)
        }
    }

    func testOldRangeEvictedFromThirtySecondBufferIsStale() throws {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        feedSine(engine: engine, seconds: 31.0, startAt: 0)
        clock.now = 31.0
        let measured = try engine.measureRange(sessionId: sid, durationMs: 30000, recipient: "tester", now: 31.0)
        XCTAssertEqual(measured.windows.count, 120)
        // 5 more seconds overwrite the oldest frames of the range.
        feedSine(engine: engine, seconds: 5.0, startAt: 31.0)
        clock.now = 36.0
        XCTAssertThrowsError(try engine.validateRange(sessionId: sid, rangeId: measured.record.rangeId, recipient: "tester", now: 36.0)) { error in
            let alError = error as? ALError
            XCTAssertEqual(alError?.code, .staleRange)
            XCTAssertEqual(alError?.details["reason"] as? String, "buffer_overwritten")
        }
    }

    func testRepeatedPassesInvalidatePreviousRangesTenTimes() throws {
        // QA-05 loop: stop/restart ten times; every previous range must be rejected.
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        var t = 0.0
        var previousRange: String? = nil
        for _ in 0..<10 {
            t = feedSine(engine: engine, seconds: 0.5, startAt: t)
            clock.now = t
            let m = try engine.measureRange(sessionId: sid, durationMs: 250, recipient: "tester", now: t)
            if let prev = previousRange {
                XCTAssertThrowsError(try engine.validateRange(sessionId: sid, rangeId: prev, recipient: "tester", now: t)) { error in
                    XCTAssertEqual((error as? ALError)?.code, .staleRange)
                }
            }
            previousRange = m.record.rangeId
            t = feedSilence(engine: engine, seconds: 1.2, startAt: t)
            clock.now = t
            engine.maintenance(now: t)
        }
    }

    func testBufferHoldsAtMostThirtySeconds() throws {
        let clock = FakeClock()
        let engine = SessionEngine(clock: { clock.now })
        let sid = engine.beginSession()
        feedSine(engine: engine, seconds: 32.0, startAt: 0)
        clock.now = 32.0
        let snap = engine.stateSnapshot()
        XCTAssertEqual(snap.availableFrames, ALMaxBufferFrames)
        XCTAssertThrowsError(try engine.measureRange(sessionId: sid, durationMs: 30250, recipient: "tester", now: 32.0))
    }
}

final class PolicyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func req(_ range: String, duration: Int = 4000, recipient: String = "claude") -> AudioRequest {
        return AudioRequest(recipient: recipient, sessionId: "s1", rangeId: range, durationMs: duration)
    }

    func testApprovalIsSingleUseAndIdempotentWhilePending() {
        let policy = PolicyManager(ttl: 30)
        let r = req("r1")
        guard case .pending(let p1) = policy.requestAccess(r, now: t0) else { return XCTFail("expected pending") }
        XCTAssertEqual(p1.id, "ap1")
        XCTAssertEqual(p1.expiresAt, t0.addingTimeInterval(30))

        guard case .pending(let p2) = policy.requestAccess(r, now: t0.addingTimeInterval(2)) else { return XCTFail("expected same pending") }
        XCTAssertEqual(p2.id, "ap1", "same request reuses the single pending window")

        let resolved = policy.resolve(approvalId: "ap1", decision: .allow, now: t0.addingTimeInterval(5))
        if case .allowed(let id) = resolved { XCTAssertEqual(id, "ap1") } else { XCTFail("expected allowed") }

        guard case .granted(let gid) = policy.requestAccess(r, now: t0.addingTimeInterval(6)) else { return XCTFail("expected granted") }
        XCTAssertEqual(gid, "ap1")

        // Second transfer needs a fresh approval (SEC-03: one use only).
        guard case .pending(let p3) = policy.requestAccess(r, now: t0.addingTimeInterval(7)) else { return XCTFail("expected new pending") }
        XCTAssertEqual(p3.id, "ap2")
    }

    func testOnlyOnePendingWindowAtATime() {
        let policy = PolicyManager(ttl: 30)
        guard case .pending(let p1) = policy.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        guard case .pendingBusy(let existing) = policy.requestAccess(req("r2"), now: t0.addingTimeInterval(1)) else { return XCTFail("expected busy pending") }
        XCTAssertEqual(existing.id, p1.id)
        guard case .pendingBusy(let existing2) = policy.requestAccess(req("r1", duration: 8000), now: t0.addingTimeInterval(1)) else { return XCTFail("duration change is a different request") }
        XCTAssertEqual(existing2.id, p1.id)
    }

    func testApprovalExpiresAfterThirtySeconds() {
        let policy = PolicyManager(ttl: 30)
        let r = req("r1")
        guard case .pending = policy.requestAccess(r, now: t0) else { return XCTFail() }
        guard case .denied(let reason) = policy.requestAccess(r, now: t0.addingTimeInterval(30.5)) else { return XCTFail("expected expired denial") }
        XCTAssertEqual(reason, "approval_expired")
        // v0.3: expiry starts the 60 s re-prompt cooldown — no fresh window yet.
        guard case .cooldown(let cd) = policy.requestAccess(r, now: t0.addingTimeInterval(31)) else { return XCTFail("expected cooldown") }
        XCTAssertEqual(cd.previousReason, "approval_expired")
        XCTAssertEqual(cd.remainingSeconds(now: t0.addingTimeInterval(31)), 60)
        // After the cooldown (started at t0+30.5) a fresh request opens a new window.
        guard case .pending(let p2) = policy.requestAccess(r, now: t0.addingTimeInterval(91)) else { return XCTFail() }
        XCTAssertEqual(p2.id, "ap2")
        // Approving an expired window after the fact fails.
        let late = policy.resolve(approvalId: "ap2", decision: .allow, now: t0.addingTimeInterval(122.5))
        if case .expired(let id) = late { XCTAssertEqual(id, "ap2") } else { XCTFail("expected expired") }
        XCTAssertNil(policy.currentPending(now: t0.addingTimeInterval(122.6)))
        // resolve(expired) also starts a cooldown.
        guard case .cooldown(let cd2) = policy.requestAccess(req("r9"), now: t0.addingTimeInterval(123)) else { return XCTFail("expected cooldown after resolve-expired") }
        XCTAssertEqual(cd2.previousReason, "approval_expired")
    }

    func testDenySticksForSameRequestUntilRequestChanges() {
        let policy = PolicyManager(ttl: 30)
        let r = req("r1")
        guard case .pending = policy.requestAccess(r, now: t0) else { return XCTFail() }
        let res = policy.resolve(approvalId: "ap1", decision: .deny, now: t0.addingTimeInterval(1))
        if case .denied(let id, let reason) = res {
            XCTAssertEqual(id, "ap1")
            XCTAssertEqual(reason, "user_denied")
        } else { XCTFail("expected denied") }
        guard case .denied(let reason2) = policy.requestAccess(r, now: t0.addingTimeInterval(2)) else { return XCTFail() }
        XCTAssertEqual(reason2, "user_denied")
        XCTAssertNil(policy.currentPending(now: t0.addingTimeInterval(2)))
        // v0.3: a new range from the same (recipient, session) hits the cooldown, no window.
        guard case .cooldown(let cd) = policy.requestAccess(req("r2"), now: t0.addingTimeInterval(3)) else { return XCTFail("expected cooldown") }
        XCTAssertEqual(cd.previousReason, "user_denied")
        // The exact denied request still reports user_denied, not the cooldown.
        guard case .denied(let reason3) = policy.requestAccess(r, now: t0.addingTimeInterval(4)) else { return XCTFail() }
        XCTAssertEqual(reason3, "user_denied")
        // At the cooldown boundary (denied at t0+1, +60 s) a new range opens a window.
        guard case .pending(let p2) = policy.requestAccess(req("r2"), now: t0.addingTimeInterval(61)) else { return XCTFail() }
        XCTAssertEqual(p2.id, "ap2")
    }

    func testCooldownDoesNotAffectOtherRecipientOrSession() {
        let policy = PolicyManager(ttl: 30)
        guard case .pending = policy.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        _ = policy.resolve(approvalId: "ap1", decision: .deny, now: t0.addingTimeInterval(1))
        // Different recipient, same session: unaffected.
        guard case .pending(let p2) = policy.requestAccess(req("r2", recipient: "codex"), now: t0.addingTimeInterval(2)) else { return XCTFail("other recipient must not be cooled down") }
        _ = policy.resolve(approvalId: p2.id, decision: .allow, now: t0.addingTimeInterval(3))
        guard case .granted = policy.requestAccess(req("r2", recipient: "codex"), now: t0.addingTimeInterval(4)) else { return XCTFail() }
        // Different session, same recipient: unaffected.
        let otherSession = AudioRequest(recipient: "claude", sessionId: "s2", rangeId: "r3", durationMs: 4000)
        guard case .pending = policy.requestAccess(otherSession, now: t0.addingTimeInterval(5)) else { return XCTFail("other session must not be cooled down") }
    }

    func testCooldownClearedByAllowCancelAllAndModeChange() {
        // cancelAll (stop_and_clear / epoch) clears.
        let p1 = PolicyManager(ttl: 30)
        guard case .pending = p1.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        _ = p1.resolve(approvalId: "ap1", decision: .deny, now: t0.addingTimeInterval(1))
        p1.cancelAll()
        guard case .pending = p1.requestAccess(req("r2"), now: t0.addingTimeInterval(2)) else { return XCTFail("cancelAll must clear cooldown") }
        // Policy mode change clears.
        let p2 = PolicyManager(ttl: 30)
        guard case .pending = p2.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        _ = p2.resolve(approvalId: "ap1", decision: .deny, now: t0.addingTimeInterval(1))
        p2.mode = .measureOnly
        p2.mode = .approvalRequired
        guard case .pending = p2.requestAccess(req("r2"), now: t0.addingTimeInterval(2)) else { return XCTFail("mode change must clear cooldown") }
        // A successful allow+grant for the pair clears any cooldown recorded for it.
        let p3 = PolicyManager(ttl: 30, cooldown: 60)
        guard case .pending = p3.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        _ = p3.resolve(approvalId: "ap1", decision: .allow, now: t0.addingTimeInterval(1))
        guard case .granted = p3.requestAccess(req("r1"), now: t0.addingTimeInterval(2)) else { return XCTFail() }
        XCTAssertNil(p3.currentCooldown(recipient: "claude", sessionId: "s1", now: t0.addingTimeInterval(2)))
    }

    func testCooldownParameterIsInjectable() {
        let policy = PolicyManager(ttl: 30, cooldown: 5)
        guard case .pending = policy.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        _ = policy.resolve(approvalId: "ap1", decision: .deny, now: t0.addingTimeInterval(1))
        guard case .cooldown = policy.requestAccess(req("r2"), now: t0.addingTimeInterval(5)) else { return XCTFail() }
        guard case .pending = policy.requestAccess(req("r2"), now: t0.addingTimeInterval(6)) else { return XCTFail("5 s cooldown must elapse") }
        XCTAssertEqual(ALApprovalCooldownSeconds, 60)
    }

    func testMeasureOnlyModeDeniesRawAudio() {
        let policy = PolicyManager(ttl: 30)
        policy.mode = .measureOnly
        guard case .denied(let reason) = policy.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        XCTAssertEqual(reason, "measure_only_policy")
    }

    func testGrantDoesNotCoverDifferentRequest() {
        let policy = PolicyManager(ttl: 30)
        guard case .pending = policy.requestAccess(req("r1"), now: t0) else { return XCTFail() }
        _ = policy.resolve(approvalId: "ap1", decision: .allow, now: t0.addingTimeInterval(1))
        // Different range requested first: not granted with r1's approval; opens a new window.
        guard case .pending(let p2) = policy.requestAccess(req("r2"), now: t0.addingTimeInterval(2)) else { return XCTFail() }
        XCTAssertEqual(p2.id, "ap2")
    }
}

final class AuditLogTests: XCTestCase {
    func testLogRecordsOnlySafeFields() {
        let home = makeTempHome()
        let url = EndpointStore.auditURL(home: home)
        let log = AuditLog(fileURL: url)
        let now = Date()
        log.log(event: "request", tool: "get_audio", recipient: "claude", requestId: "req-1", durationMs: 4000, result: "pending", reason: "approval_required", errorCode: "APPROVAL_PENDING", now: now)
        log.log(event: "consent", tool: "get_audio", result: "allowed", reason: "user_approved", now: now)
        let entries = log.readEntries()
        XCTAssertEqual(entries.count, 2)
        let allowed: Set<String> = ["ts", "event", "tool", "recipient", "request_id", "duration_ms", "result", "reason", "error_code"]
        for entry in entries {
            XCTAssertTrue(Set(entry.keys).isSubset(of: allowed), "unexpected audit field: \(entry.keys)")
            for key in entry.keys {
                let lower = key.lowercased()
                XCTAssertFalse(lower.contains("audio") || lower.contains("rms") || lower.contains("peak") || lower.contains("base64") || lower.contains("message"), "forbidden audit field \(key)")
            }
        }
        XCTAssertEqual(entries[0]["tool"] as? String, "get_audio")
        XCTAssertEqual(entries[0]["recipient"] as? String, "claude")
        XCTAssertEqual(entries[0]["request_id"] as? String, "req-1")
        XCTAssertEqual(entries[0]["duration_ms"] as? Int, 4000)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let perms = attrs[.posixPermissions] as? NSNumber {
            XCTAssertEqual(perms.intValue & 0o077, 0, "audit log must not be group/world accessible")
        }
    }

    func testSizeCapDropsOldestLinesAndKeepsPermissions() {
        let home = makeTempHome()
        let url = EndpointStore.auditURL(home: home)
        let log = AuditLog(fileURL: url, maxBytes: 600)
        let now = Date()
        for i in 0..<30 {
            log.log(event: "request", tool: "measure_range", recipient: "claude", requestId: "req-\(i)", durationMs: 1000, result: "ok", now: now)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? Int.max
        XCTAssertLessThanOrEqual(size, 600, "audit log must fit the size cap")
        let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600)
        let entries = log.readEntries()
        XCTAssertFalse(entries.isEmpty)
        XCTAssertEqual(entries.last?["request_id"] as? String, "req-29", "newest entry is kept")
        XCTAssertNotEqual(entries.first?["request_id"] as? String, "req-0", "oldest entries are dropped")
        XCTAssertEqual(AuditLog.defaultMaxBytes, 5 * 1024 * 1024)
    }

    func testCorruptedLinesAreRemovedOnPrune() throws {
        let home = makeTempHome()
        let url = EndpointStore.auditURL(home: home)
        let log = AuditLog(fileURL: url)
        let now = Date()
        log.log(event: "request", tool: "measure_range", result: "ok", now: now)
        // Append a corrupted line and an old-but-valid line by hand.
        let handle = try FileHandle(forWritingTo: url)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data("this is not json\n".utf8))
        try handle.close()
        log.prune(now: now)
        let content = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(content.contains("this is not json"))
        XCTAssertEqual(log.readEntries().count, 1)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777, 0o600)
    }

    func testRetentionPrunesEntriesOlderThanSevenDays() {
        let home = makeTempHome()
        let url = EndpointStore.auditURL(home: home)
        let log = AuditLog(fileURL: url)
        let old = Date().addingTimeInterval(-8.0 * 86400.0)
        log.log(event: "request", tool: "measure_range", result: "ok", now: old)
        log.resetPruneClock()
        log.log(event: "request", tool: "get_capabilities", result: "ok", now: Date())
        let entries = log.readEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0]["tool"] as? String, "get_capabilities")
    }
}

final class EndpointTests: XCTestCase {
    func testWriteReadAndPermissions() throws {
        let home = makeTempHome()
        let info = EndpointInfo(port: 5555, token: alRandomToken(bytes: 32), pid: 123, createdAt: alISO8601(Date()), consentKey: nil)
        try EndpointStore.writeEndpoint(info, home: home)
        let url = EndpointStore.endpointURL(home: home)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let filePerms = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(filePerms & 0o777, 0o600, "endpoint.json must be 0600")
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: home.path)
        let dirPerms = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(dirPerms & 0o777, 0o700, "home dir must be 0700")

        let read = try EndpointStore.readEndpoint(home: home)
        XCTAssertEqual(read, info)
        XCTAssertGreaterThanOrEqual(info.token.count, 40, "32 random bytes base64url ≈ 43 chars")
    }

    func testInsecurePermissionsAndMissingFileAreRejected() throws {
        let home = makeTempHome()
        let info = EndpointInfo(port: 5555, token: "tok", pid: 1, createdAt: alISO8601(Date()), consentKey: nil)
        try EndpointStore.writeEndpoint(info, home: home)
        let url = EndpointStore.endpointURL(home: home)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertThrowsError(try EndpointStore.readEndpoint(at: url)) { error in
            guard case EndpointStoreError.insecurePermissions = error else { return XCTFail("expected insecurePermissions, got \(error)") }
        }
        XCTAssertThrowsError(try EndpointStore.readEndpoint(at: home.appendingPathComponent("nope.json"))) { error in
            guard case EndpointStoreError.notFound = error else { return XCTFail("expected notFound") }
        }
    }

    func testTokensAreUnique() {
        let a = alRandomToken(bytes: 32)
        let b = alRandomToken(bytes: 32)
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(a.contains("+"))
        XCTAssertFalse(a.contains("/"))
        XCTAssertFalse(a.contains("="))
    }
}

final class DAWTests: XCTestCase {
    func testAliasRuleNeverLeaksRawNames() {
        let rawName = "Lead Vocal FINAL 2 (demo).wav"
        let alias = TrackAliasRule.alias(rawType: rawName, index: 1)
        XCTAssertEqual(alias, "Vocal 1")
        XCTAssertFalse(alias.contains("FINAL"))
        XCTAssertEqual(TrackAliasRule.alias(rawType: "Audio Track", index: 3), "Audio 3")
        XCTAssertEqual(TrackAliasRule.alias(rawType: "MIDI Instrument", index: 2), "MIDI 2")
        XCTAssertEqual(TrackAliasRule.alias(rawType: "Aux Bus", index: 1), "Bus 1")
        XCTAssertEqual(TrackAliasRule.alias(rawType: "Master", index: 9), "Main Mix")
        XCTAssertEqual(TrackAliasRule.alias(rawType: "Drum Kit", index: 4), "Drums 4")
    }

    func testCurrentTracksWithoutAdapterIsSingleMainMix() {
        let tracks = DAWSupport.currentTracks()
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks[0].alias, "Main Mix")
        XCTAssertEqual(tracks[0].type, "main_mix")
        XCTAssertFalse(tracks[0].signalAvailable, "per-track signal must not be advertised")
        XCTAssertEqual(DAWSupport.capabilitiesJSON["daw_session_supported"] as? Bool, false)
        XCTAssertEqual(DAWSupport.capabilitiesJSON["per_track_signal"] as? Bool, false)
    }
}
