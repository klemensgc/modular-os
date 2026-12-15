// Prośba do agenta od osoby na atrapach: prawdziwy `MultiplayerPanel` (karta zgody `Multiplayer › Nora` z jednym
// odpowiadającym — WP-SUPERAGENT-CC §1.3 — krok `decline?`, praca, szkic do przejrzenia, „nie wiem”, zatrzymanie, wynik), wiersz osoby i `MultiplayerInboxWatch` (znak w pasie,
// powiadomienie na atrapie centrum). Klawisze idą drogą zdarzeń widoku (`MPKeyEvent.from` → `MultiplayerPanel.key`),
// jak z klawiatury. Zegar i strefa czasu z testu. Bez sieci, bez usługi, bez prawdziwego pęku kluczy i centrum
// powiadomień; żaden test nie uruchamia agenta (zgoda to tylko wywołanie atrapy usługi).
import Foundation
import Testing
@testable import MOCore

private let nora = "peer_0000000000000001"
private let r1 = "mpt_000000000000000000000011"
private let r2 = "mpt_000000000000000000000012"
private let sidA = "00000000-0000-4000-8000-0000000000a1"
private let t0: Double = 1_800_000_000_000
private func hash(_ c: Character) -> String { String(repeating: c, count: 43) }

private func status(accept: Bool = true) -> [String: Any] {
  ["ok": true, "enabled": true, "listening": true, "gate": "listening", "selfAddress": "https://laptop.example.ts.net:8443",
   "keyId": hash("A"), "words": "cedar · violin · 27", "acceptRequests": accept, "reviewAnswers": false,
   "ownControl": false, "selfLogin": "owner@example.test", "counts": ["peers": 1, "inbox": 1, "outbox": 0]]
}

private func peer() -> [String: Any] {
  ["peerId": nora, "login": "nora@example.test", "displayName": "Nora", "address": "https://nora.example.ts.net:8443",
   "state": "active", "keyId": hash("B"), "words": "maple · river · 47", "candidateKeyId": NSNull(),
   "candidateWords": NSNull(), "alwaysOpenQuestions": false, "createdAt": t0, "updatedAt": t0,
   "version": "1.0.0-beta.5+123", "role": "person", "sameLogin": false]
}

private func row(_ id: String, state: String = "received", remaining: Double = 600_000, delivered: Double = t0,
                 kind: String = "ask-agent", seen: Double? = nil) -> [String: Any] {
  ["id": id, "peerId": nora, "from": ["displayName": "Nora", "login": "nora@example.test"], "kind": kind, "state": state,
   "remainingMs": remaining, "quoteHead": "Which endpoint?", "deliveredAt": delivered, "seenAt": seen ?? NSNull()]
}

private let quoteDefault = "Which endpoint does the billing API use for refunds?"

private func card(_ id: String = r1, state: String = "received", remaining: Double = 600_000, quote: String = quoteDefault,
                  executor: [String: Any]? = nil, answer: [String: Any]? = nil,
                  decline: String? = nil, decided: Double? = nil, declineSaved: Bool? = nil, stop: String? = nil,
                  reason: String? = nil, sa: [String: Any]? = superagent()) -> [String: Any] {
  var c: [String: Any] = [
    "id": id, "peerId": nora, "from": ["displayName": "Nora", "login": "nora@example.test", "verified": true, "keyWords": "maple · river · 47"],
    "kind": "ask-agent", "scope": ["Your agent answers this."], "liveView": NSNull(), "live": "off",
    "quote": quote, "attachment": NSNull(), "plan": NSNull(), "remainingMs": remaining, "state": state,
    "reason": reason ?? NSNull(), "contentHash": hash("H"), "agentSid": NSNull(), "chain": NSNull(),
    "answer": answer ?? NSNull(), "seenAt": NSNull(), "deliveredAt": t0, "answerReadAt": NSNull(),
    "declineText": decline ?? NSNull(), "decidedAt": decided ?? NSNull(), "executor": executor ?? NSNull(), "stop": stop ?? NSNull()]
  if let declineSaved { c["declineSaved"] = declineSaved }
  if let sa { c["superagent"] = sa }
  return ["ok": true, "card": c]
}

/// Zakres odpowiadającego z usługi (§10.2): tylko odczyt, odpowiedź czeka na przejrzenie.
private let saScope = ["Your agent reads this question and answers Nora.", "Only reads · the answer waits for you."]

/// `card.superagent` (WP-SUPERAGENT-CC §10.2).
private func superagent(stage: String? = nil, answer: [String: Any]? = nil, available: Bool = true, why: String? = nil,
                        alwaysAllow: Bool = false, hold: Bool = true) -> [String: Any] {
  ["available": available, "why": why ?? (available ? NSNull() : "no-claude"), "scope": saScope, "contentHash": hash("S"),
   "alwaysAllow": alwaysAllow, "auto": false, "holdAnswers": hold, "stage": stage ?? NSNull(), "since": NSNull(),
   "steps": 0, "answer": answer ?? NSNull()] as [String: Any]
}

private func sessionScope(_ name: String, _ project: String) -> [String] {
  ["One prompt goes to \(name) in \(project).", "The agent works with that session's permissions and asks you as usual.",
   "Its reply in that turn goes back to Nora automatically. You don't read it first.",
   "What it reads can be in its reply. Masking hides known secret shapes only.", "Runs on your Claude plan."]
}

private func codexScope(_ project: String, write: Bool) -> [String] {
  ["A new Codex task in \(project) answers this.",
   write ? "Codex can change files in \(project) and read every file your account can read. No network."
         : "Codex can read every file your account can read, not only \(project). It can't change files or use the network.",
   "Its reply goes back to Nora automatically. You don't read it first.",
   "What it reads can be in its reply. Masking hides known secret shapes only.", "Runs on your ChatGPT plan · stops after 10 min."]
}

/// Panel na prawdziwym kontrolerze, zegar testu (ms), strefa UTC.
private final class AgentHarness {
  let h = MPHarness()
  let t = FakeMPBodyTransport()
  var clock: Double = t0
  var copied: [String] = []
  var laters: [(TimeInterval, () -> Void)] = []
  let memory = PamiecFlag()
  lazy var panel: MultiplayerPanel = MultiplayerPanel(
    controller: h.c, client: MultiplayerClient(transport: t), command: MultiplayerPane.command("tailscale"), thisMac: "laptop",
    copy: { [unowned self] in copied.append($0) }, memory: memory, later: { [unowned self] s, f in laters.append((s, f)) },
    now: { [unowned self] in Date(timeIntervalSince1970: clock / 1000) }, zone: TimeZone(identifier: "UTC")!)

  init(inbox: [[String: Any]] = [row(r1)], st: [String: Any] = status(), card c: [String: Any] = card()) {
    t.ok("GET status", st)
    t.ok("GET peers", ["ok": true, "peers": [peer()]])
    t.ok("GET inbox", ["ok": true, "inbox": inbox])
    t.ok("GET inbox/\(r1)", c)
    t.ok("POST inbox/\(r1)/seen", ["ok": true, "seenAt": t0])
    t.ok("POST inbox/\(r1)/allow", ["ok": true, "state": "allowed", "codex": false])
    t.ok("POST inbox/\(r1)/decline", ["ok": true])
    t.ok("POST inbox/\(r1)/stop", ["ok": true, "state": "declined", "interrupted": true])
    t.ok("POST inbox/\(r1)/send", ["ok": true, "state": "answered"])
    t.ok("POST inbox/\(r1)/answer", ["ok": true, "state": "answered"])
  }

  func on() { h.hello(); panel.opened(); panel.perform(.turnOn) }
  func open(_ id: String = r1) { on(); panel.openQuestion(id) }

  var m: MultiplayerPaneModel { panel.model }
  var r: MPAgentRequestState? { panel.input.agent }
  var keyWords: [String] { m.keys.map { [$0.label, $0.word].filter { !$0.isEmpty }.joined(separator: " ") } }
  var visible: [String] { m.visibleKeys.map { [$0.label, $0.word].filter { !$0.isEmpty }.joined(separator: " ") } }
  var texts: [String] {
    m.lines.compactMap {
      switch $0 {
      case let .text(s, _), let .shield(s), let .quote(s, _): return s
      case let .signed(sign, s, _, _): return "\(sign) \(s)"
      case let .kv(k, v, _): return "\(k) \(v)"
      case let .answerField(s, p, _): return "› \(s.isEmpty ? p : s)"
      default: return nil
      }
    }
  }
  var rows: [MPAnswererRow] { m.lines.compactMap { if case let .answerer(r) = $0 { return r } else { return nil } } }
  var allows: [[String: Any]] { t.posts("inbox/\(r1)/allow") }
  func advance(_ ms: Double) { clock += ms; panel.tick() }

  // Droga zdarzeń widoku.
  func enter() { panel.key(MPKeyEvent.from(key: "\r", characters: "\r")) }
  func cmdEnter(isRepeat: Bool = false) { panel.key(MPKeyEvent.from(key: "\r", characters: "\r", command: true, isRepeat: isRepeat)) }
  func space() { panel.key(MPKeyEvent.from(key: " ", characters: " ")) }
  func down() { panel.key(MPKeyEvent.from(key: "\u{F701}", characters: "\u{F701}")) }
  func up() { panel.key(MPKeyEvent.from(key: "\u{F700}", characters: "\u{F700}")) }
  func esc() { panel.key(MPKeyEvent.from(key: "\u{1B}", characters: "\u{1B}")) }
  func cmdDelete() { panel.key(MPKeyEvent.from(key: "\u{7F}", characters: "\u{7F}", command: true)) }
  func cmdPeriod() { panel.key(MPKeyEvent.from(key: ".", characters: ".", command: true)) }
  func cmdR() { panel.key(MPKeyEvent.from(key: "r", characters: "r", command: true)) }
  func keys(_ s: String) { for ch in s { panel.key(MPKeyEvent.from(key: ch, characters: String(ch))) } }
  /// Karta usługi od teraz i odczyt (jak co 2 s przy otwartym oknie).
  func cardNow(_ c: [String: Any]) { t.ok("GET inbox/\(r1)", c); panel.poll() }
}

/// Linia klawiszy w znakach kroju 11 pt: zdanie i pozycje widoczne obok niego plus tekst po prawej.
private func width(_ m: MultiplayerPaneModel) -> Double {
  let base = MultiplayerPane.lineChars(m.sentence?.text, m.sentence == nil ? m.keys : m.visibleKeys)
  guard m.sentence == nil, let s = m.side else { return base }
  return base + Double(s.text.count) + 16 / (332 / 50.0)
}

private func executor(_ a: [String: Any]) -> [String: Any] { a["executor"] as? [String: Any] ?? [:] }

/// Karta z podmienionymi polami.
private func with(_ c: [String: Any], _ kv: [String: Any]) -> [String: Any] {
  var out = c
  var inner = c["card"] as? [String: Any] ?? [:]
  for (k, v) in kv { inner[k] = v }
  out["card"] = inner
  return out
}

@Suite struct MultiplayerAgentRequestTests {
  // MARK: karta zgody

  @Test func kartaMowiKtoProsiTwojAgentIZakresZUslugi() {
    let a = AgentHarness()
    a.open()
    #expect(a.m.title == "Multiplayer › Nora")
    #expect(a.m.state == "asks your agent")
    #expect(a.texts.contains("verified by Tailscale · nora@example.test"))
    #expect(a.texts.contains(quoteDefault))
    #expect(a.m.lines.contains(.title("your agent", right: "", tone: .tx2, focus: nil)))
    // Jeden odpowiadający: bez listy sesji, bez Codexa, bez wyboru wykonawcy (§7.1).
    #expect(a.rows.isEmpty)
    let scope = saScope.flatMap(MultiplayerAgentRequestPane.scopeRows)
    #expect(scope.allSatisfy(a.texts.contains))
    #expect(a.keyWords == ["let my agent answer", "always for Nora", "answer yourself", "⌘⌫ decline", "esc later"])
    #expect(a.m.side == MPSide(text: "expires 10:00", tone: .dim))
    // Pozycje tylko do kliknięcia liczą się słowem, bez klawisza (okno klasyczne rysuje je przyciskami w wierszach).
    #expect(MultiplayerPane.lineChars(nil, [MPKey.click("let my agent answer", .allowSuperagent)]) == 19)
    // Otwarcie karty woła `seen` raz; listy odpowiadających (`inbox/{id}/agents`) już nie ma.
    #expect(a.t.posts("inbox/\(r1)/seen").count == 1)
    #expect(a.t.gets("inbox/\(r1)/agents") == 0)
  }

  /// §7.2 (D10): Enter, spacja, ⌘↵ (także przytrzymane) i ⌘G nigdy nie zgadzają się ani nie wysyłają.
  @Test func zadenKlawiszNieZgadzaSieAniNieWysyla() {
    let a = AgentHarness()
    a.open()
    a.advance(5_000)
    a.enter(); a.space(); a.cmdEnter(); a.cmdEnter(isRepeat: true)
    a.panel.key(MPKeyEvent.from(key: "g", characters: "g", command: true))
    #expect(a.allows.isEmpty)
    #expect(a.r?.step == .card)
    // Szkic do przejrzenia: te same klawisze nie wysyłają.
    let h = AgentHarness(card: card(state: "answer-ready", executor: ["kind": "superagent"],
                                    sa: superagent(stage: "review", answer: ["text": "Use /v2/refunds.", "knows": true])))
    h.open()
    h.advance(5_000)
    h.enter(); h.space(); h.cmdEnter(); h.cmdEnter(isRepeat: true)
    #expect(h.t.posts("inbox/\(r1)/send").isEmpty)
    // Dopiero klik (`perform` to ta sama akcja co przycisk).
    a.panel.perform(.allowSuperagent)
    #expect(a.allows.count == 1)
  }

  @Test func zgodaDopieroSekundePoTymJakKartaStanela() {
    let a = AgentHarness()
    a.open()
    a.advance(500)
    a.panel.perform(.allowSuperagent)
    #expect(a.allows.isEmpty)
    a.advance(600)
    a.t.ok("GET inbox/\(r1)", card(state: "allowed", executor: ["kind": "superagent"], sa: superagent(stage: "queued")))
    a.panel.perform(.allowSuperagent)
    #expect(a.allows.count == 1)
    let body = a.allows.at(0)
    // Skrót zakresu odpowiadającego i wyłącznie `executor.kind == superagent` (§10.2).
    #expect(body["contentHash"] as? String == hash("S"))
    #expect(executor(body)["kind"] as? String == "superagent" && Set(executor(body).keys) == ["kind"])
    #expect(Set(body.keys) == ["contentHash", "executor"])
    #expect(a.m.state == "your agent will answer in a moment" && a.m.brake?.help == "Stop ⌘.")
    #expect(a.texts.contains("only reads"))
  }

  @Test func alwaysForWysylaAlwaysIZnikaGdyWlaczone() {
    let a = AgentHarness()
    a.open()
    a.advance(1_000)
    a.panel.perform(.alwaysAllowSuperagent)
    #expect(a.allows.at(0)["always"] as? Bool == true)
    let on = AgentHarness(card: card(sa: superagent(alwaysAllow: true)))
    on.open()
    #expect(on.keyWords == ["let my agent answer", "answer yourself", "⌘⌫ decline", "esc later"])
  }

  @Test func bezClaudeCodeJasnaOdmowaBezZgody() {
    let a = AgentHarness(card: card(sa: superagent(available: false)))
    a.open()
    #expect(a.texts.contains { $0.hasPrefix("your agent is unavailable") })
    #expect(!a.texts.contains { $0.contains("codex") })
    // §16.2 (A-N4): bez agenta zostaje odpowiedź własnymi słowami.
    #expect(a.keyWords == ["answer yourself", "⌘⌫ decline", "esc later"])
    a.advance(5_000)
    a.panel.perform(.allowSuperagent)
    #expect(a.allows.isEmpty)
    // Usługa sprzed 2.10 (bez `card.superagent`): też bez zgody.
    let old = AgentHarness(card: card(sa: nil))
    old.open()
    #expect(old.texts.contains("your agent can’t answer this here"))
    #expect(old.keyWords == ["⌘⌫ decline", "esc later"])
  }

  @Test func odmowaZawszeWypisanaIKlikalnaZPowodem() {
    let a = AgentHarness()
    a.open()
    #expect(a.m.keys.contains { $0.action == .armDecline && $0.keeps })
    a.t.refuse("POST inbox/\(r1)/allow", 503, "not-saved")
    a.advance(1_000); a.panel.perform(.allowSuperagent)
    #expect(a.m.sentence?.tone == .red && a.visible.contains("⌘⌫ decline"))
    a.t.refuse("POST inbox/\(r1)/allow", 409, "executor-retired")
    a.panel.perform(.allowSuperagent)
    #expect(a.m.sentence?.tone == .amber && a.visible.contains("⌘⌫ decline"))
    a.cmdDelete()
    #expect(a.m.state == "decline?")
    #expect(a.panel.textFieldFocused)
    a.keys("busy until friday")
    // Enter w polu powodu nie odmawia (§7.2): wysyła dopiero klik.
    a.enter()
    #expect(a.t.posts("inbox/\(r1)/decline").isEmpty)
    a.panel.perform(.sendDecline)
    #expect(a.t.posts("inbox/\(r1)/decline").first?["reason"] as? String == "busy until friday")
    a.cardNow(card(state: "declined", decline: "busy until friday", decided: t0 + 60_000, reason: "declined"))
    #expect(a.m.state == "declined · 8:01")
    #expect(a.texts.contains("✗ busy until friday"))
  }

  @Test func zgodaNiezapisanaZostawiaKarteIRetry() {
    let a = AgentHarness()
    a.open()
    a.t.refuse("POST inbox/\(r1)/allow", 503, "not-saved")
    a.advance(1_000); a.panel.perform(.allowSuperagent)
    #expect(a.m.sentence?.text == "not saved · nothing ran" && a.m.sentence?.tone == .red)
    #expect(a.visible.first == "⌘R retry")
    #expect(a.m.state == "asks your agent")
    a.cmdR()
    #expect(a.allows.count == 2)
    #expect(a.allows.at(1)["contentHash"] as? String == a.allows.at(0)["contentHash"] as? String)
  }

  @Test func zgodaPrzyPrzyjmowaniuWylaczonymPozaEkranemNicNieUruchamiaIZdejmujeKarte() {
    let a = AgentHarness()
    a.open()
    #expect(MultiplayerAgentRequestPane.refusalText(status: 409, code: "not-accepting", name: "Nora")?.0
      == "requests from people are off · nothing ran")
    a.t.ok("GET status", status(accept: false))
    a.t.refuse("POST inbox/\(r1)/allow", 409, "not-accepting")
    a.advance(1_000); a.panel.perform(.allowSuperagent)
    #expect(a.allows.count == 1)
    #expect(a.r == nil && !a.texts.contains(quoteDefault))
    #expect(a.texts.contains("1 request waits · turn on to see it"))
  }

  // MARK: szkic do przejrzenia i „nie wiem” (§1.3 pkt 3–4)

  @Test func szkicSendEditDontSendTylkoKlikiem() {
    let draft: [String: Any] = ["text": "Use /v2/refunds.", "knows": true, "source": ["kind": "session", "label": "billing notes"]]
    let a = AgentHarness(card: card(state: "answer-ready", executor: ["kind": "superagent"], sa: superagent(stage: "review", answer: draft)))
    a.open()
    #expect(a.m.state == "your agent’s answer")
    #expect(a.texts.contains("✓ Use /v2/refunds.") && a.texts.contains("from: billing notes"))
    #expect(a.keyWords == ["send", "⌘E edit", "don’t send", "esc back"])
    a.panel.perform(.sendHeldAnswer)
    #expect(a.t.posts("inbox/\(r1)/send").count == 1)
    // „Don’t send” to odmowa (`decline`), bez wysyłki szkicu.
    let d = AgentHarness(card: card(state: "answer-ready", executor: ["kind": "superagent"], sa: superagent(stage: "review", answer: draft)))
    d.open()
    d.panel.perform(.dontSend)
    #expect(d.t.posts("inbox/\(r1)/send").isEmpty && d.t.posts("inbox/\(r1)/decline").count == 1)
  }

  @Test func nieWieTylkoWlasnaOdpowiedzBezSendSzkicu() {
    let unknown: [String: Any] = ["text": "I couldn’t find the refunds endpoint.", "knows": false]
    let a = AgentHarness(card: card(state: "needs-owner", executor: ["kind": "superagent"],
                                    sa: superagent(stage: "needs-owner", answer: unknown)))
    a.open()
    #expect(a.m.state == "your agent doesn’t know")
    #expect(a.keyWords == ["answer yourself", "don’t send", "esc back"])
    // Szkic „nie wiem” nigdy nie wychodzi trasą `send`.
    a.panel.perform(.sendHeldAnswer)
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty)
    a.panel.perform(.armSelfAnswer)
    #expect(a.r?.step == .answerSelf && a.panel.textFieldFocused)
    a.keys("POST /v2/refunds")
    a.enter()
    #expect(a.t.posts("inbox/\(r1)/answer").isEmpty)
    a.panel.perform(.sendSelfAnswer)
    #expect(a.t.posts("inbox/\(r1)/answer").first?["text"] as? String == "POST /v2/refunds")
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty)
  }

  @Test func stopMowiStoppedDopieroPoPotwierdzeniuZKarty() {
    let working = card(state: "working", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only", "session": NSNull()])
    let a = AgentHarness(card: working)
    a.open()
    #expect(a.m.state == "working" && a.m.stateDot)
    #expect(a.m.brake == MPBrake(enabled: true, help: "Stop ⌘.", action: .stopWork))
    #expect(a.texts.contains("answers new Codex task") && a.texts.contains("access read only"))
    #expect(a.keyWords == ["esc back"])
    // Usługa jeszcze nie odpowiedziała: `stopping`, ikona nieczynna, nigdy `stopped`.
    a.t.held = ["POST inbox/\(r1)/stop"]
    a.cmdPeriod()
    #expect(a.t.posts("inbox/\(r1)/stop").count == 1)
    #expect(a.m.state == "stopping" && a.m.brake?.enabled == false)
    a.cmdPeriod()
    #expect(a.t.posts("inbox/\(r1)/stop").count == 1)
    // Odpowiedź 200 nie zmienia słowa; mówi karta.
    a.t.ok("GET inbox/\(r1)", card(state: "declined", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"], stop: "requested", reason: "stop-unconfirmed"))
    a.t.release()
    #expect(a.m.state == "stopping")
    a.cardNow(card(state: "declined", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"], stop: "failed", reason: "stop-unconfirmed"))
    #expect(a.m.state == "stop not confirmed" && a.m.brake == nil)
    #expect(!a.m.state.contains("stopped") && !a.texts.contains { $0.contains("stopped by") })
    a.cardNow(card(state: "declined", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"], decided: t0 + 5 * 60_000, stop: "confirmed", reason: "stopped"))
    #expect(a.m.state == "stopped · 8:05")
    #expect(a.texts.contains("■ stopped by you · the Codex task ended"))
  }

  @Test func stopNiezapisanyMowiToWprostIRetry() {
    let a = AgentHarness(card: card(state: "working", executor: ["kind": "claude-session", "session": "api-refactor"]))
    a.open()
    a.t.refuse("POST inbox/\(r1)/stop", 503, "not-saved")
    a.m.brake.map { a.panel.perform($0.action) }
    #expect(a.m.sentence?.tone == .red && a.visible.first == "⌘R retry")
    #expect(a.m.state == "stopping")
    a.t.ok("POST inbox/\(r1)/stop", ["ok": true, "state": "declined", "interrupted": null()])
    a.cmdR()
    #expect(a.t.posts("inbox/\(r1)/stop").count == 2)
  }

  @Test func stopNiezapisanyNieMowiCoWidziNora() {
    let ex: [String: Any] = ["kind": "claude-session", "session": "api-refactor"]
    let a = AgentHarness(card: card(state: "working", executor: ex))
    a.open()
    // ⌘. → 503 not-saved: zatrzymanie potwierdzone, ale niezapisane; Nora do zapisu czyta zadanie jak na dysku.
    a.t.refuse("POST inbox/\(r1)/stop", 503, "not-saved")
    a.t.ok("GET inbox/\(r1)", card(state: "declined", executor: ex, decided: t0, declineSaved: false, stop: "confirmed", reason: "stopped"))
    a.cmdPeriod()
    #expect(a.t.posts("inbox/\(r1)/stop").count == 1)
    #expect(a.m.state == "stopped · 8:00")
    #expect(a.texts.contains("■ stopped by you · api-refactor took Esc"))
    #expect(!a.texts.contains { $0.contains("sees stopped") })
    #expect(a.texts.contains("not saved · Nora still sees it working"))
    #expect(a.texts.filter { $0.hasPrefix("not saved") }.count == 1)
    #expect(a.m.sentence?.text == "the stop isn’t saved yet" && a.m.sentence?.tone == .red && a.visible.first == "⌘R retry")
    // `retry` zapisuje: karta bez `declineSaved` mówi, co widzi Nora.
    a.t.ok("POST inbox/\(r1)/stop", ["ok": true, "state": "declined", "interrupted": null()])
    a.t.ok("GET inbox/\(r1)", card(state: "declined", executor: ex, decided: t0, stop: "confirmed", reason: "stopped"))
    a.cmdR()
    #expect(a.t.posts("inbox/\(r1)/stop").count == 2)
    #expect(a.texts.contains("nothing went back · Nora sees stopped"))
    #expect(!a.texts.contains { $0.hasPrefix("not saved") })
    // Niepotwierdzone i niezapisane: też nic o tym, co Nora widzi po zatrzymaniu.
    a.cardNow(card(state: "declined", executor: ex, decided: t0, declineSaved: false, stop: "failed", reason: "stop-unconfirmed"))
    #expect(a.m.state == "stop not confirmed")
    #expect(a.texts.contains("not saved · Nora still sees it working") && !a.texts.contains { $0.contains("sees not stopped") })
    a.cardNow(card(state: "declined", executor: ex, decided: t0, stop: "failed", reason: "stop-unconfirmed"))
    #expect(a.texts.contains("nothing goes back · Nora sees not stopped"))
  }

  @Test func stoppedTylkoZPolaStopKarty() {
    // Karta bez pola `stop` nie potwierdza zatrzymania, nawet z powodem `stopped`, i nie mówi, co widzi Nora.
    let a = AgentHarness(card: card(state: "declined", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"],
                                    decided: t0, reason: "stopped"))
    a.open()
    #expect(a.m.state == "stop not confirmed")
    #expect(!a.texts.contains { $0.contains("stopped by") || $0.contains(" sees ") })
    #expect(a.texts.contains("nothing goes back"))
  }

  @Test func wynikNiezapisanyNieMowiCoWidziNora() {
    // Karta z `declineSaved:false` w każdym stanie: żadnego „saved · Nora sees …” ani „Nora sees …”.
    let ex: [String: Any] = ["kind": "codex-task", "project": "northwind", "mode": "read-only"]
    for c in [card(state: "declined", decline: "busy", decided: t0, declineSaved: false, reason: "declined"),
              card(state: "declined", decided: t0, declineSaved: false, reason: "declined"),
              card(state: "failed", executor: ex, decided: t0, declineSaved: false, reason: "timeout"),
              card(state: "expired", remaining: 0, declineSaved: false)] {
      let a = AgentHarness(card: c)
      a.open()
      #expect(!a.texts.contains { $0.contains(" sees ") })
      #expect(a.texts.contains("not saved · Nora doesn’t see it yet"))
    }
    let saved = AgentHarness(card: card(state: "declined", decided: t0, reason: "declined"))
    saved.open()
    #expect(saved.texts.contains("saved · Nora sees declined"))
  }

  @Test func stopBezOdpowiedziUslugiOddajeHamulec() {
    let a = AgentHarness(card: card(state: "working", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"]))
    a.open()
    a.t.replies["POST inbox/\(r1)/stop"] = (.failed, nil)
    a.cmdPeriod()
    #expect(a.m.state == "working" && a.m.brake?.enabled == true)
    #expect(a.m.sentence?.text == "the service didn’t answer · try again")
    a.cmdPeriod()
    #expect(a.t.posts("inbox/\(r1)/stop").count == 2)
  }

  @Test func odpowiedzJestDanymiAKropkaKtoSkonczylZostajeZielona() {
    let text = "use /v2/refunds\u{1B}[31m now\u{202E}x\u{200B}y [link](https://example.test)"
    let a = AgentHarness(card: card(state: "answered", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"], answer: ["text": text, "truncated": true, "masked": 2], decided: t0 + 7 * 60_000))
    a.open()
    #expect(a.m.state == "answered · 8:07")
    let shown = a.texts.first { $0.hasPrefix("✓") } ?? ""
    #expect(!shown.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E || $0.value == 0x200B })
    #expect(shown.contains("[link](https://example.test)"))
    #expect(a.texts.contains("2 values were masked before they left"))
    #expect(a.texts.contains("cut at 16,000 characters"))
    // „went back” dopiero, gdy Nora odpowiedź odebrała; wstrzymana nigdy tak nie brzmi.
    #expect(a.texts.contains("ready for Nora · Codex in northwind") && !a.texts.contains { $0.hasPrefix("went back") })
    let answered = card(state: "answered", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"],
                        answer: ["text": text, "truncated": true, "masked": 2], decided: t0 + 7 * 60_000)
    a.cardNow(with(answered, ["answerReadAt": t0 + 8 * 60_000]))
    #expect(a.texts.contains("went back to Nora · Codex in northwind"))
    a.cardNow(with(answered, ["withheld": "key-changed"]))
    #expect(a.texts.contains("withheld · Nora won’t get it") && !a.texts.contains { $0.hasPrefix("went back") || $0.hasPrefix("ready for") })
    #expect(a.rows.first?.sign == .dot(.done))
    #expect(a.keyWords == ["⌘C copy answer", "esc back"])
    a.panel.press(.cmdC)
    #expect(a.copied.first.map { !$0.unicodeScalars.contains { $0.value == 0x1B } } == true)
  }

  @Test func wynikiBezOdpowiedzi() {
    let ex: [String: Any] = ["kind": "claude-session", "session": "api-refactor"]
    let f = AgentHarness(card: card(state: "failed", executor: ex, decided: t0, reason: "agent-unavailable"))
    f.open()
    #expect(f.m.state == "failed · 8:00" && f.m.stateTone == .red)
    #expect(f.texts.contains("api-refactor was never free · nothing typed"))
    #expect(f.texts.contains("nothing went back · Nora sees failed"))
    let e = AgentHarness(card: card(state: "expired"))
    e.open()
    #expect(e.m.state == "expired" && e.texts.contains("nothing ran · Nora sees expired"))
    let w = AgentHarness(card: card(remaining: 1_000))
    w.open()
    w.advance(1_500)
    #expect(w.m.state == "expired")
    w.cmdEnter()
    #expect(w.allows.isEmpty)
    let c = AgentHarness(card: card(state: "canceled", executor: ["kind": "codex-task", "project": "northwind", "mode": "read-only"], decided: t0, stop: "failed"))
    c.open()
    #expect(c.m.state == "canceled · 8:00")
    #expect(c.texts.contains("a Codex process may still run here"))
    #expect(MultiplayerAgentRequestPane.failedText("timeout", session: nil) == "stopped at its time limit · no answer")
  }

  // MARK: strażnicy: wyłączone przyjmowanie, wyłączony Multiplayer

  @Test func przyWylaczonymPrzyjmowaniuNicOdOsoby() {
    let a = AgentHarness(st: status(accept: false))
    a.open()
    #expect(a.r == nil)
    #expect(a.t.gets("inbox/\(r1)") == 0 && a.t.gets("inbox/\(r1)/agents") == 0)
    #expect(a.texts.contains("1 request waits · turn on to see it"))
    let b = AgentHarness()
    b.open()
    #expect(b.r != nil)
    b.t.ok("GET status", status(accept: false))
    b.panel.poll()
    #expect(b.r == nil && b.m.title == "Multiplayer")
    let reads = b.t.gets("inbox/\(r1)/agents")
    b.panel.poll()
    #expect(b.t.gets("inbox/\(r1)/agents") == reads)
  }

  @Test func wylaczonyMultiplayerPozaPanelemZdejmujeKarteICytat() {
    let a = AgentHarness()
    a.open()
    #expect(a.r != nil && a.texts.contains(quoteDefault))
    _ = a.h.vault.disable()
    // Odczyt co 2 s nie dotyka pęku kluczy: wyłączenie poza panelem widać po następnym odczycie pęku (gest).
    a.panel.poll()
    a.panel.perform(.checkAgain)
    #expect(a.r == nil)
    #expect(a.m.title == "Multiplayer")
    #expect(!a.texts.contains(quoteDefault))
    #expect(a.rows.isEmpty && !a.m.lines.contains(.title("who answers", right: "", tone: .tx2, focus: nil)))
    #expect(!a.texts.contains { $0.contains("goes back to Nora") })
  }

  @Test func zgodaPoWylaczeniuMultiplayeraPozaPanelemNiczegoNieWysyla() {
    let a = AgentHarness()
    a.open()
    a.advance(5_000)
    _ = a.h.vault.disable()
    // Przed odczytem co 2 s: klik zgody najpierw czyta sejf i zdejmuje kartę, zgoda nie wychodzi.
    a.panel.perform(.allowSuperagent)
    #expect(a.allows.isEmpty)
    #expect(a.r == nil && !a.texts.contains(quoteDefault))
  }

  @Test func modelPrzyWylaczonymMultiplayerzeNieRysujeKarty() {
    let a = AgentHarness()
    a.open()
    var i = a.panel.input
    #expect(i.agent != nil)
    i.disablePending = true
    let m = MultiplayerPanel.model(i, zone: TimeZone(identifier: "UTC")!)
    #expect(m.title == "Multiplayer")
    #expect(!m.lines.contains { if case let .quote(s, _) = $0 { return s == quoteDefault } else { return false } })
  }

  @Test func wierszOsobyPokazujeProsbeIOtwieraKarte() {
    let a = AgentHarness()
    a.on()
    a.panel.focus(.person(nora))
    let row = a.m.lines.compactMap { if case let .person(r) = $0 { return r } else { return nil } }.first
    #expect(row?.state == "asks your agent · 10:00" && row?.tone == .amber)
    #expect(a.keyWords == ["↵ review", "⇥ ask", "space pause", "⌘⌫ remove"])
    #expect(width(a.m) <= 50)
    a.enter()
    #expect(a.r?.id == r1 && a.m.state == "asks your agent")
    a.esc()
    #expect(a.r == nil && a.panel.input.focus == .person(nora))
  }

  @Test func znakIPowiadomienieJakDlaPytaniaIWycofanie() {
    let t = FakeMPBodyTransport()
    t.ok("GET status", status())
    t.ok("GET peers", ["ok": true, "peers": [peer()]])
    t.ok("GET inbox", ["ok": true, "inbox": [row(r1), row(r2, delivered: t0 + 1, kind: "ask-person")]])
    let n = SpyNotifier()
    let w = MultiplayerInboxWatch(client: MultiplayerClient(transport: t), notifier: n, isOn: { true })
    w.tick()
    #expect(w.band?.count == 2 && w.band?.questionId == r1)
    #expect(n.posted.count == 1)
    #expect(n.posted.first?.title == "Nora asks your agent")
    #expect(n.posted.first?.body == "Open modularOS to allow or decline · expires in 10 min")
    #expect(!(n.posted.first?.body.contains("endpoint") ?? true))
    // Prośba przestała czekać (zgoda): powiadomienie zdjęte.
    t.ok("GET inbox", ["ok": true, "inbox": [row(r1, state: "allowed", remaining: 0)]])
    w.tick()
    #expect(n.withdrawn.contains(r1) && w.band == nil)
    // Przy wyłączonym przyjmowaniu nic: ani znaku, ani powiadomienia.
    let t2 = FakeMPBodyTransport()
    t2.ok("GET status", status(accept: false))
    t2.ok("GET peers", ["ok": true, "peers": [peer()]])
    t2.ok("GET inbox", ["ok": true, "inbox": [row(r1)]])
    let n2 = SpyNotifier()
    let w2 = MultiplayerInboxWatch(client: MultiplayerClient(transport: t2), notifier: n2, isOn: { true })
    w2.tick()
    #expect(w2.band == nil && n2.posted.isEmpty)
    // Wyłączony Multiplayer: nic nie jest czytane.
    let t3 = FakeMPBodyTransport()
    let w3 = MultiplayerInboxWatch(client: MultiplayerClient(transport: t3), notifier: n2, isOn: { false })
    w3.tick()
    #expect(t3.calls.isEmpty && w3.band == nil)
  }

  @Test func klawiszCmdKropkaToHamulec() {
    #expect(MPKeyRoute.of(MPKeyEvent.from(key: ".", characters: ".", command: true), textField: false) == .press(.cmdPeriod))
    #expect(MPKeyRoute.of(MPKeyEvent.from(key: ".", characters: ".", command: true, isRepeat: true), textField: false) == .swallow)
  }

  @Test func zakresLamanyWKolumnieBezUtratyTresci() {
    for s in codexScope("a-very-long-project-name-that-goes-on", write: false) + sessionScope("api-refactor", "northwind") {
      let rows = MultiplayerAgentRequestPane.scopeRows(s)
      #expect(rows.allSatisfy { $0.count <= 44 })
      let words = { (x: String) in x.replacingOccurrences(of: "·", with: " ").replacingOccurrences(of: ".", with: " ")
        .replacingOccurrences(of: "'", with: "’").lowercased().split(separator: " ") }
      #expect(words(rows.joined(separator: " ")) == words(s))
    }
  }
}

// MARK: - karta prośby pod wcięciem

/// Karta otwarta tak, jak otwiera ją klik w sowę albo w powiadomienie: panel bez odświeżenia stanu, potem `openQuestion`.
private func notch(_ a: AgentHarness, _ id: String = r1) {
  a.h.hello(); a.panel.opened(); a.panel.perform(.turnOn); a.panel.closed()
  a.panel.opened(refresh: false)
  a.panel.openQuestion(id)
}

/// Zdanie wiersza agenta we wcięciu po nazwie (to, co wcięcie już pokazuje).
private let widget: (String) -> String? = { $0 == "api-refactor" ? "Editing refunds.ts" : nil }

@Suite struct RightRequestCardTests {
  @Test func kartaMowiKtoProsiPytanieIZakresOdpowiadajacego() {
    let a = AgentHarness()
    notch(a)
    #expect(a.panel.questionCardStands)
    #expect(a.panel.questionModel(notch: 330) == nil)
    let c = a.panel.requestCard(doing: widget)!
    #expect(c.phase == .pending && c.name == "Nora" && c.time == "now")
    #expect(c.canAllowAgent && !c.agentReady && c.scope == saScope)
    _ = a.panel.requestRun(.allowSuperagent)
    #expect(a.allows.isEmpty)
    a.advance(1_000)
    #expect(a.panel.requestCard()!.agentReady)
    _ = a.panel.requestRun(.allowSuperagent)
    #expect(a.allows.count == 1)
  }

  @Test func staraZgodaNaSesjeNieJestJuzAkcjaKarty() {
    let a = AgentHarness()
    notch(a)
    a.advance(1_000)
    // `allowAgent` (wybór sesji/Codexa) nie stoi na karcie: nic nie wychodzi.
    _ = a.panel.requestRun(.allowAgent)
    #expect(a.allows.isEmpty)
  }

  @Test func declineIdzieDrogaOdmowy() {
    let a = AgentHarness()
    notch(a)
    _ = a.panel.requestRun(.armDecline)
    #expect(a.panel.requestCard()?.phase == .reason)
    a.t.ok("GET inbox/\(r1)", card(state: "declined"))
    _ = a.panel.requestRun(.sendDecline)
    #expect(a.t.posts("inbox/\(r1)/decline").count == 1)
    #expect(a.allows.isEmpty)
  }

  @Test func laterZamykaKarteBezDecyzji() {
    let a = AgentHarness()
    notch(a)
    #expect(a.panel.requestRun(.later) == .close)
    #expect(a.allows.isEmpty && a.t.posts("inbox/\(r1)/decline").isEmpty)
  }

  @Test func poZgodzieStanZKartyUslugi() {
    let a = AgentHarness(card: card(state: "working", executor: ["kind": "superagent"], sa: superagent(stage: "working")))
    notch(a)
    let c = a.panel.requestCard()!
    #expect(c.phase == .answering && c.status == "Your agent is looking" && c.canStop)
  }

  @Test func szkicINieWieNaKarcie() {
    let draft: [String: Any] = ["text": "Use /v2/refunds.", "knows": true, "source": ["kind": "session", "label": "billing notes"]]
    let a = AgentHarness(card: card(state: "answer-ready", executor: ["kind": "superagent"], sa: superagent(stage: "review", answer: draft)))
    notch(a)
    let h = a.panel.requestCard()!
    #expect(h.phase == .held && h.statusNote == "Use /v2/refunds." && h.status == "Answer for Nora · from: billing notes")
    let u = AgentHarness(card: card(state: "needs-owner", executor: ["kind": "superagent"],
                                    sa: superagent(stage: "needs-owner", answer: ["text": "I don’t know.", "knows": false])))
    notch(u)
    #expect(u.panel.requestCard()?.phase == .unknown)
    _ = u.panel.requestRun(.sendHeldAnswer)
    #expect(u.t.posts("inbox/\(r1)/send").isEmpty)
    _ = u.panel.requestRun(.armSelfAnswer)
    #expect(u.panel.requestCard()?.phase == .answerSelf)
  }

  @Test func wylaczonePrzyjmowanieKartyNieMa() {
    let a = AgentHarness(st: status(accept: false))
    notch(a)
    #expect(a.panel.requestCard() == nil)
    #expect(a.t.gets("inbox/\(r1)") == 0)
  }
}

private func null() -> NSNull { NSNull() }

private extension Array where Element == [String: Any] {
  /// Element bez wyjścia poza tablicę (test pada asercją, nie przerywa całego przebiegu).
  func at(_ i: Int) -> [String: Any] { i < count ? self[i] : [:] }
}
