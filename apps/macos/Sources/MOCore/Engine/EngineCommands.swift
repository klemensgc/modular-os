// Polecenia silnika, które wolno wołać aplikacji (WP-3.0 §2, WP-ONBOARDING-WCIECIE §4–§5, WP-ROZMOWA §3): `app resend`,
// `app open`, `app say`, `app thread`, `app answer`, `app build`, `app where`, `app cards`, `app allow`, `app later`,
// `app passed`. Bez powłoki, argumenty osobno, tekst przez stdin. Odpowiedź to jedna linia JSON. `app answer` niesie
// wyłącznie tekst, który człowiek wysłał kliknięciem (K0-141), a `app allow` skrót karty, którą człowiek widział
// (WP-KARTA-PYTANIA). Nie ma tu polecenia, które przyjmuje plik albo zmienia zaufanie, i nie wolno go dodać: te zgody
// padają tylko w rozmowie.
import Foundation

public struct EngineCommands: Sendable {
  public enum Reply: Equatable, Sendable {
    case ok
    /// Kod z §2 (`unknown-id`, `not-resendable`, `no-client`…) albo `unavailable`, gdy polecenie nie odpowiedziało.
    case failed(String)
    /// Odmowa z gotowym zdaniem silnika (`note`).
    case refused(String)
  }

  public enum Origin: String, Sendable { case owl, menu, look, voice }

  public typealias Runner = @Sendable (_ tool: String, _ args: [String], _ stdin: Data?) -> Data?

  /// Start superagenta to środowisko powłoki i dwa kroki po najwyżej 20 s, razem do 60 s (SAY_MS w usłudze).
  public static let timeout: TimeInterval = 75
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

  /// Wymiana z osobą; nil = silnik odmówił albo nie odpowiedział. `read` gasi „nieprzeczytane”.
  public func thread(_ slug: String, read: Bool, done: @escaping (EngineThread?) -> Void) {
    guard EngineState.safeId(slug) else { return done(nil) }
    raw(["app", "thread", slug] + (read ? ["--read"] : [])) { done(EngineThread.decode($0)) }
  }

  /// Słowa do superagenta z adresatem; `re` = prośba o szkic odpowiedzi na to pytanie. `done` dostaje też identyfikator,
  /// pod którym wróci wysłane pytanie, i zdanie, dlaczego superagent otworzył okno zamiast ruszyć w tle.
  public func say(_ text: String, to slug: String, re: String? = nil, done: @escaping (SuperagentSay, _ id: String?, _ why: String?) -> Void) {
    guard EngineState.safeId(slug) else { return done(.refusal("unknown-person"), nil, nil) }
    raw(["app", "say", "--from", "person", "--to", slug] + (re.map { ["--re", $0] } ?? []), stdin: Data(text.utf8)) {
      done(Self.said($0), Self.id($0), EngineState.line(Self.object($0)?["why"], 200))
    }
  }

  /// Odpowiedź człowieka na pytanie osoby: wychodzi od razu i bez zmian.
  public func answer(_ id: String, _ text: String, done: @escaping (Reply) -> Void) {
    raw(["app", "answer", id], stdin: Data(text.utf8)) { done(Self.reply($0)) }
  }

  /// Ta aplikacja pokazuje karty, dopóki żyje proces `pid`; 0 = już ich nie pokazuje.
  public func cards(_ pid: Int32, done: @escaping (Reply) -> Void) { call(["app", "cards", String(pid)], done: done) }

  /// Klik na karcie. `sum` = to, co na niej stało: gdy propozycja zdążyła się zmienić, silnik odmawia (`changed`).
  public func card(_ click: CardClick, _ id: String, _ sum: String, done: @escaping (Reply) -> Void) {
    guard EngineState.safeId(id), EngineState.safeId(sum) else { return done(.failed("unknown-id")) }
    switch click {
    case .allow: call(["app", "allow", id, sum], done: done)
    case .later: call(["app", "later", id, sum], done: done)
    case let .passed(end): call(["app", "passed", id, sum, end.rawValue], done: done)
    }
  }

  public enum CardClick: Equatable, Sendable {
    case allow, later
    /// Polecenie weszło do sesji tego rodzaju albo tej sesji już nie ma.
    case passed(PassEnd)
  }

  public enum PassEnd: String, Sendable { case claude, codex, gone }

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
    guard let o = object(out) else { return .failed("unavailable") }
    if o["ok"] as? Bool == true { return .ok }
    if let n = EngineState.line(o["note"], 200) { return .refused(n) }
    return .failed(o["error"] as? String ?? "unavailable")
  }

  static func said(_ out: Data?) -> SuperagentSay {
    if case let .failed(code) = reply(out) { return .refusal(code) }
    // `background` = superagent ruszył bez okna: jego zdanie wraca tak samo jak z działającej rozmowy.
    if ["running", "background"].contains(object(out)?["to"] as? String), let id = id(out) { return .running(id: id) }
    return .new
  }

  private static func object(_ out: Data?) -> [String: Any]? {
    out.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
  }

  private static func id(_ out: Data?) -> String? {
    (object(out)?["id"] as? String).flatMap { EngineState.safeId($0) ? $0 : nil }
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
