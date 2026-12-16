import Foundation

// Odpowiadający (WP-SUPERAGENT-CC §6): ukryty `claude -p` tylko do odczytu, nowy na każde pytanie, rusza po kliknięciu
// „Let my agent answer” albo po „Always for Nora”. Odpowiedź czeka na „Send” (chyba że osoba ma „Send without asking”);
// gdy agent nie wie (`needs-owner`), zostaje pole „Answer yourself…”. Werdyktów, propozycji sesji i pytań agenta do
// swojej osoby już nie ma (§7). Ten plik: kroki agenta, wywołania tras i zdania stanu (Nora pyta, Sam odpowiada).

/// Kroki agenta, który odpowiada (`GET inbox/{id}/agent-log?after=N`, tylko aplikacja; WP-MP6 §3.6): linie od
/// usługi (`Read …`, `Search … in …`), bez treści plików. Najwyżej 200 ostatnich, tylko w pamięci usługi.
public struct MPAgentLog: Decodable, Equatable, Sendable {
  public struct Line: Decodable, Equatable, Sendable {
    public var n: Int
    public var at: Double
    public var text: String
    public init(n: Int, at: Double, text: String) { self.n = n; self.at = at; self.text = text }
  }
  public var lines: [Line]
  public var next: Int
  public var done: Bool
  public init(lines: [Line], next: Int, done: Bool) { self.lines = lines; self.next = next; self.done = done }

  enum CodingKeys: String, CodingKey { case lines, next, done }
  public init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    lines = (try? c.decode([Line].self, forKey: .lines)) ?? []
    next = (try? c.decode(Int.self, forKey: .next)) ?? 0
    done = (try? c.decode(Bool.self, forKey: .done)) ?? true
  }
}

extension MultiplayerDecode {
  public static func agentLog(_ d: Data) throws -> MPAgentLog { try JSONDecoder().decode(MPAgentLog.self, from: d) }
}

extension MultiplayerClient {
  /// Zgoda na agenta, który odpowiada (`always`: także „Always allow” dla tej osoby). Tylko z procesu aplikacji.
  public func allowSuperagent(id: String, contentHash: String, always: Bool, _ done: @escaping (MultiplayerCallResult) -> Void) {
    var b: [String: Any] = ["contentHash": contentHash, "executor": ["kind": "superagent"]]
    if always { b["always"] = true }
    call("POST", "inbox/\(id)/allow", b, done)
  }

  /// Wysyłka odpowiedzi trzymanej do przejrzenia (`answer-ready` → `answered`). Tylko z procesu aplikacji. `text` =
  /// szkic po `Edit` (usługa maskuje go jeszcze raz; mocny sekret = 409 `strong-secret`); nil = szkic agenta.
  public func sendHeld(id: String, text: String? = nil, _ done: @escaping (MultiplayerCallResult) -> Void) {
    sendHeld(id: id, text: text) { r, _ in done(r) }
  }

  /// To samo z ciałem odpowiedzi: 409 `reconfirm-required` niesie tekst człowieka po maskowaniu (`MultiplayerReconfirm`).
  public func sendHeld(id: String, text: String?, _ done: @escaping (MultiplayerCallResult, Data?) -> Void) {
    var b: [String: Any] = [:]
    if let text { b["text"] = text }
    callWithBody("POST", "inbox/\(id)/send", b, done)
  }

  /// Kroki agenta od numeru `after` (tylko aplikacja).
  public func agentLog(id: String, after: Int, _ done: @escaping (Result<MPAgentLog, MultiplayerCallError>) -> Void) {
    read("inbox/\(id)/agent-log?after=\(max(0, after))", MultiplayerDecode.agentLog, done)
  }

  /// „Answer yourself” (§10.2, W18): własny tekst człowieka zamiast szkicu odpowiadającego; jedyna trasa przy
  /// `needs-owner`. Drugi argument wyniku to ciało odpowiedzi (409 `reconfirm-required` niesie tekst po maskowaniu).
  public func answerSelf(id: String, text: String, confirm: String? = nil, _ done: @escaping (MultiplayerCallResult, Data?) -> Void) {
    var b: [String: Any] = ["text": text]
    if let confirm { b["confirm"] = confirm }
    callWithBody("POST", "inbox/\(id)/answer", b, done)
  }

  /// „Always allow” jednej osoby (włączenie tylko z aplikacji; wyłączenie od razu).
  public func setAlwaysAllow(peerId: String, on: Bool, _ done: @escaping (MultiplayerCallResult) -> Void) {
    call("POST", "peers/always-open", ["peerId": peerId, "on": on], done)
  }

  /// Przegląd odpowiedzi jednej osoby (`on: true` od razu; `on: false` = „Send without asking”, tylko z aplikacji).
  public func setHoldAnswers(peerId: String, on: Bool, _ done: @escaping (MultiplayerCallResult) -> Void) {
    call("POST", "peers/hold", ["peerId": peerId, "on": on], done)
  }
}

/// Zdania o agencie, który odpowiada: krótko, jak w czacie.
public enum MPSuperagentText {
  /// Dlaczego agent nie weźmie prośby (karta zamiast „Allow”).
  public static func unavailable(_ why: String?) -> String {
    switch why {
    case "no-agent", "no-claude": return "Your agent is unavailable. Check Claude Code in \(AgentCopy.settingsPath(.plugins, .multiplayer))."
    case "not-in-beta": return "Your agent can’t answer in this beta"
    // WP-MP6: pusty zakres odczytu (żadnej otwartej sesji, projektu tablicy ani świeżej sesji Claude Code).
    case "no-scope": return "Your agent has no folders to read yet. Open a session in a project first."
    default: return "Your agent can’t answer this"
    }
  }

  /// Stan po zgodzie (`stage` usługi) jednym zdaniem.
  public static func stage(_ s: MultiplayerInboxCard.Superagent?) -> String {
    switch s?.stage {
    case "queued"?: return "Your agent will answer in a moment"
    case "working"?: return "Your agent is looking"
    case "review"?: return "Your agent’s answer waits for you"
    case "needs-owner"?: return "Your agent doesn’t know"
    default: return "Your agent is answering"
    }
  }

  /// Po stronie pytającego: gdzie jest agent drugiej osoby (`agent.stage` z `outbox`).
  public static func remote(_ stage: String?, name: String) -> String? {
    switch stage {
    case "queued"?, "working"?: return "\(name)’s agent is looking"
    case "review"?, "needs-owner"?: return "\(name) is checking the answer"
    default: return nil
    }
  }

  /// Odmowa `send {text}`, gdy maskowanie zmieniło tekst człowieka (409 `reconfirm-required`): w polu stoi wersja
  /// po maskowaniu, druga wysyłka wysyła ją taką, jaka jest.
  public static let reconfirm = "Some of it was hidden · read it and send again"
  /// Odmowa `send {text}` z mocnym sekretem (409 `strong-secret`): nic nie wyszło.
  public static let strongSecret = "That looks like a key or password · nothing was sent"

  /// Powody końca, które daje agent (karta i wątek).
  public static func failed(_ reason: String?) -> String? {
    switch reason {
    case "secret-blocked"?: return "The answer looked like a secret · nothing went back"
    case "no-agent"?: return "Your agent couldn’t start"
    case "timeout"?: return "Your agent took too long"
    case "too-much-output"?: return "Your agent wrote too much"
    // 2.10.5: Claude Code tutaj nie przeszedł kontroli przed startem (albo przebieg powiedział to samo).
    case "agent-signed-out"?: return "Your agent couldn’t answer: Claude Code is signed out. Open Terminal, run claude and sign in."
    case "agent-claude-old"?: return "Your agent couldn’t answer: Claude Code is too old. Run claude update in Terminal."
    default: return nil
    }
  }
}
