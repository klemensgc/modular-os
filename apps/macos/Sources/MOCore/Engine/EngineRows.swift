// Ludzie przy wcięciu ze stanu silnika (WP-3.0 §3, §8): wiersze nad listą agentów i jedna głowa na końcu prawego
// skrzydła. Wiersz mówi, kto i co; klik otwiera rozmowę z osobą (WP-ROZMOWA). Silnik, który zna rozmowy (`recent`), ma tu
// tylko to, co czeka na człowieka, i to, co nie doszło; starszy dalej pokazuje też drogę wysłanych rzeczy.
import Foundation

public struct EngineRow: Equatable, Sendable, Identifiable {
  public var id: String
  /// „Ann Lee asks”, „Tom is back”, „To Tom”.
  public var title: String
  public var text: String
  public var hue: WidgetHue
  /// Rzecz, którą otwiera klik w wiersz.
  public var item: String
  /// Pytanie albo plik od osoby: klik idzie najpierw do działającej rozmowy superagenta, która już je wzięła.
  public var incoming = false
  /// „Send again”: co wysłać ponownie; puste = bez przycisku.
  public var resend: [String] = []
  /// Co chowa krzyżyk (`EngineRows.key`); puste = bez krzyżyka, bo pytanie do Ciebie czeka na załatwienie.
  public var keys: [String] = []
  /// Pełna osoba i urządzenie („Ann Lee · Ann's MacBook”).
  public var who = ""
  /// Osoba, z którą klik otwiera rozmowę; nil = starszy silnik, klik prowadzi do superagenta.
  public var slug: String?
  /// Podpowiedź: kto i na którym Macu, cały tekst (w wierszu bywa ucięty) i co zrobi klik.
  public var tip: String { [who, text, slug == nil ? "Open in your superagent" : ""].filter { !$0.isEmpty }.joined(separator: "\n") }
}

public enum EngineRows {
  /// Najwyżej tyle wierszy; reszta jako „+N” przy ostatnim.
  public static let shown = 3
  public static let sendAgain = "Send again"
  public static let sending = "sending…"

  /// Kolejność: czekają na Ciebie, wrócili, odpowiedziane bez Ciebie, odpowiedzi, zamknięte, niedostarczone, w drodze.
  /// `sending` = rzeczy kliknięte przed chwilą, `hidden` = klucze schowane krzyżykiem albo kliknięciem w odpowiedź,
  /// `own: false` = tylko to, co czeka na Ciebie. Odpowiedź i zamknięcie, które stoją już w rozmowie (`told`), nie mają tu wiersza.
  public static func rows(_ s: EngineState, sending: Set<String> = [], hidden: Set<String> = [], own shows: Bool = true) -> [EngineRow] {
    var s = visible(s, hidden: hidden, own: shows)
    guard s.recent == nil else {
      s.recent = nil
      s.sent.removeAll { $0.stage != .undelivered && $0.stage != .withdrawn }
      // Pytanie ma kartę (`PersonCardFace`), nie wiersz; plik i komputer dalej czekają tutaj.
      if s.proposals != nil { s.waiting.removeAll { $0.kind == .question } }
      let slugs = Dictionary((s.waiting + s.sent).map { ($0.id, $0.person.slug) }, uniquingKeysWith: { a, _ in a })
        .merging(s.back.map { ($0.ids[0], $0.person.slug) }, uniquingKeysWith: { a, _ in a })
      return rows(s, sending: sending).map { r in
        var r = r
        r.slug = slugs[r.item]
        return r
      }
    }
    let returned = Set(s.back.flatMap(\.ids))
    let own = s.sent.filter { !returned.contains($0.id) }
    let mine = own.filter { !answeredForYou($0) }
    let all = (s.waiting + s.sent).map(\.person)
    func outgoing(_ stage: EngineState.Item.Stage, only kinds: Set<EngineState.Item.Kind>? = nil) -> [EngineRow] {
      mine.filter { $0.stage == stage && kinds?.contains($0.kind) != false }.map {
        EngineRow(id: $0.id, title: "To \(label($0.person, among: all))", text: joined(fate($0), $0.text), hue: .dim, item: $0.id, keys: [key($0)], who: $0.person.full)
      }
    }
    return s.waiting.map { asks($0, among: all) }
      + s.back.map { back($0, sent: s.sent, sending: sending, among: all) }
      + automatic(own, among: all)
      + mine.filter { $0.stage == .answered }.map {
        EngineRow(id: $0.id, title: "\(label($0.person, among: all)) answered", text: $0.text, hue: .green, item: $0.id, keys: [key($0)], who: $0.person.full)
      }
      // Bez powodu: tamten Mac przysyła samo „closed”.
      + mine.filter { $0.stage == .closed }.map {
        EngineRow(id: $0.id, title: "\(label($0.person, among: all)) closed your question", text: $0.text, hue: .dim, item: $0.id, keys: [key($0)], who: $0.person.full)
      }
      + outgoing(.undelivered)
      + outgoing(.approved)
      + outgoing(.withdrawn)
      // Doręczona odpowiedź i plik są skończone; pytanie czeka na odpowiedź.
      + outgoing(.opened, only: [.question])
      + outgoing(.delivered, only: [.question])
  }

  /// Klucz schowania: rzecz i to, co o niej mówi wiersz. Schowane „w drodze” nie wraca, gdy rzecz dojdzie, ale odpowiedź
  /// albo niedoręczenie to nowa wiadomość.
  public static func key(_ i: EngineState.Item) -> String {
    switch i.stage {
    case .answered, .closed, .undelivered, .withdrawn: return "\(i.id):\(i.stage.rawValue)"
    default: return "\(i.id):sent"
    }
  }

  public static func key(back id: String) -> String { "\(id):back" }

  /// Stan bez rzeczy, których człowiek nie chce widzieć przy wcięciu. Czekające na niego zostają zawsze.
  static func visible(_ s: EngineState, hidden: Set<String>, own shows: Bool) -> EngineState {
    var s = s
    guard shows else { s.sent = []; s.back = []; return s }
    let gone = s.back.filter { b in b.ids.allSatisfy { hidden.contains(key(back: $0)) } }
    let quiet = Set(gone.flatMap(\.ids))
    s.back.removeAll { gone.contains($0) }
    s.sent.removeAll { quiet.contains($0.id) || hidden.contains(key($0)) && !s.back.flatMap(\.ids).contains($0.id) || $0.settled && $0.told }
    return s
  }

  /// Co się dzieje z wysłaną rzeczą. Niedoręczona mówi czasem przeszłym: silnik już jej nie ponawia, więc przyczyna
  /// jest z ostatniej próby.
  static func fate(_ i: EngineState.Item) -> String {
    let late = i.stage == .undelivered
    switch i.stage {
    case .withdrawn: return i.note ?? "not sent"
    case .approved, .undelivered:
      let why: String
      switch i.hold {
      case nil: return late ? "not delivered" : "on its way"
      case .accept: return late ? "not accepted" : "waiting to be accepted"
      case .box: return late ? "not picked up" : "waiting in your team's mailbox"
      case .offline: why = "\(i.person.first) \(late ? "was" : "is") offline"
      case .silent: why = "modularOS \(late ? "wasn't" : "isn't") answering there"
      case .busy: why = "too many open questions there"
      case .old: why = "\(i.person.first) needs \(late ? "a newer modularOS" : "modularOS 3.4.0")"
      case .own: why = late ? "you were offline" : "you're offline"
      }
      return (late ? "not delivered, " : "waiting, ") + why
    default: return i.stage.rawValue
    }
  }

  /// Osoba w tytule: samo imię (albo `full`, gdy wiersz mówi pełną nazwą). Inna osoba o tym imieniu dodaje nazwisko,
  /// a ta sama nazwa na innym Macu urządzenie. Liczą się wszystkie rzeczy ze stanu, także te bez wiersza, żeby tytuł nie
  /// zmieniał się, gdy jedna z nich dojdzie. Porównuje nazwy, nie identyfikatory: dwa Maki jednej osoby miewają różne,
  /// a dwoje imienników ten sam.
  static func label(_ p: EngineState.Person, among all: [EngineState.Person], full: Bool = false) -> String {
    let same = { (a: String, b: String) in a.caseInsensitiveCompare(b) == .orderedSame }
    let namesake = all.contains { same($0.first, p.first) && !same($0.name, p.name) }
    let name = full || namesake ? p.name : p.first
    guard let device = p.device, all.contains(where: { same($0.name, p.name) && $0.device != nil && $0.device != device }) else { return name }
    return "\(name) (\(short(device, of: p)))"
  }

  /// Nagłówek rozmowy i podpowiedź sowy: pełna nazwa, a przy kimś innym o tej samej z Makiem. Kto jest kim, mówi `slug`.
  public static func title(_ p: EngineState.Person, in s: EngineState) -> String {
    label(p, among: ((s.recent ?? []).map(\.person) + (s.waiting + s.sent).map(\.person)).filter { $0.slug != p.slug }, full: true)
  }

  /// „Ann's MacBook” → „MacBook”; długa nazwa traci środek, bo podobne Maki różni zwykle koniec.
  private static func short(_ device: String, of p: EngineState.Person) -> String {
    let own = ["'s ", "’s "].map { p.first + $0 }.first { device.lowercased().hasPrefix($0.lowercased()) }
    let d = String(device.dropFirst(own?.count ?? 0))
    return d.count <= 20 ? d : d.prefix(9) + "…" + d.suffix(10)
  }

  /// Lista nie rusza się pod kursorem: przy rozwiniętej karcie zostają te same rzeczy, nowe czekają do zwinięcia.
  public static func steady(_ rows: [EngineRow], held: Set<String>?) -> [EngineRow] {
    held.map { h in rows.filter { h.contains($0.id) } } ?? rows
  }

  /// Najwyżej tyle sów przy wcięciu.
  public static let owlsShown = 3

  /// Sowy przy wcięciu (K0-140): osoby, które na coś czekają, a po rozwinięciu (`expanded`) za nimi te z wymianą młodszą
  /// niż „Quiet after” (`quietMs`; nil = cała doba, którą zna silnik) albo z nieprzeczytaną odpowiedzią. `held` = kolejność z tego rozwinięcia: sowa nie
  /// ucieka spod kursora. nil = starszy silnik, który zna najwyżej jedną głowę (`mark`).
  public static func owls(_ s: EngineState, expanded: Bool, quietMs: Double?, held: [String] = [], now: Date) -> [MultiplayerBandAsk]? {
    guard let recent = s.recent else { return nil }
    let near = recent.filter { r in expanded && (r.unread || quietMs == nil || r.at.map { now.timeIntervalSince($0) * 1000 < quietMs! } == true) }
    var people: [EngineState.Person] = []
    for p in s.waiting.map(\.person) + near.map(\.person) where !people.contains(where: { $0.slug == p.slug }) { people.append(p) }
    if expanded {
      let place = { (p: EngineState.Person) in held.firstIndex(of: p.slug) ?? held.count }
      people = people.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
    }
    return people.prefix(owlsShown).map { p in
      let mine = s.waiting.filter { $0.person.slug == p.slug }
      return MultiplayerBandAsk(peerId: p.slug, metal: metal(p.slug), count: mine.count, files: mine.filter { $0.kind == .file }.count,
                                questionId: mine.first?.id ?? "", name: title(p, in: s) + (p.computer ? " · shared computer" : ""), unread: recent.first { $0.person.slug == p.slug }?.unread == true, computer: p.computer)
    }
  }

  /// Głowa przy wcięciu starszego silnika: `?`, gdy coś czeka, inaczej zielona kropka, gdy ktoś wrócił.
  public static func mark(_ s: EngineState, hidden: Set<String> = [], own shows: Bool = true) -> MultiplayerBandAsk? {
    let s = visible(s, hidden: hidden, own: shows)
    if let w = s.waiting.first {
      return MultiplayerBandAsk(peerId: w.person.slug, metal: metal(w.person.slug), count: s.waiting.count,
                                files: s.waiting.filter { $0.kind == .file }.count, questionId: w.id)
    }
    guard let b = s.back.first, let id = b.ids.first else { return nil }
    return MultiplayerBandAsk(peerId: b.person.slug, metal: metal(b.person.slug), count: 1, questionId: id, back: true)
  }

  /// Stała barwa głowy tej samej osoby (bez zapisu; `hashValue` zmienia się z każdym startem).
  static func metal(_ slug: String) -> String {
    let all = MultiplayerPeopleLook.metals
    return all[slug.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % all.count]
  }

  private static func asks(_ i: EngineState.Item, among all: [EngineState.Person]) -> EngineRow {
    // Czyje jest konto, mówi zdanie silnika w rozmowie; tu nie może stać imię, które wygląda jak nadawca.
    if i.kind == .computer {
      return EngineRow(id: i.id, title: "\(i.person.name) wants to write to you", text: "Shared computer. Anyone who uses it could.",
                       hue: .amber, item: i.id, incoming: true, who: i.person.name)
    }
    return EngineRow(id: i.id, title: label(i.person, among: all, full: true) + (i.kind == .file ? " sends a file" : " asks"), text: i.text,
              hue: .amber, item: i.id, incoming: true, who: i.person.full)
  }

  private static func back(_ b: EngineState.Back, sent: [EngineState.Item], sending: Set<String>, among all: [EngineState.Person]) -> EngineRow {
    let busy = b.ids.contains(where: sending.contains)
    let first = sent.first { $0.id == b.ids[0] }
    let what = b.ids.count > 1 ? "\(b.ids.count) not delivered" : (first?.text ?? "")
    // Silnik nie podaje urządzenia przy powrocie; zna je rzecz, która do niego nie doszła.
    var person = b.person
    person.device = person.device ?? first?.person.device
    return EngineRow(id: b.ids[0], title: "\(label(person, among: all)) is back", text: busy ? EngineRows.sending : what, hue: .green,
                     item: b.ids[0], resend: busy ? [] : b.ids, keys: b.ids.map(key(back:)), who: person.full)
  }

  /// Odpowiedź bez czytania; taka, która nie doszła, ma wiersz „To …” z przyczyną jak każda inna.
  private static func answeredForYou(_ i: EngineState.Item) -> Bool {
    i.auto && i.hold == nil && i.stage != .undelivered && i.stage != .withdrawn
  }

  /// Odpowiedzi bez czytania: jeden wiersz na osobę (i jej Maca), żeby ślad nie zajął całej karty.
  private static func automatic(_ own: [EngineState.Item], among all: [EngineState.Person]) -> [EngineRow] {
    var seen: [EngineState.Person] = []
    let auto = own.filter(answeredForYou)
    for i in auto where !seen.contains(i.person) { seen.append(i.person) }
    return seen.map { p in
      let mine = auto.filter { $0.person == p }
      let last = mine.max { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }!
      let word = "answered for you" + (mine.count > 1 ? " \(mine.count) times" : "")
      return EngineRow(id: last.id, title: label(p, among: all), text: joined(word, last.text), hue: .dim, item: last.id, keys: mine.map { key($0) }, who: p.full)
    }
  }

  private static func joined(_ a: String, _ b: String) -> String { b.isEmpty ? a : "\(a) · \(b)" }
}
