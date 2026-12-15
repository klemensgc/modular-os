// WP-MP6 (etap 6) po WP-SUPERAGENT-CC na atrapach: karta szkicu z metką źródła, „Edit” z własnym tekstem, „nie wiem”
// (tylko „Answer yourself” i „Don’t send”), „… is checking the answer”, kroki agenta (`agent-log` tylko przy
// rozwiniętym), menu osoby z „Send without asking”, grupa „Your agent”, `/ask` z Codexem, tekst karty „Turn on”
// i wiersz tablicy z `now` / `review`. Bez sieci, bez usługi i bez prawdziwego HOME.
import Foundation
import Testing
@testable import MOCore

private let nora = "peer_0000000000000001"
private let r1 = "mpt_000000000000000000000061"
private let t0: Double = 1_800_000_000_000
private let day: Double = 86_400_000
private let utc = TimeZone(identifier: "UTC")!
private func hash(_ c: Character) -> String { String(repeating: c, count: 43) }

private func sa(stage: String? = nil, answer: [String: Any]? = nil) -> [String: Any] {
  ["available": true, "why": NSNull(),
   "scope": ["Reads the folders your agents work in and your recent sessions."],
   "contentHash": stage == nil ? hash("S") : NSNull(), "alwaysAllow": false, "auto": NSNull(), "holdAnswers": true,
   "stage": stage ?? NSNull(), "since": stage == nil ? NSNull() : t0, "steps": 0, "answer": answer ?? NSNull()]
}

private func card(state: String, superagent: [String: Any]? = nil, answer: String? = nil, source: [String: Any]? = nil) -> [String: Any] {
  let from: [String: Any] = ["displayName": "Nora", "login": "nora@example.test", "verified": true, "keyWords": "maple · river · 47"]
  var c: [String: Any] = ["id": r1, "peerId": nora, "from": from, "kind": "ask-agent", "live": "off",
                          "scope": ["Your agent answers this."], "quote": "What did we settle about voicebot pricing?",
                          "remainingMs": 600_000, "state": state, "contentHash": hash("H"), "deliveredAt": t0]
  for k in ["liveView", "attachment", "plan", "agentSid", "chain", "seenAt", "answerReadAt", "declineText", "decidedAt", "stop", "reason"] {
    c[k] = NSNull()
  }
  c["executor"] = ["kind": "superagent"]
  c["answer"] = answer.map { ["text": $0, "truncated": false, "masked": 0] as Any } ?? NSNull()
  c["superagent"] = superagent ?? NSNull()
  c["source"] = source ?? NSNull()
  return ["ok": true, "card": c]
}

private func consent(_ c: [String: Any], need: RightThreadEntry.Need) -> (FakeMPBodyTransport, RightThreadConsent, RightThreadEntry) {
  let t = FakeMPBodyTransport()
  let k = RightThreadConsent(client: MultiplayerClient(transport: t), clock: { t0 })
  t.ok("GET inbox/\(r1)", c)
  let e = RightThreadEntry(taskId: r1, need: need)
  k.sync([e])
  return (t, k, e)
}

private func thread(_ items: [[String: Any]]) -> MPThread {
  try! MultiplayerDecode.thread(try! JSONSerialization.data(withJSONObject: ["ok": true, "peerId": nora, "displayName": "Nora",
                                                                             "items": items, "more": false]))
}

@Suite struct Etap6Tests {
  // MARK: wysyłka tylko po odczycie szkicu

  @Test func szkicCzekaNaOdczytAPonowienieNieWysyla() {
    let t = FakeMPBodyTransport()
    let k = RightThreadConsent(client: MultiplayerClient(transport: t), clock: { t0 })
    let e = RightThreadEntry(taskId: r1, need: .send, draftPeerId: nora)
    let get = "GET inbox/\(r1)"
    t.held = [get]
    t.refuse(get, 503, "not-available")
    k.sync([e])
    k.sendHeld(r1)
    k.sendHeld(r1, text: "Edited")
    k.retryDraft(r1)
    #expect(!k.view(e).loaded && !k.view(e).canRetryDraft && k.view(e).draftID == nil)
    t.release()
    #expect(!k.view(e).loaded && k.view(e).canRetryDraft && k.view(e).text == nil)
    k.sendHeld(r1)
    k.sync([e])
    #expect(t.gets("inbox/\(r1)") == 1)

    t.held = [get]
    t.ok(get, card(state: "answer-ready", answer: "Ready"))
    k.retryDraft(r1)
    k.retryDraft(r1)
    k.sendHeld(r1)
    #expect(!k.view(e).canRetryDraft && k.view(e).draftID == nil)
    t.release()
    k.retryDraft(r1)
    #expect(t.gets("inbox/\(r1)") == 2 && t.posts("inbox/\(r1)/send").isEmpty)
    let v = k.view(e)
    #expect(v.loaded && v.text == "Ready" && v.draftID != nil && !v.canRetryDraft)
    t.ok("POST inbox/\(r1)/send", ["ok": true])
    k.sendHeld(r1, reviewed: v.draftID)
    #expect(t.posts("inbox/\(r1)/send").count == 1)
  }

  @Test func szkicBezTekstuLubWInnymStanieNieDajeZgody() {
    for reply in [card(state: "answer-ready"), card(state: "answer-ready", answer: " \n\u{1B}[32m"),
                  card(state: "answered", answer: "Already sent"), ["ok": true]] {
      let (t, k, e) = consent(reply, need: .send)
      #expect(k.view(e).canRetryDraft && k.view(e).draftID == nil && k.view(e).text == nil)
      k.sendHeld(r1)
      #expect(t.posts("inbox/\(r1)/send").isEmpty)
    }
  }

  @Test func szkicSprawdzaOdbiorceIPonawiaPrzyOdswiezeniu() {
    var now = t0
    let t = FakeMPBodyTransport()
    let k = RightThreadConsent(client: MultiplayerClient(transport: t), clock: { now })
    let e = RightThreadEntry(taskId: r1, need: .send, draftPeerId: "peer_0000000000000002")
    t.ok("GET inbox/\(r1)", card(state: "answer-ready", answer: "For Nora"))
    k.sync([e])
    k.sendHeld(r1)
    #expect(k.view(e).canRetryDraft && k.view(e).text == nil)
    now += 10_000
    k.sync([e])
    k.sync([e])
    #expect(t.gets("inbox/\(r1)") == 2 && t.posts("inbox/\(r1)/send").isEmpty)
  }

  @Test func poprzedniOdczytIKlikNieZatwierdzajaNowegoSzkicu() throws {
    let (t, k, e) = consent(card(state: "answer-ready", answer: "First"), need: .send)
    let first = try #require(k.view(e).draftID)
    let get = "GET inbox/\(r1)"
    t.held = [get]
    t.refuse("POST inbox/\(r1)/send", 409, "content-changed")
    k.sendHeld(r1, reviewed: first)
    #expect(k.view(e).draftID == nil && k.view(e).text == nil)
    k.sendHeld(r1, reviewed: first)
    let stale = try #require(t.waiting.first)
    t.waiting.removeAll()
    k.clear()
    k.sync([e])
    stale()
    #expect(k.view(e).draftID == nil && k.view(e).text == nil)
    t.ok(get, card(state: "answer-ready", answer: "Second"))
    t.release()
    #expect(k.view(e).text == "Second")
    k.sendHeld(r1, reviewed: first)
    #expect(t.posts("inbox/\(r1)/send").count == 1, "tylko pierwotna próba przed 409")
  }

  // MARK: karta szkicu

  /// Metka źródła dla czterech rodzajów i dla braku źródła (bursztyn).
  @Test func metkaZrodlaSzkicu() {
    let past = MPAnswerSource(kind: "past-session", project: "shop-site", session: "pricing v2", at: t0 - day)
    #expect(RightThread.sourceLine(past, now: t0, zone: utc) == ("From shop-site · “pricing v2” · yesterday", .dim))
    let s = MPAnswerSource(kind: "session", project: "web-app", session: "fix login", at: nil)
    #expect(RightThread.sourceLine(s, now: t0, zone: utc) == ("From “fix login” in web-app", .dim))
    let f = MPAnswerSource(kind: "files", project: "web-app", session: nil, at: nil)
    #expect(RightThread.sourceLine(f, now: t0, zone: utc) == ("From web-app · files", .dim))
    let n = MPAnswerSource(kind: "notes", project: nil, session: nil, at: nil)
    #expect(RightThread.sourceLine(n, now: t0, zone: utc) == ("From your notes", .dim))
    #expect(RightThread.sourceLine(nil, now: t0, zone: utc) == ("Source not named", .amber))
    #expect(RightThread.sourceLine(MPAnswerSource(kind: "files", project: nil, session: nil, at: nil), now: t0).tone == .amber)
  }

  /// Wpis szkicu w rozmowie: „Answer for Nora”, tekst i metka; „Send” bez tekstu = szkic agenta, z tekstem = wersja
  /// człowieka (`send {text}`).
  @Test func kartaSzkicuIEditWysylaTekst() {
    let src: [String: Any] = ["kind": "past-session", "project": "shop-site", "session": "pricing v2", "at": t0 - day]
    let (t, k, e) = consent(card(state: "answer-ready", answer: "Voicebot is 30% off for the first year.", source: src), need: .send)
    t.ok("POST inbox/\(r1)/send", ["ok": true, "state": "answered"])
    let v = k.view(e)
    #expect(v.title == "Answer for Nora" && v.text == "Voicebot is 30% off for the first year.")
    #expect(v.source?.hasPrefix("From shop-site · “pricing v2” · ") == true && v.sourceTone == .dim)
    k.sendHeld(r1, text: "Voicebot is 30% off in year one.")
    #expect(t.posts("inbox/\(r1)/send").map { $0["text"] as? String } == ["Voicebot is 30% off in year one."])
    // Bez źródła: bursztynowa metka.
    let (_, k2, e2) = consent(card(state: "answer-ready", answer: "ok"), need: .send)
    #expect(k2.view(e2).source == "Source not named" && k2.view(e2).sourceTone == .amber)
  }

  /// Pełna karta w fazie `.held`: „Send”, „Edit”, „Don’t send”; w edycji „Send” i „Back”, pusty tekst nie wychodzi.
  @Test func pelnaKartaSzkicuMaEdit() {
    var r = MPAgentRequestState(id: r1)
    r.card = try! MultiplayerDecode.card(try! JSONSerialization.data(withJSONObject: card(state: "answer-ready", answer: "ok")))
    let make = { (r: MPAgentRequestState) in
      RightRequest.make(r, model: MultiplayerAgentRequestPane.make(r, now: t0, zone: utc), now: t0)
    }
    let held = make(r)
    #expect(held.phase == .held && held.status == "Answer for Nora" && !held.editing && held.source == "Source not named")
    r.step = .editHeld
    r.reason = "ok, see you"
    let edit = make(r)
    #expect(edit.editing && edit.reply == "ok, see you" && edit.statusNote == nil)
  }

  // MARK: „nie wiem” (§1.3 pkt 4)

  /// Wpis „nie wiem” w rozmowie: tytuł „Your agent doesn’t know.”, bez szkicu do wysłania (`draftID` nil), więc
  /// `sendHeld` nic nie woła; „Don’t send” idzie drogą odmowy.
  @Test func nieWieBezSendSzkicu() {
    let unknown = card(state: "allowed", superagent: sa(stage: "needs-owner", answer: ["text": "I couldn’t find it.", "knows": false]))
    let (t, k, e) = consent(unknown, need: .send)
    t.ok("POST inbox/\(r1)/stop", ["ok": true, "state": "declined", "interrupted": false])
    t.ok("POST inbox/\(r1)/decline", ["ok": true])
    let v = k.view(e)
    #expect(v.needsOwner && v.title == "Your agent doesn’t know." && v.text == "I couldn’t find it." && v.draftID == nil)
    k.sendHeld(r1)
    k.sendHeld(r1, text: "anything")
    #expect(t.posts("inbox/\(r1)/send").isEmpty)
    k.decline(r1)
    #expect(t.posts("inbox/\(r1)/decline").count + t.posts("inbox/\(r1)/stop").count == 1)
    #expect(t.posts("inbox/\(r1)/send").isEmpty)
  }

  /// Etap `review` też jest wpisem szkicu (`needs: review` mapuje się na `.send`).
  @Test func reviewToWpisSzkicu() {
    #expect(RightThreadEntry.Need.of("review") == .send && RightThreadEntry.Need.of("needs-owner") == .send)
    #expect(RightThreadEntry.Need.of("decide") == .decide && RightThreadEntry.Need.of("start") == nil)
    let draft: [String: Any] = ["text": "Use v2.", "knows": true, "source": ["kind": "session", "label": "billing notes"]]
    let (_, k, e) = consent(card(state: "allowed", superagent: sa(stage: "review", answer: draft)), need: .send)
    let v = k.view(e)
    #expect(v.title == "Answer for Nora · from: billing notes" && v.text == "Use v2." && v.draftID != nil && v.source == nil)
  }

  @Test func bezZakresuZdanie() {
    #expect(RightThread.barLine("no-scope") == "Your agent has no folders to read yet. Open a session in a project first.")
    #expect(MPSuperagentText.unavailable("no-scope") == RightThread.barLine("no-scope"))
  }

  // MARK: rozmowa

  /// Linia „Learned” zniknęła razem z wyborem sesji (§7.2): pole `learned` z usługi nic nie rysuje.
  @Test func bezWierszaLearned() {
    let t = thread([["id": r1, "dir": "in", "kind": "ask-agent", "quote": "Pricing?", "at": t0, "state": "answered",
                     "answer": ["text": "30% off", "truncated": false, "masked": 0, "at": t0 + 1_000],
                     "executor": ["kind": "superagent"], "learned": "pricing questions → shop-site · past sessions"]])
    let metas = RightThread.rows(t, now: t0 + 2_000, readAt: t0 + 2_000, zone: utc, name: "Nora")
      .compactMap { if case let .meta(_, s, _) = $0.kind { return s } else { return nil } }
    #expect(!metas.contains { $0.hasPrefix("Learned") })
  }

  /// Strona pytającego: tamta osoba przegląda szkic.
  @Test func przegladaOdpowiedz() throws {
    for stage in ["review", "needs-owner"] {
      let json = #"{"id":"mpo_1","dir":"out","kind":"ask-agent","quote":"Pricing?","at":1,"state":"working","agent":{"stage":"\#(stage)","since":2}}"#
      let it = try JSONDecoder().decode(MPThread.Item.self, from: Data(json.utf8))
      #expect(RightThread.outLine(it, name: "Sam", now: t0, peer: nil, peerId: nora)?.text == "Sam is checking the answer")
    }
    let plain = #"{"id":"mpo_1","dir":"out","kind":"ask-agent","quote":"Pricing?","at":1,"state":"working","agent":{"stage":"working","since":2}}"#
    let w = try JSONDecoder().decode(MPThread.Item.self, from: Data(plain.utf8))
    #expect(RightThread.outLine(w, name: "Sam", now: t0, peer: nil, peerId: nora)?.text == "Sam’s agent is looking")
  }

  /// Kroki: odczyt tylko po „Show steps”, dalej od ostatniego widzianego `n` (usługa daje `n > after`, więc odczyt
  /// od `next` zgubiłby linię `next`, np. „Done”), po `done` stop; „Hide steps” porzuca linie i odczyty.
  @Test func krokiTylkoPrzyRozwinietym() {
    let t = FakeMPBodyTransport()
    let s = RightThreadSteps(client: MultiplayerClient(transport: t))
    s.poll()
    #expect(t.calls.isEmpty, "zwinięte nic nie czyta")
    t.ok("GET inbox/\(r1)/agent-log?after=0", ["ok": true, "lines": [["n": 1, "at": t0, "text": "Read shop-site/pricing.md"]], "next": 2, "done": false])
    s.toggle(r1)
    #expect(s.isOpen(r1) && s.shown(r1) == ["Read shop-site/pricing.md"])
    // Atrapa jak usługa: po `after=1` przychodzi linia 2, odczyt `after=2` (od `next`) dostałby już tylko kolejne.
    t.ok("GET inbox/\(r1)/agent-log?after=1", ["ok": true, "lines": [["n": 2, "at": t0, "text": "Search “pricing” in shop-site"],
                                                                       ["n": 3, "at": t0, "text": "Done"]], "next": 4, "done": true])
    t.ok("GET inbox/\(r1)/agent-log?after=2", ["ok": true, "lines": [["n": 3, "at": t0, "text": "Done"]], "next": 4, "done": true])
    s.poll()
    #expect(s.shown(r1) == ["Read shop-site/pricing.md", "Search “pricing” in shop-site", "Done"])
    #expect(t.gets("inbox/\(r1)/agent-log?after=2") == 0, "nie od `next`")
    s.poll()
    #expect(t.gets("inbox/\(r1)/agent-log?after=3") == 0, "po done odczyty stają")
    s.toggle(r1)
    #expect(!s.isOpen(r1) && s.shown(r1).isEmpty)
    s.toggle(r1)
    s.sync(working: [])
    #expect(!s.isOpen(r1), "koniec pracy zwija kroki")
  }

  // MARK: ustawienia

  @Test func menuOsobySendWithoutAsking() throws {
    let p: [String: Any] = ["peerId": nora, "login": "nora@example.test", "displayName": "Nora", "address": "https://nora.example.ts.net:8443",
                            "state": "active", "keyId": hash("B"), "words": "maple · river · 47", "candidateKeyId": NSNull(),
                            "candidateWords": NSNull(), "alwaysOpenQuestions": false, "createdAt": t0, "updatedAt": t0,
                            "version": "2.7.0+1", "role": "person", "sameLogin": false, "alwaysAllow": false, "agentAnswers24h": 0]
    let peer = try MultiplayerDecode.peers(try JSONSerialization.data(withJSONObject: ["ok": true, "peers": [p]]))[0]
    #expect(MPAgentPerson(peer).hold, "brak pola = przegląd")
    #expect(!RightPeoplePersonMenu.items(peer).contains { $0.title == "Send without review" })
    let item = try #require(RightPeoplePersonMenu.items(peer).first { $0.title == "Send without asking" })
    #expect(!item.checked && item.action == .hold(false) && item.help == "Answers to Nora go out before you read them")
  }

  @Test func grupaYourAgent() {
    let now = Date(timeIntervalSince1970: t0 / 1000)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = utc
    #expect(MPYourAgent.title == "Your agent")
    // Przed pierwszym odczytem pliku wartość pusta (nie „Empty”: plik może mieć notatki).
    #expect(MPYourAgent.knowsValue(nil, now: now, calendar: cal) == "")
    #expect(MPYourAgent.knowsValue(.init(state: .empty, bytes: 0, modified: nil), now: now, calendar: cal) == "Empty")
    #expect(MPYourAgent.knowsValue(.init(state: .notes, bytes: 10, modified: now.addingTimeInterval(-3 * 86_400)), now: now, calendar: cal)
            == "Has notes · 3 days ago")
    #expect(MPYourAgent.reviewValue(0) == ("On", nil))
    #expect(MPYourAgent.reviewValue(2) == ("Off for 2 people", "Review answers for everyone"))
    #expect(MPYourAgent.askValue(.offer, codex: "missing", claude: true)! == ("Claude Code", "Install /ask"))
    #expect(MPYourAgent.askValue(.installed, codex: "installed", claude: true)! == ("Claude Code · Codex", "Remove /ask"))
    #expect(MPYourAgent.guidePrompt == "/modularos-guide Help me set what my agent knows.")
  }

  /// Wiersz „Always allow” stoi tylko, gdy ktoś je ma: licznik z 24 h i „Turn off Always allow for everyone” (etykiety
  /// `multiplayer.agent-answers.day` i `multiplayer.always-allow.revoke-all`).
  @Test func wierszAlwaysAllow() throws {
    func peer(_ id: String, always: Bool, answered: Int) throws -> MultiplayerPeer {
      let p: [String: Any] = ["peerId": id, "login": "\(id)@example.test", "displayName": "N", "address": "https://n.example.ts.net:8443",
                              "state": "active", "keyId": hash("B"), "words": "maple · river · 47", "candidateKeyId": NSNull(),
                              "candidateWords": NSNull(), "alwaysOpenQuestions": always, "createdAt": t0, "updatedAt": t0,
                              "version": "2.7.0+1", "role": "person", "sameLogin": false, "alwaysAllow": always, "agentAnswers24h": answered]
      return try MultiplayerDecode.peers(try JSONSerialization.data(withJSONObject: ["ok": true, "peers": [p]]))[0]
    }
    #expect(MPYourAgent.alwaysValue([try peer("peer_a", always: false, answered: 0)]) == nil)
    let two = [try peer("peer_a", always: true, answered: 2), try peer("peer_b", always: true, answered: 1)]
    #expect(MPYourAgent.alwaysValue(two) == "2 people · Answered today 3")
    #expect(MPYourAgent.alwaysValue([two[0]]) == "1 person · Answered today 2")
    #expect(MPYourAgent.answeredWord == AgentOperations.spec(.multiplayerAgentAnswersDay).label)
    #expect(MPYourAgent.allOff == AgentOperations.spec(.multiplayerAlwaysAllowRevokeAll).label)
  }

  @Test func askLinkZCodexem() throws {
    let s = try AskLinkState.decode(Data(#"{"schema":1,"result":"partial","skill":"installed","hook":"installed","codex":"missing"}"#.utf8))
    #expect(s.codex == "missing" && s.claudeInstalled && !s.installed)
    let old = try AskLinkState.decode(Data(#"{"schema":1,"result":"ok","skill":"installed","hook":"installed"}"#.utf8))
    #expect(old.codex == nil && old.installed)
  }

  /// Klasyczna karta prośby (Ustawienia › Multiplayer): odmowy etapu 6 mają zdanie, nie surowy kod.
  @Test func odmowyEtapu6WKlasycznejKarcie() {
    #expect(MultiplayerAgentRequestPane.refusalText(status: 409, code: "executor-retired", name: "Nora")?.0
      == "update modularOS to answer this · nothing ran")
    #expect(MultiplayerAgentRequestPane.refusalText(status: 409, code: "needs-text", name: "Nora")?.0
      == "your agent doesn’t know · answer yourself")
    #expect(MultiplayerAgentRequestPane.refusalText(status: 409, code: "expired", name: "Nora")?.0 == "expired · nothing was sent")
    #expect(MultiplayerAgentRequestPane.refusalText(status: 409, code: "state-changed", name: "Nora")?.0 == "the request changed · read it again")
  }

  @Test func kartaTurnOn() {
    var f = MultiplayerSetupFlow()
    f.handle(.tailscale(.connected))
    #expect(f.card?.text == "Macs and people you pair with can reach this Mac. Adds $ask in Codex and /ask in Claude Code when available. Codex waits for Send in People. A typed /ask can go out immediately.")
    #expect(f.card?.button == "Turn on")
  }

  @Test func wierszTablicyNowIReview() throws {
    let snap = try JSONSerialization.data(withJSONObject: ["mpRuns": [
      ["taskId": "mpi_1", "name": "Nora", "state": "working", "since": t0, "peerId": nora, "now": "reading shop-site/pricing.md"],
      ["taskId": "mpi_2", "name": "Sam", "state": "review", "since": t0],
    ]])
    let runs = MPRunLine.decode(snapshot: snap)
    #expect(runs[0].detail(now: t0 + 2 * 60_000) == "reading shop-site/pricing.md · 2 min")
    #expect(runs[1].detail(now: t0) == "draft ready")
  }
}
