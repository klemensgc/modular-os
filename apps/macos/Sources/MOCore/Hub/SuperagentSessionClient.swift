// Klient trasy sesji dnia Superagenta (WP-SUPERAGENT-CC §2.2, §10.1, §10.3): `POST /api/superagent/session` wołany
// WYŁĄCZNIE z kliknięcia człowieka (Start w polu przewodnika, „Open Superagent…” w menu paska, sowa, People „Ask my
// agent” i „Continue in Superagent”, Learn „Open in Terminal”, Settings › Multiplayer › Your agent „Open”). Nic innego
// w aplikacji tej trasy nie woła: ani start aplikacji, ani odpowiedź z sieci, ani zegar. Usługa sama decyduje: nowa
// sesja dnia (`started`), wznowienie (`resumed`), wysunięcie okna (`focused`) albo wpis linii do żywej sesji (`sent`).
// Tekst (sowa, People) zostaje u nadawcy przy każdej odmowie: wołający pokazuje `sentence` i niczego nie gubi.
// §16 (jeden mózg): „+ Prepare” (`plus`), Look (`look`) i doradca (`advisor`) też piszą do sesji dnia; usługa nadaje
// `plusId`, a gotowy prompt Prepare przychodzi polem `plus` z `GET` trasy (nie z migawki `/api/agents`, która nie niesie
// tekstu).
// Migawka `superagentSession` z `GET /api/agents` (stan dla sowy i People) ma ten sam kształt co `GET` trasy bez `ok`.
// Dziennik: tylko klasy, bez tekstu.
import Foundation

/// `GET` do usługi na 127.0.0.1 z nagłówkami aplikacji (`X-MC-Dock: 1`). Wynik raz, na dowolnej kolejce.
public protocol DaemonReader: Sendable {
  func getJSON(path: String, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void)
}

/// `DaemonReader` przez `LocalHTTP` (te same nagłówki co `LocalDaemonPoster`).
public struct LocalDaemonReader: DaemonReader {
  public let port: Int
  let http: LocalHTTP
  public init(port: Int, http: LocalHTTP = .shared) { self.port = port; self.http = http }
  public func getJSON(path: String, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
    _ = http.request(method: "GET", port: port, path: path, headers: ["X-MC-Dock": "1"], timeoutMs: timeoutMs,
                     completion: completion)
  }
}

/// Skąd przyszło kliknięcie (pole `from` trasy).
public enum SuperagentFrom: String, Equatable, Sendable {
  case start, menu, owl, people, answer, learn, plus, look, advisor
}

/// Prośba o otwarcie albo wpis.
public struct SuperagentSessionRequest: Equatable, Sendable {
  public var from: SuperagentFrom
  public var text: String?
  public var prompt: String?
  public var peerId: String?
  public var outId: String?
  public var voice: Bool?
  /// `plus`: projekt nowego agenta (`p_…`).
  public var project: String?
  /// `look`: nazwa pliku zrzutu w katalogu zrzutów usługi (tryb obrazu).
  public var shot: String?
  /// `look`: tekst z ekranu (Vision; usługa maskuje i tnie), wymagany bez `shot`.
  public var lookText: String?
  /// `look`: `true` = tylko tekst, bez obrazu.
  public var noImage: Bool?
  /// `advisor`: id doradcy z galerii (nigdy `glauka`).
  public var advisorId: String?
  public init(from: SuperagentFrom, text: String? = nil, prompt: String? = nil, peerId: String? = nil, outId: String? = nil,
              voice: Bool? = nil, project: String? = nil, shot: String? = nil, lookText: String? = nil,
              noImage: Bool? = nil, advisorId: String? = nil) {
    self.from = from; self.text = text; self.prompt = prompt; self.peerId = peerId; self.outId = outId; self.voice = voice
    self.project = project; self.shot = shot; self.lookText = lookText; self.noImage = noImage; self.advisorId = advisorId
  }

  /// „Open Superagent…” (menu paska, prawy klik sowy, Settings „Open”).
  public static let menu = SuperagentSessionRequest(from: .menu)
  /// Wiadomość z kapsuły sowy (pisana albo rozpoznana z mowy).
  public static func owl(_ text: String, voice: Bool) -> Self { .init(from: .owl, text: text, voice: voice) }
  /// People „Ask my agent”: tekst właściciela i para wątku (imię do prefiksu bierze usługa).
  public static func people(_ text: String, peerId: String) -> Self { .init(from: .people, text: text, peerId: peerId) }
  /// People „Continue in Superagent” pod odpowiedzią.
  public static func answer(outId: String) -> Self { .init(from: .answer, outId: outId) }
  /// Learn „Open in Terminal” przy notatkach.
  public static let learn = SuperagentSessionRequest(from: .learn, prompt: SuperagentSessionClient.notesPrompt)
  /// „+ Prepare” (pole „Add context from my other agents”): pomysł człowieka i projekt nowego agenta.
  public static func plus(text: String, project: String) -> Self { .init(from: .plus, text: text, project: project) }
  /// Look z menu sowy albo przycisku oka: zrzut (`shot`) albo sam tekst z ekranu (`noImage`), opcjonalne pytanie.
  public static func look(shot: String?, lookText: String?, noImage: Bool, text: String?) -> Self {
    .init(from: .look, text: text, shot: shot, lookText: lookText, noImage: noImage)
  }
  /// „Ask” przy doradcy (galeria albo menu sowy), opcjonalne pytanie.
  public static func advisor(id: String, text: String?) -> Self { .init(from: .advisor, text: text, advisorId: id) }
}

/// Wynik udanej prośby.
public enum SuperagentSessionResult: String, Equatable, Sendable {
  case started, resumed, focused, sent
}

/// Odmowa trasy (kody z `errors.json`).
public enum SuperagentSessionFailure: Error, Equatable, Sendable {
  case busy, needsYou, unsafeMode, modeUnknown, noClaude, answerUnknown
  /// `needs-you` z `reason:"draft"` (2.10.2): w polu sesji w Terminalu stoi tekst; nic nie zostało wpisane.
  case draftWaiting
  /// Doradca wstrzymany (`paused-changed|paused-unread|paused-paths|broken`) albo wyłączony.
  case advisorPaused
  /// Nie ma takiego doradcy.
  case advisorUnknown
  case rateLimit(retryAfterMs: Int?)
  case tcc
  case hostError
  case badRequest(field: String?)
  case peerUnknown
  /// Usługa bez trasy (starsza wersja, 501).
  case unavailable
  /// Brak odpowiedzi usługi albo nieznany kształt.
  case offline
}

public struct SuperagentSessionReply: Equatable, Sendable {
  public var result: SuperagentSessionResult
  public var sid: String?
  public var day: String?
  public var viaFile: Bool
  /// Id prośby „+ Prepare” (`pl_` + 12 hex), tylko przy `from: plus`.
  public var plusId: String?
  public init(result: SuperagentSessionResult, sid: String? = nil, day: String? = nil, viaFile: Bool = false,
              plusId: String? = nil) {
    self.result = result; self.sid = sid; self.day = day; self.viaFile = viaFile; self.plusId = plusId
  }
}

/// Prośba „+ Prepare” widziana przez usługę (`GET /api/superagent/session` → `plus`). `text` tylko przy `ready`
/// i tylko z `GET` trasy; migawka `/api/agents` niesie samo `{id, project, state, reason}`.
public struct SuperagentPlus: Equatable, Sendable {
  public enum State: String, Equatable, Sendable { case waiting, ready, failed, expired }
  public enum Reason: String, Equatable, Sendable {
    case noBlock = "no-block", twoBlocks = "two-blocks", tooLong = "too-long", secret, timeout, replaced
  }
  public var id: String
  public var project: String?
  public var state: State
  public var reason: Reason?
  public var text: String?
  public init(id: String, project: String?, state: State, reason: Reason? = nil, text: String? = nil) {
    self.id = id; self.project = project; self.state = state; self.reason = reason; self.text = text
  }

  /// Obiekt `plus`; nil = `null`, brak pola albo zły kształt (`text` przyjmowany wyłącznie przy `ready`).
  public static func parse(_ any: Any?) -> SuperagentPlus? {
    guard let o = any as? [String: Any], let id = o["id"] as? String, SuperagentSessionClient.isPlusId(id),
          let raw = o["state"] as? String, let state = State(rawValue: raw) else { return nil }
    let reason = (o["reason"] as? String).flatMap(Reason.init(rawValue:))
    let text = state == .ready ? (o["text"] as? String).flatMap { $0.isEmpty ? nil : $0 } : nil
    return SuperagentPlus(id: id, project: o["project"] as? String, state: state, reason: reason, text: text)
  }
}

/// Migawka sesji dnia (`GET /api/agents` → `superagentSession`, `GET /api/superagent/session` bez `ok`).
public struct SuperagentSessionView: Equatable, Sendable {
  public enum State: String, Equatable, Sendable { case idle, working, waiting, gone, none }
  public var day: String
  public var sid: String?
  public var live: Bool
  public var state: State
  /// `default | auto | acceptEdits | plan | unsafe`; nil = nieznany (traktowany jak `unsafe`).
  public var mode: String?
  public var lastReply: String?
  public var lastReplyAt: Double?
  /// Ostatnia prośba „+ Prepare” dnia (§16.5); nil = nie było.
  public var plus: SuperagentPlus?
  public init(day: String, sid: String?, live: Bool, state: State, mode: String?, lastReply: String?, lastReplyAt: Double?,
              plus: SuperagentPlus? = nil) {
    self.day = day; self.sid = sid; self.live = live; self.state = state; self.mode = mode
    self.lastReply = lastReply; self.lastReplyAt = lastReplyAt; self.plus = plus
  }
}

public enum SuperagentSessionClient {
  public static let path = "/api/superagent/session"
  /// Stałe prompty kliknięć (zamknięta lista trasy, §10.1).
  public static let startPrompt = AgentGuideSkill.prompt
  public static let knowsPrompt = AgentGuideSkill.superagentPrompt
  public static let notesPrompt = "/modularos-notes"
  /// Zamknięta lista (ta sama co `SESSION_PROMPTS` usługi): przewodnik, „co wie mój agent”, notatki, temat karty
  /// „Set up with Claude”.
  public static let prompts = [startPrompt, knowsPrompt, notesPrompt, AgentCopy.usageOfferPrompt]
  /// Najdłuższy tekst sowy i People (dłuższy zostaje u nadawcy ze zdaniem `tooLong`).
  public static let maxText = 4000
  /// Najdłuższy tekst z ekranu dla Look (usługa maskuje go i tnie do 6000).
  public static let maxLookText = 12_000
  /// Najdłuższa nazwa pliku zrzutu.
  public static let maxShotName = 200
  /// Limit odpowiedzi trasy: otwarcie Terminal.app i wpis do okna trwają do kilku sekund.
  static let timeoutMs = 20_000

  /// `p_` + 8 małych cyfr szesnastkowych (sprawdzane bajt po bajcie; `$` w ICU dopuszcza końcowy `\n`).
  public static func isProjectId(_ s: String) -> Bool { hexId(s, prefix: "p_", count: 8) }
  /// `pl_` + 12 małych cyfr szesnastkowych.
  public static func isPlusId(_ s: String) -> Bool { hexId(s, prefix: "pl_", count: 12) }
  /// `ADVISOR_ID_RE` usługi (`^[a-z0-9][a-z0-9_-]{0,40}$`) bez gospodyni `glauka` (doradca to nie Glauka).
  public static func isAdvisorId(_ s: String) -> Bool {
    let b = Array(s.utf8)
    guard (1...41).contains(b.count), s != "glauka" else { return false }
    func alnum(_ c: UInt8) -> Bool { (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) }
    return alnum(b[0]) && b.dropFirst().allSatisfy { alnum($0) || $0 == 0x5F || $0 == 0x2D }
  }
  /// Nazwa zrzutu: zwykła nazwa pliku (bez `/`, bez kropki na początku, bez znaków sterujących), ≤ 200 bajtów.
  public static func isShotName(_ s: String) -> Bool {
    let b = Array(s.utf8)
    guard (1...maxShotName).contains(b.count), b[0] != 0x2E else { return false }
    return b.allSatisfy { $0 > 0x20 && $0 != 0x2F && $0 != 0x5C && $0 != 0x7F }
  }
  static func hexId(_ s: String, prefix: String, count: Int) -> Bool {
    let b = Array(s.utf8), p = Array(prefix.utf8)
    guard b.count == p.count + count, Array(b.prefix(p.count)) == p else { return false }
    return b.dropFirst(p.count).allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
  }
  static func okText(_ t: String?) -> Bool {
    guard let t else { return false }
    return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && t.count <= maxText
  }

  /// Ciało JSON prośby (pola puste pominięte; tekst i prompt tylko tam, gdzie trasa je przyjmuje).
  public static func body(_ r: SuperagentSessionRequest) -> Data? {
    var o: [String: Any] = ["from": r.from.rawValue]
    // Pola innych rodzajów są zakazane (usługa odpowiada wtedy `400 bad-request`): klient ich nie wysyła.
    let lookOrAdvisor = r.from == .look || r.from == .advisor
    if r.from != .plus, r.project != nil { return nil }
    if r.from != .look, r.shot != nil || r.lookText != nil || r.noImage != nil { return nil }
    if r.from != .advisor, r.advisorId != nil { return nil }
    switch r.from {
    case .owl, .people:
      guard okText(r.text) else { return nil }
      o["text"] = r.text
    case .start, .learn, .menu:
      if let p = r.prompt {
        guard prompts.contains(p) else { return nil }
        o["prompt"] = p
      }
    case .answer: break
    case .plus:
      guard okText(r.text), let p = r.project, isProjectId(p) else { return nil }
      o["text"] = r.text
      o["project"] = p
    case .look:
      let noImage = r.noImage == true
      if let shot = r.shot {
        guard !noImage, isShotName(shot) else { return nil }
        o["shot"] = shot
      }
      if let lt = r.lookText {
        guard !lt.isEmpty, lt.count <= maxLookText else { return nil }
        o["lookText"] = lt
      }
      guard r.shot != nil || r.lookText != nil else { return nil }
      o["noImage"] = noImage
    case .advisor:
      guard let id = r.advisorId, isAdvisorId(id) else { return nil }
      o["advisorId"] = id
    }
    if lookOrAdvisor, let t = r.text {
      guard okText(t) else { return nil }
      o["text"] = t
    }
    if r.from == .people {
      guard let id = r.peerId, !id.isEmpty else { return nil }
      o["peerId"] = id
    }
    if r.from == .answer {
      guard let id = r.outId, !id.isEmpty else { return nil }
      o["outId"] = id
    }
    if r.from == .owl, let v = r.voice { o["voice"] = v }
    return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
  }

  /// Odpowiedź trasy → wynik albo odmowa.
  public static func parse(_ r: LocalHTTPResult) -> Result<SuperagentSessionReply, SuperagentSessionFailure> {
    guard case let .response(status, data) = r else { return .failure(.offline) }
    let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    if status == 200, o["ok"] as? Bool == true, let raw = o["result"] as? String, let res = SuperagentSessionResult(rawValue: raw) {
      return .success(.init(result: res, sid: o["sid"] as? String, day: o["day"] as? String, viaFile: o["viaFile"] as? Bool == true,
                            plusId: (o["plusId"] as? String).flatMap { isPlusId($0) ? $0 : nil }))
    }
    let error = o["error"] as? String
    switch (status, error) {
    case (409, "busy"): return .failure(.busy)
    case (409, "needs-you"): return .failure(o["reason"] as? String == "draft" ? .draftWaiting : .needsYou)
    case (409, "unsafe-mode"): return .failure(.unsafeMode)
    case (409, "mode-unknown"): return .failure(.modeUnknown)
    case (409, "no-claude"): return .failure(.noClaude)
    case (409, "answer-unknown"): return .failure(.answerUnknown)
    case (409, "advisor-paused"): return .failure(.advisorPaused)
    case (409, "advisor-unknown"): return .failure(.advisorUnknown)
    case (429, _): return .failure(.rateLimit(retryAfterMs: (o["retryAfterMs"] as? NSNumber)?.intValue))
    case (502, _): return .failure(o["reason"] as? String == "tcc" ? .tcc : .hostError)
    case (400, _): return .failure(.badRequest(field: o["field"] as? String))
    case (403, _): return .failure(.peerUnknown)
    case (404, _), (501, _): return .failure(.unavailable)
    default: return .failure(.offline)
    }
  }

  /// Wysyła prośbę (jedno kliknięcie = jedno wywołanie). `done` na dowolnym wątku.
  public static func open(_ r: SuperagentSessionRequest, poster: DaemonPoster,
                          done: @escaping @Sendable (Result<SuperagentSessionReply, SuperagentSessionFailure>) -> Void) {
    guard let b = body(r) else { return done(.failure(.badRequest(field: nil))) }
    poster.postJSON(path: path, body: b, timeoutMs: timeoutMs) { res in done(parse(res)) }
  }

  /// Migawka z obiektu `superagentSession` (`GET /api/agents`); nil = brak pola, `null` albo zły kształt.
  public static func view(_ any: Any?) -> SuperagentSessionView? {
    guard let o = any as? [String: Any], let day = o["day"] as? String,
          let raw = o["state"] as? String, let state = SuperagentSessionView.State(rawValue: raw) else { return nil }
    return SuperagentSessionView(day: day, sid: o["sid"] as? String, live: o["live"] as? Bool == true, state: state,
                                 mode: o["mode"] as? String, lastReply: o["lastReply"] as? String,
                                 lastReplyAt: (o["lastReplyAt"] as? NSNumber)?.doubleValue, plus: SuperagentPlus.parse(o["plus"]))
  }

  /// Odczyt trasy (`GET /api/superagent/session`, tylko człowiek): migawka z polem `plus` z tekstem gotowego promptu.
  public static func get(reader: DaemonReader,
                         done: @escaping @Sendable (SuperagentSessionView?) -> Void) {
    reader.getJSON(path: path, timeoutMs: 3_000) { res in
      guard case let .response(200, data) = res,
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], o["ok"] as? Bool == true else {
        return done(nil)
      }
      done(view(o))
    }
  }

  /// Migawka z całej odpowiedzi `GET /api/agents`.
  public static func view(agentsJSON data: Data) -> SuperagentSessionView? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
    return view(root["superagentSession"])
  }

  /// Zdanie dla człowieka przy odmowie (tekst zostaje u nadawcy). nil = bez zdania (np. sukces).
  public static func sentence(_ f: SuperagentSessionFailure) -> String {
    switch f {
    case .busy: return SuperagentSessionCopy.busy
    case .needsYou: return SuperagentSessionCopy.needsYou
    case .draftWaiting: return SuperagentSessionCopy.draftWaiting
    case .unsafeMode, .modeUnknown: return SuperagentSessionCopy.unsafeMode
    case .noClaude: return SuperagentSessionCopy.noClaude
    case .answerUnknown: return SuperagentSessionCopy.answerUnknown
    case .advisorPaused: return SuperagentSessionCopy.advisorPaused
    case .advisorUnknown: return SuperagentSessionCopy.advisorUnknown
    case let .rateLimit(ms): return SuperagentSessionCopy.rateLimit(seconds: ms.map { max(1, ($0 + 999) / 1000) })
    case .tcc: return WidgetPlusCopy.guideTerminal
    case .hostError: return SuperagentSessionCopy.hostError
    case .badRequest: return SuperagentSessionCopy.tooLong
    case .peerUnknown, .unavailable, .offline: return SuperagentSessionCopy.offline
    }
  }
}

/// Teksty klienta sesji (po angielsku, K0-87).
public enum SuperagentSessionCopy {
  public static let menuItem = "Open Superagent…"
  public static let owlOpen = "Open Superagent"
  public static let sent = "Sent to your Superagent"
  public static let open = "Open"
  public static let busy = "Your Superagent is working. Your message stays here; send it when it is done."
  public static let needsYou = "Your Superagent waits for you in Terminal. Check its window, then send again. Your message stays here."
  /// Bez „Enter”: przy szarej podpowiedzi Claude Code sam Enter wysłałby podpowiedź.
  public static let draftWaiting = "Your Superagent's input in Terminal has text in it. Send or clear it there, then try again. Your message stays here."
  public static let unsafeMode = "Your Superagent runs in a mode that skips your approval. Switch it back to ask first, then send again."
  public static let noClaude = "Install Claude Code to use your Superagent."
  public static let answerUnknown = "This answer is no longer waiting. Open People to see it."
  public static let advisorPaused = "This advisor is paused. Open the gallery to check it."
  public static let advisorUnknown = "This advisor is gone. Open the gallery to check it."
  public static func rateLimit(seconds: Int?) -> String {
    seconds.map { "Too many windows at once. Try again in \($0) s." } ?? "Too many windows at once. Try again in a moment."
  }
  public static let hostError = "Terminal did not open. Try again."
  public static let tooLong = "This message is too long for your Superagent."
  public static let offline = "modularOS is not ready yet. Try again in a moment."
}

/// Transport sowy do sesji dnia (owl, look, advisor): jeden `DaemonPoster`, który testy podmieniają atrapą.
public final class SuperagentClient: @unchecked Sendable {
  public let poster: DaemonPoster

  public init(poster: DaemonPoster) { self.poster = poster }

  /// Trasa sesji dnia przez transport klienta sowy (bez osobnego połączenia).
  public func openSession(_ r: SuperagentSessionRequest,
                          done: @escaping @Sendable (Result<SuperagentSessionReply, SuperagentSessionFailure>) -> Void) {
    SuperagentSessionClient.open(r, poster: poster, done: done)
  }
}
