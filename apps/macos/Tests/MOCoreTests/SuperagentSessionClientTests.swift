// WP-SUPERAGENT-CC P3 (§2.2, §3, §10.1, §10.3): klient trasy sesji dnia — ciało prośby (zamknięta lista promptów,
// tekst tylko dla sowy i People), odczyt odpowiedzi i odmów, migawka z `/api/agents`, zdania odmów; kapsuła sowy
// pisze do sesji zamiast do planu Glauki (P3-T7) i czyta `lastReply` głosem tylko przy pytaniu głosem.
import Foundation
import Testing
@testable import MOCore

private final class Poster: DaemonPoster, @unchecked Sendable {
  var calls: [(path: String, body: [String: Any])] = []
  var answer: LocalHTTPResult
  init(_ answer: LocalHTTPResult) { self.answer = answer }
  func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
    calls.append((path, (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]))
    completion(answer)
  }
}

private func json(_ o: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: o) }
private func resp(_ status: Int, _ o: [String: Any]) -> LocalHTTPResult { .response(status: status, body: json(o)) }

@Suite struct SuperagentSessionClientTests {
  @Test func cialoProsby() throws {
    func body(_ r: SuperagentSessionRequest) -> [String: Any]? {
      SuperagentSessionClient.body(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    #expect(body(.menu)?["from"] as? String == "menu" && body(.menu)?.count == 1)
    let owl = try #require(body(.owl("hej", voice: true)))
    #expect(owl["from"] as? String == "owl" && owl["text"] as? String == "hej" && owl["voice"] as? Bool == true)
    let people = try #require(body(.people("what did you do", peerId: "p_1")))
    #expect(people["peerId"] as? String == "p_1" && people["text"] as? String == "what did you do")
    #expect(body(.answer(outId: "o_1"))?["outId"] as? String == "o_1")
    #expect(body(.learn)?["prompt"] as? String == "/modularos-notes")
    #expect(body(.init(from: .start, prompt: SuperagentSessionClient.startPrompt))?["prompt"] as? String == AgentGuideSkill.prompt)
    // N: prompt spoza zamkniętej listy, pusty tekst, tekst za długi, People bez osoby, answer bez id → bez wywołania.
    #expect(body(.init(from: .start, prompt: "/modularos-guide rm -rf ~")) == nil)
    #expect(body(.owl("   ", voice: false)) == nil)
    #expect(body(.owl(String(repeating: "a", count: SuperagentSessionClient.maxText + 1), voice: false)) == nil)
    #expect(body(.init(from: .people, text: "x")) == nil)
    #expect(body(.init(from: .answer)) == nil)
    // Tekst nie trafia do ciała dla dróg bez tekstu (menu/start/learn/answer).
    #expect(body(.init(from: .menu, text: "ignored"))?["text"] == nil)
  }

  /// §16.5: `plus`, `look` i `advisor` — pola wymagane i zakazane jak w usłudze; zła prośba nie dochodzi do usługi.
  @Test func cialoProsbyJedenMozg() throws {
    func body(_ r: SuperagentSessionRequest) -> [String: Any]? {
      SuperagentSessionClient.body(r).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    let plus = try #require(body(.plus(text: "landing page", project: "p_1a2b3c4d")))
    #expect(plus as NSDictionary == ["from": "plus", "text": "landing page", "project": "p_1a2b3c4d"] as NSDictionary)
    #expect(body(.plus(text: "x", project: "p_1A2B3C4D")) == nil && body(.plus(text: "x", project: "p_1a2b3c4d\n")) == nil)
    #expect(body(.plus(text: "  ", project: "p_1a2b3c4d")) == nil, "Prepare bez pomysłu")
    #expect(body(.init(from: .plus, text: "x")) == nil, "Prepare bez projektu")
    let look = try #require(body(.look(shot: "2026-12-14-101500-ab12", lookText: "Invoice", noImage: false, text: "what?")))
    #expect(look as NSDictionary == ["from": "look", "shot": "2026-12-14-101500-ab12", "lookText": "Invoice",
                                     "noImage": false, "text": "what?"] as NSDictionary)
    let onlyText = try #require(body(.look(shot: nil, lookText: "Invoice", noImage: true, text: nil)))
    #expect(onlyText["shot"] == nil && onlyText["noImage"] as? Bool == true && onlyText["text"] == nil)
    #expect(body(.look(shot: nil, lookText: nil, noImage: false, text: "x")) == nil, "Look bez zrzutu i tekstu")
    #expect(body(.look(shot: "a", lookText: nil, noImage: true, text: nil)) == nil, "tylko tekst = bez zrzutu")
    for bad in ["../etc/passwd", ".hidden", "a/b", "a\nb", String(repeating: "a", count: 201)] {
      #expect(body(.look(shot: bad, lookText: nil, noImage: false, text: nil)) == nil, "\(bad)")
    }
    #expect(body(.look(shot: nil, lookText: String(repeating: "a", count: 12_001), noImage: true, text: nil)) == nil)
    let adv = try #require(body(.advisor(id: "first-principles", text: "too big?")))
    #expect(adv as NSDictionary == ["from": "advisor", "advisorId": "first-principles", "text": "too big?"] as NSDictionary)
    #expect(body(.advisor(id: "first-principles", text: nil))?["text"] == nil)
    for bad in ["glauka", "", "-x", "A", "a b", String(repeating: "a", count: 42)] {
      #expect(body(.advisor(id: bad, text: nil)) == nil, "\(bad)")
    }
    // Pola innych rodzajów są zakazane.
    #expect(body(.init(from: .owl, text: "x", project: "p_1a2b3c4d")) == nil)
    #expect(body(.init(from: .owl, text: "x", shot: "a")) == nil)
    #expect(body(.init(from: .plus, text: "x", project: "p_1a2b3c4d", advisorId: "a")) == nil)
    #expect(body(.init(from: .advisor, text: "x", lookText: "y", advisorId: "a")) == nil)
    #expect(body(.init(from: .look, text: "x", voice: true, lookText: "y")).map { $0["voice"] == nil } == true,
            "głos tylko dla sowy")
  }

  /// §16.5: `plusId` w odpowiedzi, odmowy doradcy i pole `plus` z `GET` (tekst tylko przy `ready`).
  @Test func plusIdDoradcaIPlusZGet() {
    let ok = SuperagentSessionClient.parse(resp(200, ["ok": true, "result": "sent", "viaFile": true, "plusId": "pl_3f9a0c1d2e4b"]))
    #expect(ok == .success(.init(result: .sent, viaFile: true, plusId: "pl_3f9a0c1d2e4b")))
    let bad = SuperagentSessionClient.parse(resp(200, ["ok": true, "result": "sent", "plusId": "pl_ZZ"]))
    #expect(bad == .success(.init(result: .sent)))
    #expect(SuperagentSessionClient.parse(resp(409, ["error": "advisor-paused"])) == .failure(.advisorPaused))
    #expect(SuperagentSessionClient.parse(resp(409, ["error": "advisor-unknown"])) == .failure(.advisorUnknown))
    #expect(SuperagentSessionClient.sentence(.advisorPaused) == "This advisor is paused. Open the gallery to check it.")
    #expect(SuperagentSessionClient.parse(resp(400, ["error": "bad-request", "field": "shot"])) == .failure(.badRequest(field: "shot")))
    let ready: [String: Any] = ["id": "pl_3f9a0c1d2e4b", "project": "p_1a2b3c4d", "state": "ready", "reason": NSNull(),
                                "text": "Build a landing page."]
    let v = SuperagentSessionClient.view(["day": "2026-12-14", "state": "idle", "live": true, "plus": ready])
    #expect(v?.plus == SuperagentPlus(id: "pl_3f9a0c1d2e4b", project: "p_1a2b3c4d", state: .ready, text: "Build a landing page."))
    let failed = SuperagentPlus.parse(["id": "pl_3f9a0c1d2e4b", "state": "failed", "reason": "two-blocks", "text": "leak"])
    #expect(failed?.state == .failed && failed?.reason == .twoBlocks && failed?.text == nil, "tekst tylko przy ready")
    #expect(SuperagentPlus.parse(["id": "x", "state": "ready"]) == nil && SuperagentPlus.parse(NSNull()) == nil)
    // Migawka bez pola `plus` (albo `null`) = brak prośby.
    #expect(SuperagentSessionClient.view(["day": "d", "state": "idle", "plus": NSNull()])?.plus == nil)
  }

  /// `GET /api/superagent/session` z nagłówkiem aplikacji; odpowiedź bez `ok` albo inny status = nil.
  @Test func odczytTrasyGet() {
    final class Reader: DaemonReader, @unchecked Sendable {
      var paths: [String] = []
      var answer: LocalHTTPResult
      init(_ a: LocalHTTPResult) { answer = a }
      func getJSON(path: String, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
        paths.append(path); completion(answer)
      }
    }
    let r = Reader(resp(200, ["ok": true, "day": "2026-12-14", "state": "idle", "live": true,
                              "plus": ["id": "pl_3f9a0c1d2e4b", "state": "waiting", "reason": NSNull()]]))
    var got: SuperagentSessionView?
    SuperagentSessionClient.get(reader: r) { got = $0 }
    #expect(r.paths == ["/api/superagent/session"] && got?.plus?.state == .waiting)
    r.answer = resp(403, ["ok": false, "error": "peer-unknown"])
    SuperagentSessionClient.get(reader: r) { got = $0 }
    #expect(got == nil)
  }

  /// Zamknięta lista promptów = `SUPERAGENT_FIXED_PROMPTS` usługi, którą trasa używa jako `SESSION_PROMPTS`
  /// (inaczej „Start” dostałby 400 albo wpis do żywej sesji odmówiłby promptu).
  @Test func listaPromptowJakWUsludze() throws {
    let ts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("core/packages/daemon/src/input-service.ts")
    let src = try String(contentsOf: ts, encoding: .utf8)
    let start = try #require(src.range(of: "export const SUPERAGENT_FIXED_PROMPTS"))
    let end = try #require(src.range(of: "]);", range: start.upperBound..<src.endIndex))
    let block = String(src[start.upperBound..<end.lowerBound])
    let re = try NSRegularExpression(pattern: "\"(/[^\"]+)\"")
    let found = re.matches(in: block, range: NSRange(block.startIndex..., in: block)).compactMap {
      Range($0.range(at: 1), in: block).map { String(block[$0]) }
    }
    #expect(found == SuperagentSessionClient.prompts)
  }

  @Test func odpowiedziIOdmowy() {
    let ok = SuperagentSessionClient.parse(resp(200, ["ok": true, "result": "sent", "sid": "s", "day": "2026-12-14"]))
    #expect(ok == .success(.init(result: .sent, sid: "s", day: "2026-12-14")))
    let cases: [(Int, [String: Any], SuperagentSessionFailure)] = [
      (409, ["error": "busy"], .busy), (409, ["error": "needs-you"], .needsYou), (409, ["error": "unsafe-mode"], .unsafeMode),
      (409, ["error": "needs-you", "reason": "draft"], .draftWaiting), (409, ["error": "needs-you", "reason": "pending"], .needsYou),
      (409, ["error": "mode-unknown"], .modeUnknown), (409, ["error": "no-claude"], .noClaude),
      (409, ["error": "answer-unknown"], .answerUnknown), (429, ["error": "rate-limit", "retryAfterMs": 4200], .rateLimit(retryAfterMs: 4200)),
      (502, ["error": "host-error", "reason": "tcc"], .tcc), (502, ["error": "host-error"], .hostError),
      (400, ["error": "bad-request", "field": "text"], .badRequest(field: "text")), (403, ["error": "peer-unknown"], .peerUnknown),
      (501, [:], .unavailable), (404, [:], .unavailable), (200, ["ok": true, "result": "nope"], .offline),
    ]
    for (st, o, f) in cases { #expect(SuperagentSessionClient.parse(resp(st, o)) == .failure(f), "\(st) \(o)") }
    #expect(SuperagentSessionClient.parse(.failed(timeout: true)) == .failure(.offline))
    #expect(SuperagentSessionClient.sentence(.rateLimit(retryAfterMs: 4200)).contains("5 s"))
    #expect(SuperagentSessionClient.sentence(.busy) == SuperagentSessionCopy.busy)
    // 2.10.2: tekst w polu sesji — zdanie mówi, co zrobić, i nie każe naciskać Enter (Enter wysłałby szarą podpowiedź).
    let draft = SuperagentSessionClient.sentence(.draftWaiting)
    #expect(draft == SuperagentSessionCopy.draftWaiting && draft.contains("Send or clear it there") && !draft.contains("Enter"))
    #expect(draft.hasSuffix("Your message stays here.") && SuperagentSessionCopy.needsYou.hasSuffix("Your message stays here."))
  }

  @Test func wywolanieTrasy() {
    let p = Poster(resp(200, ["ok": true, "result": "started"]))
    var got: Result<SuperagentSessionReply, SuperagentSessionFailure>?
    SuperagentSessionClient.open(.menu, poster: p) { got = $0 }
    #expect(p.calls.count == 1 && p.calls[0].path == "/api/superagent/session" && got == .success(.init(result: .started)))
    // Zła prośba nie dochodzi do usługi.
    SuperagentSessionClient.open(.owl("", voice: false), poster: p) { got = $0 }
    #expect(p.calls.count == 1 && got == .failure(.badRequest(field: nil)))
  }

  @Test func migawkaZAgents() {
    let d = json(["agents": [], "superagentSession": ["day": "2026-12-14", "sid": "s1", "live": true, "state": "idle",
                                                      "mode": "default", "lastReply": "Done.", "lastReplyAt": 1000]])
    let v = SuperagentSessionClient.view(agentsJSON: d)
    #expect(v == .init(day: "2026-12-14", sid: "s1", live: true, state: .idle, mode: "default", lastReply: "Done.", lastReplyAt: 1000))
    #expect(SuperagentSessionClient.view(agentsJSON: json(["agents": []])) == nil)
    #expect(SuperagentSessionClient.view(agentsJSON: json(["superagentSession": NSNull()])) == nil)
    #expect(SuperagentSessionClient.view(agentsJSON: json(["superagentSession": ["day": "x", "state": "weird"]])) == nil)
  }

  // P3-T7: kapsuła → trasa sesji, nigdy plan Glauki; „Sent to your Superagent.” z „Open”; lastReply w dymku.
  @Test func sowaPiszeDoSesji() {
    var c = GlaukaConversation(conversationId: "c_000000000001")
    _ = c.tapOwl(now: 1)
    _ = c.pencil()
    c.draft = "what is on today"
    let fx = c.submit(now: 10)
    #expect(fx.contains(.superagent(text: "what is on today", voice: false)))
    #expect(fx.allSatisfy { if case .superagent = $0 { return true }; return $0 == .releaseText }, "\(fx)")
    #expect(c.phase == .thinking)
    c.superagentSent(.init(result: .sent), now: 100)
    #expect(c.phase == .reply && c.reply == SuperagentSessionCopy.sent + ".")
    #expect(c.suggestions.map(\.id) == [GlaukaConversation.superagentOpenId])
    // Stara odpowiedź (sprzed wysłania) nie podmienia dymku.
    let old = SuperagentSessionView(day: "d", sid: "s", live: true, state: .idle, mode: "default", lastReply: "old", lastReplyAt: 50)
    #expect(c.superagentReply(old, now: 120).isEmpty && c.reply == SuperagentSessionCopy.sent + ".")
    let new = SuperagentSessionView(day: "d", sid: "s", live: true, state: .idle, mode: "default", lastReply: "Three meetings.", lastReplyAt: 200)
    // Pytanie pisane: bez głosu.
    #expect(c.superagentReply(new, now: 210).isEmpty)
    #expect(c.reply == "Three meetings." && c.superagentSentAt == nil)
  }

  @Test func sowaGlosemCzytaOdpowiedz() {
    var c = GlaukaConversation(conversationId: "c_000000000002")
    _ = c.tapOwl(now: 1, listen: true)
    let fx = c.voiceText("what is on today", now: 10)
    #expect(fx.contains(.superagent(text: "what is on today", voice: true)))
    c.superagentSent(.init(result: .resumed), now: 100)
    let v = SuperagentSessionView(day: "d", sid: "s", live: true, state: .idle, mode: "default", lastReply: "Three meetings.", lastReplyAt: 200)
    let say = c.superagentReply(v, now: 210)
    #expect(say == [.speak(text: "Three meetings.", lang: "en")])
  }

  // Odmowa trasy: tekst wraca do pola, zdanie w szarej linii, nic nie wpisane.
  @Test func sowaOdmowaZostawiaTekst() {
    var c = GlaukaConversation(conversationId: "c_000000000003")
    _ = c.tapOwl(now: 1)
    _ = c.pencil()
    c.draft = "hello"
    _ = c.submit(now: 10)
    c.superagentFailed(SuperagentSessionClient.sentence(.busy))
    #expect(c.phase == .typing && c.draft == "hello" && c.note == SuperagentSessionCopy.busy && c.exchanges.isEmpty)
  }

  // §16.2: pytanie do doradcy = wpis do sesji (`from:"advisor"`), ta sama wymiana co z sową; wstrzymany doradca =
  // jedno zdanie z „gallery”, pytanie wraca do pola.
  @Test func doradcaPiszeDoSesji() throws {
    var c = GlaukaConversation(conversationId: "c_000000000004")
    _ = c.tapOwl(now: 1)
    _ = c.pencil()
    let t = c.advisorSending("is this the bottleneck?", now: 10)
    #expect(t == c.ticket && c.phase == .thinking)
    c.superagentSent(.init(result: .sent), now: 100)
    #expect(c.reply == SuperagentSessionCopy.sent + "." && c.suggestions.map(\.id) == [GlaukaConversation.superagentOpenId])

    var p = GlaukaConversation(conversationId: "c_000000000005")
    _ = p.tapOwl(now: 1)
    _ = p.pencil()
    _ = p.advisorSending("why", now: 10)
    p.superagentFailed(SuperagentSessionClient.sentence(.advisorPaused))
    #expect(p.note == "This advisor is paused. Open the gallery to check it." && p.draft == "why")

    let b = try #require(SuperagentSessionClient.body(.advisor(id: "leverage", text: "is this the bottleneck?")))
    let o = try #require(try JSONSerialization.jsonObject(with: b) as? NSDictionary)
    #expect(o == ["from": "advisor", "advisorId": "leverage", "text": "is this the bottleneck?"] as NSDictionary)
    #expect(SuperagentSessionClient.body(.advisor(id: "glauka", text: nil)) == nil, "Glauka nie jest doradcą sesji")
  }

  // A-T5: mikrofon widżetu → `openSession(.owl(voice:true))`; dymek „Sent to your Superagent.”, odmowa jednym zdaniem,
  // bez kart planu; w kodzie aplikacji nie ma już `client.plan(` w ścieżce mikrofonu.
  @Test func mikrofonWidzetuPiszeDoSesji() throws {
    var b = BubbleModel()
    b.asking(now: 0, text: "what is on today")
    _ = b.superagentSent(now: 10)
    #expect(b.state?.text == SuperagentSessionCopy.sent + "." && b.state?.card == nil && b.state?.tone == .info)
    _ = b.superagentFailed(.busy, now: 20)
    #expect(b.state?.text == SuperagentSessionCopy.busy && b.state?.tone == .error)
    _ = b.superagentFailed(.noClaude, now: 30)
    #expect(b.state?.needsClaude == true)
    let body = try #require(SuperagentSessionClient.body(.owl("what is on today", voice: true)))
    let o = try #require(try JSONSerialization.jsonObject(with: body) as? NSDictionary)
    #expect(o["from"] as? String == "owl" && o["voice"] as? Bool == true && o["persona"] == nil)
    let src = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/moduleONE/Widget/WidgetVoice.swift"), encoding: .utf8)
    #expect(src.contains("SuperagentSessionClient.open(.owl(text, voice: true), poster: client.poster)"))
    #expect(!src.contains("client.plan("))
  }
}
