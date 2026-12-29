// Rozmowa z jedną osobą przy wcięciu (WP-ROZMOWA §1, §3): dekoder odpowiedzi `modularos app thread` i to, co z niej
// widać: dymki, najwyżej jeden mały wiersz pod dymkiem i pytanie, na które idzie odpowiedź. Czysta logika; tekst od
// innych osób to dane. Nieznane pola, rodzaje i stany są pomijane.
import Foundation

public struct EngineThread: Equatable, Sendable {
  public struct Item: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: EngineState.Item.Kind
    /// Od człowieka przy tym Macu do osoby.
    public var mine: Bool
    public var text: String
    public var at: Date?
    /// nil = stan, którego aplikacja nie zna.
    public var stage: EngineState.Item.Stage?
    /// Słowa jeszcze u superagenta (`state: "sending"`), pod identyfikatorem z `app say`.
    public var sending = false
    public var hold: EngineState.Item.Hold?
    public var why: String?
    public var note: String?
    /// Odpowiedź wypisała się w rozmowie, która pytała.
    public var shownAt: Date?
    /// Rozmowa na tym Macu, która zadała pytanie.
    public var session: String?
    public var path: String?
    /// Pliki przy odpowiedzi.
    public var files: [String] = []
    public var re: String?
    /// Szkic odpowiedzi od superagenta.
    public var draft: String?
    public var canResend = false
    /// Identyfikator słów z `app say`, z których powstało to pytanie.
    public var said: String?
  }

  public var person: EngineState.Person
  public var online: Bool
  public var items: [Item]

  public init(person: EngineState.Person, online: Bool, items: [Item] = []) {
    self.person = person
    self.online = online
    self.items = items
  }

  /// Pytanie z karty, z której człowiek tu wszedł: ono idzie pierwsze.
  public var first: String?

  /// Pytania osoby bez odpowiedzi, od najstarszego.
  public var open: [Item] {
    let answered = Set(items.filter { $0.mine && $0.stage != .withdrawn }.compactMap(\.re))
    let all = items.filter { i in
      !i.mine && i.kind == .question && !answered.contains(i.id) && [.waiting, .later, .opened].contains(i.stage)
    }
    return all.filter { $0.id == first } + all.filter { $0.id != first }
  }

  /// Do niego idzie to, co człowiek napisze.
  public var asks: Item? { open.first }
  /// Jego początek, gdy pytań jest kilka i nie widać, o które chodzi.
  public var quote: String? { open.count > 1 ? EngineState.line(ThreadLink.read(open[0].text).0, EngineState.textMax) : nil }

  static let textMax = 8000

  /// nil = odmowa albo to nie jest odpowiedź tego polecenia.
  public static func decode(_ data: Data?) -> EngineThread? {
    guard let data, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], o["ok"] as? Bool == true,
          let p = o["person"] as? [String: Any], let person = EngineState.person(p) else { return nil }
    let items = (o["items"] as? [[String: Any]] ?? []).compactMap { i -> Item? in
      guard let id = i["id"] as? String, EngineState.safeId(id), let mine = i["mine"] as? Bool,
            let kind = EngineState.kind(i) else { return nil }
      let identifier = { (k: String) in (i[k] as? String).flatMap { EngineState.safeId($0) ? $0 : nil } }
      return Item(id: id, kind: kind, mine: mine, text: text(i["text"]) ?? "", at: EngineState.date(i["at"]),
                  stage: (i["state"] as? String).flatMap(EngineState.Item.Stage.init), sending: i["state"] as? String == "sending",
                  hold: (i["hold"] as? String).flatMap(EngineState.Item.Hold.init), why: EngineState.sentence(i["why"]), note: EngineState.line(i["note"], EngineState.textMax),
                  shownAt: EngineState.date(i["shownAt"]), session: EngineState.line(i["session"], 80), path: i["path"] as? String, files: i["files"] as? [String] ?? [],
                  re: identifier("re"), draft: text(i["draft"]), canResend: i["canResend"] as? Bool ?? false, said: identifier("said"))
    }
    return EngineThread(person: person, online: p["online"] as? Bool ?? false, items: items)
  }

  /// Tekst z podziałem na wiersze, bez znaków sterujących; nil = pusty.
  private static func text(_ raw: Any?) -> String? {
    guard let s = raw as? String else { return nil }
    let lines = s.prefix(textMax).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { MultiplayerPane.clean(String($0)) }
    let t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
  }
}

/// Słowa do superagenta z rozmowy, zanim widać, co z nich zrobił. Silnik sam trzyma pytanie do osoby, dopóki nie wyjdzie
/// (`sending`), więc dymek zostaje też po restarcie aplikacji.
public struct ThreadPending: Equatable, Sendable {
  public var slug: String
  /// Identyfikator od silnika (przed jego odpowiedzią tymczasowy); pytanie z tym `said` zastępuje dymek.
  public var id: String
  /// Tekst dymka; przy prośbie o szkic ten szkic, który już był.
  public var text: String
  public var at: Date
  /// Prośba o szkic odpowiedzi na to pytanie; nie ma dymka.
  public var re: String?
  /// Wskazówki człowieka do szkicu.
  public var hint: String?
  /// Co superagent o tym powiedział (`said` w `app.json`) albo dlaczego otworzył okno.
  public var word: String?

  public static let lateAfter: TimeInterval = 120

  public init(slug: String, id: String, text: String, at: Date, re: String? = nil, hint: String? = nil) {
    self.slug = slug
    self.id = id
    self.text = text
    self.at = at
    self.re = re
    self.hint = hint
  }

  public func late(now: Date) -> Bool { Self.late(at, now: now) }
  static func late(_ at: Date?, now: Date) -> Bool { at.map { now.timeIntervalSince($0) >= lateAfter } ?? false }

  /// Pytanie wyszło, szkic przyszedł albo pytanie dostało odpowiedź.
  public func settled(by t: EngineThread) -> Bool {
    guard let re else {
      // Rozmowa superagenta sprzed aktualizacji wysyła bez `said`: silnik nie trzyma już słów, a po nich poszło pytanie.
      return t.items.contains { $0.said == id && !$0.sending }
        || !t.items.contains { $0.id == id } && t.items.contains { $0.mine && $0.kind == .question && $0.said == nil && $0.at.map { $0 > at } == true }
    }
    return t.asks?.id != re || (t.asks?.draft).map { $0 != text } == true
  }
}

public enum ThreadAction: Equatable, Sendable {
  case resend(String)
  /// Rozmowa superagenta z tą rzeczą; nil = sama rozmowa.
  case superagent(String?)
  /// Rozmowa na tym Macu.
  case session(String)

  public var title: String { if case .resend = self { return EngineRows.sendAgain }; return "Open" }
}

/// Adres w dymku. Wiadomości piszą też agenci, więc same znaki formatowania („**”, „`”, „[tekst](adres)”) znikają.
public struct ThreadLink: Equatable, Sendable {
  /// Zakres w pokazanym tekście (UTF-16).
  public var range: NSRange
  public var url: URL

  private static let marks = try! NSRegularExpression(
    pattern: #"\[([^\[\]\n]+)\]\((https?://[^\s()]+)\)|(?<![\w*])\*\*(\S|\S[^\n]*?\S)\*\*(?![\w*])|(?<!`)`([^`\n]+)`(?!`)|^ {0,3}(?:#{1,6} +|```.*\n?)"#, options: .anchorsMatchLines)
  private static let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

  static func read(_ raw: String) -> (String, [ThreadLink]) {
    var out = "", links: [ThreadLink] = [], at = 0
    let s = raw as NSString
    func inner(_ part: String) {
      let (text, more) = read(part), start = (out as NSString).length
      out += text
      links += more.map { ThreadLink(range: NSRange(location: start + $0.range.location, length: $0.range.length), url: $0.url) }
    }
    func plain(_ part: String) {
      let start = (out as NSString).length
      out += part
      links += detector.matches(in: part, range: NSRange(location: 0, length: (part as NSString).length)).compactMap { m in
        guard let u = m.url, (part as NSString).substring(with: m.range).range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return ThreadLink(range: NSRange(location: start + m.range.location, length: m.range.length), url: u)
      }
    }
    for m in marks.matches(in: raw, range: NSRange(location: 0, length: s.length)) {
      plain(s.substring(with: NSRange(location: at, length: m.range.location - at)))
      at = NSMaxRange(m.range)
      let part = { (n: Int) in m.range(at: n).location == NSNotFound ? nil : s.substring(with: m.range(at: n)) }
      // Tytuł, który sam jest adresem, nie udaje innego: widać ten, który się otworzy.
      if let title = part(1).map({ $0.contains("://") ? part(2) ?? $0 : $0 }), let url = part(2).flatMap(URL.init(string:)) {
        links.append(ThreadLink(range: NSRange(location: (out as NSString).length, length: (title as NSString).length), url: url))
        out += title
      } else {
        if let bold = part(3) { inner(bold) } else { plain(part(4) ?? "") }
      }
    }
    plain(s.substring(from: at))
    while out.hasSuffix("\n") { out.removeLast() }
    return out.isEmpty ? (raw, []) : (out, links)
  }
}

public struct ThreadBubble: Equatable, Sendable, Identifiable {
  public var id: String
  public var mine: Bool
  /// Tekst wiadomości bez znaków formatowania albo nazwa pliku.
  public var text: String
  public var links: [ThreadLink] = []
  public var file = false
  /// Plik na tym Macu, który można pokazać.
  public var path: String?
  /// Na to pytanie idzie odpowiedź z pola.
  public var asks = false
  /// Gdzie jest plik: krótko, pod nazwą.
  public var place: String?
  /// Mały wiersz pod dymkiem.
  public var line: String?
  public var action: ThreadAction?
  public var at: Date?
}

/// Rozmowa gotowa do narysowania.
public struct PersonThread: Equatable, Sendable {
  public var name: String
  public var online: Bool
  public var computer: Bool
  public var bubbles: [ThreadBubble]

  public static let sending = "Sending…"
  public static let late = "Your superagent hasn't sent it yet."
  public static let lateDraft = "Your superagent hasn't written it yet."

  /// `place` = nazwa miejsca rozmowy, gdy da się ją stąd otworzyć („In Terminal”); `sending` = kliknięte „Send again”.
  public init(_ t: EngineThread, pending: [ThreadPending] = [], sending: Set<String> = [], now: Date = Date(), place: (String) -> String? = { _ in nil }) {
    name = t.person.name
    online = t.online
    computer = t.person.computer
    let asks = t.asks?.id
    // Pytanie z odpowiedzią nie potrzebuje wiersza: odpowiedź stoi tuż pod nim.
    let last = t.items.last { $0.mine && !$0.sending && !($0.kind == .question && $0.stage == .answered) }?.id
    let answer = t.items.last { !$0.mine && $0.kind == .answer }?.id
    let wait = { (b: inout ThreadBubble, id: String, at: Date?) in
      let word = pending.first { $0.id == id }?.word ?? (ThreadPending.late(at, now: now) ? Self.late : nil)
      b.line = word ?? Self.sending
      b.action = word == nil ? nil : .superagent(nil)
    }
    bubbles = t.items.flatMap { i in
      // Zgoda na plik i na wspólny komputer pada w rozmowie superagenta.
      let waits = !i.mine && i.kind != .question && [.waiting, .later, .opened].contains(i.stage)
      let request = i.kind == .computer || t.person.computer && waits
      var b = ThreadBubble(id: i.id, mine: i.mine, text: i.text, file: i.kind == .file && !request, path: i.path, asks: i.id == asks, at: i.at)
      if !b.file { (b.text, b.links) = ThreadLink.read(i.text) }
      if i.sending {
        wait(&b, i.id, i.at)
      } else if i.mine {
        let lost = i.stage == .undelivered || i.stage == .withdrawn
        if b.file, i.stage == .delivered {
          b.place = "In \(t.person.first)'s modularos-received"
        } else if lost || i.id == last || b.file {
          b.line = sending.contains(i.id) ? Self.sending : Self.fate(i, t.person, now: now)
        }
        if i.stage == .undelivered, i.canResend, !sending.contains(i.id) { b.action = .resend(i.id) }
      } else if request {
        if waits { (b.line, b.action) = ("Waiting for your OK", .superagent(i.id)) }
      } else if b.file {
        b.place = waits ? "Waiting for your OK" : i.path == nil ? nil : "In modularos-received"
        if waits { b.action = .superagent(i.id) }
      } else if i.id == answer, let s = i.session ?? t.items.first(where: { $0.id == i.re })?.session, let p = place(s) {
        b.line = p
        b.action = .session(s)
      }
      return [b] + i.files.map { ThreadBubble(id: "\(i.id) \($0)", mine: i.mine, text: ($0 as NSString).lastPathComponent, file: true, path: $0, at: i.at) }
    }
    // Silnik zapisuje słowa, zanim odpowie aplikacji, pod jakim numerem: te same słowa pod nieznanym numerem to ten dymek.
    let unnamed = Set(t.items.filter { i in i.sending && !pending.contains { $0.id == i.id } }.map(\.text))
    bubbles += pending.filter { p in p.slug == t.person.slug && p.re == nil && !t.items.contains { $0.id == p.id } && !unnamed.contains(p.text) }.map { p in
      let (text, links) = ThreadLink.read(p.text)
      var b = ThreadBubble(id: p.id, mine: true, text: text, links: links, at: p.at)
      wait(&b, p.id, p.at)
      return b
    }
  }

  /// Podświetla pytanie, na które pójdzie tekst z pola.
  public mutating func answering(_ id: String?) {
    for i in bubbles.indices { bubbles[i].asks = bubbles[i].id == id }
  }

  /// Co się stało z tym, co człowiek wysłał. Nigdy więcej, niż wie silnik.
  static func fate(_ i: EngineThread.Item, _ person: EngineState.Person, now: Date) -> String? {
    let first = person.first, there = person.computer ? first : "\(first)'s Mac"
    switch i.stage {
    case .approved:
      switch i.hold {
      case nil: return "On its way"
      case .offline: return "\(there) is offline. It goes out as soon as it's back."
      case .silent: return "modularOS isn't answering on \(there). It goes out as soon as it does."
      case .accept: return "Waiting for \(first) to accept"
      case .busy: return "\(first) has too many open questions. It goes out later."
      case .box: return "Waiting in your team's mailbox"
      case .old: return (i.why ?? "\(first) needs modularOS 3.4.0 to get this") + "."
      case .own: return "You're offline. It goes out as soon as you're back."
      }
    case .undelivered: return "Not delivered"
    case .withdrawn: return i.note ?? "Not sent"
    case .closed: return "\(first) closed it without an answer"
    case .delivered, .opened, .answered:
      return i.shownAt.map { "Shown in \(first)'s conversation, \(clock($0, now: now))" } ?? "On \(there)"
    default: return nil
    }
  }

  /// Dziś godzina, dawniej dzień.
  static func clock(_ d: Date, now: Date) -> String {
    let today = Calendar.current.isDate(d, inSameDayAs: now)
    return today ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_US")))
  }
}
