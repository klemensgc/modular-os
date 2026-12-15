// Etap 4, `/ask` z terminala, w aplikacji: rozmowa pokazuje, że pytanie przyszło od Claude'a z sesji tego Maca, prośba
// agenta czeka z „Send” / „Not now”, a odpowiedź oddana poleceniu ma dopisek; starsza usługa bez pola `ask` daje ten
// sam wątek co wcześniej. „Install /ask”: polecenie, skill i hook, potem przełącznik; „Undo” najpierw wyłącza
// przełącznik. Atrapy usługi i CLI: bez procesów, bez prawdziwego HOME, bez okien.
import Foundation
import Testing
@testable import MOCore

private let nora = "peer_0000000000000001"
private let t0: Double = 1_799_971_200_000
private let utc = TimeZone(identifier: "UTC")!

private func decode(_ items: [[String: Any]]) -> MPThread {
  try! MultiplayerDecode.thread(try! JSONSerialization.data(withJSONObject: ["ok": true, "peerId": nora, "displayName": "Nora", "items": items, "more": false]))
}

private func out(_ id: String, _ state: String, ask: [String: Any]?, answer: [String: Any]? = nil) -> [String: Any] {
  var o: [String: Any] = ["id": id, "dir": "out", "kind": "ask-person", "quote": "Which port?", "at": t0, "state": state,
                          "ladder": [] as [Any], "declineText": NSNull(), "remainingMs": NSNull(), "answer": answer.map { $0 as Any } ?? NSNull()]
  if let ask { o["ask"] = ask }
  return o
}

private func metas(_ rows: [RightThreadRow]) -> [String] {
  rows.compactMap { if case let .meta(_, t, _) = $0.kind { return t } else { return nil } }
}

private func senders(_ rows: [RightThreadRow]) -> [(mine: Bool, text: String)] {
  rows.compactMap { if case let .sender(m, t) = $0.kind { return (m, t) } else { return nil } }
}

@Suite struct AskCommandTests {
  @Test func codexBezClaudeUzywaTejSamejFlagiDlaPoleceniaISkilla() throws {
    let json = #"{"schema":1,"command":"status","result":"ok","exitCode":0,"skill":"missing","hook":"not-supported","codex":"installed"}"#
    let runner = FakeCLIRunner(BoundedResult(exit: .code(0), stdout: Data(json.utf8)))
    let cli = DaemonCLI(location: DaemonLocation(node: "/bin/node", dockd: "/dockd"), environment: [:], cwd: "/", runner: runner)
    let state = try cli.askLink(.status, codexOnly: true).get()
    #expect(state.installed && !state.claudeInstalled)
    _ = cli.askLink(.install, codexOnly: true)
    _ = cli.askLink(.uninstall, codexOnly: true)
    _ = cli.agentLinkStatus(codexOnly: true)
    _ = cli.agentLink(.install(dryRun: false, expect: nil), codexOnly: true)
    _ = cli.askLink(.status)
    #expect(runner.calls.map(\.arguments) == [
      ["/dockd", "ask-link", "status", "--json", "--codex-only"],
      ["/dockd", "ask-link", "install", "--json", "--codex-only"],
      ["/dockd", "ask-link", "uninstall", "--json", "--codex-only"],
      ["/dockd", "agent-link", "status", "--json", "--codex-only"],
      ["/dockd", "agent-link", "install", "--json", "--codex-only"],
      ["/dockd", "ask-link", "status", "--json"],
    ])
  }

  @Test func codexInstalacjaIBladZgodyBezZapisowClaude() {
    var only = true, service = false
    var calls: [String] = []
    var result = AskLinkState(result: "not-installed", skill: "installed", hook: "not-supported", codex: "missing")
    let m = AskCommandModel(deps: .init(
      codexOnly: { only },
      askLink: { command, scoped in calls.append("\(command.rawValue) \(scoped)"); return .success(result) },
      commandInstalled: { scoped in calls.append("check \(scoped)"); return false },
      installCommand: { scoped in calls.append("command \(scoped)"); return true },
      agentAsks: { on, done in calls.append("agent \(on)"); done(service) },
      readAgentAsks: { $0(service) }, background: { $0() }, main: { $0() }))
    m.refresh()
    #expect(m.phase == .offer && !m.claude)
    result.result = "partial"
    result.codex = "foreign"
    m.install()
    #expect(m.phase == .failed(AskCommandModel.codexConflict) && !m.claude)
    #expect(calls == ["status true", "check true", "command true", "install true"])
    calls = []
    // Odmowa instalatora, w przeciwieństwie do statusu, nie zawiera pola codex.
    result = AskLinkState(result: "refused", skill: nil, hook: nil)
    m.install()
    #expect(m.phase == .failed(AskCommandModel.codexConflict) && !calls.contains("agent true"))
    result.result = "installed"
    result.codex = "installed"
    m.install()
    #expect(m.phase == .failed(AskCommandModel.activationFailed))
    service = true
    m.install()
    #expect(m.phase == .done && !m.claude)
    #expect(AskCommandModel.doneSentence(codex: m.codex, claude: m.claude) == "Codex is ready. Use $ask NAME question.")
    only = false
    result.result = "uninstalled"
    result.codex = "missing"
    calls = []
    m.uninstall()
    #expect(calls == ["agent false", "uninstall true"])
    #expect(m.phase == .offer)
    result = .init(result: "ok", skill: "installed", hook: "installed", codex: "installed")
    m.refresh()
    #expect(m.phase == .installed && m.claude && calls.last == "status false")
    only = true
    service = false
    m.refresh()
    #expect(m.phase == .filesOnly("/ask files installed. Agent questions are off.") && !m.claude)
    service = true
    m.refresh()
    #expect(m.phase == .installed && !m.claude && calls.last == "status true")
  }

  /// Etap 3 + 4: prośba agenta czekająca na „Send” to jeden wpis rozmowy jak karta prośby (kto chce wysłać, tekst,
  /// Send · Not now) — bez dymka (nic jeszcze nie wyszło), bez linii stanu i bez wpisu zgody; `needs: "send"` przy
  /// pozycji wychodzącej nie zamienia jej w kartę „Send” trzymanej odpowiedzi.
  @Test func prosbaAgentaCzekaZSendINotNow() {
    var item = out("mpa_000000000000000000000001", "needs-send",
                   ask: ["by": "claude", "session": "nora-api", "typed": false, "returned": false, "masked": 2, "confirm": "c0ffee"])
    item["needs"] = "send"
    let t = decode([item])
    let rows = RightThread.rows(t, now: t0, readAt: t0, zone: utc, name: "Nora")
    #expect(metas(rows).isEmpty)
    #expect(rows.compactMap { if case let .askSend(a) = $0.kind { return a } else { return nil } }
      == [RightThreadAskEntry(askId: "mpa_000000000000000000000001", line: "Claude wants to send this · nora-api · 2 parts masked",
                              text: "Which port?", confirm: "c0ffee")])
    #expect(!rows.contains { if case .bubble = $0.kind { return true } else { return false } })
    #expect(!rows.contains { if case .request = $0.kind { return true } else { return false } })
  }

  /// Prośba czekająca na „Send” nie zabiera linii stanu mojej ostatniej wysłanej wiadomości.
  @Test func prosbaCzekajacaNieZabieraLiniiStanu() {
    let t = decode([out("mpo_1", "delivered", ask: nil),
                    out("mpa_2", "needs-send", ask: ["by": "codex", "session": NSNull(), "typed": false, "returned": false])])
    let rows = RightThread.rows(t, now: t0, readAt: t0, zone: utc, name: "Nora")
    #expect(metas(rows) == [RightThread.delivered])
    #expect(rows.last.map { if case let .askSend(a) = $0.kind { return a.line == "Codex wants to send this" } else { return false } } == true)
  }

  /// Pytanie z sesji: linia nadawcy nad moim dymkiem; odpowiedź oddana poleceniu: dopisek w linii nadawcy odpowiedzi.
  @Test func wpisaneAskIOdpowiedzOddanaPoleceniu() {
    let t = decode([out("mpo_1", "answered", ask: ["by": "claude", "session": "nora-api", "typed": true, "returned": true],
                        answer: ["text": "8080", "truncated": false, "masked": 0, "at": t0 + 60_000, "viaAgent": true])])
    let s = senders(RightThread.rows(t, now: t0 + 120_000, readAt: t0, zone: utc, name: "Nora"))
    #expect(s.first?.mine == true && s.first?.text == "You asked from Claude · nora-api")
    #expect(s.last?.mine == false && s.last?.text == "Nora’s agent · returned to Claude")
  }

  @Test func staraUslugaBezPolaAsk() {
    let t = decode([out("mpo_1", "delivered", ask: nil)])
    #expect(metas(RightThread.rows(t, now: t0, readAt: t0, zone: utc, name: "Nora")) == [RightThread.delivered])
  }

  @Test func codexWidocznyTakzePoOdebraniuOdpowiedzi() {
    let t = decode([out("mpo_1", "answered", ask: ["by": "codex", "typed": false, "returned": true],
                        answer: ["text": "8080", "truncated": false, "masked": 0, "at": t0 + 60_000, "viaAgent": true])])
    let s = senders(RightThread.rows(t, now: t0 + 120_000, readAt: t0, zone: utc, name: "Nora"))
    #expect(s.first?.text == "Codex asked")
    #expect(s.last?.text == "Nora’s agent · returned to Codex")
  }

  @Test func sendINotNowIdaDoUslugi() {
    let tr = FakeMPBodyTransport()
    tr.ok("GET peers", ["ok": true, "peers": [] as [Any]])
    tr.ok("GET outbox", ["ok": true, "outbox": [] as [Any]])
    tr.ok("GET thread/\(nora)", ["ok": true, "peerId": nora, "displayName": "Nora", "more": false,
                                 "items": [out("mpa_1", "needs-send", ask: ["by": "claude", "session": "s", "typed": false, "returned": false, "confirm": "abc"])]])
    tr.ok("POST agent/ask/mpa_1/send", ["ok": true])
    tr.ok("POST agent/ask/mpa_1/decline", ["ok": true])
    let d = RightPeopleDriver(client: MultiplayerClient(transport: tr), isOn: { true }, clock: { t0 })
    d.show()
    d.openThread(nora)
    d.askSend("mpa_1", confirm: "abc")
    let send = tr.calls.first { $0.path == "agent/ask/mpa_1/send" }
    #expect(send?.method == "POST" && send?.body["confirm"] as? String == "abc")
    d.askDecline("mpa_1")
    #expect(tr.calls.contains { $0.path == "agent/ask/mpa_1/decline" })
    d.askSend("mpa_unknown", confirm: nil)
    #expect(!tr.calls.contains { $0.path == "agent/ask/mpa_unknown/send" }, "tylko prośba z pokazanego wątku")
  }

  @Test func installIUndo() {
    var log: [String] = []
    var command = false
    var askResult = AskLinkState(result: "installed", skill: "installed", hook: "installed")
    let deps = AskCommandModel.Deps(
      askLink: { c in log.append("ask-link \(c.rawValue)"); return .success(c == .status ? AskLinkState(result: "not-installed", skill: "missing", hook: "missing") : askResult) },
      commandInstalled: { log.append("agent-link status"); return command },
      installCommand: { log.append("agent-link install"); command = true; return true },
      agentAsks: { on, done in log.append("agentAsks \(on)"); done(true) },
      background: { $0() }, main: { $0() })
    let m = AskCommandModel(deps: deps)
    m.refresh()
    #expect(m.phase == .offer)
    log = []
    m.install()
    #expect(m.phase == .done)
    #expect(log == ["agent-link status", "agent-link install", "ask-link install", "agentAsks true"])
    log = []
    askResult = AskLinkState(result: "uninstalled", skill: "missing", hook: "missing")
    m.uninstall()
    #expect(m.phase == .offer)
    #expect(log == ["agentAsks false", "ask-link uninstall"], "przełącznik wyłączony przed zdjęciem plików")
    // WP-MP6: Codex pominięty albo zablokowany (`partial`), część Claude na miejscu = /ask stoi, wiersz zna Codexa.
    askResult = AskLinkState(result: "partial", skill: "installed", hook: "installed", codex: "foreign")
    m.install()
    #expect(m.phase == .done && m.codex == "foreign" && m.claude)
    // Zdanie po instalacji obiecuje `$ask` tylko ze skillem Codexa.
    #expect(AskCommandModel.doneSentence(codex: m.codex) == "/ask is on. Claude Code: /ask NAME question.")
    #expect(AskCommandModel.doneSentence(codex: "installed") == AskCommandModel.doneLine)
    log = []
    askResult = AskLinkState(result: "refused", skill: nil, hook: nil)
    m.install()
    #expect(m.phase == .failed(AskCommandModel.refusedLine))
    #expect(!log.contains("agentAsks true") || log.filter { $0 == "agentAsks true" }.isEmpty)
  }

  /// Obcy albo ręcznie zmieniony skill Codexa: instalacja go nie zmieni, więc odczyt nie wraca do „Install /ask” (także
  /// ze starszej usługi, która podawała wtedy `partial`); brak części Codexa (`missing`) nadal = „Install /ask”.
  @Test func obcySkillCodexaNieWracaDoInstall() {
    var status = AskLinkState(result: "partial", skill: "installed", hook: "installed", codex: "foreign")
    let m = AskCommandModel(deps: AskCommandModel.Deps(
      askLink: { _ in .success(status) }, commandInstalled: { true }, installCommand: { true },
      agentAsks: { _, done in done(true) }, background: { $0() }, main: { $0() }))
    m.refresh()
    #expect(m.phase == .installed)
    let fresh = AskCommandModel(deps: AskCommandModel.Deps(
      askLink: { _ in .success(AskLinkState(result: "ok", skill: "installed", hook: "installed", codex: "foreign")) },
      commandInstalled: { true }, installCommand: { true }, agentAsks: { _, done in done(true) }, background: { $0() }, main: { $0() }))
    fresh.refresh()
    #expect(fresh.phase == .installed)
    status = AskLinkState(result: "partial", skill: "installed", hook: "installed", codex: "missing")
    let missing = AskCommandModel(deps: AskCommandModel.Deps(
      askLink: { _ in .success(status) }, commandInstalled: { true }, installCommand: { true },
      agentAsks: { _, done in done(true) }, background: { $0() }, main: { $0() }))
    missing.refresh()
    #expect(missing.phase == .offer)
  }

  /// Polecenie `modularos`: `do ask.install` i `do ask.uninstall` czekają na wynik (`done`), zdjęcie działa także
  /// wtedy, gdy wiersz nie zna jeszcze stanu (People nigdy nie otwarte), a `get ask.command` to sam stan z `status`.
  @Test func polecenieInstalujeZdejmujeICzytaStan() {
    var log: [String] = []
    var status = AskLinkState(result: "not-installed", skill: "missing", hook: "missing")
    var install = AskLinkState(result: "installed", skill: "installed", hook: "installed")
    var asksOk = true
    let m = AskCommandModel(deps: AskCommandModel.Deps(
      askLink: { c in log.append("ask-link \(c.rawValue)"); return .success(c == .status ? status : c == .install ? install : AskLinkState(result: "uninstalled", skill: "missing", hook: "missing")) },
      commandInstalled: { true }, installCommand: { true },
      agentAsks: { on, done in log.append("agentAsks \(on)"); done(asksOk) },
      background: { $0() }, main: { $0() }))
    var word: String?? = .none
    m.commandWord { word = .some($0) }
    #expect(word == .some("not installed"))
    #expect(m.phase == .unknown, "odczyt polecenia nie zmienia wiersza")
    var r: [Bool] = []
    m.install { r.append($0) }
    #expect(r == [true] && m.phase == .done)
    status = AskLinkState(result: "ok", skill: "installed", hook: "installed")
    m.commandWord { word = .some($0) }
    #expect(word == .some("installed"))
    status = AskLinkState(result: "partial", skill: "edited", hook: "installed")
    m.commandWord { word = .some($0) }
    #expect(word == .some("partial"))
    // WP-MP6 §3.9: stara instalacja z samym Claude (Codex brak) = `partial`, więc „Install /ask” staje jeszcze raz.
    status = AskLinkState(result: "partial", skill: "installed", hook: "installed", codex: "missing")
    m.commandWord { word = .some($0) }
    #expect(word == .some("partial"))
    status = AskLinkState(result: "error", skill: nil, hook: nil)
    m.commandWord { word = .some($0) }
    #expect(word == .some(nil), "błąd odczytu = nie wiadomo")
    // Przełącznik usługi odmówił: instalacja nieudana.
    asksOk = false
    m.install { r.append($0) }
    #expect(r == [true, false] && m.phase == .failed(AskCommandModel.activationFailed))
    // Zdjęcie z polecenia bez znanego stanu wiersza: przełącznik, potem pliki.
    let fresh = AskCommandModel(deps: AskCommandModel.Deps(
      askLink: { c in log.append("fresh \(c.rawValue)"); return .success(AskLinkState(result: "nothing-to-remove", skill: "missing", hook: "missing")) },
      commandInstalled: { true }, installCommand: { true },
      agentAsks: { on, done in log.append("fresh agentAsks \(on)"); done(true) },
      background: { $0() }, main: { $0() }))
    log = []
    fresh.uninstall { r.append($0) }
    #expect(r == [true, false, false] && log.isEmpty, "klik bez stanu nic nie robi")
    fresh.uninstall(force: true) { r.append($0) }
    #expect(r == [true, false, false, true])
    #expect(log == ["fresh agentAsks false", "fresh uninstall"])
    // CLI usługi niedostępne: odczyt nil, instalacja nieudana.
    let none = AskCommandModel(deps: AskCommandModel.Deps(askLink: { _ in nil }, commandInstalled: { true }, installCommand: { true },
                                                          agentAsks: { _, done in done(true) }, background: { $0() }, main: { $0() }))
    none.commandWord { word = .some($0) }
    #expect(word == .some(nil))
    install = AskLinkState(result: "installed", skill: "installed", hook: "installed")
    none.install { r.append($0) }
    #expect(r.last == false)
  }

  @Test func usuniecieWymagaZapisuIPlikow() {
    var saved = false
    var cli = "uninstalled"
    var commands: [AskLinkCommand] = []
    var outcomes: [Bool] = []
    var statusRead: (() -> Void)?
    let m = AskCommandModel(deps: .init(
      askLink: { command in
        commands.append(command)
        if command == .status { return .success(.init(result: "ok", skill: "installed", hook: "installed")) }
        if cli == "no-cli" { return nil }
        return .success(.init(result: cli, skill: "missing", hook: "missing"))
      },
      commandInstalled: { true }, installCommand: { true },
      agentAsks: { on, done in
        #expect(!on)
        done(saved)
      }, background: { $0() }, main: { block in
        if commands.last == .status { statusRead = block } else { block() }
      }))
    m.refresh()
    m.uninstall(force: true) { outcomes.append($0) }
    statusRead?()
    #expect(m.phase == .removalFailed(AskCommandModel.settingsFailed))
    #expect(commands == [.status] && outcomes == [false])
    saved = true
    for result in ["error", "refused", "installed", "partial", "no-cli"] {
      cli = result
      m.uninstall { outcomes.append($0) }
      #expect(m.phase == .removalFailed(AskCommandModel.removalFailed))
      #expect(MPYourAgent.askValue(m.phase, codex: nil, claude: true)?.button == MPYourAgent.remove)
      #expect(outcomes.last == false)
    }
    cli = "nothing-to-remove"
    m.uninstall { outcomes.append($0) }
    #expect(m.phase == .offer && outcomes == [false, false, false, false, false, false, true])
    #expect(commands.dropFirst().allSatisfy { $0 == .uninstall })
  }

  @Test func plikiBezZgodyNieOznaczajaGotowosci() {
    var on: Bool? = false
    let m = AskCommandModel(deps: .init(
      askLink: { _ in .success(.init(result: "ok", skill: "installed", hook: "installed")) },
      commandInstalled: { true }, installCommand: { true }, agentAsks: { _, _ in Issue.record("Odczyt nie zmienia zgody") },
      readAgentAsks: { done in done(on) }, background: { $0() }, main: { $0() }))
    m.refresh()
    #expect(m.phase == .filesOnly("/ask files installed. Agent questions are off."))
    on = nil
    m.refresh()
    #expect(m.phase == .filesOnly("/ask files installed. Agent status unknown."))
    on = true
    m.refresh()
    #expect(m.phase == .installed)
  }

  @Test func ustawieniePotwierdzaWartoscZUslugi() {
    let t = FakeMPBodyTransport()
    let d = RightPeopleDriver(client: MultiplayerClient(transport: t), isOn: { true }, clock: { t0 })
    var outcomes: [Bool] = []
    for value in [true, false] {
      t.ok("POST agent/settings", ["ok": true, "agentAsks": value])
      d.setAgentAsks(false) { outcomes.append($0) }
    }
    t.ok("POST agent/settings", ["ok": true])
    d.setAgentAsks(false) { outcomes.append($0) }
    #expect(outcomes == [false, true, false])
    var status: [Bool?] = []
    t.ok("GET agent/settings", ["ok": true, "agentAsks": false])
    d.readAgentAsks { status.append($0) }
    t.ok("GET agent/settings", ["ok": true, "agentAsks": 1] as [String: Any])
    d.readAgentAsks { status.append($0) }
    t.refuse("GET agent/settings", 503, "not-ready")
    d.readAgentAsks { status.append($0) }
    #expect(status == [false, nil, nil])
  }

  @Test func nieudanaDecyzjaPrzyPytaniuPokazujeBladIPozwalaPonowic() {
    let t = FakeMPBodyTransport()
    let d = RightPeopleDriver(client: MultiplayerClient(transport: t), isOn: { true }, clock: { t0 })
    t.ok("GET peers", ["ok": true, "peers": [] as [Any]])
    t.ok("GET outbox", ["ok": true, "outbox": [] as [Any]])
    t.ok("GET thread/\(nora)", ["ok": true, "peerId": nora, "displayName": "Nora", "more": false,
                                "items": [out("mpa_1", "needs-send", ask: ["by": "claude", "typed": false, "returned": false])]])
    d.show()
    d.openThread(nora)
    for action in ["send", "decline"] {
      func act() { if action == "send" { d.askSend("mpa_1", confirm: nil) } else { d.askDecline("mpa_1") } }
      let path = "agent/ask/mpa_1/" + action
      t.refuse("POST " + path, 503, "not-saved")
      act()
      #expect(d.model.askErrors["mpa_1"] != nil && t.posts(path).count == 1)
      t.ok("POST " + path, ["ok": true])
      act()
      #expect(d.model.askErrors.isEmpty && t.posts(path).count == 2)
    }
  }

  @Test func dokumentAskLink() throws {
    let s = try AskLinkState.decode(Data(#"{"schema":1,"command":"status","result":"ok","exitCode":0,"skill":"installed","hook":"not-supported"}"#.utf8))
    #expect(s.installed && s.hook == "not-supported" && s.codex == nil)
    let c = try AskLinkState.decode(Data(#"{"schema":1,"command":"install","result":"ok","exitCode":0,"skill":"installed","hook":"installed","codex":"not-needed","paths":{"codexSkill":null}}"#.utf8))
    #expect(c.installed && c.codex == "not-needed")
    #expect((try? AskLinkState.decode(Data(#"{"schema":2,"result":"ok"}"#.utf8))) == nil)
  }
}
