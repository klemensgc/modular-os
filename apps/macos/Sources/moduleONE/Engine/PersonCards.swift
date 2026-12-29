// Karty osób po stronie aplikacji (WP-KARTA-PYTANIA §3): propozycje silnika z tym, co człowiek już kliknął, a silnik
// jeszcze nie powtórzył, kliknięcia i droga polecenia do sesji (`PassDelivery`). Kartę pokazuje i chowa kontroler
// wcięcia. Dziennik: same klasy, bez treści i nazw. Wątek główny.
import AppKit
import MOCore
import SwiftUI

final class PersonCards: @unchecked Sendable {
  /// Kliknięcie, którego skutku nie ma jeszcze w `app.json`.
  private enum Clicked {
    case sending
    /// Silnik ma już inną treść: karta czeka na nią z wygaszonymi przyciskami.
    case stale(Date)
    case gone(Date)
    case allowed(Date)
  }

  var engine: () -> EngineLink = { .shared }
  /// Sesje z listy aplikacji, z nazwami człowieka; nil = listy teraz nie ma.
  var agents: () -> [WidgetAgent]? = { nil }
  /// nil = nie ma czym wysłać (testy bez własnej usługi).
  var poster: () -> DaemonPoster? = { TestRun.isActive ? nil : LocalDaemonPoster(port: AppConfig.paths.port) }
  var now: () -> Date = Date.init
  var onChange: () -> Void = {}
  /// Zdanie dla człowieka i sesja, której dotyczy.
  var onSay: (String, _ session: String?) -> Void = { _, _ in }

  var slot = PersonCardSlot()
  private var news = PersonCardNews()
  private var clicked: [String: Clicked] = [:]
  private var notes: [String: String] = [:]
  private var measured: [String: PersonCardLines] = [:]
  private var delivery: PassDelivery
  private let flags: FlagStorage
  private var updating = false

  static let markedKey = "engine.pass.sent"
  static let clickedFor: TimeInterval = 20, staleFor: TimeInterval = 10

  init(flags: FlagStorage = TestRun.isActive ? MemoryFlagStorage() : UserDefaults.standard) {
    self.flags = flags
    delivery = PassDelivery(marked: Set(flags.object(forKey: Self.markedKey) as? [String] ?? []))
  }

  // MARK: stan

  /// Karty w kolejności pokazywania: czekające na klik od najstarszej, za nimi polecenia, które czekają na sesję.
  var all: [EngineState.Proposal] {
    let list = (engine().reader.state?.proposals ?? []).compactMap { p -> EngineState.Proposal? in
      var p = p
      // Otwarta rozmowa z tą osobą ma szkic w swoim polu; karta wraca, gdy człowiek zamknie ją bez wysłania.
      if p.kind == .answer, engine().talking == p.person.slug { return nil }
      switch clicked[p.key] {
      case .gone?: return nil
      case .allowed?: p.state = .allowed
      default: break
      }
      return p
    }
    return list.filter { $0.state == .ready } + list.filter { $0.state != .ready }
  }

  private var waiting: [EngineState.Proposal] { all.filter { $0.state == .ready } }
  /// Coś czeka na klik.
  var asks: Bool { !waiting.isEmpty }
  /// Karta jeszcze się sama nie pokazała: rozkłada się najstarsza.
  var fresh: String? {
    let w = waiting
    return news.waits(w.map(\.key)) ? w.first.map { PersonCardFace.rowId($0.id) } : nil
  }

  /// „Ann Lee asks”: najstarsza karta, która czeka na klik.
  var headline: String? {
    guard let p = waiting.first, let s = engine().reader.state else { return nil }
    return PersonCardFace.make(p, title: EngineRows.title(p.person, in: s), now: now()).headline
  }

  func alive(_ rowId: String) -> Bool { all.contains { PersonCardFace.rowId($0.id) == rowId } }

  /// Po każdej zmianie u silnika i na liście sesji.
  func update(canShow: Bool) {
    guard !updating else { return }
    updating = true
    defer { updating = false }
    if canShow { engine().sayCards() }
    guard let raw = engine().reader.state?.proposals else { return }
    let states = Dictionary(raw.map { ($0.key, $0.state) }, uniquingKeysWith: { a, _ in a }), t = now()
    clicked = clicked.filter { key, c in
      guard let s = states[key] else { if case .sending = c { return true }; return false }
      switch c {
      case .sending: return true
      case let .stale(at): return t.timeIntervalSince(at) < Self.staleFor
      case let .gone(at): return t.timeIntervalSince(at) < Self.clickedFor
      case let .allowed(at): return s != .allowed && t.timeIntervalSince(at) < Self.clickedFor
      }
    }
    notes = notes.filter { states[$0.key] != nil }
    run(delivery.tick(all.filter { $0.kind == .pass }, now: ms, place: place))
  }

  // MARK: karta

  /// Karta gotowa do narysowania w liście o szerokości `listWidth`; nil = już jej nie ma.
  func face(_ rowId: String, listWidth: CGFloat) -> PersonCardFace? {
    guard let s = engine().reader.state, let p = all.first(where: { PersonCardFace.rowId($0.id) == rowId }) else { return nil }
    var busy = false
    switch clicked[p.key] {
    case .sending?, .stale?: busy = true
    default: break
    }
    var target = PersonCardFace.Target.unknown
    if let list = agents(), let to = p.to {
      target = list.first { $0.runs(to) }.map { a in
        let name = WidgetLineText.name(a.name), place = a.placeLabel
        return name.isEmpty ? .open(title: place ?? "Agent", project: nil) : .open(title: name, project: a.isRenamed || place == name ? nil : place)
      } ?? .gone
    }
    var f = PersonCardFace.make(p, title: EngineRows.title(p.person, in: s), target: target, wait: delivery.waits[p.key],
                                note: notes[p.key], busy: busy, now: now())
    let key = "\(listWidth)\u{1F}" + f.measureKey
    if measured.count > 30 { measured = [:] }
    let m = measured[key] ?? Self.measure(f, listWidth: listWidth)
    measured[key] = m
    f.lines = m
    return f
  }

  /// Karta stoi na ekranie.
  func showed(_ rowId: String) {
    let w = waiting
    guard let p = w.first(where: { PersonCardFace.rowId($0.id) == rowId }) else { return }
    news.showed(p.key, of: w.map(\.key))
  }

  static func measure(_ f: PersonCardFace, listWidth: CGFloat) -> PersonCardLines {
    let w = R2CardLayout.innerWidth(listWidth: listWidth)
    return PersonCardLines(question: lines(f.question, 15, .medium, w), files: lines(f.files, 13, .regular, w), line: lines(f.line, 13, .regular, w))
  }

  /// Wiersze zmierzone tym samym układem, który rysuje kartę: `NSLayoutManager` bywa o wiersz krótszy i karta ucinałaby.
  static func lines(_ s: String?, _ size: CGFloat, _ weight: Font.Weight, _ width: CGFloat) -> Int {
    guard let s, !s.isEmpty else { return 0 }
    func height(_ t: String) -> CGFloat {
      let v = Text(verbatim: t).font(R2UI.text(size, weight)).fixedSize(horizontal: false, vertical: true).frame(width: width, alignment: .topLeading)
      return NSHostingController(rootView: v).sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }
    let two = height("A\nA"), line = two - height("A")
    return max(1, Int(((height(s) - 2) / line).rounded(.up)))
  }

  // MARK: kliknięcia

  /// „Allow”, „Not now” i „Stop”. Drugi klik, zanim silnik odpowie, nic nie robi.
  func click(_ f: PersonCardFace, allow: Bool) {
    let key = "\(f.id) \(f.sum)"
    guard let p = all.first(where: { $0.key == key }) else { return }
    switch clicked[key] {
    case nil: break
    // „Stop” tuż po „Allow”, zanim silnik powtórzył zgodę.
    case .allowed? where !allow: break
    default: return
    }
    clicked[key] = .sending
    if !allow { delivery.stop(key) }
    notes[key] = nil
    log("widget.card person \(allow ? "allow" : "later") \(p.kind.rawValue)")
    engine().card(allow ? .allow : .later, p.id, p.sum) { [weak self] r in
      guard let self else { return }
      switch r {
      case .ok: self.clicked[key] = allow && p.kind == .pass ? .allowed(self.now()) : .gone(self.now())
      case .failed("unknown-id"): self.clicked[key] = .gone(self.now())
      case .failed("changed"): self.clicked[key] = .stale(self.now())
      default:
        self.clicked[key] = nil
        self.delivery.stop(key, false)
        self.notes[key] = EngineLink.sentence(r)
      }
      self.onChange()
    }
    onChange()
  }

  // MARK: droga do sesji

  private var ms: Int { Int(now().timeIntervalSince1970 * 1000) }

  private func place(_ to: String) -> PassDelivery.Place {
    guard let list = agents() else { return .unknown }
    guard let a = list.first(where: { $0.runs(to) }) else { return .gone }
    return .open(id: a.sessionId ?? to, codex: a.provider == "codex", title: title(a))
  }

  private func title(_ a: WidgetAgent) -> String {
    let n = WidgetLineText.name(a.name)
    return PersonCardFace.visible(n.isEmpty ? a.placeLabel ?? "Agent" : n)
  }

  private func run(_ effects: [PassDelivery.Effect]) {
    // Znak przed wysyłką: po nagłym końcu aplikacji nie wiadomo, czy tekst wszedł, więc drugi raz nie idzie.
    let marked = delivery.marked.sorted()
    if marked != flags.object(forKey: Self.markedKey) as? [String] ?? [] { flags.set(marked, forKey: Self.markedKey) }
    for e in effects {
      switch e {
      case let .say(text, session): onSay(text, session)
      case let .send(key, session, text): send(key, session, text)
      case let .passed(key, end):
        let part = key.split(separator: " ").map(String.init)
        engine().card(.passed(end), part[0], part[1]) { [weak self] r in
          guard let self else { return }
          let ok = r == .ok || r == .failed("unknown-id")
          log("widget.card person passed \(end.rawValue) \(ok ? "ok" : "failed")")
          self.delivery.told(key, ok: ok, now: self.ms)
          if ok { self.clicked[key] = .gone(self.now()) }
          self.onChange()
        }
      }
    }
  }

  private func send(_ key: String, _ session: String, _ text: String) {
    let a = agents()?.first { $0.runs(session) }
    let codex = a?.provider == "codex", title = a.map(title) ?? "Agent"
    let done: @Sendable (LocalHTTPResult) -> Void = { [weak self] r in
      let reply = PassDelivery.reply(r)
      DispatchQueue.main.async {
        guard let self else { return }
        log("widget.card person send \(Self.word(reply))")
        self.run(self.delivery.replied(key, reply, codex: codex, title: title, session: session, now: self.ms))
        self.onChange()
      }
    }
    guard let poster = poster() else { return done(.failed(timeout: false, refused: true)) }
    poster.postJSON(path: PassDelivery.path, body: PassDelivery.body(session: session, text: text), timeoutMs: PassDelivery.timeoutMs, completion: done)
  }

  private static func word(_ r: PassDelivery.Reply) -> String {
    if case .again = r { return "again" }
    return "\(r)"
  }
}
