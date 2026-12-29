// Polecenie, na które człowiek kliknął „Allow” (WP-KARTA-PYTANIA §3), w drodze do sesji. Czysty automat z zegarem
// wołającego (ms); wysyła `Engine/PersonCards.swift` przez `POST /api/terminal/send`.
//
//   · raz naraz, najstarsze pierwsze; odmowa przejściowa (sesja pracuje, szkic w jej polu, limit) → od nowa po 5 s,
//     bez zdania o błędzie, a zajęta sesja nie wstrzymuje pozostałych;
//   · tekst, który mógł już wejść, nie idzie drugi raz. Znak stawiamy przed wysyłką i trzyma go też plik ustawień, więc
//     po zamknięciu aplikacji w połowie wysyłki mówimy, żeby tam zajrzeć, zamiast pisać od nowa;
//   · „Stop” kliknięty, gdy tekst jest w drodze, już go nie zatrzyma: silnik i tak dostaje wynik, a człowiek jedno zdanie;
//   · sesji nie ma na liście → silnik dostaje `gone`. Znika z niej także na chwilę, więc liczy się nieobecność przez 10 s;
//   · bez listy sesji (usługa nie odpowiada) nic nie wiemy, więc czekamy.
import Foundation

public struct PassDelivery: Equatable, Sendable {
  public static let retryMs = 5_000
  public static let goneMs = 10_000
  /// Usługa nie zna terminala tej sesji: po restarcie aplikacji albo Obsidiana zna go dopiero po chwili.
  public static let unreadyMs = 30_000
  public static let path = "/api/terminal/send"
  /// Usługa pisze do terminala i sprawdza ekran, zanim odpowie.
  public static let timeoutMs = 30_000

  /// Gdzie jest sesja docelowa.
  public enum Place: Equatable, Sendable {
    /// Listy sesji teraz nie ma.
    case unknown
    case gone
    /// `id` = pełny numer sesji, `title` = nazwa z listy.
    case open(id: String, codex: Bool, title: String)
  }

  public enum Reply: Equatable, Sendable {
    case sent
    /// Tekst stoi w polu tej sesji, bez Entera.
    case typed
    case again(ms: Int)
    /// Do tej sesji nie da się pisać i czekanie tego nie zmieni.
    case never
    /// Dziś nie da się tam pisać, ale to bywa chwilowe. Zapada przed wpisaniem tekstu.
    case unready
    /// Usługa mogła przyjąć żądanie, a wyniku nie ma: tekst mógł wejść.
    case lost
  }

  public enum Effect: Equatable, Sendable {
    case send(key: String, session: String, text: String)
    case passed(key: String, EngineCommands.PassEnd)
    case say(String, session: String?)
  }

  /// Co wiadomo o czekającym poleceniu.
  public enum Wait: Equatable, Sendable { case busy, never }

  /// Klucze, których tekst mógł już wejść.
  public private(set) var marked: Set<String>
  public private(set) var waits: [String: Wait] = [:]
  private var next: [String: Int] = [:]
  private var absent: [String: Int] = [:]
  /// Koniec, którego silnik jeszcze nie potwierdził.
  private var ends: [String: EngineCommands.PassEnd] = [:]
  /// Zamknięte u silnika, a w ostatnim odczycie jego stanu jeszcze widoczne.
  private var done: Set<String> = []
  private var sending: String?
  /// „Stop” albo „Not now”: tekst już nie wyrusza.
  private var stopped: Set<String> = []
  /// Meldunki w drodze do silnika.
  private var telling: Set<String> = []

  public init(marked: Set<String> = []) { self.marked = marked }

  /// `all` = propozycje `pass`, najstarsze pierwsze; do sesji idą tylko te po „Allow”.
  public mutating func tick(_ all: [EngineState.Proposal], now: Int, place: (String) -> Place) -> [Effect] {
    let live = Set(all.map(\.key)), allowed = Set(all.filter { $0.state == .allowed }.map(\.key))
    waits = waits.filter { allowed.contains($0.key) }
    ends = ends.filter { live.contains($0.key) || telling.contains($0.key) || stopped.contains($0.key) }
    next = next.filter { allowed.contains($0.key) || ends[$0.key] != nil }
    absent = absent.filter { live.contains($0.key) }
    stopped = stopped.filter { live.contains($0) || $0 == sending || ends[$0] != nil }
    done.formIntersection(live)
    marked = marked.filter { allowed.contains($0) || $0 == sending || telling.contains($0) }
    var out: [Effect] = []
    // Karty już nie ma, a silnik nie potwierdził jeszcze końca.
    for (k, e) in ends.sorted(by: { $0.key < $1.key }) where !live.contains(k) && !telling.contains(k) && now >= next[k] ?? .min { out.append(tell(k, e)) }
    for p in all {
      let k = p.key
      guard k != sending, !telling.contains(k), !done.contains(k), now >= next[k] ?? .min, let to = p.to else { continue }
      if let e = ends[k] {
        out.append(tell(k, e))
        continue
      }
      switch place(to) {
      case .unknown:
        absent[k] = nil
      case .gone:
        let since = absent[k] ?? now
        absent[k] = since
        guard now - since >= Self.goneMs else { continue }
        out.append(tell(k, .gone))
        if p.state == .allowed { out.append(.say(Self.closed, session: nil)) }
      case let .open(id, codex, title):
        absent[k] = nil
        guard p.state == .allowed, waits[k] != .never || next[k] != nil, !stopped.contains(k) else { continue }
        if marked.contains(k) {
          out += [tell(k, codex ? .codex : .claude), .say(Self.maybe(title), session: to)]
        } else if sending == nil {
          sending = k
          marked.insert(k)
          out.append(.send(key: k, session: id, text: Self.text(p)))
        }
      }
    }
    return out
  }

  public mutating func replied(_ key: String, _ r: Reply, codex: Bool, title: String, session: String, now: Int) -> [Effect] {
    guard sending == key else { return [] }
    sending = nil
    let end: EngineCommands.PassEnd = codex ? .codex : .claude, late = stopped.contains(key)
    switch r {
    case .sent: return [tell(key, end)] + (late ? [.say(Self.already(title), session: session)] : [])
    case .typed: return [tell(key, end), .say(late ? Self.unsent(title) : Self.enter(title), session: session)]
    case .lost: return [tell(key, end), .say(Self.maybe(title), session: session)]
    case .never:
      marked.remove(key)
      waits[key] = .never
      next[key] = nil
      return []
    case .unready:
      marked.remove(key)
      waits[key] = .never
      next[key] = now + Self.unreadyMs
      return []
    case let .again(ms):
      marked.remove(key)
      waits[key] = .busy
      next[key] = now + max(Self.retryMs, ms)
      return []
    }
  }

  /// Klik „Stop” albo „Not now” (`on`), a gdy silnik go nie przyjął, odwołanie.
  public mutating func stop(_ key: String, _ on: Bool = true) { if on { stopped.insert(key) } else { stopped.remove(key) } }

  /// Odpowiedź silnika na `app passed`; bez niej meldunek idzie od nowa, tekst nigdy.
  public mutating func told(_ key: String, ok: Bool, now: Int) {
    telling.remove(key)
    if ok { ends[key] = nil; done.insert(key) } else { next[key] = now + Self.retryMs }
  }

  private mutating func tell(_ key: String, _ e: EngineCommands.PassEnd) -> Effect {
    ends[key] = e
    telling.insert(key)
    return .passed(key: key, e)
  }

  static func text(_ p: EngineState.Proposal) -> String { [p.text, p.tail ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n") }

  // MARK: usługa

  /// `line` przyjmuje jeden wiersz do 1000 znaków, a dopisek silnika stoi po pustym wierszu; bramki obu trybów są te same.
  public static func body(session: String, text: String) -> Data {
    (try? JSONSerialization.data(withJSONObject: ["id": session, "text": text, "mode": "commander"], options: [.sortedKeys])) ?? Data()
  }

  /// Powody, które nie miną same.
  static let lasting: Set<String> = ["unsupported", "terminal-app-disabled", "bad-text", "host-bad-text", "too-long",
                                     "multiline-unsupported", "tcc", "no-tab", "osascript", "agent-caller"]
  /// Usługa nie zna (jeszcze) terminala albo sesji.
  static let early: Set<String> = ["unsupported-terminal", "no-session"]
  /// Terminal zniknął albo zawiódł w trakcie wpisywania.
  static let unsure: Set<String> = ["host-cancelled", "host-write-failed", "host-gone", "error"]

  public static func reply(_ r: LocalHTTPResult) -> Reply {
    guard case let .response(status, body) = r else {
      // Zerwanie po przyjęciu żądania wygląda jak każdy inny błąd, więc od nowa idzie tylko odmowa połączenia.
      if case .failed(_, refused: true) = r { return .again(ms: 0) }
      return .lost
    }
    let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    // Zaraz po starcie usługa nie zna jeszcze żywej sesji: o zamknięciu mówi dopiero lista (`tick`).
    if status == 404 { return .again(ms: 0) }
    // Usługa nie zdążyła sprawdzić, kto pyta: nic nie wpisała.
    if status == 403, o?["error"] as? String == "peer-unknown" { return .again(ms: 0) }
    if (400..<500).contains(status) || status == 501 { return .never }
    guard status == 200, let outcome = o?["outcome"] as? String else { return .lost }
    switch outcome {
    case "sent": return .sent
    case "typed-not-submitted": return .typed
    default:
      let reason = o?["reason"] as? String ?? ""
      if o?["uncertain"] as? Bool == true || unsure.contains(reason) { return .lost }
      if early.contains(reason) { return .unready }
      return lasting.contains(reason) ? .never : .again(ms: o?["retryAfterMs"] as? Int ?? 0)
    }
  }

  // MARK: zdania

  public static let closed = "That conversation is closed."
  static func enter(_ title: String) -> String { "Press Enter in “\(title)” to send it." }
  static func already(_ title: String) -> String { "Too late to stop. It's already in “\(title)”." }
  static func unsent(_ title: String) -> String { "Too late to stop. It's typed into “\(title)”, not sent." }
  static func maybe(_ title: String) -> String { "Look into “\(title)”. It may be there already." }
}
