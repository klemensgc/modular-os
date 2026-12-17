// PoleOdpowiedziTests: pole własnej odpowiedzi „Type your own answer…” w karcie pytania pod wcięciem (decyzja 1,
// 2.13.0, WP-NOTCH-DOPASOWANIE §3). Kiedy pole jest, szkic części (także pytania jednoczęściowego) z tekstem z pola,
// zapis bez przejścia dalej, „Next”/„Send” tylko kliknięciem, ostatnia czynność wygrywa (kafel kontra tekst), tekst nie
// przechodzi na inne pytanie, trasa klawiszy w trakcie pisania (żaden klawisz nie daje akcji), klik obok pola,
// klawiatura panelu (`WidgetKeyboardNeed`) i wysokość karty z polem. Czysta logika MOCore, bez okien.
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private let ekranik = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent()

/// Migawka z pytaniem prawdziwego Claude Code (`api-pytanie-prawdziwe.json` → `twoWaiting`); `jedno` = ta sama decyzja
/// jako pytanie jednoczęściowe (bez `parts`, `steps` 1).
private func model(jedno: Bool) throws -> WidgetModel {
  let plik = try Data(contentsOf: ekranik.appendingPathComponent("Tests/MOCoreTests/Fixtures/api-pytanie-prawdziwe.json"))
  let wszystko = try #require(try JSONSerialization.jsonObject(with: plik) as? [String: Any])
  var s = try #require(wszystko["twoWaiting"] as? [String: Any])
  if jedno {
    var agents = try #require(s["agents"] as? [[String: Any]])
    var q = try #require(agents[0]["question"] as? [String: Any])
    q["steps"] = 1
    q["parts"] = nil
    agents[0]["question"] = q
    s["agents"] = agents
  }
  return WidgetModel(snapshot: try AgentsSnapshot.decode(try JSONSerialization.data(withJSONObject: s)))
}

private func karta(_ m: WidgetModel, _ id: String, _ i: WidgetInteraction = WidgetInteraction()) -> WidgetOpenLine? {
  var i = i
  i.mode = .open(id)
  return WidgetLines.body(model: m, interaction: i, link: .up, follow: nil, r3: WidgetR3Context(), keepOpen: false).open
}

private func pytanie(_ o: WidgetOpenLine?) -> WidgetAgentQuestion? {
  guard case let .question(q)? = o?.content else { return nil }
  return q
}

private func trzy() throws -> WidgetAgentQuestion {
  let czesci: [[String: Any]] = [
    ["text": "Which runner?", "options": [["label": "Jest"], ["label": "Vitest"]], "multi": false],
    ["text": "Ship to?", "options": [["label": "Beta"], ["label": "Stable"]], "multi": true],
    ["text": "Anything else?", "options": [["label": "No"]], "multi": false],
  ]
  let o: [String: Any] = ["requestId": "11111111-2222-4333-8444-555555555555", "text": "Which runner?",
                          "options": [["label": "Jest"], ["label": "Vitest"]], "multi": false, "steps": 3, "parts": czesci]
  return try #require(AgentsSnapshot.decodeQuestion(JSONFields(["question": o], path: "")))
}

private func jedno(requestId: String? = "r-1", multi: Bool = false) -> WidgetAgentQuestion {
  WidgetAgentQuestion(text: "Deploy now?", options: [.init(label: "Yes"), .init(label: "No")], multi: multi,
                      requestId: requestId)
}

@Suite("Pole własnej odpowiedzi w karcie")
struct PoleOdpowiedziTests {
  // MARK: kiedy pole jest

  @Test func bezRequestIdBrakPola() throws {
    #expect(jedno().fieldShown && jedno().draftable)
    #expect(!jedno(requestId: nil).fieldShown && !jedno(requestId: nil).draftable)
    #expect(WidgetQuestionDraft(question: jedno(requestId: nil)) == nil)
    // Pytanie oddane terminalowi, bez opcji, z kilkoma pytaniami ze starej usługi: bez pola.
    var t = jedno(); t.terminal = true
    #expect(!t.fieldShown)
    #expect(!WidgetAgentQuestion(text: "Free?", requestId: "r").fieldShown)
    var stare = jedno(); stare.steps = 2
    #expect(!stare.fieldShown && stare.inTerminal)
    // Każda część pytania wieloczęściowego ma pole.
    let q = try trzy()
    var d = try #require(WidgetQuestionDraft(question: q))
    for at in 0..<3 {
      #expect(d.shown(q).fieldShown, "część \(at)")
      _ = d.answer(.option(0), at: at, send: false)
    }
    #expect(WidgetAnswerField.placeholder == "Type your own answer…")
  }

  @Test func tekstJednoczesciowyZapisujeINieWysyla() throws {
    let q = jedno()
    // Koniec pisania: tekst w szkicu bez wysyłki.
    guard case let .keep(d) = WidgetQuestionDraft.hold(q, draft: nil, requestId: "r-1", at: 0, text: "  ship it  ") else {
      Issue.record("zapis tekstu"); return
    }
    let karta = d.shown(q)
    #expect(karta.stepAnswer == .text("ship it") && karta.draftComplete && karta.step == 0)
    #expect(WidgetQuestionDraft.sendsParts(karta), "karta pokazuje „Send”")
    var zPolem = karta
    zPolem.fieldText = "ship it"
    #expect(WidgetQuestionDraft.textButton(zPolem) == "Send")
    // Wysyła wyłącznie klik „Send”: komplet z jednym tekstem (kontroler wysyła go jako `text`, nie `answers`).
    #expect(WidgetQuestionDraft.submit(q, draft: d, requestId: "r-1", at: 0) == .send(d, [.text("ship it")]))
    let klik = WidgetQuestionDraft.step(q, draft: d, requestId: "r-1", at: 0, send: true) { _ in .words("ship it") }
    #expect(klik == .send(d, [.text("ship it")]))
    let body = try #require(try JSONSerialization.jsonObject(with: WidgetCommands.answerBody(agentId: "c:a", text: "ship it",
                                                                                             requestId: "r-1")) as? [String: Any])
    #expect(body["text"] as? String == "ship it" && body["requestId"] as? String == "r-1" && body["answers"] == nil)
    // Pusty tekst bez szkicu: nic do zapisania; inna decyzja: nic.
    #expect(WidgetQuestionDraft.hold(q, draft: nil, requestId: "r-1", at: 0, text: "   ") == .invalid)
    #expect(WidgetQuestionDraft.hold(q, draft: nil, requestId: "r-2", at: 0, text: "x") == .stale)
    // Pusty tekst przy szkicu z tekstem: tekst znika, nic nie idzie.
    guard case let .keep(pusty) = WidgetQuestionDraft.hold(q, draft: d, requestId: "r-1", at: 0, text: "") else {
      Issue.record("pusty tekst"); return
    }
    #expect(pusty.shown(q).stepAnswer == nil && !WidgetQuestionDraft.sendsParts(pusty.shown(q)))
  }

  @Test func kartaJednoczesciowaZTekstemZBufora() throws {
    let m = try model(jedno: true)
    let id = try #require(m.mine?.visible.first)
    let raw = try #require(m.rows[id]?.question)
    #expect(!raw.multiPart && raw.fieldShown)
    let rid = try #require(raw.requestId)
    let pusta = try #require(karta(m, id))
    let q0 = try #require(pytanie(pusta))
    #expect(q0.fieldText == nil && !q0.fieldEditing && pusta.card.field == R2CardLayout.field)
    #expect(WidgetQuestionDraft.textButton(q0) == nil)
    // Klik w pole i pisanie: tekst w buforze części, „Send” w stopce, nic w szkicu.
    var i = WidgetInteraction()
    i.answerField.begin(agentId: id, requestId: rid, step: 0)
    i.answerField.type("pnpm, but pin the version", agentId: id)
    let pisze = try #require(karta(m, id, i))
    let q1 = try #require(pytanie(pisze))
    #expect(q1.fieldEditing && q1.fieldText == "pnpm, but pin the version" && i.drafts.isEmpty)
    #expect(WidgetQuestionDraft.textButton(q1) == "Send" && pisze.card.footer)
    // Pisanie nie zmienia tożsamości karty (nie uzbraja jej od nowa).
    #expect(WidgetOpenCard.identity(pisze) == WidgetOpenCard.identity(pusta))
    // Inny wiersz nie pisze w cudzej karcie.
    var obcy = i
    obcy.answerField.type("x", agentId: "inny")
    #expect(obcy.answerField.text(requestId: rid, step: 0) == "pnpm, but pin the version")
  }

  // MARK: klawisze

  @Test func enterIKlawiszeWPoluNieDajaAkcji() throws {
    let m = try model(jedno: true)
    let id = try #require(m.mine?.visible.first)
    let rid = try #require(m.rows[id]?.question?.requestId)
    let open = try #require(karta(m, id))
    var f = WidgetAnswerField()
    // Bez pisania zwykła trasa karty (Enter = pierwsza opcja pytania jednoczęściowego).
    #expect(f.route("↵", open: open) == .option(0))
    f.begin(agentId: id, requestId: rid, step: 0)
    for k in ["↵", "1", "2", "9", " ", "space", "esc", "⌘⌫", "⌘D", "send 1", "open terminal"] {
      #expect(f.route(k, open: open, picked: 1) == .none, "\(k)")
    }
    // ⌘↵ nie ma nawet nazwy klawisza karty; Enter numeryczny też nic.
    #expect(WidgetOpenCard.keyName(keyCode: 36, command: true) == nil)
    #expect(f.route(WidgetOpenCard.keyName(keyCode: 76, command: false) ?? "", open: open) == .none)
    // Kończą pisanie: Esc, klik obok, utrata klawiatury, zmiana karty, zwinięcie, „+”, wysyłka, „Back”.
    #expect(WidgetAnswerField.ends(on: .key("esc")))
    for k in ["↵", "1", " ", "a"] { #expect(!WidgetAnswerField.ends(on: .key(k)), "\(k)") }
    #expect(!WidgetAnswerField.ends(on: .click(inField: true)) && WidgetAnswerField.ends(on: .click(inField: false)))
    for e: WidgetAnswerField.Event in [.resignKey, .cardChanged, .cardClosed, .collapsed, .plusOpened, .sent, .back] {
      #expect(WidgetAnswerField.ends(on: e))
    }
  }

  @Test func klikObokKonczyTylkoTrwajacePisanie() {
    var f = WidgetAnswerField()
    // Klik, który otwiera pole: przy wciśnięciu nie było pisania — nie zamyka.
    f.pointerDown(inText: false)
    f.begin(agentId: "a", requestId: "r", step: 0)
    let otwarcie = f.pointerUpEnds()
    #expect(!otwarcie)
    // Klik w pole w trakcie pisania: nie kończy.
    f.pointerDown(inText: true)
    let wPolu = f.pointerUpEnds()
    #expect(!wPolu)
    // Klik obok w trakcie pisania: kończy.
    f.pointerDown(inText: false)
    let obok = f.pointerUpEnds()
    #expect(obok)
    // Klik, który przeniósł pisanie do innej karty: nie kończy nowego.
    f.pointerDown(inText: false)
    f.begin(agentId: "b", requestId: "r2", step: 0)
    let przeniesione = f.pointerUpEnds()
    #expect(!przeniesione)
    // Puszczenie bez wciśnięcia: nic.
    let samo = f.pointerUpEnds()
    #expect(!samo)
  }

  // MARK: koniec pisania, „Next” i „Send”

  @Test func koniecPisaniaZapisujeBezPrzejscia() throws {
    let q = try trzy()
    let rid = try #require(q.requestId)
    var f = WidgetAnswerField()
    f.begin(agentId: "a", requestId: rid, step: 0)
    f.type("  Bun test, please  ", agentId: "a")
    let koniec = f.end()
    let (e, text) = try #require(koniec)
    #expect(e.step == 0 && f.editing == nil && f.text(requestId: rid, step: 0) == nil, "bufor przeszedł do szkicu")
    guard case let .keep(d) = WidgetQuestionDraft.hold(q, draft: nil, requestId: rid, at: e.step, text: text) else {
      Issue.record("zapis"); return
    }
    #expect(d.step == 0 && d.shown(q).stepAnswer == .text("Bun test, please"), "ta sama część, bez przejścia")
    #expect(WidgetQuestionDraft.saidLine(d.shown(q)) == "“Bun test, please”")
    // Część, której nie ma na karcie: nic się nie zapisuje.
    #expect(WidgetQuestionDraft.hold(q, draft: d, requestId: rid, at: 1, text: "x") == .moved)
    // Tekst ponad limit: przycięty w buforze.
    var g = WidgetAnswerField()
    g.begin(agentId: "a", requestId: rid, step: 0)
    g.type(String(repeating: "a", count: WidgetAnswerValue.textMax + 50), agentId: "a")
    #expect(g.text(requestId: rid, step: 0)?.count == WidgetAnswerValue.textMax)
  }

  @Test func nextZTekstemPrzechodzi() throws {
    let q = try trzy()
    let rid = q.requestId
    var zPolem = WidgetQuestionDraft.at(q, step: 0)
    zPolem.fieldText = "Bun"
    #expect(WidgetQuestionDraft.textButton(zPolem) == "Next")
    zPolem.fieldText = "   "
    #expect(WidgetQuestionDraft.textButton(zPolem) == nil, "same spacje to nie tekst")
    guard case let .keep(d) = WidgetQuestionDraft.step(q, draft: nil, requestId: rid, at: 0, send: true, value: { _ in .words("Bun") })
    else { Issue.record("Next"); return }
    #expect(d.step == 1 && d.shown(q).step == 1)
  }

  @Test func sendZTekstemWysylaKomplet() throws {
    let q = try trzy()
    let rid = q.requestId
    var d = try #require(WidgetQuestionDraft(question: q))
    _ = d.answer(.text("Bun"), at: 0, send: true)
    _ = d.answer(.options([1]), at: 1, send: true)
    var ostatnia = d.shown(q)
    ostatnia.fieldText = "ship Friday"
    #expect(WidgetQuestionDraft.textButton(ostatnia) == "Send")
    let wynik = WidgetQuestionDraft.step(q, draft: d, requestId: rid, at: 2, send: true) { _ in .words("ship Friday") }
    guard case let .send(_, all) = wynik else { Issue.record("komplet"); return }
    #expect(all == [.text("Bun"), .options([1]), .text("ship Friday")])
    let r = try #require(rid)
    let body = try #require(try JSONSerialization.jsonObject(with: WidgetCommands.answerBody(agentId: "c:a", answers: all,
                                                                                             requestId: r)) as? [String: Any])
    let a = try #require(body["answers"] as? [Any])
    #expect(a[0] as? String == "Bun" && a[1] as? [Int] == [1] && a[2] as? String == "ship Friday")
  }

  // MARK: tekst kontra kafle

  @Test func kafelCzysciTekstCzesci() throws {
    let q = try trzy()
    let rid = try #require(q.requestId)
    guard case let .keep(d) = WidgetQuestionDraft.hold(q, draft: nil, requestId: rid, at: 0, text: "Bun") else {
      Issue.record("tekst"); return
    }
    // Kafel w tej części: wartość = opcja, tekst znika (ostatnia czynność wygrywa), karta idzie dalej.
    guard case let .keep(d2) = WidgetQuestionDraft.step(q, draft: d, requestId: rid, at: 0, send: true,
                                                        value: { WidgetAnswerValue.choice([1], part: $0) }) else {
      Issue.record("kafel"); return
    }
    var wstecz = d2
    _ = wstecz.back()
    #expect(wstecz.shown(q).stepAnswer == .option(1))
    // Bufor części czyszczony przy kafelku.
    var f = WidgetAnswerField()
    f.begin(agentId: "a", requestId: rid, step: 0)
    f.type("Bun", agentId: "a")
    f.clear(requestId: rid, step: 0)
    #expect(f.text(requestId: rid, step: 0) == nil)
    // Pusty tekst nie rusza wyboru z kafla.
    guard case let .keep(d3) = WidgetQuestionDraft.hold(q, draft: wstecz, requestId: rid, at: 0, text: "") else {
      Issue.record("pusty"); return
    }
    #expect(d3.shown(q).stepAnswer == .option(1))
  }

  @Test func tekstCzysciZaznaczeniaWyboruWielokrotnego() throws {
    let q = try trzy()
    let rid = try #require(q.requestId)
    var d = try #require(WidgetQuestionDraft(question: q))
    _ = d.answer(.option(0), at: 0, send: true)
    _ = d.answer(.options([0, 1]), at: 1, send: true)
    _ = d.back()
    #expect(d.shown(q).stepAnswer?.picked == [0, 1])
    // Tekst w części z wyborem wielokrotnym zastępuje zaznaczenia.
    guard case let .keep(d2) = WidgetQuestionDraft.hold(q, draft: d, requestId: rid, at: 1, text: "Only internal") else {
      Issue.record("tekst"); return
    }
    let karta = d2.shown(q)
    #expect(karta.stepAnswer == .text("Only internal") && karta.stepAnswer?.picked == [])
    var zPolem = karta
    zPolem.fieldText = "Only internal"
    #expect(WidgetQuestionDraft.textButton(zPolem) == "Next" && !WidgetQuestionDraft.sendsParts(zPolem))
  }

  /// Zaznaczenia w karcie (stan widoku, nie szkic): niepusty tekst je odkłada, skasowanie tekstu do pustego przywraca
  /// w tej samej części; inna część i klik kafla (`aside = nil`) nic nie przywracają.
  @Test func tekstOdkladaZaznaczeniaASkasowanyPrzywraca() throws {
    let q = try trzy()
    let czesc = WidgetQuestionDraft.partKey(q)
    var aside: WidgetQuestionDraft.PicksAside?
    var picked: Set<Int> = [0, 2]
    picked = WidgetQuestionDraft.picksAfterText(words: true, part: czesc, picked: picked, aside: &aside)
    #expect(picked.isEmpty && aside?.picks == [0, 2])
    picked = WidgetQuestionDraft.picksAfterText(words: true, part: czesc, picked: picked, aside: &aside)
    #expect(picked.isEmpty && aside?.picks == [0, 2], "kolejne litery niczego nie gubią")
    picked = WidgetQuestionDraft.picksAfterText(words: false, part: czesc, picked: picked, aside: &aside)
    #expect(picked == [0, 2] && aside == nil, "pusty tekst przywraca zaznaczenia")
    // Inna część: odłożone nie wracają.
    picked = WidgetQuestionDraft.picksAfterText(words: true, part: czesc, picked: picked, aside: &aside)
    picked = WidgetQuestionDraft.picksAfterText(words: false, part: czesc + "x", picked: picked, aside: &aside)
    #expect(picked.isEmpty)
    // Klik kafla po tekście: wybór od nowa, skasowanie tekstu nic nie przywraca.
    aside = nil
    picked = [1]
    picked = WidgetQuestionDraft.picksAfterText(words: false, part: czesc, picked: picked, aside: &aside)
    #expect(picked == [1])
    // Bez zaznaczeń tekst niczego nie odkłada.
    picked = []
    picked = WidgetQuestionDraft.picksAfterText(words: true, part: czesc, picked: picked, aside: &aside)
    #expect(picked.isEmpty && aside == nil)
  }

  @Test func ostatniaCzescKafelWysylaOdRazu() throws {
    let q = try trzy()
    let rid = q.requestId
    var d = try #require(WidgetQuestionDraft(question: q))
    _ = d.answer(.option(0), at: 0, send: true)
    _ = d.answer(.options([1]), at: 1, send: true)
    // Tekst wpisany w ostatniej części, potem klik kafla: decyzja 3 — komplet z opcją od razu, tekst nie idzie.
    guard case let .keep(zTekstem) = WidgetQuestionDraft.hold(q, draft: d, requestId: rid, at: 2, text: "maybe") else {
      Issue.record("tekst"); return
    }
    let wynik = WidgetQuestionDraft.step(q, draft: zTekstem, requestId: rid, at: 2, send: true) {
      WidgetAnswerValue.choice([0], part: $0)
    }
    guard case let .send(_, all) = wynik else { Issue.record("komplet"); return }
    #expect(all == [.option(0), .options([1]), .option(0)])
  }

  // MARK: inne pytanie, „Back”

  @Test func tekstNiePrzechodziNaInnePytanie() throws {
    let q = try trzy()
    let rid = try #require(q.requestId)
    var f = WidgetAnswerField()
    f.begin(agentId: "a", requestId: rid, step: 0)
    f.type("Bun", agentId: "a")
    // Inna decyzja tego agenta: bufor nie należy do niej.
    #expect(f.text(requestId: "inna", step: 0) == nil)
    var nowa = q; nowa.requestId = "inna"
    #expect(WidgetQuestionDraft.hold(nowa, draft: nil, requestId: rid, at: 0, text: "Bun") == .stale)
    // Usługa już nie trzyma decyzji: pisanie znika (karta mówi, że nic nie poszło), bufory też.
    let zmiana = f.prune(keeping: ["inna"])
    #expect(zmiana && f.editing == nil && f.texts.isEmpty)
    #expect(WidgetCommands.staleText == "Question changed — nothing was sent.")
    // Bufory decyzji, która jest: zostają; pisanie trwa.
    var g = WidgetAnswerField()
    g.begin(agentId: "a", requestId: rid, step: 0)
    g.type("x", agentId: "a")
    let zostaje = g.prune(keeping: [rid])
    #expect(!zostaje && g.editing != nil && g.text(requestId: rid, step: 0) == "x")
    // Karta innej decyzji nie pokazuje cudzego tekstu.
    let m = try model(jedno: true)
    let id = try #require(m.mine?.visible.first)
    var i = WidgetInteraction()
    i.answerField.begin(agentId: id, requestId: "stara-decyzja", step: 0)
    i.answerField.type("old text", agentId: id)
    let k = try #require(pytanie(karta(m, id, i)))
    #expect(k.fieldText == nil && !k.fieldEditing)
  }

  @Test func backPokazujeZapisanyTekst() throws {
    let m = try model(jedno: false)
    let id = try #require(m.mine?.visible.first)
    let raw = try #require(m.rows[id]?.question)
    let rid = try #require(raw.requestId)
    guard case let .keep(d) = WidgetQuestionDraft.step(raw, draft: nil, requestId: rid, at: 0, send: true,
                                                       value: { _ in .words("Bun test") }) else {
      Issue.record("Next"); return
    }
    var i = WidgetInteraction()
    i.drafts[id] = d
    let druga = try #require(pytanie(karta(m, id, i)))
    #expect(druga.step == 1 && druga.fieldText == nil)
    var wstecz = d
    _ = wstecz.back()
    i.drafts[id] = wstecz
    let pierwsza = try #require(pytanie(karta(m, id, i)))
    #expect(pierwsza.step == 0 && pierwsza.fieldText == "Bun test" && WidgetQuestionDraft.textButton(pierwsza) == "Next")
    // Bufor pisania ma pierwszeństwo przed zapisanym tekstem.
    i.answerField.begin(agentId: id, requestId: rid, step: 0)
    i.answerField.type("Vitest", agentId: id)
    #expect(pytanie(karta(m, id, i))?.fieldText == "Vitest")
  }

  // MARK: klawiatura panelu

  @Test func klawiaturaTylkoGdyPlusAlboPole() {
    #expect(!WidgetKeyboardNeed.accepts(plusCompose: false, answerFieldEditing: false))
    #expect(WidgetKeyboardNeed.accepts(plusCompose: true, answerFieldEditing: false))
    #expect(WidgetKeyboardNeed.accepts(plusCompose: false, answerFieldEditing: true))
    #expect(WidgetKeyboardNeed.accepts(plusCompose: true, answerFieldEditing: true))
    // Zamknięcie „+” nie zabiera klawiatury polu; koniec pisania nie zabiera jej polu „+”.
    var f = WidgetAnswerField()
    f.begin(agentId: "a", requestId: "r", step: 0)
    #expect(WidgetKeyboardNeed.accepts(plusCompose: false, answerFieldEditing: f.editing != nil))
    _ = f.end()
    #expect(WidgetKeyboardNeed.accepts(plusCompose: true, answerFieldEditing: f.editing != nil))
    #expect(!WidgetKeyboardNeed.accepts(plusCompose: false, answerFieldEditing: f.editing != nil))
  }

  // MARK: wysokość karty

  @Test func wysokoscKartyZPolem() throws {
    let m = try model(jedno: true)
    let id = try #require(m.mine?.visible.first)
    let raw = try #require(m.rows[id]?.question)
    let row = try #require(karta(m, id)?.row)
    let width = WidgetR3Context().listWidth
    func g(_ text: String?) -> WidgetCardGeometry {
      var q = raw
      q.fieldText = text
      return R2CardLayout.geometry(.question(q), row: row, listWidth: width, cellWidth: nil, measure: nil, full: false,
                                   dictation: false, room: 10_000).card
    }
    let pusta = g(nil)
    #expect(pusta.field == 28 && pusta.fieldLines == 1 && !pusta.footer)
    let jedna = g("short")
    #expect(jedna.field == 28 && jedna.fieldLines == 1 && jedna.footer, "tekst = stopka z „Send”")
    #expect(jedna.card == pusta.card + R2CardLayout.gap + R2CardLayout.footer)
    let trzy = g(String(repeating: "long words ", count: 60))
    #expect(trzy.fieldLines == 3 && trzy.field == 28 + 2 * 16)
    #expect(trzy.card == jedna.card + 32)
    #expect(R2CardLayout.fieldHeight(lines: 9) == 60 && R2CardLayout.fieldHeight(lines: 0) == 28)
    // Bez pola (stara usługa bez decyzji): karta krótsza dokładnie o pole i odstęp.
    var bez = raw
    bez.requestId = nil
    let bezPola = R2CardLayout.geometry(.question(bez), row: row, listWidth: width, cellWidth: nil, measure: nil,
                                        full: false, dictation: false, room: 10_000).card
    #expect(bezPola.field == 0 && bezPola.card == pusta.card - R2CardLayout.gap - R2CardLayout.field)
    // W trakcie wysyłki pola nie ma.
    var wysyla = row
    wysyla.send = .sending(option: nil)
    let w = R2CardLayout.geometry(.question(raw), row: wysyla, listWidth: width, cellWidth: nil, measure: nil,
                                  full: false, dictation: false, room: 10_000).card
    #expect(w.field == 0)
  }
}
