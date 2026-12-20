import Foundation
import AuditoryLinkCore

/// Headless mode (`AUDITORY_LINK_HEADLESS=1`): runs the real local server + optional synthetic WAV feeder
/// without any AppKit/SwiftUI UI. Used by the macOS CI self-test so the app's HTTP + policy + engine
/// wiring is exercised on runners without a GUI session.
enum HeadlessRunner {
    /// Release builds may release locals that are not referenced inside the run loop; keep the
    /// server and feeder alive for the whole process lifetime explicitly.
    private static var retained: [AnyObject] = []

    static func run() -> Never {
        let env = ProcessInfo.processInfo.environment
        let home = EndpointStore.defaultHomeDirectory()
        let server: AuditoryLinkServer
        do {
            server = try AuditoryLinkServer(homeDirectory: home)
        } catch {
            FileHandle.standardError.write(Data("[auditory-link] server init failed: \(error)\n".utf8))
            exit(2)
        }
        retained.append(server)
        do {
            let port = try server.start()
            FileHandle.standardError.write(Data("[auditory-link] headless listening on 127.0.0.1:\(port)\n".utf8))
        } catch {
            FileHandle.standardError.write(Data("[auditory-link] server start failed: \(error)\n".utf8))
            exit(3)
        }

        if let wavPath = env["AUDITORY_LINK_TEST_WAV"], !wavPath.isEmpty, FileManager.default.fileExists(atPath: wavPath) {
            do {
                let url = URL(fileURLWithPath: wavPath)
                let feeder = try SyntheticFeeder(wavURL: url, engine: server.engine)
                retained.append(feeder)
                let source = CaptureSourceInfo(kind: "test_wav", name: url.lastPathComponent, processIdentifier: nil, sampleRateHz: ALSampleRate, sourceSampleRateHz: feeder.sourceSampleRate, resampled: feeder.sourceSampleRate != ALSampleRate, channels: ["L", "R"])
                let sid = server.beginSession(source: source)
                FileHandle.standardError.write(Data("[auditory-link] synthetic feeder started, session \(sid)\n".utf8))
                feeder.start()
                server.onStopRequested = { feeder.stop() }
            } catch {
                FileHandle.standardError.write(Data("[auditory-link] synthetic wav failed: \(error)\n".utf8))
                exit(4)
            }
        } else {
            server.setCaptureState(.stopped)
        }

        while true {
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        }
    }
}
