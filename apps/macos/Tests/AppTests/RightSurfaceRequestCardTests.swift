// The incoming request card under the notch, clicked the real way: the card model the view draws
// (`MultiplayerPanel.requestCard`), the view's buttons (`RightSurfaceRequestCard.items` and `click`, the same call its
// buttons make) and the window's wiring (`RightSurfaceRequestActions.over`) on a real `MultiplayerPanel` and
// `MultiplayerController`. Stand-ins: an in-memory keychain, a service that records every call, a pipe that collects
// frames and a test clock. No agent runs (approval is only a call to the stand-in), no port, no window on screen.
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

private final class MemSecrets: SecretStore {
  var items: [String: Data] = [:]
  func read(account: String) -> SecretRead { items[account].map { .found($0) } ?? .missing }
  func replace(account: String, label: String, data: Data) -> Bool { items[account] = data; return true }
  func update(account: String, data: Data) -> Bool { items[account] = data; return true }
  func delete(account: String) -> Bool { items[account] = nil; return true }
}

private final class Frames: RemoteFrameSink {
  func send(_ line: Data) {}
  func send(_ line: Data, completion: @escaping (Bool) -> Void) { completion(true) }
}

private final class Service: MultiplayerTransport {
  var replies: [String: MultiplayerCallResult] = [:]
  var calls: [(method: String, path: String, body: [String: Any])] = []
  func call(method: String, path: String, body: Data?, done: @escaping (MultiplayerCallResult) -> Void) {
    let b = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    calls.append((method, path, b))
    done(replies["\(method) \(path)"] ?? .refused(status: 404, code: "not found"))
  }
  func ok(_ key: String, _ o: Any) { replies[key] = .ok(try! JSONSerialization.data(withJSONObject: o)) }
  var posts: [String] { calls.filter { $0.method == "POST" }.map(\.path) }
}

private let nora = "peer_0000000000000001"
private let rq = "mpt_000000000000000000000021"
private let sidA = "00000000-0000-4000-8000-0000000000a1"
private let t0: Double = 1_800_000_000_000
private func hash(_ c: Character) -> String { String(repeating: c, count: 43) }

/// Zakres zgody odpowiadającego (WP-SUPERAGENT-CC §10.2): tylko odczyt, odpowiedź wraca do przejrzenia.
private let saScope = ["Your agent reads this question and answers Nora.", "Only reads · the answer waits for you."]

private func superagent(stage: String? = nil, answer: [String: Any]? = nil, available: Bool = true,
                        alwaysAllow: Bool = false) -> [String: Any] {
  ["available": available, "why": available ? NSNull() : "no-claude", "scope": saScope, "contentHash": hash("S"),
   "alwaysAllow": alwaysAllow, "auto": false, "holdAnswers": true, "stage": stage ?? NSNull(), "since": NSNull(),
   "steps": 0, "answer": answer ?? NSNull()] as [String: Any]
}

private func cardBody(state: String = "received", executor: [String: Any]? = nil,
                      sa: [String: Any] = superagent()) -> [String: Any] {
  ["ok": true, "card": [
    "id": rq, "peerId": nora, "from": ["displayName": "Nora", "login": "nora@example.test", "verified": true, "keyWords": "maple · river · 47"],
    "kind": "ask-agent", "scope": ["Your agent answers this."], "quote": "Is the annual toggle live on staging yet?",
    "remainingMs": 600_000, "state": state, "reason": NSNull(), "contentHash": hash("H"), "answer": NSNull(), "seenAt": NSNull(),
    "deliveredAt": t0 - 120_000, "answerReadAt": NSNull(), "declineText": NSNull(), "decidedAt": NSNull(),
    "executor": executor ?? NSNull(), "stop": NSNull(), "superagent": sa] as [String: Any]]
}

private final class Rig {
  let secrets = MemSecrets()
  let service = Service()
  var clock = t0
  var choosing = false
  var chosen: [String] = []
  var closed = 0
  var settings: [String] = []
  lazy var vault = MultiplayerVault(store: secrets, now: { 1_800_000_000_000 }, generate: { MultiplayerPrivateJWK.generate() })
  lazy var controller = MultiplayerController(vault: vault, sink: Frames(), flag: { true }, displayName: { "Studio Mac" },
                                              checkBundle: { $0(.allow) }, panelShipped: true)
  lazy var panel: MultiplayerPanel = MultiplayerPanel(controller: controller, client: MultiplayerClient(transport: service),
                                    command: MultiplayerPane.command("tailscale"), thisMac: "Studio Mac",
                                    later: { _, _ in }, now: { [unowned self] in Date(timeIntervalSince1970: clock / 1000) },
                                    zone: TimeZone(identifier: "UTC")!)
  /// The window's wiring (`RightSurfaceController.requestActions` with the store's list toggle and choice).
  lazy var actions = RightSurfaceRequestActions.over(
    { [unowned self] in panel },
    choose: { [unowned self] sid in chosen.append(sid); choosing = false },
    toggleChoices: { [unowned self] in choosing.toggle() },
    close: { [unowned self] in closed += 1; panel.closed() },
    settings: { [unowned self] in settings.append($0) })

  init() {
    service.ok("GET status", ["ok": true, "enabled": true, "listening": true, "gate": "listening",
                              "selfAddress": "https://studio.example.ts.net:8443", "keyId": hash("A"), "words": "cedar · violin · 27",
                              "acceptRequests": true, "reviewAnswers": false, "ownControl": false, "selfLogin": "owner@example.test",
                              "counts": ["peers": 1, "inbox": 1, "outbox": 0]])
    service.ok("GET peers", ["ok": true, "peers": []])
    service.ok("GET inbox", ["ok": true, "inbox": [[
      "id": rq, "peerId": nora, "from": ["displayName": "Nora", "login": "nora@example.test"], "kind": "ask-agent",
      "state": "received", "remainingMs": 600_000, "quoteHead": "Is the annual toggle", "deliveredAt": t0 - 120_000, "seenAt": NSNull()]]])
    service.ok("GET inbox/\(rq)", cardBody())
    service.ok("POST inbox/\(rq)/seen", ["ok": true, "seenAt": t0])
    service.ok("POST inbox/\(rq)/allow", ["ok": true, "state": "allowed", "codex": false])
    service.ok("POST inbox/\(rq)/decline", ["ok": true])
    service.ok("POST inbox/\(rq)/send", ["ok": true, "state": "answered"])
    service.ok("POST inbox/\(rq)/answer", ["ok": true, "state": "answered"])
  }

  /// The card opened the way a click on the owl or on the notification opens it.
  func open() {
    controller.helloSent()
    panel.opened(); panel.perform(.turnOn); panel.closed()
    panel.opened(refresh: false)
    panel.openQuestion(rq)
  }

  var card: RightRequestCard? { panel.requestCard(doing: { $0 == "Main" ? "Editing pricing-page.ts" : nil }) }
  var items: [RightSurfaceRequestCard.Item] { card.map { RightSurfaceRequestCard.items($0, choosing: choosing) } ?? [] }
  var titles: [String] { items.map(\.title) }

  @discardableResult
  func click(_ title: String) -> Bool {
    guard let c = card, let i = items.first(where: { $0.title == title }) else { return false }
    RightSurfaceRequestCard.click(i, card: c, actions: actions)
    return true
  }

  func advance(_ ms: Double) { clock += ms; panel.tick() }
  var allows: [[String: Any]] { service.calls.filter { $0.method == "POST" && $0.path == "inbox/\(rq)/allow" }.map(\.body) }
  func bodies(_ route: String) -> [[String: Any]] {
    service.calls.filter { $0.method == "POST" && $0.path == "inbox/\(rq)/\(route)" }.map(\.body)
  }
}

@MainActor @Test func requestCardLetMyAgentAnswerIsTheOnlyWayAnAnswerStarts() throws {
  let r = Rig()
  r.open()
  let c = try #require(r.card)
  #expect(c.name == "Nora" && c.time == "2m" && c.question == "Is the annual toggle live on staging yet?")
  #expect(c.canAllowAgent && c.scope == saScope && !c.alwaysOn)
  #expect(r.titles == ["Let my agent answer", "Always for Nora", "Answer yourself", "Decline", "Later"])
  // Right after the card appears the consent is not live yet: a click does nothing.
  #expect(r.items.first?.enabled == false)
  #expect(r.click("Let my agent answer"))
  #expect(r.allows.isEmpty)
  #expect(r.service.posts == ["inbox/\(rq)/seen"])
  r.advance(1_000)
  #expect(r.items.first?.enabled == true)
  r.service.ok("GET inbox/\(rq)", cardBody(state: "allowed", executor: ["kind": "superagent"], sa: superagent(stage: "working")))
  #expect(r.click("Let my agent answer"))
  #expect(r.allows.count == 1)
  #expect(r.allows.first?["contentHash"] as? String == hash("S"))
  #expect((r.allows.first?["executor"] as? [String: Any])?["kind"] as? String == "superagent")
  #expect(r.allows.first?["always"] == nil)
  // No session or Codex executor is ever offered or sent.
  #expect((r.allows.first?["executor"] as? [String: Any])?["sid"] == nil)
  #expect(r.card?.phase == .answering && r.card?.status == "Your agent is looking")
  #expect(r.titles == ["Stop", "Done"])
  #expect(r.click("Done"))
  #expect(r.closed == 1 && r.card == nil)
}

@MainActor @Test func requestCardAlwaysForSendsAlwaysAndHidesWhenOn() throws {
  let r = Rig()
  r.open()
  r.advance(1_000)
  #expect(r.click("Always for Nora"))
  #expect(r.allows.count == 1 && r.allows.first?["always"] as? Bool == true)
  // Always already on for this person: only the single consent and Decline stay.
  let on = Rig()
  on.service.ok("GET inbox/\(rq)", cardBody(sa: superagent(alwaysAllow: true)))
  on.open()
  #expect(on.titles == ["Let my agent answer", "Answer yourself", "Decline", "Later"])
  // No Claude Code: no consent at all, one sentence says why.
  let off = Rig()
  off.service.ok("GET inbox/\(rq)", cardBody(sa: superagent(available: false)))
  off.open()
  #expect(off.card?.canAllowAgent == false && off.card?.agentLine?.hasPrefix("Your agent is unavailable") == true)
  #expect(!off.titles.contains("Let my agent answer") && off.titles.contains("Decline"))
}

@MainActor @Test func requestCardHeldDraftSendEditDontSend() throws {
  let draft: [String: Any] = ["text": "Yes, since Tuesday.", "knows": true, "source": ["kind": "session", "label": "Main"]]
  let r = Rig()
  r.service.ok("GET inbox/\(rq)", cardBody(state: "answer-ready", executor: ["kind": "superagent"],
                                             sa: superagent(stage: "review", answer: draft)))
  r.open()
  let c = try #require(r.card)
  #expect(c.phase == .held && c.statusNote == "Yes, since Tuesday.")
  #expect(r.titles == ["Send", "Edit", "Don’t send"])
  #expect(r.click("Send"))
  #expect(r.bodies("send").count == 1 && r.bodies("send").first?["text"] == nil)
  let d = Rig()
  d.service.ok("GET inbox/\(rq)", cardBody(state: "answer-ready", executor: ["kind": "superagent"],
                                             sa: superagent(stage: "review", answer: draft)))
  d.open()
  #expect(d.click("Don’t send"))
  #expect(d.bodies("send").isEmpty && d.bodies("answer").isEmpty)
}

@MainActor @Test func requestCardDoesntKnowOffersOnlyAnswerYourself() throws {
  let unknown: [String: Any] = ["text": "I couldn’t find it.", "knows": false]
  let r = Rig()
  r.service.ok("GET inbox/\(rq)", cardBody(state: "needs-owner", executor: ["kind": "superagent"],
                                             sa: superagent(stage: "needs-owner", answer: unknown)))
  r.open()
  #expect(r.card?.phase == .unknown && r.card?.status == "Your agent doesn’t know.")
  // No „Send” of the agent's text when it does not know.
  #expect(r.titles == ["Answer yourself", "Don’t send"])
  #expect(r.click("Answer yourself"))
  #expect(r.card?.phase == .answerSelf)
  #expect(r.items.first { $0.title == "Send" }?.enabled == false)
  for ch in "Since Tuesday." { r.panel.type(String(ch)) }
  #expect(r.click("Send"))
  #expect(r.bodies("answer").first?["text"] as? String == "Since Tuesday.")
  #expect(r.bodies("send").isEmpty)
}

@MainActor @Test func requestCardDeclineAndEveryStateHasAWayOut() throws {
  let r = Rig()
  r.open()
  #expect(r.click("Decline"))
  #expect(r.card?.phase == .reason && r.titles == ["Decline", "Back"])
  #expect(r.service.posts == ["inbox/\(rq)/seen"])
  #expect(r.click("Back"))
  #expect(r.card?.phase == .pending)
  #expect(r.click("Decline"))
  r.service.ok("GET inbox/\(rq)", cardBody(state: "declined"))
  #expect(r.click("Decline"))
  #expect(r.service.posts.contains("inbox/\(rq)/decline"))
  #expect(r.allows.isEmpty)
  #expect(r.card?.status == "Declined" && r.titles == ["Done"])
  #expect(r.click("Done"))
  #expect(r.closed == 1)
  // „Later” closes the card without a decision; the request keeps waiting in the service.
  let l = Rig()
  l.open()
  #expect(l.click("Later"))
  #expect(l.closed == 1 && l.service.posts == ["inbox/\(rq)/seen"])
  // There is no session list any more: the old toggle draws nothing new on the card.
  let s = Rig()
  s.open()
  s.choosing = true
  #expect(!s.titles.contains("Keep this one") && !s.titles.contains("Choose another"))
}

@MainActor @Test func requestCardButtonDrawnInactiveDoesNothing() throws {
  let r = Rig()
  r.open()
  r.advance(1_000)
  let c = try #require(r.card)
  // Both actions would run right now, so only the inactive look stops them.
  #expect(c.phase == .pending && c.agentReady && c.canDecline)
  RightSurfaceRequestCard.click(.init(title: "Let my agent answer", look: .primary, enabled: false, act: .run(.allowSuperagent)),
                                card: c, actions: r.actions)
  RightSurfaceRequestCard.click(.init(title: "Decline", look: .quiet, enabled: false, act: .run(.armDecline)), card: c,
                                actions: r.actions)
  #expect(r.allows.isEmpty && r.card?.phase == .pending)
  #expect(r.service.posts == ["inbox/\(rq)/seen"])
}

@MainActor @Test func requestCardSessionSentenceIsWhatTheWingRowSays() {
  // A finished agent and one waiting with a question: the card says what each wing row says.
  var done = WidgetAgent(id: "s1", name: "Main", group: "done", lastActive: t0, inPlugin: true)
  done.report = WidgetReport(now: "Editing pricing-page.ts")
  var waiting = WidgetAgent(id: "s2", name: "Release", group: "needs", lastActive: t0, inPlugin: true)
  waiting.report = WidgetReport(now: "Reading the changelog", question: "Tag the release now?")
  let store = RightSurfaceStore.shared
  store.agentsChanged([done, waiting])
  var main = WidgetAgent(id: "s3", name: "Docs", group: "working", lastActive: t0, inPlugin: true)
  main.report = WidgetReport(now: "Editing pricing-page.ts")
  main.tasks = WidgetTasks(done: 2, total: 4, current: "Editing pricing-page.ts")
  store.agentsChanged([done, waiting, main])
  let row = { (a: WidgetAgent) in RightRequest.doing(a.name, agents: [a]) }
  #expect(store.doing("Main") == row(done))
  // Working with tasks: the wing row says the progress, so does the card.
  #expect(store.doing("Docs") == "2 of 4 tasks")
  #expect(store.doing("Release") == row(waiting) && store.doing("Release")?.contains("Tag the release") == true)
  store.agentsChanged([])
}

/// Let my agent answer, Always for, Decline (both steps) and Try again never take the keyboard focus, so neither Enter
/// nor space presses them;
/// the view applies exactly this decision and no keyboard shortcut.
/// WP-SUPERAGENT-CC §16.2 (A-N4): „Answer yourself” stoi na otwartej karcie przed zgodą; bez „Draft with agent”;
/// wychodzi tylko tekst człowieka trasą `answer`, bez zgody, bez odpowiadającego i bez „Don’t send”.
@MainActor @Test func requestCardAnswerYourselfBeforeAllow() throws {
  let r = Rig()
  r.open()
  #expect(r.card?.phase == .pending)
  #expect(!r.titles.contains { $0.contains("Draft") })
  #expect(r.items.first { $0.title == "Answer yourself" }?.takesKeyboardFocus == true, "otwiera pole, nie zgoda")
  #expect(r.click("Answer yourself"))
  #expect(r.card?.phase == .answerSelf && r.card?.selfAnswerOpen == true)
  #expect(r.titles == ["Send", "Back"])
  #expect(r.items.first { $0.title == "Send" }?.enabled == false)
  #expect(r.items.first { $0.title == "Send" }?.takesKeyboardFocus == false)
  for ch in "Yes, since Tuesday." { r.panel.type(String(ch)) }
  #expect(r.click("Send"))
  #expect(r.bodies("answer").first?["text"] as? String == "Yes, since Tuesday.")
  #expect(r.allows.isEmpty && r.bodies("send").isEmpty)
  // Back wraca do karty ze zgodą, nic nie wychodzi.
  let b = Rig()
  b.open()
  #expect(b.click("Answer yourself"))
  #expect(b.click("Back"))
  #expect(b.card?.phase == .pending && b.bodies("answer").isEmpty && b.allows.isEmpty)
}

@MainActor @Test func requestCardConsentButtonsTakeNoKeyboardFocus() throws {
  let r = Rig()
  r.open()
  r.advance(1_000)
  let pending = r.items
  #expect(pending.first { $0.title == "Let my agent answer" }?.takesKeyboardFocus == false)
  #expect(pending.first { $0.title == "Always for Nora" }?.takesKeyboardFocus == false)
  #expect(pending.first { $0.title == "Decline" }?.takesKeyboardFocus == false)
  #expect(pending.first { $0.title == "Later" }?.takesKeyboardFocus == true)
  #expect(r.click("Decline"))
  let reason = r.items
  #expect(reason.map(\.title) == ["Decline", "Back"])
  #expect(reason.first { $0.title == "Decline" }?.takesKeyboardFocus == false)
  let src = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Sources/moduleONE/Widget/RightSurfaceQuestionCard.swift"), encoding: .utf8)
  #expect(src.contains(".focusable(i.takesKeyboardFocus)") && src.contains(".focusable(b.takesKeyboardFocus)"))
  #expect(!src.contains(".keyboardShortcut("))
}

/// With the Glauka character off the left surface draws no draft to another Mac (it stands on the right, which has
/// the keyboard); with it on, as before.
@MainActor @Test func leftSurfaceDrawsTheOwnDraftOnlyWithGlauka() {
  let own = OwnDraftDriver(client: MultiplayerClient(transport: Service()), isOn: { true }, clock: { t0 })
  #expect(OwnDraftStore.left(own.desk, multiplayer: true, glauka: true) == nil)
  own.open(OwnAddressee(peerId: nora, mac: "mini", sid: sidA, agent: "Deploy"), text: "")
  let desk = own.desk
  #expect(OwnDraftStore.left(desk, multiplayer: true, glauka: true)?.draft != nil)
  #expect(OwnDraftStore.left(desk, multiplayer: true, glauka: false) == nil)
  #expect(OwnDraftStore.left(desk, multiplayer: false, glauka: true) == nil)
}
