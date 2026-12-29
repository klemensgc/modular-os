// Stan silnika z `app.json` (WP-3.0 §2): jedyny plik, który aplikacja czyta od silnika. Tu czysta logika: dekoder
// i reguła świeżości. Tekst od innych osób to zawsze dane: jedna linia, bez znaków sterujących. Nieznane pola, rodzaje
// i stany są pomijane. Plik na dysku obserwuje `EngineWatch`, wiersze przy wcięciu liczy `EngineRows`.
import Foundation

public struct EngineState: Equatable, Sendable {
  public struct Person: Equatable, Sendable {
    public var slug: String
    public var name: String
    public var device: String?
    /// Wspólny komputer pod własną nazwą, nigdy osoba: nie wiadomo, kto przy nim pisze.
    public var computer = false

    /// „Ann Lee · Ann's MacBook”: kto i na którym Macu.
    public var full: String { computer ? "\(name) · shared computer" : device.map { "\(name) · \($0)" } ?? name }

    /// „Ann” z „Ann Lee”; komputer ma tylko całą nazwę.
    public var first: String { computer ? name : name.split(separator: " ").first.map(String.init) ?? name }
  }

  /// Pytanie, odpowiedź albo plik: czekające na człowieka (`waiting`) albo wysłane przez niego (`sent`).
  public struct Item: Equatable, Sendable, Identifiable {
    /// `computer` = nowy wspólny komputer prosi o zgodę na pisanie (w pliku to `file` z `computer: true`).
    public enum Kind: String, Sendable { case question, answer, file, computer }
    public enum Stage: String, Sendable {
      case waiting, later, opened, approved, delivered, answered, closed, undelivered, withdrawn
    }
    /// Dlaczego rzecz jeszcze nie doszła (`hold`); `box` = czeka zaklejona w skrzynce zespołu, `old` = tamten modularOS jest za stary.
    public enum Hold: String, Sendable { case offline, silent, accept, busy, box, old, own = "self" }
    public var id: String
    public var kind: Kind
    public var person: Person
    public var text: String
    public var at: Date?
    public var stage: Stage
    public var canResend = false
    /// Odpowiedź wysłana bez czytania (zaufana osoba).
    public var auto = false
    /// Odpowiedź (albo to, że pytanie zamknięto) już stoi w rozmowie, która pytała.
    public var told = false
    /// Tylko przy `approved` i `undelivered`; nil = nie wiadomo (także wartość, której aplikacja nie zna).
    public var hold: Hold?
    /// `hold` zdaniem silnika, bez kropki na końcu.
    public var why: String?
    /// Powód wycofania jednym zdaniem silnika, bez kropki na końcu; tylko przy `withdrawn`.
    public var note: String?
    /// Tamta osoba skończyła z pytaniem: odpowiedziała albo zamknęła je bez odpowiedzi.
    public var settled: Bool { stage == .answered || stage == .closed }
  }

  /// Osoba, która wróciła do sieci, i rzeczy, których wcześniej nie dostała.
  public struct Back: Equatable, Sendable {
    public var person: Person
    public var ids: [String]
  }

  public struct Superagent: Equatable, Sendable {
    public var open = false
    public var client: String?
    public var session: String?
    /// Gdzie otwiera się nowa rozmowa (K0-132); nil = człowiek jeszcze nie wybrał albo starszy silnik.
    public var place: TourPlace?
    /// Miejsca, które ten Mac ma; puste = starszy silnik, wtedy nie ma o co pytać.
    public var places: [TourPlace] = []
    public var hasBothPlaces: Bool { Set(places) == Set(TourPlace.allCases) }
    public var asksWhere: Bool { hasBothPlaces && place == nil }
    /// Claude Code jest tu tylko w aplikacji Claude: Terminal nie zna polecenia, więc baza nie zbuduje się w tle.
    public var onlyClaudeApp: Bool { places == [.claude] }
  }

  /// Baza wiedzy budowana w tle (K0-134).
  public struct Build: Equatable, Sendable {
    public enum Stage: String, Sendable { case idle, building, ready, needs }
    public var state: Stage
    public var done = 0
    public var total = 0
    /// Tylko przy `needs`; powód, którego aplikacja nie zna, to `failed`.
    public var need: TourNeed?
  }

  public struct Said: Equatable, Sendable {
    public var id: String
    public var text: String
    public var at: Date?
  }

  /// Osoba z wymianą z ostatniej doby (WP-ROZMOWA §3).
  public struct Recent: Equatable, Sendable {
    public var person: Person
    public var at: Date?
    public var online: Bool
    /// Jej odpowiedzi człowiek jeszcze nie widział.
    public var unread: Bool
  }

  /// Propozycja superagenta do kliknięcia na karcie (WP-KARTA-PYTANIA §2).
  public struct Proposal: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case answer, pass, admit, stuck }
    public enum State: String, Sendable { case ready, allowed }
    public var id: String
    public var kind: Kind
    /// Skrót tego, co stoi na karcie; idzie z każdym kliknięciem.
    public var sum: String
    public var person: Person
    public var at: Date?
    /// Wielowierszowe, tak jak przyszły; na ekran wchodzą przez `PersonCardFace.visible`.
    public var question = ""
    public var text = ""
    public var tail: String?
    /// Rzecz jest plikiem, nie pytaniem.
    public var file: String?
    public var files: [String] = []
    /// Numer sesji docelowej (`pass`).
    public var to: String?
    public var state = State.ready
    public var why: String?
    /// Ta sama treść = ten sam klucz.
    public var key: String { "\(id) \(sum)" }
  }

  public struct Update: Equatable, Sendable {
    public var version: String
    public var state: String
  }

  public var engine: String
  public var at: Date
  /// `ok` · `no-tailscale` · `signed-out` · `needs-approval`; puste = silnik tego nie mówi.
  public var network: String
  /// Tailscale działa, a w sieci nie ma Maca innego konta. Fałsz także wtedy, gdy silnik tego nie mówi.
  public var alone = false
  /// `alert` · `banner` · `none`; nil = brak helpera albo zgody.
  public var alertStyle: String?
  public var superagent = Superagent()
  public var waiting: [Item] = []
  public var sent: [Item] = []
  public var back: [Back] = []
  /// Najnowsze najpierw; nil = starszy silnik bez rozmów z osobami.
  public var recent: [Recent]?
  /// Silnik wie, że aplikacja umie pokazać karty; nil = starszy silnik, który o kartach nie wie.
  public var cards: Bool?
  /// Najstarsze najpierw; nil = pytania stoją jak dawniej wierszami.
  public var proposals: [Proposal]?
  /// Identyfikatory („ann-lee”); dla człowieka `trustedNames`.
  public var trusted: [String] = []
  /// Identyfikatory wspólnych komputerów, które zna silnik.
  public var computers: Set<String> = []
  public var said: Said?
  public var people = 0
  public var nodes = 0
  /// nil = starszy silnik albo stan, którego aplikacja nie zna.
  public var build: Build?
  public var update: Update?

  /// Nazwa zaufanej osoby z rzeczy, które silnik właśnie o niej mówi, a bez nich z identyfikatora: „ann-lee” → „Ann Lee”.
  public var trustedNames: [String] {
    let known = (waiting + sent).map(\.person) + back.map(\.person)
    return trusted.map { slug in
      known.first { $0.slug == slug }?.name ?? slug.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
  }

  public static let version = 1

  public enum Decoded: Equatable, Sendable {
    case state(EngineState)
    /// `v` nowsze niż zna aplikacja.
    case newer
  }

  /// nil = to nie jest plik silnika.
  public static func decode(_ data: Data) -> Decoded? {
    guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let v = o["v"] as? Int else { return nil }
    if v > version { return .newer }
    guard v == version, let engine = line(o["engine"], 32), let at = date(o["at"]) else { return nil }
    var s = EngineState(engine: engine, at: at, network: line(o["network"], 32) ?? "")
    s.alone = s.network == "ok" && o["alone"] as? Bool == true
    s.alertStyle = line(o["alertStyle"], 16)
    if let a = o["superagent"] as? [String: Any] {
      s.superagent = Superagent(open: a["open"] as? Bool ?? false, client: line(a["client"], 16), session: line(a["session"], 80),
                                place: (a["where"] as? String).flatMap(TourPlace.init),
                                places: (a["apps"] as? [Any] ?? []).compactMap { ($0 as? String).flatMap(TourPlace.init) })
    }
    let shared = { (k: String) in (o[k] as? [[String: Any]] ?? []).filter { $0["computer"] as? Bool == true } }
    let computers = Set((shared("team") + shared("waiting").compactMap { $0["from"] as? [String: Any] }).compactMap { line($0["slug"], 80) })
    s.computers = computers
    let person = { (p: [String: Any]) in Self.person(p, computers) }
    s.waiting = items(o["waiting"], who: person, "from", stages: [.waiting, .later, .opened])
    s.sent = items(o["sent"], who: person, "to", stages: [.approved, .delivered, .opened, .answered, .closed, .undelivered, .withdrawn])
    s.back = (o["back"] as? [[String: Any]] ?? []).compactMap { b in
      let ids = (b["ids"] as? [String] ?? []).filter(safeId)
      guard let p = person(b), !ids.isEmpty else { return nil }
      return Back(person: p, ids: ids)
    }
    s.recent = (o["recent"] as? [[String: Any]])?.compactMap { r in
      person(r).map { Recent(person: $0, at: date(r["at"]), online: r["online"] as? Bool ?? false, unread: r["unread"] as? Bool ?? false) }
    }
    s.cards = o["cards"] as? Bool
    s.proposals = (o["proposals"] as? [Any])?.compactMap { ($0 as? [String: Any]).flatMap { proposal($0, who: person) } }
    s.trusted = (o["trusted"] as? [Any] ?? []).compactMap { line($0, 80) }
    if let t = o["said"] as? [String: Any], let id = t["id"] as? String, let text = line(t["text"], textMax) {
      s.said = Said(id: id, text: text, at: date(t["at"]))
    }
    s.people = o["people"] as? Int ?? 0
    let base = o["base"] as? [String: Any]
    s.nodes = base?["nodes"] as? Int ?? 0
    if let b = base?["build"] as? [String: Any], let stage = (b["state"] as? String).flatMap(Build.Stage.init) {
      s.build = Build(state: stage, done: max(0, b["done"] as? Int ?? 0), total: max(0, b["total"] as? Int ?? 0),
                      need: stage == .needs ? (b["need"] as? String).flatMap(TourNeed.init) ?? .failed : nil)
    }
    if let u = o["update"] as? [String: Any], let version = line(u["version"], 32), let state = line(u["state"], 16) {
      s.update = Update(version: version, state: state)
    }
    return .state(s)
  }

  static let textMax = 200

  /// Identyfikator trafia do polecenia silnika jako argument, więc nigdy nie zaczyna się od `-`.
  public static func safeId(_ s: String) -> Bool { s.range(of: "^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil }

  private static func items(_ raw: Any?, who person: ([String: Any]) -> Person?, _ who: String, stages: Set<Item.Stage>) -> [Item] {
    (raw as? [[String: Any]] ?? []).compactMap { o in
      guard let id = o["id"] as? String, safeId(id), let kind = kind(o),
            let stage = (o["state"] as? String).flatMap(Item.Stage.init), stages.contains(stage),
            let p = (o[who] as? [String: Any]).flatMap(person) else { return nil }
      var i = Item(id: id, kind: kind, person: p, text: line(o["text"], textMax) ?? "", at: date(o["at"]), stage: stage,
                   canResend: o["canResend"] as? Bool ?? false, auto: o["auto"] as? Bool ?? false, told: o["told"] as? Bool ?? false)
      if stage == .approved || stage == .undelivered { (i.hold, i.why) = ((o["hold"] as? String).flatMap(Item.Hold.init), sentence(o["why"])) }
      if stage == .withdrawn { i.note = sentence(o["note"]) }
      return i
    }
  }

  /// nil = wpis, którego karta nie pokazałaby w całości: bez osoby, treści albo celu nie ma na co się zgodzić.
  private static func proposal(_ o: [String: Any], who person: ([String: Any]) -> Person?) -> Proposal? {
    guard let id = o["id"] as? String, safeId(id), let sum = o["sum"] as? String, safeId(sum),
          let kind = (o["kind"] as? String).flatMap(Proposal.Kind.init), let p = (o["from"] as? [String: Any]).flatMap(person) else { return nil }
    var r = Proposal(id: id, kind: kind, sum: sum, person: p, at: date(o["at"]))
    let block = { (k: String) in (o[k] as? String ?? "").replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
    r.question = block("question")
    r.text = block("text")
    r.tail = block("tail").isEmpty ? nil : block("tail")
    r.file = line(o["file"], 200)
    r.files = (o["files"] as? [Any] ?? []).compactMap { line($0, 200) }
    r.to = (o["to"] as? String).flatMap { safeId($0) ? $0 : nil }
    r.why = line(o["why"], textMax)
    if let s = o["state"] as? String { guard let s = Proposal.State(rawValue: s) else { return nil }; r.state = s }
    if kind == .answer || kind == .pass, r.text.isEmpty { return nil }
    if kind == .pass, r.to == nil { return nil }
    return r
  }

  static func person(_ o: [String: Any], _ computers: Set<String> = []) -> Person? {
    guard let slug = line(o["slug"], 80), let name = line(o["name"], 40) else { return nil }
    return Person(slug: slug, name: name, device: line(o["device"], 60), computer: o["computer"] as? Bool == true || computers.contains(slug))
  }

  static func kind(_ o: [String: Any]) -> Item.Kind? {
    let k = (o["kind"] as? String).flatMap(Item.Kind.init)
    return k == .file && o["computer"] as? Bool == true ? .computer : k
  }

  /// Zdanie silnika bez kropki na końcu.
  static func sentence(_ raw: Any?) -> String? {
    line(raw, textMax).map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
  }

  /// Jedna linia tekstu do `max` znaków; nil = brak albo pusty.
  static func line(_ raw: Any?, _ max: Int) -> String? {
    guard let s = raw as? String else { return nil }
    let c = MultiplayerPane.clean(s).trimmingCharacters(in: .whitespaces)
    return c.isEmpty ? nil : (c.count <= max ? c : String(c.prefix(max - 1)) + "…")
  }

  static func date(_ raw: Any?) -> Date? {
    guard let s = raw as? String else { return nil }
    return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(s)) ?? (try? Date.ISO8601FormatStyle().parse(s))
  }
}

public enum EngineStatus: Equatable, Sendable {
  /// Brak katalogu, pliku albo zły JSON: silnika nie ma.
  case absent
  /// Plik jest stary, a to dopiero pierwszy taki odczyt: silnik mógł jeszcze nie ruszyć.
  case checking
  case running(EngineState)
  /// Silnik jest, ale nie działa.
  case stopped
  /// Silnik nowszy niż aplikacja: „Update the app”.
  case newer
}

/// Kolejne odczyty pliku → stan silnika. `at` starsze niż 90 s w dwóch odczytach odległych o ≥ 30 s = nie działa;
/// jeden taki odczyt to za mało, bo świeżo wybudzony Mac ma przez chwilę stary plik.
public struct EngineReader: Sendable {
  public static let staleAfter: TimeInterval = 90
  public static let confirmAfter: TimeInterval = 30

  public private(set) var status = EngineStatus.absent
  private var staleSince: Date?

  public init() {}

  @discardableResult
  public mutating func read(_ data: Data?, now: Date) -> EngineStatus {
    switch data.flatMap(EngineState.decode) {
    case nil:
      staleSince = nil
      status = .absent
    case .newer?:
      staleSince = nil
      status = .newer
    case let .state(s)? where Self.fresh(s, now: now):
      staleSince = nil
      status = .running(s)
    case let .state(s)?:
      let since = staleSince ?? now
      staleSince = since
      if abs(now.timeIntervalSince(since)) >= Self.confirmAfter {
        status = .stopped
      } else if case .running = status {
        status = .running(s)
      } else if status != .stopped {
        status = .checking
      }
    }
    return status
  }

  public var state: EngineState? { if case let .running(s) = status { return s }; return nil }

  /// Polecenia silnika wolno wołać tylko przy świeżym pliku.
  public func callable(now: Date) -> Bool { state.map { Self.fresh($0, now: now) } ?? false }

  /// Data z przyszłości (przestawiony zegar) też nie jest świeża, bo inaczej nigdy by się nie zestarzała.
  static func fresh(_ s: EngineState, now: Date) -> Bool { abs(now.timeIntervalSince(s.at)) <= staleAfter }
}
