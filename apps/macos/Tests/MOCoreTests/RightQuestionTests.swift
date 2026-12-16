// Karta pytania od osoby po prawej pod wcięciem na atrapach: prawdziwy `MultiplayerPanel` (ten sam co ekran
// w Ustawieniach, `QuestionHarness`), wariant `notch` modelu i rozkład `RightQuestion` przy 360, 319 i 300 pt.
// Klawiatura idzie drogą okna: `MPKeyEvent.window` (znaki z `NSEvent`) → `MultiplayerPanel.key`. Trasy usługi na atrapie
// (`FakeMPBodyTransport`); bez sieci, bez usługi, bez pęku kluczy.
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private let nora = "peer_0000000000000001"
private let qa = "mpt_000000000000000000000001"
private let qb = "mpt_000000000000000000000002"
private let hash = String(repeating: "H", count: 43)
private let t0: Double = 1_800_000_000_000
private let widths: [CGFloat] = [360, 319, 300]

private func rowBody(_ id: String, delivered: Double = t0) -> [String: Any] {
  ["id": id, "peerId": nora, "from": ["displayName": "Nora", "login": "nora@example.test"], "kind": "ask-person",
   "state": "received", "remainingMs": 600_000, "quoteHead": "Which endpoint?", "deliveredAt": delivered, "seenAt": NSNull()]
}

private func cardBody(_ id: String = qa, state: String = "received", quote: String = "Which endpoint do you use for refunds? The old one returns 410 since Monday.",
                      answer: String? = nil, decline: String? = nil, decided: Double? = nil,
                      name: String = "Nora", login: String = "nora@example.test") -> [String: Any] {
  ["ok": true, "card": [
    "id": id, "peerId": nora, "from": ["displayName": name, "login": login, "verified": true, "keyWords": "maple · river · 47"],
    "kind": "ask-person", "scope": ["You answer in your own words.", "Nothing runs on this Mac."], "quote": quote,
    "remainingMs": 522_000, "state": state, "reason": NSNull(), "contentHash": hash,
    "answer": answer.map { ["text": $0, "truncated": false, "masked": 0] as [String: Any] } ?? NSNull(),
    "seenAt": NSNull(), "deliveredAt": t0, "declineText": decline ?? NSNull(), "decidedAt": decided ?? NSNull()] as [String: Any]]
}

private func statusBody(accept: Bool = true) -> [String: Any] {
  ["ok": true, "enabled": true, "listening": true, "gate": "listening", "selfAddress": "https://laptop.example.ts.net:8443",
   "keyId": String(repeating: "A", count: 43), "words": "cedar · violin · 27", "acceptRequests": accept, "reviewAnswers": false,
   "ownControl": false, "selfLogin": "owner@example.test", "counts": ["peers": 1, "inbox": 1, "outbox": 0]]
}

/// Karta otwarta tak, jak otwiera ją klik w głowę osoby: panel bez odświeżenia stanu, potem `openQuestion`.
private func notchCard(card: [String: Any] = cardBody(), inbox: [[String: Any]] = [rowBody(qa)], accept: Bool = true) -> QuestionHarness {
  let q = QuestionHarness()
  q.t.ok("GET status", statusBody(accept: accept))
  q.t.ok("GET inbox", ["ok": true, "inbox": inbox])
  q.t.ok("GET inbox/\(qa)", card)
  q.h.hello()
  q.panel.opened()
  q.panel.perform(.turnOn)
  q.panel.closed()
  q.panel.opened(refresh: false)
  q.panel.openQuestion(qa)
  return q
}

/// Zdarzenie okna: znak klawisza bez modyfikatorów i znaki, jak z `NSEvent`.
private func ev(_ ch: String, cmd: Bool = false, shift: Bool = false, rep: Bool = false) -> MPKeyEvent {
  MPKeyEvent.window(ignoring: ch, characters: ch, command: cmd, shift: shift, isRepeat: rep)!
}

private func screen(_ q: QuestionHarness, _ w: CGFloat = 360, focused: Bool = true) -> RightQuestionScreen {
  RightQuestion.screen(q.panel.questionModel(notch: w)!, width: w, focused: focused)
}

/// Najdłuższy wiersz treści karty w znakach (do porównania z kolumną).
private func longest(_ s: RightQuestionScreen) -> Int {
  s.rows.flatMap { r -> [String] in
    switch r {
    case let .text(l, _), let .signed(_, _, _, l, _, _), let .field(l, _, _): return l
    case let .shield(t): return [t]
    case let .kv(_, v): return [v]
    case .gap: return []
    }
  }.map(\.count).max() ?? 0
}

private func keyWidth(_ k: RightQuestionKeys) -> CGFloat {
  let s = (k.sentence.map { RightQuestion.width($0) + (k.keys.isEmpty ? 0 : SurfaceTokens.keySpacing) } ?? 0)
  return s + RightQuestion.width(k.keys) + (k.side.map { SurfaceTokens.keySpacing + RightQuestion.width($0.text) } ?? 0)
}

@Suite struct RightQuestionTests {
  // MARK: model pod wcięciem

  @Test func kartaToTenSamModelTytulSamymImieniemEscPoWynikuBezSlowa() {
    let q = notchCard()
    let s = screen(q)
    #expect(s.name == "Nora")
    #expect(s.state == "Asks you a question")
    #expect(s.keys.text == "send|⌘⌫ decline|esc later|expires 8:42")
    // Ustawienia mają tę samą kartę z drogą `Multiplayer ›`; akcje linii są te same.
    #expect(q.panel.model.title == "Multiplayer › Nora")
    #expect(q.panel.model.keys.map(\.action) == q.panel.questionModel(notch: 360)!.keys.map(\.action))
    #expect(q.t.posts("inbox/\(qa)/seen").count == 1, "otwarcie karty woła seen raz")
    // Po wyniku `esc` bez słowa `back`.
    q.t.ok("POST inbox/\(qa)/decline", ["ok": true, "state": "declined"])
    q.t.ok("GET inbox/\(qa)", cardBody(state: "declined", decided: t0 + 60_000))
    q.panel.key(ev("\u{7F}", cmd: true))
    q.panel.tap(.enter)
    #expect(screen(q).state.hasPrefix("Declined"))
    #expect(screen(q).keys.text == "esc")
  }

  @Test func wysokoscZTokenowTrzywierszowePytanie222pt() {
    // To samo co ekran P04 w Ustawieniach: pytanie na 3 wiersze, dwie linie zakresu, puste pole.
    let q = notchCard(card: cardBody(quote: "Which endpoint do you use for refunds? The old one returns 410 since Monday. Is v2 safe?"))
    let s = screen(q)
    let quoteRows = s.rows.compactMap { if case let .signed("?", _, _, l, _, _) = $0 { return l.count } else { return nil } }.first
    #expect(quoteRows == 3)
    #expect(s.hintsHeight == 222, "z legendą klawiszy jak dotąd")
    #expect(s.height >= s.hintsHeight && s.height <= SurfaceTokens.maxHeight, "bez legendy: zdanie stanu i rząd przycisków")
  }

  // MARK: bez legendy klawiszy: przyciski ze słowami i zdania stanu

  /// Każda pozycja linii klawiszy ma przycisk ze słowem (bez znaków klawiszy), czas do wygaśnięcia stoi pełnym
  /// zdaniem, a przyciski zgody i wysyłki nie biorą fokusu klawiatury (ani Enter, ani spacja ich nie naciśnie).
  @Test func kazdaAkcjaMaPrzyciskZeSlowemZgodaBezFokusu() {
    for w in widths {
      let q = notchCard()
      let s = screen(q, w)
      #expect(s.buttons.map(\.title) == ["Send answer", "Decline", "Later"], "\(w) pt")
      #expect(s.buttons.map(\.key.action) == q.panel.questionModel(notch: w)!.keys.map(\.action))
      #expect(s.notes.map(\.text) == ["Expires in 8:42"])
      for b in s.buttons {
        #expect(!b.title.contains("⌘") && !b.title.contains("↵") && !b.title.contains("esc"), "\(b.title)")
      }
      #expect(s.buttons.filter { !$0.takesKeyboardFocus }.map(\.title) == ["Send answer", "Decline"])
      #expect(s.texts.compactMap { $0 }.contains("Which endpoint do you use for refunds? The old one returns 410 since Monday. Is v2 safe?")
              || s.texts.compactMap { $0 }.contains { $0.hasPrefix("Which") }, "zdanie w całości, zawija układ")
    }
    // Każda akcja zgody i wysyłki odpowiedzi: bez fokusu klawiatury (pada po wyjęciu którejkolwiek z listy).
    for a in [MPAction.sendAnswer, .sendAsShown, .armDecline, .sendDecline, .retry, .allowAgent, .allowChanges,
              .sendQuestion, .sendQuestionAsShown] {
      #expect(RightQuestion.takesKeyboardFocus(a) == false, "\(a)")
    }
    #expect(RightQuestion.takesKeyboardFocus(.later) && RightQuestion.takesKeyboardFocus(.copyAnswer))
  }

  /// Klik przycisku idzie tą samą trasą co klik w pozycję linii (`questionRun`): Send answer wysyła raz, Decline
  /// najpierw tylko otwiera krok powodu, drugi Decline odmawia z powodem.
  @Test func przyciskiIdaTrasaLiniiKlawiszy() {
    let q = notchCard()
    q.type("Use v2")
    q.t.ok("POST inbox/\(qa)/answer", ["ok": true, "state": "answered", "masked": 0])
    _ = q.panel.questionRun(screen(q).buttons.first { $0.title == "Send answer" }!.key)
    #expect(q.t.posts("inbox/\(qa)/answer").count == 1)
    let r = notchCard()
    _ = r.panel.questionRun(screen(r).buttons.first { $0.title == "Decline" }!.key)
    #expect(screen(r).state == "Declining" && r.t.posts("inbox/\(qa)/decline").isEmpty)
    #expect(screen(r).buttons.map(\.title) == ["Decline", "Back"])
    for ch in "busy" { r.panel.key(ev(String(ch))) }
    r.t.ok("POST inbox/\(qa)/decline", ["ok": true, "state": "declined"])
    r.t.ok("GET inbox/\(qa)", cardBody(state: "declined", decided: t0 + 60_000))
    _ = r.panel.questionRun(screen(r).buttons.first { $0.title == "Decline" }!.key)
    #expect(r.t.posts("inbox/\(qa)/decline").first?["reason"] as? String == "busy")
    #expect(screen(r).buttons.map(\.title) == ["Close"])
  }

  @Test func wierszeMieszczaSieWKolumnieKazdejSzerokosci() {
    let long = String(repeating: "refund ", count: 40)
    for w in widths {
      let q = notchCard(card: cardBody(quote: long, name: "Nora-from-the-billing-team-in-Lisbon",
                                       login: "nora@design-and-research-board-studio.example"))
      let cols = MultiplayerQuestionPane.columns(w)
      q.type(long)
      let s = screen(q, w)
      #expect(longest(s) <= cols, "\(w) pt: najdłuższy wiersz \(longest(s)) z \(cols)")
      #expect(keyWidth(s.keys) <= w - 28, "\(w) pt: linia klawiszy \(keyWidth(s.keys))")
      #expect(s.keys.side?.text.hasPrefix("expires") == true, "\(w) pt: odliczanie nie ustępuje")
      #expect(s.height <= SurfaceTokens.maxHeight, "\(w) pt: karta \(s.height) pt mieści się w powierzchni")
      #expect(s.keys.keys.contains { $0.action == .armDecline }, "\(w) pt: decline zawsze w linii")
      #expect(s.keys.keys.contains { $0.action == .sendAnswer && $0.word == "send" }, "\(w) pt: send ze słowem")
      // Cytat do 9 wierszy, dalej przewijanie; pole ostatnie 6 wierszy.
      #expect(s.rows.contains { if case let .signed("?", _, _, l, _, cap) = $0 { return l.count > cap && cap >= 3 } else { return false } })
      #expect(s.rows.contains { if case let .field(l, _, _) = $0 { return (3...6).contains(l.count) } else { return false } })
    }
    #expect(MultiplayerQuestionPane.columns(360) == 44)
    #expect(MultiplayerQuestionPane.columns(300) == 35)
  }

  @Test func ustepowanieLiniiKlawiszyPrzy300pt() {
    let q = notchCard()
    #expect(screen(q, 360).keys.text == "send|⌘⌫ decline|esc later|expires 8:42")
    #expect(screen(q, 300).keys.text == "send|⌘⌫ decline|esc|expires 8:42")
    // Zapis nieudany: najpierw ustępuje część zdania po ` · `; pełne zdanie zostaje w podpowiedzi.
    q.type("Use /v2/refunds")
    q.t.refuse("POST inbox/\(qa)/answer", 503, "not-saved")
    q.panel.tap(.cmdEnter)
    let s = screen(q, 300)
    #expect(s.keys.sentence == "not saved")
    #expect(s.keys.sentenceFull == "not saved · nothing was sent")
    #expect(s.keys.keys.map(\.action).contains(.retry))
    #expect(keyWidth(s.keys) <= 272)
  }

  @Test func imieCieteStanZostajeLoginLamanyPrzedTarczaCietyWSrodku() {
    let q = notchCard(card: cardBody(name: "Nora-from-the-billing-team-in-Lisbon", login: "nora@design-and-research-board-studio.example"),
                      inbox: [rowBody(qa), rowBody(qb, delivered: t0 + 1)])
    let s = screen(q, 300)
    #expect(s.state == "Asks you a question (1 of 2)")
    #expect(s.name == "Nora-fr…")
    #expect(s.rows.first == .shield("Verified by Tailscale"))
    #expect(s.rows.dropFirst().first == .text(["nora@design-and-r…rd-studio.example"], .tx2))
    // Przy 360 pt login mieści się czy nie: zawsze wiersz w kolumnie.
    #expect(longest(screen(q, 360)) <= 44)
  }

  @Test func poleRosnieDoSzesciuWierszy() {
    let q = notchCard()
    q.type(String(repeating: "We moved to v2 last week. ", count: 12))
    let s = screen(q)
    // Bez legendy klawiszy pod polem stoją zdanie stanu i rząd przycisków: pole oddaje im wiersz, nie mniej niż 3.
    #expect(s.rows.contains { if case let .field(l, _, _) = $0 { return (5...6).contains(l.count) } else { return false } })
    #expect(s.height <= SurfaceTokens.maxHeight)
  }

  @Test func bezFokusuPoleBezKursora() {
    let q = notchCard()
    #expect(screen(q, focused: true).rows.contains { if case .field(_, _, true) = $0 { return true } else { return false } })
    #expect(!screen(q, focused: false).rows.contains { if case .field(_, _, true) = $0 { return true } else { return false } })
    #expect(!screen(q, focused: false).focused)
  }

  // MARK: klawiatura drogą okna

  @Test func samEnterSpacjaIPowtorzenieNicNieWysylaja() {
    let q = notchCard()
    for ch in "Use v2" { q.panel.key(ev(String(ch))) }
    #expect(q.field == "Use v2", "spacja w polu jest znakiem")
    q.panel.key(ev("\r"))
    q.panel.key(ev("\u{3}"))
    q.panel.key(ev(" "))
    q.panel.key(ev("\r", cmd: true, rep: true))
    #expect(q.t.posts("inbox/\(qa)/answer").isEmpty, "Enter, Enter z klawiatury numerycznej, spacja i powtórzenie ⌘↵ nic nie wysyłają")
    q.t.ok("POST inbox/\(qa)/answer", ["ok": true, "state": "answered", "masked": 0])
    q.t.ok("GET inbox/\(qa)", cardBody(state: "answered", answer: "Use v2 ", decided: t0 + 7 * 60_000))
    q.panel.tap(.cmdEnter)
    q.panel.key(ev("\r", cmd: true, rep: true))
    let sent = q.t.posts("inbox/\(qa)/answer")
    #expect(sent.count == 1, "⌘↵ wysyła raz, powtórzenie przytrzymanego ⌘↵ nie wysyła drugi raz")
    #expect(sent.first?["contentHash"] as? String == hash)
    #expect(screen(q).state == "Answered at 8:07")
    #expect(screen(q).keys.text == "⌘C copy answer|esc")
  }

  /// Karta pod wcięciem i ekran pytania w Ustawieniach mówią tymi samymi słowami stanu, tarczy i zdań pod cytatem
  /// (jedno źródło: `MultiplayerSettingsClassic.screen*`).
  @Test func kartaMowiTymiSamymiSlowamiCoUstawienia() {
    let q = notchCard()
    let page = MultiplayerSettingsClassic.page(q.panel.model)
    #expect(screen(q).state == MultiplayerSettingsClassic.screenState(page.state))
    let shield = q.panel.questionModel(notch: 360)!.lines.first
    #expect(shield == MultiplayerSettingsClassic.screenLine(q.panel.model.lines.first!), "\(String(describing: shield))")
    q.type("Use v2")
    q.t.ok("POST inbox/\(qa)/answer", ["ok": true, "state": "answered", "masked": 0])
    q.t.ok("GET inbox/\(qa)", cardBody(state: "answered", answer: "Use v2", decided: t0 + 7 * 60_000))
    q.panel.tap(.cmdEnter)
    let notch = q.panel.questionModel(notch: 360)!
    #expect(notch.state == MultiplayerSettingsClassic.screenState(q.panel.model.state))
    let said = notch.lines.compactMap { if case let .text(t, .dim) = $0 { return t } else { return nil } }
    #expect(said == ["Saved. Nora’s Mac collects it from here."], "\(said)")
    for w in said + [notch.state] { #expect(!w.contains(" · ") && w.first?.isUppercase == true, "\(w)") }
  }

  @Test func klikSendIDeclineIdaTaSamaTrasa() {
    let q = notchCard()
    q.type("Use v2")
    q.t.ok("POST inbox/\(qa)/answer", ["ok": true, "state": "answered", "masked": 0])
    q.panel.perform(screen(q).keys.keys.first { $0.word == "send" }!.action)
    #expect(q.t.posts("inbox/\(qa)/answer").count == 1)
    let r = notchCard()
    r.panel.perform(screen(r).keys.keys.first { $0.word == "decline" }!.action)
    #expect(screen(r).state == "Declining")
    #expect(r.t.posts("inbox/\(qa)/decline").isEmpty, "pierwszy gest tylko otwiera krok powodu")
    for ch in "busy" { r.panel.key(ev(String(ch))) }
    r.t.ok("POST inbox/\(qa)/decline", ["ok": true, "state": "declined"])
    r.panel.perform(screen(r).keys.keys.first { $0.word == "decline" }!.action)
    #expect(r.t.posts("inbox/\(qa)/decline").first?["reason"] as? String == "busy")
  }

  @Test func declineWLiniiKazdegoOtwartegoStanu() {
    let q = notchCard()
    for w in widths { #expect(screen(q, w).keys.keys.contains { $0.word == "decline" }, "czeka, \(w) pt") }
    q.panel.key(ev("\u{7F}", cmd: true))
    for w in widths { #expect(screen(q, w).keys.keys.contains { $0.word == "decline" }, "powód, \(w) pt") }
    q.panel.key(ev("\u{1B}"))
    q.type("my code 1234")
    q.t.refuse("POST inbox/\(qa)/answer", 409, "reconfirm-required",
               body: ["masked": ["text": "my code [redacted:number]", "hits": 1], "confirm": String(repeating: "K", count: 43)])
    q.panel.tap(.cmdEnter)
    for w in widths { #expect(screen(q, w).keys.keys.contains { $0.word == "decline" }, "maska, \(w) pt") }
  }

  @Test func escOdkladaPytanieZostajeOtwarteNicNieWychodzi() {
    let q = notchCard()
    q.type("draft")
    q.panel.key(ev("\u{1B}"))
    #expect(q.panel.openQuestionId == nil, "karta się zamyka")
    #expect(!q.panel.questionCardStands)
    #expect(q.t.posts("inbox/\(qa)/answer").isEmpty && q.t.posts("inbox/\(qa)/decline").isEmpty, "pytanie czeka w usłudze")
  }

  @Test func przyWylaczonymPrzyjmowaniuKartaNieStoiINicNieCzyta() {
    let q = notchCard(accept: false)
    #expect(q.panel.openQuestionId == nil)
    #expect(!q.panel.questionCardStands)
    #expect(q.panel.questionModel(notch: 360) == nil)
    #expect(q.t.gets("inbox/\(qa)") == 0, "karta od osoby nie jest czytana")
    #expect(q.t.posts("inbox/\(qa)/seen").isEmpty)
  }

  @Test func otwarciePrzedOdczytemStatusuCzekaNaStatus() {
    let q = QuestionHarness()
    q.t.ok("GET inbox/\(qa)", cardBody())
    q.h.hello()
    q.panel.opened()
    q.panel.perform(.turnOn)
    q.panel.closed()
    q.t.held = ["GET status"]
    q.panel.opened(refresh: false)
    q.panel.openQuestion(qa)
    #expect(q.panel.questionCardStands && q.panel.openQuestionId == nil)
    #expect(q.t.gets("inbox/\(qa)") == 0)
    q.t.release()
    #expect(q.panel.questionCardStands && q.panel.openQuestionId == qa)
  }

  /// Karta czeka na pierwszy odczyt statusu (wstrzymany albo odrzucony 404 / brak odpowiedzi), okno ma fokus: gesty
  /// ekranu pytania nie mogą sięgnąć klawiszy sekcji Multiplayera (`reset key`, `turn off`) w tym samym panelu.
  @Test(arguments: ["held", "404", "failed"])
  func czekajacaKartaNieSiegaKlawiszySekcji(_ how: String) {
    let q = QuestionHarness()
    q.t.ok("GET inbox/\(qa)", cardBody())
    q.h.hello()
    q.panel.opened()
    q.panel.perform(.turnOn)
    q.panel.closed()
    switch how {
    case "held": q.t.held = ["GET status"]
    case "404": q.t.refuse("GET status", 404, "not found")
    default: q.t.replies["GET status"] = (.failed, nil)
    }
    q.panel.opened(refresh: false)
    q.panel.openQuestion(qa)
    #expect(q.panel.questionCardStands && q.panel.openQuestionId == nil, "\(how): karta czeka")
    let vault = q.h.c.vaultState, generated = q.h.generated, frames = q.h.sink.lines.count
    let posts = q.t.calls.filter { $0.method == "POST" }.count
    // ⌘⌫ (decline), ⌘↵ (send), sama spacja, ↵ i ⌘R: wzięte bez skutku.
    for e in [ev("\u{7F}", cmd: true), ev("\r", cmd: true), ev(" "), ev("\r"), ev("r", cmd: true), ev("\u{7F}", cmd: true),
              ev("\r", cmd: true)] {
      #expect(q.panel.questionKey(e) == .taken, "\(how): \(e)")
    }
    #expect(!q.panel.input.resetArmed, "\(how): reset key nie jest uzbrojony")
    #expect(q.h.c.vaultState == vault && q.h.generated == generated, "\(how): klucz Maca bez zmian")
    #expect(q.h.sink.lines.count == frames, "\(how): żadnej ramki do usługi (ani reset, ani turn off)")
    #expect(!q.panel.input.awaitingOff && !q.panel.input.disablePending, "\(how): Multiplayer nie jest wyłączany")
    #expect(q.t.calls.filter { $0.method == "POST" }.count == posts, "\(how): nic nie wychodzi")
    // Karta czekająca: `…` z samym `esc`, nic od osoby.
    let s = screen(q)
    #expect(s.name == "…" && s.state == "…" && s.keys.text == "esc", "\(how): \(s.keys.text)")
    // Klik w pozycję karty: bez pytania żadna akcja; `esc` zamyka.
    #expect(q.panel.questionRun(MPKey(.cmdDelete, "⌘⌫", "decline", .armDecline, keeps: true)) == .taken)
    #expect(q.panel.questionRun(MPKey.click("send", .sendAnswer)) == .taken)
    // Akcje sekcji nigdy nie idą z karty (karta ich nie ma; klik z nimi nic nie robi).
    for k in [MPKey(.space, "space", "turn off", .turnOff), MPKey(.cmdDelete, "⌘⌫", "reset key…", .armReset, keeps: true)] {
      #expect(q.panel.questionRun(k) == .taken)
    }
    #expect(!q.panel.input.resetArmed && q.h.sink.lines.count == frames && q.h.c.vaultState == vault)
    #expect(!q.panel.input.awaitingOff, "\(how): klik nie wyłącza Multiplayera")
    #expect(q.panel.questionRun(MPKey(.esc, "esc", "", .later)) == .close)
    // Skrót systemu przechodzi dalej, `esc` zamyka kartę.
    #expect(q.panel.questionKey(ev("w", cmd: true)) == .ignored)
    #expect(q.panel.questionKey(ev("\u{1B}")) == .close)
    // Po świeżym odczycie statusu ta sama trasa sięga ekranu pytania: ⌘⌫ otwiera krok powodu, nic nie wysyła.
    q.t.ok("GET status", statusBody())
    if how == "held" { q.t.release() } else { q.panel.poll() }
    #expect(q.panel.openQuestionId == qa, "\(how): pytanie stoi po statusie")
    #expect(q.panel.questionKey(ev("\u{7F}", cmd: true)) == .taken)
    #expect(screen(q).state == "Declining")
    #expect(q.t.posts("inbox/\(qa)/decline").isEmpty)
  }

  /// Klik w kartę sprzed zmiany stanu (np. `send` po przejściu do kroku powodu) nie robi akcji, której linia już nie ma.
  @Test func klikTylkoWAkcjeZBiezacejLinii() {
    let q = notchCard()
    q.t.ok("POST inbox/\(qa)/answer", ["ok": true, "state": "answered", "masked": 0])
    q.type("Use v2")
    #expect(q.panel.questionKey(ev("\u{7F}", cmd: true)) == .taken)
    #expect(screen(q).state == "Declining")
    #expect(q.panel.questionRun(MPKey.click("send", .sendAnswer)) == .taken)
    #expect(q.t.posts("inbox/\(qa)/answer").isEmpty, "send z poprzedniej linii nic nie wysyła")
    // Akcja sekcji przy stojącym pytaniu też nie: tylko to, co stoi w linii klawiszy pytania.
    let vault = q.h.c.vaultState, frames = q.h.sink.lines.count
    #expect(q.panel.questionRun(MPKey(.space, "space", "turn off", .turnOff)) == .taken)
    #expect(q.h.c.vaultState == vault && q.h.sink.lines.count == frames && !q.panel.input.awaitingOff)
    #expect(screen(q).state == "Declining", "pytanie stoi dalej")
    // `esc` z karty idzie drogą klawisza: wraca z kroku powodu, pytanie stoi.
    #expect(q.panel.questionRun(MPKey(.esc, "esc", "back", .back)) == .taken)
    #expect(screen(q).state == "Asks you a question")
    #expect(q.panel.questionRun(MPKey.click("send", .sendAnswer)) == .taken)
    #expect(q.t.posts("inbox/\(qa)/answer").count == 1, "send z bieżącej linii wysyła raz")
  }

  // MARK: zdarzenie okna i co stoi po prawej

  @Test func zdarzenieOknaNaZdarzeniePanelu() {
    #expect(MPKeyEvent.window(ignoring: "\r", characters: "\r", command: true, shift: false, isRepeat: false)?.key == .enter)
    #expect(MPKeyEvent.window(ignoring: "\u{7F}", characters: "\u{7F}", command: true, shift: false, isRepeat: false)?.key == .delete)
    #expect(MPKeyEvent.window(ignoring: "\u{1B}", characters: "\u{1B}", command: false, shift: false, isRepeat: false)?.key == .escape)
    #expect(MPKeyEvent.window(ignoring: " ", characters: " ", command: false, shift: false, isRepeat: true)?.isRepeat == true)
    #expect(MPKeyEvent.window(ignoring: "v", characters: "v", command: true, shift: false, isRepeat: false).map {
      MPKeyRoute.of($0, textField: true) } == .paste)
    #expect(MPKeyEvent.window(ignoring: "", characters: "", command: false, shift: false, isRepeat: false) == nil)
  }

  @Test func kartaPytaniaWygrywaIBezNiejNicSieNieZmienia() {
    let list = RightSurface()
    #expect(RightContent.pick(list: list, live: nil, control: true, question: true) == .question)
    #expect(RightContent.pick(list: list, live: nil, control: true) == .control)
    #expect(RightContent.pick(list: list, live: nil) == .none)
  }

  @Test func zawijanieNaSlowach() {
    #expect(RightQuestion.wrap("ab cd ef", cols: 5) == ["ab cd", "ef"])
    #expect(RightQuestion.wrap("abcdefgh", cols: 3) == ["abc", "def", "gh"])
    #expect(RightQuestion.wrap("a\n\nb", cols: 5) == ["a", "", "b"])
    #expect(MultiplayerQuestionPane.middleCut("abcdefghij", to: 5) == "ab…ij")
  }
}

// MARK: - karta wiadomości (pytanie od osoby jako rozmowa; WP-SUPERAGENT-CC §16: bez szkicu agenta)

private let replyScope = ["You reply yourself.", "The reply leaves only when you send it."]
private let replyText = "Three threads are open: the Save fix, the changelog section, the test list."

private func messageCard(quote: String = "what are you working on right now?") -> [String: Any] {
  var c = cardBody(quote: quote)
  var inner = c["card"] as! [String: Any]
  inner["scope"] = replyScope
  c["card"] = inner
  return c
}

private func posts(_ q: QuestionHarness, _ path: String) -> [[String: Any]] {
  q.t.calls.filter { $0.method == "POST" && $0.path == path }.map(\.body)
}

private func message(_ q: QuestionHarness, _ w: CGFloat = 360) -> RightMessageScreen { q.panel.messageScreen(width: w)! }

@Suite struct RightMessageTests {
  @Test func wiadomoscBezStalychZdanINizszaNizDawnaKarta() {
    let q = notchCard(card: messageCard())
    for w in widths {
      let s = message(q, w)
      #expect(s.name == "Nora" && s.shield && !s.shieldOpen && s.corner == "9 min")
      #expect(s.bubbles.map(\.text) == ["what are you working on right now?"])
      #expect(s.field?.placeholder == "Write a reply…")
      #expect(s.buttons.map(\.title) == ["Decline", "Later"], "bez „Draft with agent” (§16)")
      #expect(s.notes.isEmpty && s.identity.isEmpty, "no fixed sentences, identity only under the shield")
      #expect(s.height < 245 && s.height <= SurfaceTokens.maxHeight, "\(w): \(s.height)")
    }
    #expect(!q.t.calls.contains { $0.path.contains("/draft") }, "the card never starts a draft")
  }

  @Test func tarczaPokazujeTozsamoscIZakresZUslugi() {
    let q = notchCard(card: messageCard())
    #expect(q.panel.messageRun(.shield) == .taken)
    let s = message(q)
    #expect(s.shieldOpen)
    #expect(s.identity.map(\.value) == ["Verified by Tailscale", "nora@example.test", "maple · river · 47"] + replyScope)
    _ = q.panel.messageRun(.shield)
    #expect(message(q).identity.isEmpty)
  }

  @Test func czasWRoguIKolejka() {
    let q = notchCard(card: messageCard(), inbox: [rowBody(qa), rowBody(qb, delivered: t0 + 1)])
    q.clock = t0 + 420_000
    q.panel.tick()
    let s = message(q)
    #expect(s.corner == "1:42" && s.cornerTone == .amber && s.queue == "1 of 2")
  }

  /// Odpowiada człowiek: wpisany tekst wychodzi strzałką pola tą samą trasą co ekran w Ustawieniach; nic nie idzie
  /// do `inbox/{id}/draft*`.
  @Test func odpowiedzCzlowiekaIstniejacaDroga() {
    let q = notchCard(card: messageCard())
    q.type(replyText)
    #expect(posts(q, "inbox/\(qa)/answer").isEmpty, "pisanie nic nie wysyła")
    q.t.ok("POST inbox/\(qa)/answer", ["ok": true, "state": "answered", "masked": 0])
    _ = q.panel.messageRun(.sendReply)
    #expect(posts(q, "inbox/\(qa)/answer").map { $0["text"] as? String } == [replyText])
    #expect(posts(q, "inbox/\(qa)/answer").first?["contentHash"] as? String == hash)
    #expect(!q.t.calls.contains { $0.path.contains("/draft") })
  }

  @Test func maskaWysylaTekstPoDrugiejZgodzie() {
    let q = notchCard(card: messageCard())
    q.type(replyText)
    q.t.refuse("POST inbox/\(qa)/answer", 409, "reconfirm-required",
               body: ["masked": ["text": "Key is [redacted:token]", "hits": 1], "confirm": "c1"])
    _ = q.panel.messageRun(.sendReply)
    let s = message(q)
    #expect(s.buttons.map(\.title) == ["Send as shown", "Edit"] && s.notes.contains("Nothing was sent yet. Only this text leaves."))
    q.clock += 1_500
    q.t.ok("POST inbox/\(qa)/answer", ["ok": true, "state": "answered", "masked": 1])
    _ = q.panel.messageRun(.sendAsShown)
    let sent = posts(q, "inbox/\(qa)/answer")
    #expect(sent.count == 2 && sent[1]["text"] as? String == replyText && sent[1]["confirm"] as? String == "c1")
  }

  @Test func wyslaneSentIDelivered() {
    for (read, want) in [(nil as Double?, "Sent ✓"), (t0 + 1, "Delivered ✓✓")] {
      var c = cardBody(state: "answered", answer: replyText, decided: t0 + 60_000)
      var inner = c["card"] as! [String: Any]
      inner["answerReadAt"] = read ?? NSNull()
      c["card"] = inner
      let q = notchCard(card: c)
      let s = message(q)
      #expect(s.notes == [want] && s.bubbles.last?.style == .outgoing && s.buttons.map(\.title) == ["Copy", "Done"])
    }
  }

  @Test func przyciskiBezFokusuIBezEnteraISpacji() {
    for a in [RightMessageAction.decline, .sendReply, .sendAsShown, .sendDecline, .retry] {
      #expect(!RightQuestion.takesKeyboardFocus(message: a), "\(a)")
    }
    let q = notchCard(card: messageCard())
    for e in [ev("\r"), ev(" "), ev(" ", rep: true)] { _ = q.panel.questionKey(e) }
    #expect(!q.t.calls.contains { $0.method == "POST" && $0.path != "inbox/\(qa)/seen" }, "Enter and space press nothing")
    for s in [message(q, 360), message(q, 300)] {
      #expect(s.buttons.allSatisfy { !$0.takesKeyboardFocus || [.later, .done, .copy, .back, .edit].contains($0.action) })
    }
  }

  @Test func dlugaWiadomoscIDlugaOdpowiedzMieszczaSieW320() {
    let q = notchCard(card: messageCard(quote: String(repeating: "Which part of the release checklist is still open? ", count: 12)))
    q.type(String(repeating: replyText + " ", count: 12))
    _ = q.panel.messageRun(.shield)
    for w in widths {
      let s = message(q, w)
      #expect(s.height <= SurfaceTokens.maxHeight, "\(w): \(s.height)")
      #expect(s.bubbles.contains { $0.scrolls })
    }
  }

  @Test func klikSprzedZmianyStanuNicNieRobi() {
    let q = notchCard(card: messageCard())
    _ = q.panel.messageRun(.sendAsShown)
    _ = q.panel.messageRun(.sendDecline)
    _ = q.panel.messageRun(.sendReply)
    #expect(!q.t.calls.contains { $0.method == "POST" && $0.path != "inbox/\(qa)/seen" })
  }
}

// MARK: - §19 (2.10.4): „Ask my agent” na karcie wiadomości od osoby

private func agentMessage(_ q: QuestionHarness, _ w: CGFloat = 360, focused: Bool = false,
                          line: PeopleAskMyAgentLine? = nil) -> RightMessageScreen {
  q.panel.messageScreen(width: w, focused: focused, askAgent: true, agentLine: line)!
}

private func kindCard(_ kind: String) -> [String: Any] {
  var c = messageCard()
  var inner = c["card"] as! [String: Any]
  inner["kind"] = kind
  c["card"] = inner
  return c
}

@Suite struct RightMessageAskAgentTests {
  @Test func przyciskTylkoNaKarcieWiadomosciOdOsobyObokDeclineLater() {
    let q = notchCard(card: messageCard())
    for w in widths {
      let s = agentMessage(q, w)
      #expect(s.buttons.map(\.title) == ["Decline", "Later", "Ask my agent"], "\(w)")
      let b = s.buttons.last!
      #expect(b.action == .askAgent && b.role == .quiet && !b.takesKeyboardFocus)
      #expect(s.height <= SurfaceTokens.maxHeight)
      // Mieści się w jednym rzędzie z Decline · Later przy każdej szerokości karty.
      #expect(s.parts.contains { if case let .buttons(rows, _) = $0 { return rows.count == 1 } else { return false } }, "\(w)")
    }
    // Bez trasy sesji (wołający nie podał askAgent) przycisku nie ma: karta jak w 2.10.3.
    #expect(message(q).buttons.map(\.title) == ["Decline", "Later"])
    // Inny rodzaj (np. własny Mac, przegląd załącznika) nie ma przycisku.
    for kind in ["own-prompt", "review-attachment"] {
      #expect(agentMessage(notchCard(card: kindCard(kind))).buttons.map(\.title) == ["Decline", "Later"], "\(kind)")
    }
  }

  @Test func przyciskZnikaPoWynikuIWKrokuOdmowy() {
    let done = notchCard(card: cardBody(state: "answered", answer: replyText, decided: t0 + 60_000))
    #expect(!agentMessage(done).buttons.contains { $0.action == .askAgent })
    #expect(done.panel.messageAgentTarget == nil)
    let q = notchCard(card: messageCard())
    _ = q.panel.messageRun(.decline)
    #expect(!agentMessage(q).buttons.contains { $0.action == .askAgent })
    #expect(q.panel.messageAgentTarget == nil)
  }

  @Test func przyRetryPrzyciskiZawijajaSieWKarcie300() {
    let q = notchCard(card: messageCard())
    q.type(replyText)
    q.t.refuse("POST inbox/\(qa)/answer", 503, "not-saved")
    _ = q.panel.messageRun(.sendReply)
    for w in widths {
      let s = agentMessage(q, w)
      #expect(s.buttons.map(\.action) == [.retry, .decline, .later, .askAgent], "\(w)")
      #expect(s.height <= SurfaceTokens.maxHeight, "\(w): \(s.height)")
    }
    // Przy 300 pt cztery przyciski nie mieszczą się w jednym rzędzie: reszta stoi niżej (reguła `messageRows`).
    #expect(agentMessage(q, 300).parts.contains { if case let .buttons(rows, _) = $0 { return rows.count == 2 } else { return false } })
  }

  @Test func klikIdzieTylkoKursoremIPanelGoNieWykonuje() {
    #expect(!RightQuestion.takesKeyboardFocus(message: .askAgent) && !RightQuestion.takesKeyboardFocus(message: .openAgent))
    let q = notchCard(card: messageCard())
    q.type("what should I say?")
    let t = q.panel.messageAgentTarget
    #expect(t?.inboxId == qa && t?.peerId == nora && t?.text == "what should I say?")
    let before = q.t.calls.count
    #expect(q.panel.messageRun(.askAgent) == .taken && q.panel.messageRun(.openAgent) == .taken)
    // Spacja i powtórzenie nie naciskają „Ask my agent” (pole pisze, nic nie idzie do sesji ani do osoby).
    for e in [ev(" "), ev(" ", rep: true)] { _ = q.panel.questionKey(e) }
    #expect(!q.t.calls.dropFirst(before).contains { $0.method == "POST" })
  }

  @Test func zdanieWynikuPodPrzyciskamiIPoleCzysciSieDopieroPoPrzyjeciu() {
    let q = notchCard(card: messageCard())
    q.type("draft a reply")
    let sent = PeopleAskMyAgentLine.after(.init(result: "sent"), peerId: nora, inboxId: qa, now: t0)
    let s = agentMessage(q, line: sent)
    guard case let .agentLine(text, _, open, _)? = s.parts.last else { Issue.record("no agent line: \(s.parts)"); return }
    #expect(text == "Sent to your Superagent" && open)
    #expect(s.notes.contains("Sent to your Superagent"))
    // Pole dalej ma tekst, dopóki wołający (po przyjęciu przez sesję) go nie wyczyści; karta stoi.
    #expect(agentMessage(q).field?.text == "draft a reply")
    q.panel.clearMessageAnswer("mpt_other")
    #expect(agentMessage(q).field?.text == "draft a reply", "tylko ta karta")
    q.panel.clearMessageAnswer(qa)
    #expect(agentMessage(q).field?.text == "" && q.panel.questionCardStands)
    let draft = PeopleAskMyAgentLine.after(.init(error: "needs-you", reason: "draft"), peerId: nora, inboxId: qa, now: t0)
    guard case let .agentLine(dt, _, dopen, _)? = agentMessage(q, line: draft).parts.last else { Issue.record("no line"); return }
    #expect(dt == SuperagentSessionCopy.draftWaiting && dopen)
  }

  @Test func kursorTylkoGdyPisanieTrafiaDoPola() {
    let q = notchCard(card: messageCard())
    #expect(agentMessage(q, focused: true).caret)
    #expect(!agentMessage(q, focused: false).caret, "okno karty bez klawiatury: bez kursora")
    _ = q.panel.messageRun(.decline)
    #expect(agentMessage(q, focused: true).caret, "pole powodu też pisze")
    let done = notchCard(card: cardBody(state: "answered", answer: replyText, decided: t0 + 60_000))
    #expect(!agentMessage(done, focused: true).caret, "po wyniku nie ma pola")
  }
}
