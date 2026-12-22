// App-layer wiring of the voice fixes, on the real `WhisperDaemonEngine`:
// - the local recognition engine sends the language passed to `start(locale:)` with the recording.
// Only the service reads, the clock, the recorder and the request sender are stand-ins: no microphone, no network.
import AppKit
import AVFoundation
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

/// Waits off the main thread while the main queue runs the model's callbacks.
private func waitFor(_ s: Double = 5, _ ok: @escaping @MainActor () -> Bool) async -> Bool {
  let end = Date().addingTimeInterval(s)
  while Date() < end {
    if await MainActor.run(body: ok) { return true }
    try? await Task.sleep(nanoseconds: 20_000_000)
  }
  return await MainActor.run(body: ok)
}

private final class FakeRecorder: WhisperRecording {
  var onChunk: ((AVAudioPCMBuffer, _ peakDb: Double, _ level: Double) -> Void)?
  var onRestart: ((Int) -> Void)?
  var onBroken: ((Recorder.Broken) -> Void)?
  func start(_ done: @escaping (Recorder.Start) -> Void) {}
  func stop(_ done: (([Int16]) -> Void)?) { done?([1, 2, 3, 4]) }
}

private final class Sent: @unchecked Sendable { var bodies: [[String: Any]] = [] }

@MainActor
@Suite(.serialized)
struct HealthPodpiecieTests {
  init() { _ = NSApplication.shared }

  @Test func localEngineSendsTheLanguageFromStart() async throws {
    let address = try #require(URL(string: "http://127.0.0.1:1/api/commander/transcribe"))
    for (locale, code) in [(VoiceLocale.enUS, "en"), (.plPL, "pl")] {
      let sent = Sent()
      let engine = WhisperDaemonEngine(address: address, sink: { _ in }, makeRecorder: { _ in FakeRecorder() },
                                       post: { req, _ in
                                         let o = req.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }
                                         sent.bodies.append(o as? [String: Any] ?? [:])
                                         return nil
                                       })
      engine.start(locale: locale, context: [])
      engine.finish()
      #expect(await waitFor { !sent.bodies.isEmpty }, "nothing sent for \(locale)")
      #expect(sent.bodies.first?["language"] as? String == code,
              "\(locale): body keys \(sent.bodies.first.map { $0.keys.sorted() } ?? [])")
      engine.cancel()
    }
  }
}
