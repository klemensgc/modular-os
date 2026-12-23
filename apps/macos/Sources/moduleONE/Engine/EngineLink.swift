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

  static let settled = "That one is already settled."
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
    if before != (reader.status, sending) || baseBefore != base { changedNow() }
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

  /// Sesja działającego superagenta, gdy ją znamy.
  var session: String? { reader.state.flatMap { $0.superagent.open ? $0.superagent.session : nil } }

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
    case .failed("no-client"): return SuperagentSay.noClient
    case .failed("unknown-id"): return settled
    case .failed("not-resendable"): return changed
    case .failed: return SuperagentSay.failed
    }
  }
}
