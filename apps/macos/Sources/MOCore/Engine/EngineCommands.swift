// Polecenia silnika, które wolno wołać aplikacji (WP-3.0 §2, WP-ONBOARDING-WCIECIE §4–§5): `app resend`, `app open`,
// `app say`, `app build`, `app where`. Bez powłoki, argumenty osobno, tekst przez stdin. Odpowiedź to jedna linia JSON. Nie ma tu polecenia, które odpowiada osobie,
// przyjmuje plik albo zmienia zaufanie, i nie wolno go dodać: te zgody padają tylko w rozmowie.
import Foundation

public struct EngineCommands: Sendable {
  public enum Reply: Equatable, Sendable {
    case ok
    /// Kod z §2 (`unknown-id`, `not-resendable`, `no-client`…) albo `unavailable`, gdy polecenie nie odpowiedziało.
    case failed(String)
  }

  public enum Origin: String, Sendable { case owl, menu, look, voice }

  public typealias Runner = @Sendable (_ tool: String, _ args: [String], _ stdin: Data?) -> Data?

  public static let timeout: TimeInterval = 20
  /// Druga linia dawnego polecenia aplikacji pod tą samą nazwą: tego pliku nigdy nie wołamy.
  static let appMarker = "# modularOS command for agents"

  private let tool: String
  private let runner: Runner

  public init(home: String = NSHomeDirectory(), runner: @escaping Runner = EngineCommands.run) {
    tool = home + "/.local/bin/modularos"
    self.runner = runner
  }

  public func resend(_ ids: [String], done: @escaping (Reply) -> Void) {
    let ids = ids.filter(EngineState.safeId)
    guard !ids.isEmpty else { return done(.failed("unknown-id")) }
    call(["app", "resend"] + ids, done: done)
  }

  /// Rozmowa superagenta z jedną rzeczą; nil = sama rozmowa.
  public func open(_ id: String? = nil, done: @escaping (Reply) -> Void) {
    if let id, !EngineState.safeId(id) { return done(.failed("unknown-id")) }
    call(["app", "open"] + (id.map { [$0] } ?? []), done: done)
  }

  public func say(_ text: String, from: Origin, image: String? = nil, done: @escaping (SuperagentSay) -> Void) {
    raw(["app", "say", "--from", from.rawValue] + (image.map { ["--image", $0] } ?? []), stdin: Data(text.utf8)) {
      done(Self.said($0))
    }
  }

  /// Baza wiedzy w tle: zgoda człowieka na czytanie dawnych promptów pada kliknięciem, które to woła. `stop` kończy po
  /// bieżącej części.
  public func build(stop: Bool = false, done: @escaping (Reply) -> Void) {
    call(["app", "build"] + (stop ? ["--stop"] : []), done: done)
  }

  /// Gdzie od teraz otwiera się nowa rozmowa superagenta.
  public func choose(_ place: TourPlace, done: @escaping (Reply) -> Void) { call(["app", "where", place.rawValue], done: done) }

  private func call(_ args: [String], done: @escaping (Reply) -> Void) { raw(args) { done(Self.reply($0)) } }

  /// Praca poza wątkiem głównym, `done` na głównym; nil = polecenia nie ma albo nie odpowiedziało.
  private func raw(_ args: [String], stdin: Data? = nil, done: @escaping (Data?) -> Void) {
    let (tool, runner) = (tool, runner)
    DispatchQueue.global(qos: .userInitiated).async {
      let out = Self.isEngine(tool) ? runner(tool, args, stdin) : nil
      DispatchQueue.main.async { done(out) }
    }
  }

  static func isEngine(_ path: String) -> Bool {
    guard FileManager.default.isExecutableFile(atPath: path), let f = FileHandle(forReadingAtPath: path) else { return false }
    defer { try? f.close() }
    let head = String(decoding: (try? f.read(upToCount: 512)) ?? Data(), as: UTF8.self)
    let lines = head.split(separator: "\n", omittingEmptySubsequences: false)
    return lines.count < 2 || lines[1] != appMarker
  }

  static func reply(_ out: Data?) -> Reply {
    guard let out, let o = (try? JSONSerialization.jsonObject(with: out)) as? [String: Any] else { return .failed("unavailable") }
    return o["ok"] as? Bool == true ? .ok : .failed(o["error"] as? String ?? "unavailable")
  }

  static func said(_ out: Data?) -> SuperagentSay {
    if case let .failed(code) = reply(out) { return .refusal(code) }
    let o = out.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    if o?["to"] as? String == "running", let id = o?["id"] as? String, EngineState.safeId(id) { return .running(id: id) }
    return .new
  }

  /// Prawdziwe uruchomienie z limitem czasu; nil = nie ruszyło albo nie skończyło na czas.
  @Sendable public static func run(_ tool: String, _ args: [String], _ stdin: Data?) -> Data? {
    let p = Process(), out = Pipe(), input = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = stdin == nil ? FileHandle.nullDevice : input
    guard (try? p.run()) != nil else { return nil }
    let limit = DispatchWorkItem { p.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
    if let stdin {
      // Proces, który skończył bez czytania, nie może zabić aplikacji sygnałem SIGPIPE.
      _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
      try? input.fileHandleForWriting.write(contentsOf: stdin)
      try? input.fileHandleForWriting.close()
    }
    let data = try? out.fileHandleForReading.readToEnd()
    p.waitUntilExit()
    limit.cancel()
    return p.terminationReason == .exit ? data : nil
  }
}
