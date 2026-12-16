// Odpowiadający (Superagent, WP-SUPERAGENT-CC §1.3, §10.2) na atrapach: prawdziwy `MultiplayerPanel` z kartą prośby,
// na której usługa mówi, że agent może odpowiedzieć. Klawisze idą drogą zdarzeń widoku i nigdy nie zgadzają się ani
// nie wysyłają (§7.2, D10); przyciski karty tą samą drogą co klik (`perform`). Bez sieci, bez usługi i bez prawdziwego agenta: zgoda to tylko wywołanie atrapy usługi.
import Foundation
import Testing
@testable import MOCore

private let nora = "peer_0000000000000001"
private let r1 = "mpt_000000000000000000000011"
private let t0: Double = 1_800_000_000_000
private func hash(_ c: Character) -> String { String(repeating: c, count: 43) }

private func status() -> [String: Any] {
  ["ok": true, "enabled": true, "listening": true, "gate": "listening", "selfAddress": "https://laptop.example.ts.net:8443",
   "keyId": hash("A"), "words": "cedar · violin · 27", "acceptRequests": true, "reviewAnswers": true,
   "ownControl": false, "selfLogin": "owner@example.test", "counts": ["peers": 1, "inbox": 1, "outbox": 0],
   "agent": ["alwaysAllow": 0, "unreviewed": 0, "answersDay": 0]]
}

private func peer() -> [String: Any] {
  ["peerId": nora, "login": "nora@example.test", "displayName": "Nora", "address": "https://nora.example.ts.net:8443",
   "state": "active", "keyId": hash("B"), "words": "maple · river · 47", "candidateKeyId": NSNull(),
   "candidateWords": NSNull(), "alwaysOpenQuestions": false, "createdAt": t0, "updatedAt": t0,
   "version": "2.6.2+1", "role": "person", "sameLogin": false, "alwaysAllow": false, "holdAnswers": true, "agentAnswers24h": 0]
}

private func row(state: String = "received") -> [String: Any] {
  ["id": r1, "peerId": nora, "from": ["displayName": "Nora", "login": "nora@example.test"], "kind": "ask-agent", "state": state,
   "remainingMs": 600_000, "quoteHead": "Which endpoint?", "deliveredAt": t0, "seenAt": NSNull()]
}

/// `card.superagent` (§10.2): bez `proposal`, `ownerAsk`, `startHash`.
private func sa(available: Bool = true, why: String? = nil, stage: String? = nil, answer: [String: Any]? = nil,
                hash h: Character = "S", hold: Bool = true) -> [String: Any] {
  ["available": available, "why": why ?? NSNull(),
   "scope": available ? ["Reads the folders your agents work in and your recent sessions.",
                         "Only reads: no commands, no changes, no files with keys."] : NSNull(),
   "contentHash": available && stage == nil ? hash(h) : NSNull(), "alwaysAllow": false,
   "auto": stage == nil ? NSNull() : false, "holdAnswers": hold, "stage": stage ?? NSNull(),
   "since": stage == nil ? NSNull() : t0, "steps": 0, "answer": answer ?? NSNull()]
}

private func card(state: String = "received", superagent: [String: Any]? = sa(), executor: [String: Any]? = nil,
                  answer: [String: Any]? = nil, reason: String? = nil) -> [String: Any] {
  let from: [String: Any] = ["displayName": "Nora", "login": "nora@example.test", "verified": true, "keyWords": "maple · river · 47"]
  var c: [String: Any] = ["id": r1, "peerId": nora, "from": from, "kind": "ask-agent", "live": "off",
                          "scope": ["Your agent answers this."],
                          "quote": "Which endpoint handles refunds?", "remainingMs": 600_000, "state": state]
  c["contentHash"] = hash("H")
  c["deliveredAt"] = t0
  for k in ["liveView", "attachment", "plan", "agentSid", "chain", "seenAt", "answerReadAt", "declineText", "decidedAt", "stop"] {
    c[k] = NSNull()
  }
  c["reason"] = reason ?? NSNull()
  c["answer"] = answer ?? NSNull()
  c["executor"] = executor ?? NSNull()
  c["superagent"] = superagent ?? NSNull()
  return ["ok": true, "card": c]
}

private let superExec: [String: Any] = ["kind": "superagent", "project": NSNull(), "mode": NSNull(), "session": NSNull()]

private final class SuperHarness {
  let h = MPHarness()
  let t = FakeMPBodyTransport()
  var clock: Double = t0
  lazy var panel: MultiplayerPanel = MultiplayerPanel(
    controller: h.c, client: MultiplayerClient(transport: t), command: MultiplayerPane.command("tailscale"), thisMac: "laptop",
    copy: { _ in }, memory: PamiecFlag(), later: { _, _ in },
    now: { [unowned self] in Date(timeIntervalSince1970: clock / 1000) }, zone: TimeZone(identifier: "UTC")!)

  init(card c: [String: Any] = card(), inbox: [[String: Any]] = [row()]) {
    t.ok("GET status", status())
    t.ok("GET peers", ["ok": true, "peers": [peer()]])
    t.ok("GET inbox", ["ok": true, "inbox": inbox])
    t.ok("GET inbox/\(r1)", c)
    t.ok("POST inbox/\(r1)/seen", ["ok": true, "seenAt": t0])
    t.ok("POST inbox/\(r1)/allow", ["ok": true, "state": "allowed", "codex": false])
    t.ok("POST inbox/\(r1)/answer", ["ok": true, "state": "answered"])
    t.ok("POST inbox/\(r1)/decline", ["ok": true])
    t.ok("POST inbox/\(r1)/send", ["ok": true, "state": "answered"])
    t.ok("POST inbox/\(r1)/stop", ["ok": true, "state": "declined", "interrupted": true])
  }

  func open() { h.hello(); panel.opened(); panel.perform(.turnOn); panel.openQuestion(r1) }
  var m: MultiplayerPaneModel { panel.model }
  var keyWords: [String] { m.keys.map { [$0.label, $0.word].filter { !$0.isEmpty }.joined(separator: " ") } }
  var texts: [String] {
    m.lines.compactMap {
      switch $0 {
      case let .text(s, _), let .quote(s, _): return s
      case let .signed(sign, s, _, _): return "\(sign) \(s)"
      case let .answerField(s, p, _): return "› \(s.isEmpty ? p : s)"
      default: return nil
      }
    }
  }
  func advance(_ ms: Double) { clock += ms; panel.tick() }
  func cmdEnter(isRepeat: Bool = false) { panel.key(MPKeyEvent.from(key: "\r", characters: "\r", command: true, isRepeat: isRepeat)) }
  func cmdG() { panel.key(MPKeyEvent.from(key: "g", characters: "g", command: true)) }
  func enter() { panel.key(MPKeyEvent.from(key: "\r", characters: "\r")) }
  func keys(_ s: String) { for ch in s { panel.key(MPKeyEvent.from(key: ch, characters: String(ch))) } }
  func cardNow(_ c: [String: Any]) { t.ok("GET inbox/\(r1)", c); panel.poll() }
  var allows: [[String: Any]] { t.posts("inbox/\(r1)/allow") }
}

@Suite struct MultiplayerSuperagentTests {
  @Test func zakresIPrzegladZUslugiAZmianaSkrotuUzbrajaOdNowa() throws {
    var offer = sa()
    let scope = "Reads your project folders and up to 30 days of Claude Code sessions."
    offer["scope"] = [scope]
    let a = SuperHarness(card: card(superagent: offer))
    a.open()
    let c = try #require(a.panel.requestCard())
    #expect(c.canAllowAgent && !c.agentReady)
    #expect(c.scope == [scope] && c.holdAnswers == true)
    #expect(a.m.whole.values.contains(MultiplayerAgentRequestPane.scopeText(scope)))
    // Żadnego wyboru projektu ani sesji (§7.1).
    #expect(!a.m.keys.contains { $0.action == .openProject || $0.action == .allowAgent })
    _ = a.panel.requestRun(.allowSuperagent)
    a.advance(1100)
    _ = a.panel.questionKey(MPKeyEvent(.enter))
    _ = a.panel.questionKey(MPKeyEvent(.enter, command: true))
    _ = a.panel.questionKey(MPKeyEvent(.enter, command: true, isRepeat: true))
    #expect(a.panel.requestCard()?.agentReady == true && a.allows.isEmpty)
    offer["contentHash"] = hash("T")
    offer["holdAnswers"] = false
    a.cardNow(card(superagent: offer))
    _ = a.panel.requestRun(.allowSuperagent)
    #expect(a.panel.requestCard()?.agentReady == false && a.allows.isEmpty)
    #expect(a.panel.requestCard()?.holdAnswers == false)
    a.advance(1100)
    _ = a.panel.requestRun(.allowSuperagent)
    let granted = try #require(a.allows.first)
    #expect(a.allows.count == 1 && granted["contentHash"] as? String == hash("T") && granted["always"] == nil)
    #expect((granted["executor"] as? [String: Any])?["kind"] as? String == "superagent")
  }

  @Test func kartaDajeLetMyAgentAnswerIAlwaysForAZgodaDopieroPoSekundzie() {
    let a = SuperHarness()
    a.open()
    #expect(a.keyWords.prefix(2) == ["let my agent answer", "always for Nora"])
    let c = a.panel.requestCard()!
    #expect(c.canAllowAgent && !c.agentReady && c.agentLine == nil)
    a.panel.perform(.allowSuperagent)
    #expect(a.allows.isEmpty)
    a.advance(1_100)
    #expect(a.panel.requestCard()!.agentReady)
    // ⌘↵ i ⌘G nie są już skrótami zgody (§7.2).
    a.cmdEnter(); a.cmdG(); a.enter()
    #expect(a.allows.isEmpty)
    a.panel.perform(.allowSuperagent)
    #expect(a.allows.count == 1)
    let b = a.allows[0]
    #expect(b["contentHash"] as? String == hash("S"))
    #expect((b["executor"] as? [String: Any])?["kind"] as? String == "superagent")
    #expect(b["always"] == nil)
  }

  @Test func alwaysForWysylaFlageIZostajeNaKarcie() {
    let a = SuperHarness()
    a.open()
    a.advance(1_100)
    a.panel.perform(.alwaysAllowSuperagent)
    #expect(a.allows.count == 1)
    #expect(a.allows[0]["always"] as? Bool == true)
    #expect(a.t.gets("inbox/\(r1)") >= 2)
    #expect(a.panel.input.agent?.saving == false)
  }

  /// Bez Claude Code karta mówi dlaczego (bez „Codex”, D: Codex usunięty z odpowiadania).
  @Test func bezAgentaKartaMowiDlaczego() {
    let a = SuperHarness(card: card(superagent: sa(available: false, why: "no-claude")))
    a.open()
    let c = a.panel.requestCard()!
    #expect(!c.canAllowAgent)
    #expect(c.agentLine == "Your agent is unavailable. Check Claude Code in \(AgentCopy.settingsPath(.plugins, .multiplayer)).")
    #expect(!a.keyWords.contains { $0.hasPrefix("always") || $0.hasPrefix("let my agent") })
    a.advance(1_100)
    a.panel.perform(.allowSuperagent)
    a.panel.perform(.alwaysAllowSuperagent)
    #expect(a.allows.isEmpty)
  }

  @Test func starszaUslugaBezPolaSuperagentNieDajeZgody() {
    let a = SuperHarness(card: card(superagent: nil))
    a.open()
    #expect(a.keyWords == ["⌘⌫ decline", "esc later"])
    #expect(a.panel.requestCard()!.canAllowAgent == false)
  }

  /// Etap `working`/`queued`: tylko stan i hamulec, żadnej propozycji trasy ani pytania agenta (usunięte w §7.2).
  @Test func poZgodzieTylkoStanIHamulec() {
    let a = SuperHarness(card: card(state: "working", superagent: sa(stage: "working"), executor: superExec),
                         inbox: [row(state: "working")])
    a.open()
    #expect(a.m.state == "your agent is looking" && a.m.brake?.enabled == true)
    #expect(a.panel.requestCard()?.phase == .answering)
    a.cmdEnter(); a.enter()
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty && a.t.posts("inbox/\(r1)/answer").isEmpty)
  }

  @Test func klawiaturaEdycjiBezWysylaniaKlawiszem() {
    let draft = SuperHarness(card: card(state: "answer-ready", superagent: nil,
                                        answer: ["text": "OK!", "truncated": false, "masked": 0]), inbox: [row(state: "answer-ready")])
    draft.open()
    _ = draft.panel.requestRun(.editHeldAnswer)
    _ = draft.panel.questionKey(MPKeyEvent(.delete))
    _ = draft.panel.questionKey(.text("?"))
    _ = draft.panel.questionKey(MPKeyEvent(.enter, command: true, isRepeat: true))
    _ = draft.panel.questionKey(MPKeyEvent(.enter, command: true))
    _ = draft.panel.questionKey(MPKeyEvent(.enter))
    #expect(draft.panel.requestCard()?.reply == "OK?" && draft.t.posts("inbox/\(r1)/send").isEmpty)
    _ = draft.panel.requestRun(.sendHeldAnswer)
    #expect(draft.t.posts("inbox/\(r1)/send").first?["text"] as? String == "OK?")
  }

  /// Brak tekstu w karcie „answer-ready”: ani klawisz, ani przycisk nie zatwierdza szkicu. ⌘R czyta kartę.
  @Test func pelnaKartaBezSzkicuDajePonowienieZamiastSend() {
    let a = SuperHarness(card: card(state: "answer-ready", superagent: nil), inbox: [row(state: "answer-ready")])
    a.open()
    #expect(a.panel.requestCard()?.canRetry == true)
    #expect(a.panel.requestCard()?.phase != .held)
    #expect(!a.m.keys.contains { $0.action == .sendHeldAnswer || $0.action == .editHeldAnswer })
    a.cmdEnter()
    a.panel.perform(.sendHeldAnswer)
    a.t.ok("GET inbox/\(r1)", card(state: "answer-ready", superagent: nil,
                                  answer: ["text": "Ready", "truncated": false, "masked": 0]))
    _ = a.panel.requestRun(.retry)
    #expect(a.panel.requestCard()?.phase == .held && a.panel.requestCard()?.statusNote == "Ready")
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty)
    let before = a.panel.heldScreen()
    a.cardNow(card(state: "answer-ready", superagent: nil, answer: ["text": "Updated", "truncated": false, "masked": 0]))
    #expect(a.panel.heldScreen() != before, "zmiana szkicu unieważnia gest czekający na odczyt pęku")
    a.cmdEnter()
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty)
    _ = a.panel.requestRun(.sendHeldAnswer)
    #expect(a.t.posts("inbox/\(r1)/send").count == 1)
  }

  @Test func trzymanaOdpowiedzWychodziDopieroPoKliknieciuSend() {
    let draft: [String: Any] = ["text": "POST /v2/refunds", "knows": true, "source": ["kind": "session", "label": "billing notes"]]
    let held = card(state: "allowed", superagent: sa(stage: "review", answer: draft), executor: superExec)
    let a = SuperHarness(card: held, inbox: [row(state: "allowed")])
    a.open()
    let c = a.panel.requestCard()!
    #expect(c.phase == .held && c.statusNote == "POST /v2/refunds")
    #expect(c.status == "Answer for Nora · from: billing notes")
    a.cmdEnter(); a.enter()
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty)
    _ = a.panel.requestRun(.sendHeldAnswer)
    #expect(a.t.posts("inbox/\(r1)/send").count == 1)
    #expect(a.t.posts("inbox/\(r1)/send")[0]["text"] == nil)
  }

  /// „Edit” stawia pole z tekstem szkicu; „Send” wysyła wersję człowieka (`send {text}`); „Back” wraca bez wysyłki.
  @Test func editWysylaWersjeCzlowieka() {
    let held = card(state: "answer-ready", superagent: nil, executor: superExec,
                    answer: ["text": "POST /v2/refunds", "truncated": false, "masked": 0])
    let a = SuperHarness(card: held, inbox: [row(state: "answer-ready")])
    a.open()
    #expect(a.keyWords.contains("⌘E edit"))
    #expect(a.panel.requestRun(.editHeldAnswer) == .taken)
    #expect(a.panel.textFieldFocused && a.panel.requestCard()!.editing && a.panel.requestCard()!.reply == "POST /v2/refunds")
    a.keys(" only")
    #expect(a.panel.requestCard()!.reply == "POST /v2/refunds only")
    #expect(a.panel.requestRun(.back) == .taken)
    #expect(!a.panel.requestCard()!.editing && a.t.posts("inbox/\(r1)/send").isEmpty)
    a.panel.key(MPKeyEvent.from(key: "e", characters: "e", command: true))
    a.keys("!")
    _ = a.panel.requestRun(.sendHeldAnswer)
    #expect(a.t.posts("inbox/\(r1)/send").count == 1)
    #expect(a.t.posts("inbox/\(r1)/send")[0]["text"] as? String == "POST /v2/refunds!")
  }

  @Test func editZSekretemDajeZdanie() {
    let held = card(state: "answer-ready", superagent: nil, executor: superExec,
                    answer: ["text": "ok", "truncated": false, "masked": 0])
    let a = SuperHarness(card: held, inbox: [row(state: "answer-ready")])
    a.t.refuse("POST inbox/\(r1)/send", 409, "strong-secret")
    a.open()
    _ = a.panel.requestRun(.editHeldAnswer)
    _ = a.panel.requestRun(.sendHeldAnswer)
    #expect(a.panel.requestCard()!.sentence == MPSuperagentText.strongSecret)
    #expect(a.panel.requestCard()!.editing)
  }

  @Test func editZmienionyMaskowaniemWracaDoPola() {
    let held = card(state: "answer-ready", superagent: nil, executor: superExec,
                    answer: ["text": "ok", "truncated": false, "masked": 0])
    let a = SuperHarness(card: held, inbox: [row(state: "answer-ready")])
    a.t.refuse("POST inbox/\(r1)/send", 409, "reconfirm-required",
               body: ["masked": ["text": "ok [redacted:hex]", "hits": 1], "confirm": String(repeating: "C", count: 43)])
    a.open()
    _ = a.panel.requestRun(.editHeldAnswer)
    _ = a.panel.requestRun(.sendHeldAnswer)
    let c = a.panel.requestCard()!
    #expect(c.sentence == MPSuperagentText.reconfirm && c.editing && c.reply == "ok [redacted:hex]")
    _ = a.panel.requestRun(.sendHeldAnswer)
    #expect(a.t.posts("inbox/\(r1)/send").last?["text"] as? String == "ok [redacted:hex]")
  }

  /// „Nie wiem” (§1.3 pkt 4): szkic nie wychodzi trasą `send` (usługa i tak odda 409 needs-text); jedyna droga to
  /// własny tekst człowieka trasą `answer {text}`, wysyłany klikiem.
  @Test func nieWieTylkoAnswerYourself() {
    let unknown = card(state: "allowed", superagent: sa(stage: "needs-owner", answer: ["text": "I couldn’t find it.", "knows": false]),
                       executor: superExec)
    let a = SuperHarness(card: unknown, inbox: [row(state: "allowed")])
    a.open()
    #expect(a.panel.requestCard()?.phase == .unknown && a.panel.requestCard()?.status == "Your agent doesn’t know.")
    #expect(a.keyWords == ["answer yourself", "don’t send", "esc back"])
    _ = a.panel.requestRun(.sendHeldAnswer)
    _ = a.panel.requestRun(.editHeldAnswer)
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty)
    _ = a.panel.requestRun(.armSelfAnswer)
    #expect(a.panel.requestCard()?.phase == .answerSelf && a.panel.textFieldFocused)
    // Pusty tekst: nic.
    _ = a.panel.requestRun(.sendSelfAnswer)
    #expect(a.t.posts("inbox/\(r1)/answer").isEmpty)
    a.keys("POST /v2/refunds")
    // Odczyt karty co 2 s nie zamyka pola.
    a.cardNow(unknown)
    #expect(a.panel.requestCard()?.reply == "POST /v2/refunds")
    a.enter(); a.cmdEnter()
    #expect(a.t.posts("inbox/\(r1)/answer").isEmpty)
    _ = a.panel.requestRun(.sendSelfAnswer)
    #expect(a.t.posts("inbox/\(r1)/answer").map { $0["text"] as? String } == ["POST /v2/refunds"])
    #expect(a.t.posts("inbox/\(r1)/send").isEmpty)
    // „Don’t send” to odmowa bez wysyłki.
    let d = SuperHarness(card: unknown, inbox: [row(state: "allowed")])
    d.open()
    _ = d.panel.requestRun(.dontSend)
    #expect(d.t.posts("inbox/\(r1)/decline").count == 1 && d.t.posts("inbox/\(r1)/answer").isEmpty)
  }

  @Test func needsTextIExecutorRetiredMajaZdania() {
    #expect(MultiplayerAgentRequestPane.refusalText(status: 409, code: "needs-text", name: "Nora")?.0
      == "your agent doesn’t know · answer yourself")
    #expect(MultiplayerAgentRequestPane.refusalText(status: 409, code: "executor-retired", name: "Nora")?.0
      == "update modularOS to answer this · nothing ran")
  }

  @Test func powodyKoncaAgentaIEtapTamtejStrony() {
    #expect(MPSuperagentText.failed("secret-blocked") == "The answer looked like a secret · nothing went back")
    #expect(MPSuperagentText.remote("working", name: "Sam") == "Sam’s agent is looking")
    // 2.10.5: Claude Code tutaj wylogowany albo za stary — zdanie dla tego Maca, karta i wątek.
    let signedOut = "Your agent couldn’t answer: Claude Code is signed out. Open Terminal, run claude and sign in."
    let old = "Your agent couldn’t answer: Claude Code is too old. Run claude update in Terminal."
    #expect(MPSuperagentText.failed("agent-signed-out") == signedOut)
    #expect(MPSuperagentText.failed("agent-claude-old") == old)
    #expect(RightThread.inReason("agent-signed-out", bar: nil) == signedOut)
    #expect(RightThread.inReason("agent-claude-old", bar: nil) == old)
    // Druga strona widzi to samo co przy dotychczasowym „error”: samo słowo końca, bez nazwanego powodu.
    #expect(RightThread.outReason("agent-signed-out", name: "Sam") == nil)
    #expect(RightThread.outReason("agent-claude-old", name: "Sam") == RightThread.outReason("error", name: "Sam"))
    // Nieznany powód (np. z nowszej usługi) nie ma zdania, ale karta zostaje.
    #expect(MPSuperagentText.failed("agent-something-new") == nil)
    #expect(MPSuperagentText.remote("queued", name: "Sam") == "Sam’s agent is looking")
    #expect(MPSuperagentText.remote("review", name: "Sam") == "Sam is checking the answer")
    #expect(MPSuperagentText.remote("needs-owner", name: "Sam") == "Sam is checking the answer")
    #expect(MPSuperagentText.remote(nil, name: "Sam") == nil)
  }

  @Test func watekPokazujeEtapAgentaTamtejStrony() throws {
    let json = #"{"id":"mpo_1","dir":"out","kind":"ask-agent","quote":"Which endpoint?","at":1,"state":"allowed","agent":{"stage":"review","since":2}}"#
    let it = try JSONDecoder().decode(MPThread.Item.self, from: Data(json.utf8))
    #expect(it.agent?.stage == "review")
    let old = #"{"id":"mpo_1","dir":"out","kind":"ask-agent","quote":"Which endpoint?","at":1,"state":"allowed"}"#
    #expect(try JSONDecoder().decode(MPThread.Item.self, from: Data(old.utf8)).agent == nil)
  }

  /// Po odpowiedzi usługa podaje `agent: {stage: null, since: null}` — cały wątek musi się dalej dekodować. §10.4:
  /// `via`, `asUpdate` i `answer.returned` są opcjonalne (starsza usługa ich nie ma).
  @Test func watekPoOdpowiedziAgentaSieDekoduje() throws {
    let json = #"{"peerId":"p1","displayName":"Sam","more":false,"items":[{"id":"mpo_1","dir":"out","kind":"ask-agent","quote":"Which endpoint?","at":1,"state":"answered","via":"superagent","asUpdate":false,"answer":{"text":"POST /v2/refunds","truncated":false,"masked":0,"at":3,"viaAgent":true,"returned":"superagent"},"agent":{"stage":null,"since":null}},{"id":"mpi_1","dir":"in","kind":"ask-person","quote":"Deck?","at":4,"state":"failed","agent":{"stage":null,"since":null}}]}"#
    let t = try MultiplayerDecode.thread(Data(json.utf8))
    #expect(t.items.count == 2)
    #expect(t.items[0].via == "superagent" && t.items[0].asUpdate == false && t.items[0].answer?.returned == "superagent")
    #expect(t.items[1].via == nil && t.items[1].asUpdate == nil)
    let in6 = #"{"id":"mpi_2","dir":"in","kind":"ask-agent","quote":"Pricing?","at":5,"state":"answered","answer":{"text":"v2","truncated":false,"at":6},"executor":{"kind":"claude-session","session":"fix login","project":"northwind"},"source":{"kind":"past-session","project":"northwind","session":"fix login"}}"#
    let it6 = try JSONDecoder().decode(MPThread.Item.self, from: Data(in6.utf8))
    #expect(it6.executor?.project == "northwind" && it6.source?.kind == "past-session" && it6.source?.session == "fix login")
    #expect(t.items[0].agent != nil && t.items[0].agent?.stage == nil)
    #expect(MPSuperagentText.remote(t.items[0].agent?.stage, name: "Sam") == nil)
  }
}
