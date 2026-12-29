// Łącze aplikacji z silnikiem (WP-3.0 §2): stan z `app.json` i polecenia z `EngineCommands`. Jedno na aplikację; czyta go wcięcie,
// a od S-3 także Settings. Bez silnika nie ma tu nic do pokazania i żadne polecenie nie rusza. Wątek główny.
import Foundation
import MOCore

/// Skąd człowiek otworzył superagenta (telemetria, zamknięta lista).
enum EngineOpenFrom: String { case notch, card, menu, plus, owl, settings }

final class EngineLink {
  static let shared = EngineLink()

  private(set) var reader = EngineReader()
  private let commands: EngineCommands
  private let now: () -> Date
  private var watch: EngineWatch?
  private var observers: [() -> Void] = []
  /// Rzeczy kliknięte „Send again”, zanim silnik je przestawi, i chwila kliknięcia.
  private var sending: [String: Date] = [:]
  /// Wiersze schowane przy wcięciu i przełącznik z Ustawień; zostają po restarcie aplikacji.
  private let flags: FlagStorage
  private var hidden: [String]
  static let hiddenKey = "engine.rows.hidden", ownKey = "engine.rows.own"
  static let hiddenMax = 300
  /// Otwieranie w toku: dwuklik nie robi dwóch rozmów.
  private(set) var opening = false
  /// `engine_seen` raz na przebieg aplikacji.
  private var seenEngine = false
  static let sendingFor: TimeInterval = 20
  /// Pytanie o miejsce przed pierwszą nową rozmową (`TourController`): `go` otwiera, `cancel` zostawia wszystko jak było.
  var askWhere: ((_ go: @escaping () -> Void, _ cancel: @escaping () -> Void) -> Void)?
  /// Wybór człowieka, zanim silnik powtórzy go w `app.json`.
  private var chosen: TourPlace?
  /// „Build” kliknięte: stan budowy sprzed kliknięcia, zanim silnik pokaże nowy.
  private var building: (at: Date, before: EngineState.Build?)?
  /// „Stop” kliknięte, silnik kończy bieżącą część.
  private(set) var stopping = false

  static let settled = SuperagentSay.settled
  static let fileGone = "That file isn't there any more."
  static let changed = "That can't go out again. Send it from your conversation."

  init(commands: EngineCommands = EngineCommands(), flags: FlagStorage = TestRun.isActive ? MemoryFlagStorage() : UserDefaults.standard,
       now: @escaping () -> Date = Date.init) {
    self.flags = flags
    hidden = flags.object(forKey: Self.hiddenKey) as? [String] ?? []
    self.commands = commands
    self.now = now
  }

  func start(dir: URL = EngineWatch.directory()) {
    guard watch == nil else { return }
    let w = EngineWatch(dir: dir) { [weak self] in self?.received($0) }
    watch = w
    w.start()
  }

  func observe(_ f: @escaping () -> Void) { observers.append(f) }

  func received(_ data: Data?) {
    let before = (reader.status, sending), baseBefore = base
    reader.read(data, now: now())
    sending = sending.filter { now().timeIntervalSince($0.value) < Self.sendingFor }
    unhideSentAgain()
    settleBase()
    if !seenEngine, let s = reader.state {
      seenEngine = true
      Telemetry.emit(.engineSeen, [.version: .literal(s.engine), .open: .bool(s.superagent.open)])
    }
    let waits = settlePending()
    // Szkic i „shown” nie zmieniają `app.json`, więc otwarta rozmowa czyta się przy każdym odczycie stanu.
    if before.0 != reader.status || !reading { readThread() }
    if waits || before != (reader.status, sending) || baseBefore != base { changedNow() }
  }

  var running: Bool { reader.state != nil }

  var rows: [EngineRow] { reader.state.map { EngineRows.rows($0, sending: Set(sending.keys), hidden: Set(hidden), own: showsOwn) } ?? [] }
  var mark: MultiplayerBandAsk? { reader.state.flatMap { EngineRows.mark($0, hidden: Set(hidden), own: showsOwn) } }

  /// Czy przy wcięciu stoi też to, co człowiek sam wysłał, i odpowiedzi do niego. Pytania do niego stoją zawsze.
  var showsOwn: Bool {
    get { flags.object(forKey: Self.ownKey) as? Bool ?? true }
    set { flags.set(newValue, forKey: Self.ownKey); changedNow() }
  }

  /// Rzecz wysłana ponownie zaczyna od nowa: następne niedoręczenie i powrót osoby znowu mają wiersz.
  private func unhideSentAgain() {
    let again = Set((reader.state?.sent ?? []).filter { $0.stage == .approved }.flatMap { ["\($0.id):undelivered", EngineRows.key(back: $0.id)] })
    guard hidden.contains(where: again.contains) else { return }
    hidden.removeAll(where: again.contains)
    flags.set(hidden, forKey: Self.hiddenKey)
  }

  func hide(_ keys: [String]) {
    guard !keys.isEmpty else { return }
    hidden = Array((hidden.filter { !keys.contains($0) } + keys).suffix(Self.hiddenMax))
    flags.set(hidden, forKey: Self.hiddenKey)
    changedNow()
  }

  /// Superagent gdzieś działa, więc ma własną kropkę (K0-142), i jej sesja; starszy silnik nie ma kropki.
  var superagentRuns: Bool { talks && reader.state?.superagent.open == true }
  var dotSession: String? { superagentRuns ? session : nil }

  /// Sesja działającego superagenta, gdy ją znamy.
  var session: String? { reader.state.flatMap { $0.superagent.open ? $0.superagent.session : nil } }

  // MARK: rozmowa z osobą (WP-ROZMOWA)

  /// Silnik zna wymianę z osobami; starszy: wcięcie działa jak przed 3.3.
  var talks: Bool { reader.state?.recent != nil }

  /// Osoba, której rozmowa jest otwarta; ostatni odczyt każdej zostaje, więc następne otwarcie nie zaczyna od pustego.
  private(set) var talking: String?
  private var threads: [String: EngineThread] = [:]
  private var pending: [ThreadPending] = []
  private var reading = false, readAgain = false

  func owls(expanded: Bool, quietMs: Double?, held: [String]) -> [MultiplayerBandAsk]? {
    reader.state.flatMap { EngineRows.owls($0, expanded: expanded, quietMs: quietMs, held: held, now: now()) }
  }

  /// Pytanie z karty, z której człowiek wszedł do rozmowy: odpowiada na nie, choćby starsze jeszcze czekały.
  var about: String? { didSet { for s in threads.keys { threads[s]!.first = about } } }

  /// nil = rozmowa zamknięta.
  func talk(_ slug: String?) {
    guard slug != talking else { return }
    if slug == nil { about = nil }
    talking = slug
    readThread()
  }

  /// Otwarta rozmowa; `place` jak w `PersonThread`.
  func thread(place: (String) -> String?) -> PersonThread? {
    guard let slug = talking, let t = threads[slug] ?? unread(slug) else { return nil }
    var r = PersonThread(t, pending: pending, sending: Set(sending.keys), now: now(), place: place)
    if let s = reader.state { r.name = EngineRows.title(t.person, in: s) }
    return r
  }

  /// Osoba dla pola pod rozmową; nil = silnik jej nie zna.
  func person(_ slug: String) -> WidgetPlusPerson? {
    guard let t = threads[slug] ?? unread(slug) else { return nil }
    var open = threads[slug] == nil ? (reader.state?.waiting ?? []).filter { $0.person.slug == slug && $0.kind == .question }.map(\.id) : t.open.map(\.id)
    if let about, open.contains(about) { open = [about] + open.filter { $0 != about } }
    let wish = pending.last { $0.re != nil && $0.re == open.first }
    let note = wish.flatMap { $0.word ?? ($0.late(now: now()) ? PersonThread.lateDraft : nil) }
    return WidgetPlusPerson(slug: slug, first: t.person.first, open: open, quote: t.quote, draft: wish == nil ? t.asks?.draft : nil, drafting: wish != nil && note == nil, note: note, hint: note == nil ? nil : wish?.hint)
  }

  /// Sam nagłówek, zanim silnik odda wymianę.
  private func unread(_ slug: String) -> EngineThread? {
    guard let s = reader.state else { return nil }
    let people = (s.recent ?? []).map(\.person) + s.waiting.map(\.person) + s.sent.map(\.person) + s.back.map(\.person)
    guard let p = people.first(where: { $0.slug == slug }) else { return nil }
    return EngineThread(person: p, online: s.recent?.contains { $0.person.slug == slug && $0.online } == true)
  }

  private func readThread() {
    guard let slug = talking, reader.callable(now: now()) else { return }
    guard !reading else { readAgain = true; return }
    reading = true
    commands.thread(slug, read: true) { [weak self] t in
      guard let self else { return }
      self.reading = false
      if var t {
        if self.reader.state?.computers.contains(slug) == true { t.person.computer = true }
        t.first = self.about
        let before = self.threads[slug], waiting = self.pending
        self.threads[slug] = t
        self.pending.removeAll { $0.slug == slug && $0.settled(by: t) }
        if before != t || waiting != self.pending { self.changedNow() }
      }
      if self.readAgain { self.readAgain = false; self.readThread() }
    }
  }

  /// Pytanie do osoby (`re` nil) albo prośba o szkic odpowiedzi: słowa idą do superagenta z adresatem.
  func say(_ text: String, to slug: String, re: String? = nil, done: @escaping (SuperagentSay) -> Void) {
    guard reader.callable(now: now()) else { return done(.refused(notCallable)) }
    pending.removeAll { $0.re != nil && $0.re == re }
    let first = UUID().uuidString
    pending.append(ThreadPending(slug: slug, id: first, text: re == nil ? text : threads[slug]?.asks?.draft ?? "", at: now(), re: re, hint: re == nil || text.isEmpty ? nil : text))
    commands.say(text, to: slug, re: re) { [weak self] r, id, why in
      guard let self else { return }
      if let i = self.pending.firstIndex(where: { $0.id == first }) {
        if r.sentence == nil { self.pending.remove(at: i) } else { (self.pending[i].id, self.pending[i].word) = (id ?? first, why) }
      }
      done(r)
      self.changedNow()
      self.readThread()
    }
  }

  /// Odpowiedź człowieka na pytanie osoby; nil = wyszła.
  func answer(_ id: String, _ text: String, done: @escaping (String?) -> Void) {
    guard reader.callable(now: now()) else { return done(notCallable) }
    commands.answer(id, text) { [weak self] r in
      // Następne słowa człowieka nie są już odpowiedzią na to pytanie, choć silnik pokaże je dopiero przy odczycie.
      if r == .ok, let self {
        for s in self.threads.keys { if let i = self.threads[s]!.items.firstIndex(where: { $0.id == id }) { self.threads[s]!.items[i].stage = .answered } }
      }
      done(Self.sentence(r))
      self?.readThread()
    }
  }

  /// Zdanie superagenta o czekających słowach; dymek sprzed doby już nic nie mówi. true = coś jeszcze czeka na ekranie.
  private func settlePending() -> Bool {
    pending.removeAll { now().timeIntervalSince($0.at) > 86_400 }
    if let s = reader.state?.said, let i = pending.firstIndex(where: { $0.id == s.id }) { pending[i].word = s.text }
    return talking.map { s in !pending.isEmpty || threads[s]?.items.contains(where: \.sending) == true } ?? false
  }

  /// `done` dostaje zdanie dla człowieka albo nil, gdy się udało.
  func open(_ id: String?, from: EngineOpenFrom, done: @escaping (String?) -> Void) {
    guard reader.callable(now: now()) else { return done(notCallable) }
    guard !opening else { return done(nil) }
    guard asksWhere, let askWhere else { return openNow(id, from: from, done: done) }
    askWhere({ [weak self] in self?.openNow(id, from: from, done: done) }, { done(nil) })
  }

  private func openNow(_ id: String?, from: EngineOpenFrom, done: @escaping (String?) -> Void) {
    guard !opening else { return done(nil) }
    opening = true
    Telemetry.emit(.engineOpen, [.from: .literal(from.rawValue)])
    commands.open(id) { [weak self] r in
      self?.opening = false
      if r == .ok, let i = self?.reader.state?.sent.first(where: { $0.id == id && $0.settled }) {
        self?.hide([EngineRows.key(i)])
      }
      done(Self.sentence(r))
    }
  }

  func resend(_ ids: [String], done: @escaping (String?) -> Void) {
    guard reader.callable(now: now()) else { return done(notCallable) }
    for id in ids { sending[id] = now() }
    changedNow()
    Telemetry.emit(.engineResend, [:])
    commands.resend(ids) { [weak self] r in
      if r != .ok {
        for id in ids { self?.sending[id] = nil }
        self?.changedNow()
      }
      done(Self.sentence(r))
    }
  }

  /// Tekst (i obraz) człowieka do superagenta. Bez świeżego silnika nic nie wychodzi.
  func say(_ text: String, from: EngineCommands.Origin, image: String? = nil, done: @escaping (SuperagentSay) -> Void) {
    guard reader.callable(now: now()) else { return done(.refused(notCallable)) }
    guard text.utf16.count <= SuperagentSay.maxText else { return done(.refused(SuperagentSay.tooLong)) }
    commands.say(text, from: from, image: image, done: done)
  }

  // MARK: karty (WP-KARTA-PYTANIA)

  static let cardsEvery: TimeInterval = 30
  private var cardsSaid: Date?

  /// Silnik nie wie jeszcze, że ta aplikacja pokazuje karty; starszego (bez pola) nie pytamy.
  func sayCards() {
    guard reader.state?.cards == false, reader.callable(now: now()), cardsSaid.map({ abs(now().timeIntervalSince($0)) >= Self.cardsEvery }) ?? true else { return }
    cardsSaid = now()
    commands.cards(ProcessInfo.processInfo.processIdentifier) { log("widget.cards \($0 == .ok ? "ok" : "failed")") }
  }

  /// Wcięcie wyłączone: kart nikt nie zobaczy, więc pytania idą znów powiadomieniem.
  func noCards() {
    cardsSaid = nil
    guard reader.state?.cards == true, reader.callable(now: now()) else { return }
    commands.cards(0) { log("widget.cards off \($0 == .ok ? "ok" : "failed")") }
  }

  func card(_ click: EngineCommands.CardClick, _ id: String, _ sum: String, done: @escaping (EngineCommands.Reply) -> Void) {
    guard reader.callable(now: now()) else { return done(.refused(notCallable)) }
    commands.card(click, id, sum, done: done)
  }

  // MARK: miejsce rozmowy (K0-132)

  /// Wybrane miejsce; nil = jeszcze nie wybrano.
  var place: TourPlace? { chosen ?? reader.state?.superagent.place }
  var asksWhere: Bool { place == nil && reader.state?.superagent.asksWhere == true }

  func choose(_ p: TourPlace, done: @escaping (String?) -> Void) {
    guard reader.callable(now: now()) else { return done(notCallable) }
    commands.choose(p) { [weak self] r in
      if r == .ok { self?.chosen = p; self?.changedNow() }
      done(Self.sentence(r))
    }
  }

  // MARK: baza wiedzy w tle (K0-134)

  /// Odpowiedź `build`, gdy bazę buduje właśnie rozmowa; nie jest zdaniem dla człowieka.
  static let inConversation = "in-conversation"

  /// nil = silnik nie działa.
  var base: TourBase? { building != nil ? .building(done: 0, total: 0) : reader.state.map(TourBase.init) }

  /// Tylko po kliknięciu człowieka: dopiero wtedy silnik czyta dawne prompty.
  func build(done: @escaping (String?) -> Void) {
    guard reader.callable(now: now()) else { return done(notCallable) }
    guard building == nil else { return done(nil) }
    building = (now(), reader.state?.build)
    stopping = false
    NotchSetup.reopenBase(flags)
    changedNow()
    commands.build { [weak self] r in
      if r != .ok { self?.building = nil; self?.changedNow() }
      done(r == .failed(Self.inConversation) ? Self.inConversation : Self.sentence(r))
    }
  }

  func stopBuild(done: @escaping (String?) -> Void) {
    guard reader.callable(now: now()) else { return done(notCallable) }
    stopping = true
    changedNow()
    commands.build(stop: true) { [weak self] r in
      if r != .ok { self?.stopping = false; self?.changedNow() }
      done(Self.sentence(r))
    }
  }

  /// Silnik powiedział swoje: to, co zapowiadało kliknięcie, znika.
  private func settleBase() {
    guard let s = reader.state else { return }
    if s.superagent.place == chosen { chosen = nil }
    if let b = building, s.build != b.before || now().timeIntervalSince(b.at) >= Self.sendingFor { building = nil }
    if building == nil, s.build?.state != .building { stopping = false }
  }

  var baseNeedsYou: Bool { NotchSetup.basePending(base, flags) }
  func closeBaseRow() { NotchSetup.closeBase(base, flags) }

  /// Silnika nie ma na tym Macu (a nie: chwilowo nie odpowiada).
  var absent: Bool { reader.status == .absent }
  private var notCallable: String { absent ? SuperagentSay.notSetUp : SuperagentSay.notReady }

  private func changedNow() { observers.forEach { $0() } }

  static func sentence(_ r: EngineCommands.Reply) -> String? {
    switch r {
    case .ok: return nil
    case let .refused(n): return n.prefix(1).uppercased() + n.dropFirst() + (n.hasSuffix(".") ? "" : ".")
    case .failed("no-client"): return SuperagentSay.noClient
    case .failed("unknown-id"): return settled
    case .failed("not-resendable"): return changed
    case .failed("too-long"): return SuperagentSay.tooLong
    case .failed: return SuperagentSay.failed
    }
  }
}
