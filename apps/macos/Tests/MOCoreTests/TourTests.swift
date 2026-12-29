// Oprowadzenie przy wcięciu (WP-ONBOARDING-WCIECIE): kiedy wolno się otworzyć, zdania każdej karty w każdym stanie
// i odczyt nowych pól `app.json` od silnika nowszego, starszego i nieznanego.
import Foundation
import Testing
@testable import MOCore

private func state(_ patch: [String: Any] = [:]) throws -> EngineState {
  var o = try #require(try JSONSerialization.jsonObject(with: Data(engineExample.utf8)) as? [String: Any])
  o.merge(patch) { $1 }
  guard case let .state(s)? = EngineState.decode(try JSONSerialization.data(withJSONObject: o)) else { throw CocoaError(.coderInvalidValue) }
  return s
}

@Suite struct TourPolicyTests {
  @Test func kazdyPowodCzekaniaOsobno() {
    let cases: [(WritableKeyPath<TourPolicy.Moment, Bool>, TourPolicy.Wait)] = [
      (\.testRun, .testRun), (\.hasScreen, .noScreen), (\.choosesApp, .choice), (\.restartsForUpdate, .update), (\.engineLate, .engine), (\.notchAtRest, .notch),
      (\.appAsks, .ask), (\.autoLine, .line), (\.plusOpen, .plus), (\.customizes, .customize),
      (\.fullScreen, .fullScreen), (\.screenLocked, .locked)]
    #expect(TourPolicy.quiet(TourPolicy.Moment()))
    for (path, want) in cases {
      var m = TourPolicy.Moment()
      m[keyPath: path].toggle()
      #expect(TourPolicy.wait(m) == want)
    }
    #expect(Set(cases.map(\.1)) == Set(TourPolicy.Wait.allCases))
  }

  @Test func kluczJedenDlaNowychIPoAktualizacji() {
    let f = MemoryFlagStorage()
    #expect(!TourPolicy.seen(f))
    TourPolicy.markSeen(f)
    #expect(TourPolicy.seen(f) && f.object(forKey: "onboarding.tour.seen") as? Int == 1)
  }

  @Test func bezSilnikaZostajeResztaDoPokazania() {
    let f = MemoryFlagStorage()
    TourPolicy.markSeen(f, engine: false)
    #expect(TourPolicy.seen(f) && TourPolicy.owesRest(f))
    TourPolicy.markSeen(f)
    #expect(TourPolicy.seen(f) && !TourPolicy.owesRest(f))
  }

  /// Aplikacja zaktualizowała się przed silnikiem: oprowadzenie jest jedno, więc czeka na nowy, ale nie bez końca.
  @Test func czekaNaNowszySilnikDwieDoby() throws {
    let f = MemoryFlagStorage(), t = Date(timeIntervalSince1970: 1_800_000_000)
    let old = EngineStatus.running(try state()), new = EngineStatus.running(try state(["base": ["nodes": 1, "build": ["state": "idle"]]]))
    for s in [EngineStatus.absent, .stopped, .newer, new] { #expect(!TourPolicy.awaitsEngine(s, f, now: t)) }
    #expect(TourPolicy.awaitsEngine(.checking, f, now: t))
    #expect(TourPolicy.awaitsEngine(old, f, now: t) && TourPolicy.awaitsEngine(old, f, now: t + 47 * 3600))
    #expect(!TourPolicy.awaitsEngine(old, f, now: t + 48 * 3600) && !TourPolicy.awaitsEngine(new, f, now: t + 3600))
  }

  @Test func pelnyEkran() {
    let screen = CGRect(x: 0, y: 0, width: 2056, height: 1329)
    let bar = TourPolicy.Window(layer: 24, frame: CGRect(x: 0, y: 0, width: 2056, height: 39))
    func on(_ y: CGFloat, _ h: CGFloat, width: CGFloat = 2056, layer: Int = 0, menu: Bool = true) -> Bool {
      TourPolicy.fullScreen([TourPolicy.Window(layer: layer, frame: CGRect(x: 0, y: y, width: width, height: h))] + (menu ? [bar] : []),
                            screen: screen, cameraHeight: 38)
    }
    #expect(on(0, 1329), "gra albo film na całym ekranie")
    #expect(on(38, 1291, menu: false), "pełny ekran pod kamerą")
    #expect(!on(39, 1290), "okno powiększone przy schowanym Docku")
    #expect(!on(39, 1227) && !on(0, 1329, width: 1000, menu: false) && !on(0, 1329, layer: -2_147_483_624))
    // Drugi ekran: jego pasek menu i okna nie mówią nic o tym.
    let right = CGRect(x: 2056, y: 0, width: 1920, height: 1080)
    #expect(!TourPolicy.fullScreen([bar, TourPolicy.Window(layer: 0, frame: screen)], screen: right))
    #expect(TourPolicy.fullScreen([bar, TourPolicy.Window(layer: 0, frame: right)], screen: right))
  }
}

@Suite struct TourStateTests {
  @Test func nowePolaISilnikBezNich() throws {
    let old = try state()
    #expect(old.build == nil && old.superagent.places.isEmpty && !old.superagent.asksWhere && TourBase(old) == .legacy, "41 węzłów to mogą być same karty osób")
    #expect(TourBase(try state(["base": ["nodes": 0]])) == .legacy)
    func build(_ b: [String: Any]) throws -> TourBase { TourBase(try state(["base": ["nodes": 3, "build": b]])) }
    #expect(try build(["state": "idle", "done": 0, "total": 0, "need": NSNull()]) == .idle, "same karty osób to jeszcze nie baza")
    #expect(try build(["state": "building", "done": 3, "total": 10]) == .building(done: 3, total: 10))
    #expect(try build(["state": "ready", "need": "limit"]) == .ready)
    #expect(try build(["state": "ready", "done": 3, "total": 10]) == .paused(done: 3, total: 10), "po „Stop”")
    for n in TourNeed.allCases { #expect(try build(["state": "needs", "need": n.rawValue]) == .needs(n, saved: false)) }
    #expect(try build(["state": "needs", "need": "limit", "done": 1, "total": 2]) == .needs(.limit, saved: true))
    #expect(try build(["state": "needs", "need": "przyszly"]) == .needs(.failed, saved: false) && build(["state": "needs"]) == .needs(.failed, saved: false))
    #expect(try build(["state": "przyszly"]) == .legacy, "nieznany stan: jak starszy silnik")
  }

  @Test func miejsce() throws {
    func agent(_ patch: [String: Any]) throws -> EngineState.Superagent {
      try state(["superagent": ["open": false, "client": "claude"].merging(patch) { $1 }]).superagent
    }
    #expect(try agent(["where": NSNull(), "apps": ["terminal", "claude"]]).asksWhere)
    #expect(try !agent(["where": NSNull(), "apps": ["terminal"]]).asksWhere)
    let chosen = try agent(["where": "claude", "apps": ["terminal", "claude", "przyszla"]])
    #expect(chosen.place == .claude && !chosen.asksWhere && chosen.hasBothPlaces)
    #expect(try agent(["where": "przyszla", "apps": ["terminal", "claude"]]).asksWhere)
    let app = try agent(["where": NSNull(), "apps": ["claude"]])
    #expect(app.onlyClaudeApp && !app.asksWhere && !chosen.onlyClaudeApp && !EngineState.Superagent().onlyClaudeApp)
  }

  @Test func kontekst() throws {
    #expect(TourContext(engineAbsent: true, state: nil, notchOn: true).base == .noEngine)
    let mute = TourContext(engineAbsent: false, state: nil, notchOn: true)
    #expect(mute.base == .legacy && mute.network == .unknown && !mute.notifies)
    for (raw, want) in [("ok", TourNetwork.on), ("no-tailscale", .missing), ("signed-out", .signedOut), ("needs-approval", .needsApproval), ("przyszly", .unknown)] {
      #expect(TourContext(engineAbsent: false, state: try state(["network": raw]), notchOn: true).network == want)
    }
    #expect(TourContext(engineAbsent: false, state: try state(["network": NSNull()]), notchOn: true).network == .unknown, "brak to nie „działa”")
    #expect(TourContext(engineAbsent: false, state: try state(["network": "ok", "alone": true]), notchOn: true).network == .alone)
    #expect(TourContext(engineAbsent: false, state: try state(["network": "signed-out", "alone": true]), notchOn: true).network == .signedOut)
    #expect(TourContext(engineAbsent: false, state: try state(["alertStyle": NSNull()]), notchOn: false).owl == .superagentOnly)
    #expect(TourContext(engineAbsent: false, state: try state(), notchOn: false).owl == .notification)
  }
}

@Suite struct TourCopyTests {
  private static let bases: [TourBase] = [.idle, .legacy, .building(done: 0, total: 0), .building(done: 3, total: 10), .ready, .noEngine]
    + [.paused(done: 0, total: 10), .paused(done: 3, total: 10)] + TourNeed.allCases.flatMap { [.needs($0, saved: true), .needs($0, saved: false)] }

  /// Każda karta w każdym stanie, dla obu klientów.
  private static var all: [TourCard] {
    var out = [TourCopy.whereToOpen]
    for client in ["claude", "codex"] {
      var c = TourContext()
      c.client = client
      for on in [true, false] { for notifies in [true, false] { for app in [true, false] {
        (c.notchOn, c.notifies, c.onlyClaudeApp) = (on, notifies, app && client == "claude")
        out += [TourCopy.card(.dots, c), TourCopy.card(.skills, c), TourCopy.card(.owl, c), TourCopy.card(.base, c)]
      } } }
      for n in [TourNetwork.on, .alone, .missing, .signedOut, .needsApproval, .unknown] { c.network = n; out.append(TourCopy.card(.tailscale, c)) }
      for app in Set([false, client == "claude"]) { for b in bases { c.onlyClaudeApp = app; c.base = b; c.engineAbsent = b == .noEngine; out += [TourCopy.card(.base, c), TourCopy.card(.dots, c)] } }
    }
    return out
  }

  @Test func krotkoIJednymGlosem() {
    for card in Self.all {
      #expect(card.title.split(separator: " ").count <= 6, "\(card.title)")
      let sentences = card.text.replacingOccurrences(of: "a ?.", with: "a question.").split(whereSeparator: { ".?!".contains($0) }).count
      // Zgoda w Tailscale nie zależy od tego Maca, więc poza stanem trzeba powiedzieć, kogo poprosić.
      #expect((1...(card.kind == .tailscale(.needsApproval) ? 3 : 2)).contains(sentences), "\(card.text)")
      #expect(!card.buttons.isEmpty && card.buttons.count <= 3)
      #expect(!card.text.contains("—") && !(card.note ?? "").contains("\n"))
      if card.client == "codex", card.kind != .base(.noEngine) {
        #expect(!card.text.contains("/ask") && !card.text.contains("/superagent") && !card.text.contains("Claude"), "\(card.text)")
      }
    }
  }

  @Test func kropkiPostepuINotNow() {
    var c = TourContext()
    let first = TourCopy.card(.dots, c)
    #expect(first.step == 0 && first.steps == 5 && first.buttons.map(\.action) == [.next, .widget(false)])
    #expect(first.text.hasSuffix("Keep them here?") && first.buttons.map(\.title) == ["Keep them", "Not now"], "„Not now” odpowiada na pytanie, nie zamyka")
    #expect(TourCopy.card(.base, c).step == 4)
    c.notchOn = false
    let off = TourCopy.card(.dots, c)
    #expect(off.kind == .dots(on: false) && off.buttons.map(\.action) == [.next, .widget(true)])
    #expect(off.text.hasPrefix("Questions still wait in your superagent."))
    c.engineAbsent = true
    c.base = .noEngine
    #expect(TourCopy.card(.dots, c).text == "Turn the dots on any time in Settings, Notch.", "bez silnika nie ma pytań")
    let last = TourCopy.card(.base, c)
    #expect(last.step == 1 && last.steps == 2 && last.buttons.map(\.action) == [.setUpEngine, .close])
    #expect(TourCopy.whereToOpen.step == nil)
  }

  @Test func tailscaleTylkoToCoWiadomo() {
    var c = TourContext()
    #expect(!TourCopy.card(.tailscale, c).text.contains("here") && TourCopy.card(.tailscale, c).buttons.count == 1)
    c.network = .on
    #expect(TourCopy.card(.tailscale, c).text.hasSuffix("It is on here; a teammate needs it and modularOS too."))
    c.network = .alone
    #expect(TourCopy.card(.tailscale, c).text.hasSuffix("It is on here, but no teammate’s Mac is in your network yet."))
    c.network = .needsApproval
    #expect(TourCopy.card(.tailscale, c).text.hasSuffix("This Mac is waiting for approval. Ask whoever runs your team’s Tailscale.") && TourCopy.card(.tailscale, c).buttons.map(\.action) == [.next])
    c.network = .missing
    #expect(TourCopy.card(.tailscale, c).buttons.map(\.action) == [.next, .getTailscale])
  }

  @Test func sowaIOsobnePytanieOMiejsce() {
    var c = TourContext()
    #expect(TourCopy.card(.owl, c).buttons.map(\.action) == [.next] && TourCopy.card(.owl, c).note == nil)
    let titles = [(true, false), (false, true), (false, false)].map { on, notifies in
      (c.notchOn, c.notifies) = (on, notifies)
      return TourCopy.card(.owl, c).title
    }
    #expect(titles == ["An owl means a question", "A notification means a question", "Questions wait for you"], "bez wcięcia nie ma sowy")
    let card = TourCopy.whereToOpen
    #expect(card.buttons.map(\.action) == [.open(.terminal), .open(.claude)] && card.text.contains("press Enter"))
    #expect(card.buttons.map(\.style) == [.secondary, .secondary], "dwa równe miejsca")
  }

  @Test func baza() {
    var c = TourContext()
    func card(_ b: TourBase) -> TourCard { c.base = b; return TourCopy.card(.base, c) }
    #expect(card(.idle).buttons.map(\.title) == ["Build my knowledge base", "Leave something out", "Not now"])
    #expect(card(.idle).text.contains("reads your past prompts"), "zgoda wie, na co")
    #expect(card(.legacy).buttons.map(\.action) == [.openSuperagent, .close] && card(.legacy).note == nil)
    #expect(card(.building(done: 0, total: 0)).text.hasPrefix("Reading your past prompts."))
    #expect(card(.building(done: 3, total: 10)).text.hasPrefix("3 of 10 projects are ready."))
    #expect(card(.building(done: 3, total: 10)).buttons.map(\.action) == [.close, .stopBuild])
    c.stopping = true
    #expect(card(.building(done: 3, total: 10)).buttons.map(\.action) == [.close] && card(.building(done: 3, total: 10)).note == TourCopy.stopping)
    #expect(card(.paused(done: 3, total: 10)).text == "3 of 10 projects are ready. Continue any time.")
    #expect(card(.paused(done: 0, total: 10)).text.hasPrefix("The first notes are ready.") && card(.paused(done: 0, total: 10)).buttons.map(\.action) == [.build, .close])
    #expect(card(.needs(.limit, saved: true)).buttons.map(\.title) == ["Continue", "Not now"])
    let nothing = card(.needs(.noPrompts, saved: false))
    #expect(nothing.buttons.map(\.title) == ["Done"] && nothing.title == "Nothing to read yet", "tu nic nie zależy od człowieka")
    for n in [TourNeed.failed, .signIn, .oldClient] { #expect(card(.needs(n, saved: false)).buttons.map(\.action) == [.build, .openSuperagent, .close], "druga droga przy \(n)") }
    for n in [TourNeed.failed, .limit] {
      #expect(card(.needs(n, saved: true)).text.contains("The notes so far are safe") && !card(.needs(n, saved: false)).text.contains("so far"), "\(n)")
    }
    #expect(card(.needs(.signIn, saved: false)).text.contains("in Terminal") && card(.needs(.oldClient, saved: false)).text.contains("claude update"), "gdzie i jak")
    // Claude Code tylko w aplikacji Claude: ta sama obietnica, spełniona w rozmowie.
    c.onlyClaudeApp = true
    #expect(card(.idle).buttons.map(\.title) == ["Build my knowledge base", "Not now"] && card(.idle).buttons[0].action == .openSuperagent)
    #expect(card(.idle).note == "It opens in the Claude app: press Enter there to start.")
    #expect(card(.needs(.noClient, saved: false)).text.hasSuffix("Your superagent can write the notes in the Claude app."))
    c.onlyClaudeApp = false
    #expect(TourCopy.card(.base, c, note: "No.").note == "No.")
  }

  /// Wiersz przy wcięciu: krzyżyk chowa ten powód, nowy powód albo nowa próba go przywraca.
  @Test func wierszBazy() {
    let f = MemoryFlagStorage()
    #expect(NotchSetup.basePending(.needs(.limit, saved: false), f))
    for b in [TourBase.idle, .legacy, .ready, .building(done: 0, total: 0), .needs(.noPrompts, saved: false), nil] { #expect(!NotchSetup.basePending(b, f)) }
    NotchSetup.closeBase(.needs(.limit, saved: false), f)
    #expect(!NotchSetup.basePending(.needs(.limit, saved: false), f) && NotchSetup.basePending(.needs(.signIn, saved: false), f))
    NotchSetup.reopenBase(f)
    #expect(NotchSetup.basePending(.needs(.limit, saved: false), f))
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .current, base: true, reports: true) == .base && NotchSetup.base.closable)
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .missing, base: true, reports: false) == .connect)
  }
}
