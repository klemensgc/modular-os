// Prompt między Twoimi Makami: wiersz wysłanego zadania (`GET outbox`), karta zadania na Macu docelowym
// (`GET inbox/{id}`) i drobne przekształcenia tekstu, z których korzystają szkic, podgląd i karta sterowania.
import Foundation

/// Wiersz `GET /api/multiplayer/outbox` (pola, których używa ekran osoby).
public struct MultiplayerOutboxRow: Decodable, Equatable, Sendable {
  public struct To: Decodable, Equatable, Sendable {
    public var peerId: String
    public var displayName: String?
  }
  public struct Step: Decodable, Equatable, Sendable {
    public var label: String
    public var at: Double?
  }
  public struct Side: Decodable, Equatable, Sendable {
    public var label: String
    public var reason: String?
    /// Co mówi ostatnia nieudana próba o tamtym Macu (`offline` | `closed` | `repair` | `update`); nil = żadna albo
    /// starsza usługa.
    public var why: String?
    public init(label: String, reason: String? = nil, why: String? = nil) { self.label = label; self.reason = reason; self.why = why }
  }
  /// Dlaczego zadanie czeka (`{why, reason}`): niedoręczone (ostatnia próba, powód wstrzymania) albo zgoda tam i blokada
  /// wpisania w sesji drugiej strony (`why: null`, `reason` = nazwa blokady). nil = nic nie trzyma albo starsza usługa.
  public struct Wait: Decodable, Equatable, Sendable {
    public var why: String?
    public var reason: String?
    public init(why: String? = nil, reason: String? = nil) { self.why = why; self.reason = reason }
  }
  public var id: String
  public var to: To
  public var kind: String
  public var state: String
  public var ladder: [Step]
  public var side: Side?
  public var stop: String?
  public var createdAt: Double
  /// Kiedy pytanie skończyło się po tej stronie; nil = otwarte albo starsza usługa.
  public var endedAt: Double?
  /// Początek pytania (do 160 znaków); nil = starsza usługa.
  public var quoteHead: String?
  public var answerHead: String?
  /// `false`: wycofanie trzyma tylko proces usługi (503 `not-saved`); restart przed zapisem przywraca pytanie.
  public var cancelSaved: Bool?
  /// Prośba do agenta: rodzaj wykonawcy u odbiorcy (`codex-task` | `claude-session`), bez nazw.
  public var executor: String?
  /// Sesja, do której wraca odpowiedź (`returnTo`, nil = tylko ten ekran), jej nazwa z chwili podglądu i wynik
  /// doręczenia (`pending` | `delivered-to-agent` | `card-only`, powód w `deliveryNote`, chwila w `deliveryAt`).
  public var returnTo: String?
  public var returnName: String?
  public var delivery: String?
  public var deliveryNote: String?
  public var deliveryAt: Double?
  public var wait: Wait?
  /// Termin decyzji podany przez tamten Mac (24 h od bieżącego wydania, 10 min od starszego), póki zadanie czeka tam na
  /// osobę; nil = jeszcze nie podał albo starsza usługa.
  public var decideBy: Double?

  public init(id: String, to: To, kind: String = "ask-person", state: String, ladder: [Step] = [], side: Side? = nil,
              stop: String? = nil, createdAt: Double, endedAt: Double? = nil, quoteHead: String?, answerHead: String? = nil,
              cancelSaved: Bool? = nil, executor: String? = nil, returnTo: String? = nil, returnName: String? = nil,
              delivery: String? = nil, deliveryNote: String? = nil, deliveryAt: Double? = nil, wait: Wait? = nil,
              decideBy: Double? = nil) {
    self.wait = wait
    self.decideBy = decideBy
    self.executor = executor
    self.returnTo = returnTo
    self.returnName = returnName
    self.delivery = delivery
    self.deliveryNote = deliveryNote
    self.deliveryAt = deliveryAt
    self.id = id
    self.to = to
    self.kind = kind
    self.state = state
    self.ladder = ladder
    self.side = side
    self.stop = stop
    self.createdAt = createdAt
    self.endedAt = endedAt
    self.quoteHead = quoteHead
    self.answerHead = answerHead
    self.cancelSaved = cancelSaved
  }

  /// Chwila kroku drabiny (`Delivered`, `Seen`, `Answer`).
  public func at(_ label: String) -> Double? { ladder.first { $0.label == label }?.at ?? nil }

  public static let openStates: Set<String> = ["queued", "waiting-for-peer", "held", "delivered", "seen", "allowed", "working"]
  public var isOpen: Bool { Self.openStates.contains(state) }
}

/// Karta `GET /api/multiplayer/inbox/{id}` (pola, których używa karta sterowania).
public struct MultiplayerInboxCard: Decodable, Equatable, Sendable {
  public struct From: Decodable, Equatable, Sendable {
    public var displayName: String
    public var login: String
    public var verified: Bool
    public var keyWords: String?
  }
  public struct Answer: Decodable, Equatable, Sendable {
    public var text: String
    public var truncated: Bool
    public var masked: Int
  }
  /// Kto odpowiada na prośbę do agenta (po zgodzie): rodzaj, nazwa folderu projektu, tryb, nazwa sesji.
  public struct Executor: Decodable, Equatable, Sendable {
    public var kind: String
    public var project: String?
    public var mode: String?
    public var session: String?
    public init(kind: String, project: String? = nil, mode: String? = nil, session: String? = nil) {
      self.kind = kind; self.project = project; self.mode = mode; self.session = session
    }
  }
  public static let openStates: Set<String> = ["received", "answering"]

  public var id: String
  public var peerId: String?
  public var from: From
  public var kind: String
  public var quote: String
  public var state: String
  public var reason: String?
  public var answer: Answer?
  public var seenAt: Double?
  public var deliveredAt: Double
  /// Powód odmowy wpisany na tym Macu; nil = bez powodu albo starsza usługa.
  public var declineText: String?
  /// Kiedy prośba skończyła się tutaj (ms); nil = jeszcze otwarta albo starsza usługa.
  public var decidedAt: Double?
  /// Wykonawca prośby do agenta; nil = przed zgodą, pytanie do osoby albo starsza usługa.
  public var executor: Executor?
  /// Co dało zatrzymanie pracy agenta: `requested`, `confirmed`, `failed`; nil = nic nie zatrzymywano.
  public var stop: String?
  /// false = zatrzymanie działa, ale usługa go jeszcze nie zapisała.
  public var declineSaved: Bool?
  /// Kiedy druga osoba odebrała odpowiedź (ms); nil = jeszcze nie odebrała albo starsza usługa.
  public var answerReadAt: Double?
  /// Odpowiedź, której druga osoba nie dostanie (`key-changed`, `unsealed`); nil = nic nie wstrzymano.
  public var withheld: String?
  /// Blokada sesji, która nie przyjmuje jeszcze promptu (`{reason, since}`); nil = nic nie trzyma.
  public var wait: MPExecWait?

  public init(id: String, peerId: String?, from: From, kind: String = "own-prompt", quote: String,
              state: String, reason: String? = nil, answer: Answer? = nil,
              seenAt: Double? = nil, deliveredAt: Double = 0, declineText: String? = nil, decidedAt: Double? = nil,
              executor: Executor? = nil, stop: String? = nil, declineSaved: Bool? = nil, answerReadAt: Double? = nil,
              withheld: String? = nil) {
    self.id = id
    self.peerId = peerId
    self.from = from
    self.kind = kind
    self.quote = quote
    self.state = state
    self.reason = reason
    self.answer = answer
    self.seenAt = seenAt
    self.deliveredAt = deliveredAt
    self.declineText = declineText
    self.decidedAt = decidedAt
    self.executor = executor
    self.stop = stop
    self.declineSaved = declineSaved
    self.answerReadAt = answerReadAt
    self.withheld = withheld
  }

  public var isOpen: Bool { MultiplayerInboxCard.openStates.contains(state) }
}


/// Po zgodzie: blokada wejścia wybranej sesji, która trzyma prompt (nazwa z `BUSY_REASONS` usługi), i od kiedy.
public struct MPExecWait: Decodable, Equatable, Sendable {
  public var reason: String
  public var since: Double?
  public init(reason: String, since: Double? = nil) { self.reason = reason; self.since = since }

  /// Jak długo usługa próbuje wpisać prompt do zajętej sesji (`EXEC_WAIT_MS`).
  public static let tries = "It tries for 10 min."

  /// Dlaczego sesja jeszcze nie wzięła promptu, słowami człowieka.
  public static func why(_ reason: String) -> String {
    switch reason {
    case "draft": return "there’s unsent text in its prompt"
    case "screen-unknown": return "modularOS can’t read its terminal"
    case "busy", "not-idle": return "it’s working"
    case "pending": return "it’s waiting on a permission question"
    case "rate-limited": return "too many prompts in a row"
    default: return "its terminal isn’t ready"
    }
  }

  /// „Waiting for <session> · <why>”.
  public static func line(session: String, reason: String) -> String { "Waiting for \(session) · \(why(reason))" }
}

extension MultiplayerDecode {
  private struct OutboxBody: Decodable { var ok: Bool; var outbox: [MultiplayerOutboxRow] }
  private struct CardBody: Decodable { var ok: Bool; var card: MultiplayerInboxCard }

  public static func outbox(_ d: Data) throws -> [MultiplayerOutboxRow] { try JSONDecoder().decode(OutboxBody.self, from: d).outbox }
  public static func card(_ d: Data) throws -> MultiplayerInboxCard { try JSONDecoder().decode(CardBody.self, from: d).card }
}

extension MultiplayerClient {
  public func outbox(_ done: @escaping (Result<[MultiplayerOutboxRow], MultiplayerCallError>) -> Void) {
    read("outbox", MultiplayerDecode.outbox, done)
  }

  public func inboxCard(id: String, _ done: @escaping (Result<MultiplayerInboxCard, MultiplayerCallError>) -> Void) {
    read("inbox/\(id)", MultiplayerDecode.card, done)
  }
}

/// Fragment tekstu w polu (w znakach): wartość zamaskowana przez usługę.
public struct MPSpan: Equatable, Sendable {
  public var start: Int
  public var length: Int
  public init(start: Int, length: Int) { self.start = start; self.length = length }
}

public enum OwnFormat {
  /// Najkrótsza przerwa między pokazaniem tekstu po maskowaniu a drugą zgodą (ms).
  public static let reconfirmPauseMs: Double = 1_000

  /// `8:42`.
  public static func clock(_ ms: Double) -> String {
    let s = Int((ms / 1000).rounded(.up))
    return "\(s / 60):" + String(format: "%02d", s % 60)
  }

  /// Godzina wyniku (`14:07`).
  public static func hour(_ ms: Double?, zone: TimeZone) -> String? {
    guard let ms else { return nil }
    var c = Calendar(identifier: .gregorian)
    c.timeZone = zone
    let d = c.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: ms / 1000))
    return String(format: "%d:%02d", d.hour ?? 0, d.minute ?? 0)
  }



  /// Wartości zamaskowane przez usługę jako fragmenty wpisanego tekstu: tekst po maskowaniu dzieli się na znaczniki
  /// `[redacted:…]` i to, co zostało bez zmian; fragmenty między stałymi częściami to wartości ukryte. Gdy tekst po
  /// maskowaniu nie pasuje do wpisanego, wynik jest pusty (podkreśleń nie ma, linia `→` mówi dalej, co wyjdzie).
  public static func maskedSpans(original: String, masked: String) -> [MPSpan] {
    let o = Array(original), m = Array(masked)
    var literals: [[Character]] = [[]]
    var i = 0
    let open = Array("[redacted:")
    while i < m.count {
      if m[i] == "[", i + open.count <= m.count, Array(m[i..<(i + open.count)]) == open,
         let close = m[(i + open.count)...].firstIndex(of: "]") {
        literals.append([])
        i = close + 1
      } else {
        literals[literals.count - 1].append(m[i])
        i += 1
      }
    }
    guard literals.count > 1, o.starts(with: literals[0]) else { return [] }
    var p = literals[0].count
    var spans: [MPSpan] = []
    for k in 1..<literals.count {
      let lit = literals[k]
      let end: Int
      if k == literals.count - 1 {
        guard o.count - lit.count >= p, Array(o[(o.count - lit.count)...]) == lit else { return [] }
        end = o.count - lit.count
      } else if lit.isEmpty {
        // Dwa znaczniki obok siebie: jedna ukryta wartość.
        continue
      } else {
        guard let at = find(lit, in: o, from: p) else { return [] }
        end = at
      }
      if end > p { spans.append(MPSpan(start: p, length: end - p)) }
      p = end + lit.count
    }
    return spans
  }

  private static func find(_ needle: [Character], in hay: [Character], from: Int) -> Int? {
    guard !needle.isEmpty, hay.count >= needle.count else { return nil }
    var s = from
    while s + needle.count <= hay.count {
      if Array(hay[s..<(s + needle.count)]) == needle { return s }
      s += 1
    }
    return nil
  }
}
