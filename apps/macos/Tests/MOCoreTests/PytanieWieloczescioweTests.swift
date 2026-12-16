// PytanieWieloczescioweTests: pytanie AskUserQuestion z kilkoma pytaniami naraz odpowiadane z karty pod wcięciem.
// Dekoder `question.parts`, szkic odpowiedzi (część po części, „Back”, komplet dopiero po ostatniej), ciało
// `POST /api/answer {answers}`, karta na części ze szkicu, trasa klawiszy (żaden klawisz nie wybiera ani nie wysyła)
// i tożsamość karty (nowa część = uzbrojenie od nowa), decyzja kontrolera (podwójny klik, dyktowanie bez wysyłki). Odczyt usługi: `api-pytanie-prawdziwe.json` → `twoWaiting`.
import Foundation
import Testing
@testable import MOCore

private let ekranik = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent()

private func dwaPytania() throws -> WidgetModel {
  let plik = try Data(contentsOf: ekranik.appendingPathComponent("Tests/MOCoreTests/Fixtures/api-pytanie-prawdziwe.json"))
  let wszystko = try #require(try JSONSerialization.jsonObject(with: plik) as? [String: Any])
  return WidgetModel(snapshot: try AgentsSnapshot.decode(try JSONSerialization.data(withJSONObject: try #require(wszystko["twoWaiting"]))))
}

private func karta(_ m: WidgetModel, _ id: String, drafts: [String: WidgetQuestionDraft] = [:]) -> WidgetOpenLine? {
  var i = WidgetInteraction()
  i.mode = .open(id)
  i.drafts = drafts
  return WidgetLines.body(model: m, interaction: i, link: .up, follow: nil, r3: WidgetR3Context(), keepOpen: false).open
}

private func pytanie(_ o: [String: Any]) -> WidgetAgentQuestion? {
  AgentsSnapshot.decodeQuestion(JSONFields(["question": o], path: ""))
}

private let czesci: [[String: Any]] = [
  ["text": "Which runner?", "options": [["label": "Jest"], ["label": "Vitest", "description": "Fast"]], "multi": false],
  ["text": "Ship to?", "options": [["label": "Beta"], ["label": "Stable"], ["label": "Canary"]], "multi": true],
  ["text": "Anything else?", "options": [["label": "No"]], "multi": false],
]

private let trzy: [String: Any] = ["requestId": "11111111-2222-4333-8444-555555555555", "text": "Which runner?",
                                   "options": [["label": "Jest"], ["label": "Vitest", "description": "Fast"]],
                                   "multi": false, "steps": 3, "parts": czesci]

@Suite("Pytanie wieloczęściowe z karty")
struct PytanieWieloczescioweTests {
  @Test func dekoderCzesci() throws {
    let q = try #require(pytanie(trzy))
    #expect(q.multiPart && q.answerable && !q.inTerminal)
    #expect(q.parts.map(\.text) == ["Which runner?", "Ship to?", "Anything else?"])
    #expect(q.parts[1].multi && q.parts[0].options[1].description == "Fast")

    // Stara usługa (bez `parts`), części niepełne albo niezgodne: karta do przeczytania, nigdy częściowa lista.
    var bez = trzy; bez["parts"] = nil
    var mniej = trzy; mniej["parts"] = Array(czesci.prefix(2))
    var pusta = trzy; pusta["parts"] = [czesci[0], ["text": "Ship to?", "options": [[String: Any]]()], czesci[2]]
    var inna = trzy; inna["parts"] = [czesci[1], czesci[0], czesci[2]]
    // Powtórzona treść części: odpowiedzi kluczowane treścią by się zderzyły.
    var powtorka = trzy; powtorka["parts"] = [czesci[0], czesci[1], ["text": "Which runner?", "options": [["label": "No"]]]]
    for o in [bez, mniej, pusta, inna, powtorka] {
      let x = try #require(pytanie(o))
      #expect(x.parts.isEmpty && !x.multiPart && x.inTerminal && !x.answerable)
    }
    // Pytanie oddane terminalowi: bez `requestId` i bez części, nawet gdy przyjdą.
    var t = trzy; t["requestId"] = nil
    let oddane = try #require(AgentsSnapshot.decodeQuestion(JSONFields(["terminalQuestion": trzy], path: "")))
    #expect(oddane.terminal && oddane.parts.isEmpty && oddane.inTerminal && !oddane.answerable && oddane.requestId == nil)
    #expect(try #require(pytanie(t)).multiPart == false, "bez decyzji w usłudze nie ma czego wysłać")
  }

  @Test func szkicCzescPoCzesciZPowrotem() throws {
    let q = try #require(pytanie(trzy))
    var d = try #require(WidgetQuestionDraft(question: q))
    #expect(WidgetLines.shownQuestion(q, draft: nil).step == 0)
    let r1 = d.answer(.option(1), at: 0, send: true)
    #expect(r1 == .next(step: 1))
    let r2 = d.answer(.option(0), at: 0, send: true)
    #expect(r2 == nil, "część, której już nie ma na karcie: nic się nie zmienia")
    let druga = d.shown(q)
    #expect(druga.step == 1 && druga.text == "Ship to?" && druga.multi && druga.stepAnswer == nil && !druga.lastStep)
    #expect(druga.requestId == q.requestId && druga.steps == 3)

    // „Back”: pierwsza część z zaznaczonym wcześniejszym wyborem; zmiana wyboru idzie dalej.
    let wrocil = d.back()
    #expect(wrocil)
    #expect(d.shown(q).step == 0 && d.shown(q).stepAnswer == .option(1))
    var naPierwszej = d
    let nic = naPierwszej.back()
    #expect(!nic, "na pierwszej części „Back” nic nie robi")
    let r3 = d.answer(.option(0), at: 0, send: true)
    #expect(r3 == .next(step: 1))
    let r4 = d.answer(.options([2, 0]), at: 1, send: true)
    #expect(r4 == .next(step: 2))
    let znow = d.back()
    #expect(znow && d.shown(q).stepAnswer?.picked == [0, 2], "wybór wielokrotny wraca zaznaczony")
    let r5 = d.answer(.options([2]), at: 1, send: true)
    #expect(r5 == .next(step: 2))
    #expect(d.shown(q).lastStep)
    let r6 = d.answer(.text("ship on Friday"), at: 2, send: true)
    #expect(r6 == .complete([.option(0), .options([2]), .text("ship on Friday")]))

    // Szkic innej decyzji nie ma znaczenia: karta stoi na pierwszej części nowej decyzji.
    var nowa = q; nowa.requestId = "99999999-2222-4333-8444-555555555555"
    #expect(!d.matches(nowa) && WidgetLines.shownQuestion(nowa, draft: d).step == 0)
    #expect(WidgetQuestionDraft(question: try #require(pytanie(["text": "One?", "options": [["label": "A"]]]))) == nil)
  }

  @Test func podwojnyKlikNieTrafiaWNastepnaCzesc() throws {
    let q = try #require(pytanie(trzy))
    let rid = q.requestId
    let jeden: (WidgetQuestionPart) -> WidgetAnswerValue? = { WidgetAnswerValue.choice([0], part: $0) }
    // Pierwszy klik w części 0: karta przechodzi do części 1.
    guard case let .keep(d1) = WidgetQuestionDraft.step(q, draft: nil, requestId: rid, at: 0, send: true, value: jeden) else {
      Issue.record("pierwszy klik"); return
    }
    #expect(d1.step == 1)
    // Drugi klik tego samego kliknięcia niesie część 0 — nie trafia w część 1, której człowiek nie widział.
    #expect(WidgetQuestionDraft.step(q, draft: d1, requestId: rid, at: 0, send: true, value: jeden) == .moved)
    // Na ostatniej części: drugi klik z części 1 nie wysyła kompletu.
    var d2 = d1
    _ = d2.answer(.options([1]), at: 1, send: true)
    #expect(d2.step == 2)
    #expect(WidgetQuestionDraft.step(q, draft: d2, requestId: rid, at: 1, send: true, value: jeden) == .moved)
    // Klik w części, która stoi na karcie: komplet jedną decyzją.
    guard case let .send(_, all) = WidgetQuestionDraft.step(q, draft: d2, requestId: rid, at: 2, send: true, value: jeden) else {
      Issue.record("komplet"); return
    }
    #expect(all == [.option(0), .options([1]), .option(0)])
    // Inna decyzja niż ta w usłudze: nic; wybór spoza części: nic.
    #expect(WidgetQuestionDraft.step(q, draft: d2, requestId: "inna", at: 2, send: true, value: jeden) == .stale)
    #expect(WidgetQuestionDraft.step(q, draft: d2, requestId: nil, at: 2, send: true, value: jeden) == .stale)
    #expect(WidgetQuestionDraft.step(q, draft: d2, requestId: rid, at: 2, send: true) { _ in nil } == .invalid)
    // „Send” kompletu tylko z ostatniej części, która stoi na karcie, i tylko z pełnym szkicem.
    #expect(WidgetQuestionDraft.submit(q, draft: d1, requestId: rid, at: 1) == .invalid)
    #expect(WidgetQuestionDraft.submit(q, draft: d2, requestId: rid, at: 1) == .moved)
    #expect(WidgetQuestionDraft.submit(q, draft: nil, requestId: rid, at: 2) == .invalid)
  }

  @Test func dyktowanieZapisujeAWysylaTylkoKlikniecie() throws {
    let q = try #require(pytanie(trzy))
    let rid = q.requestId
    var d = try #require(WidgetQuestionDraft(question: q))
    _ = d.answer(.option(1), at: 0, send: true)
    _ = d.answer(.options([0]), at: 1, send: true)
    #expect(!WidgetQuestionDraft.sendsParts(d.shown(q)), "ostatnia część bez odpowiedzi: bez „Send”")
    // Dyktowanie w ostatniej części (także zatrzymane limitem czasu): tekst zapisany, nic nie idzie.
    let slowa: (WidgetQuestionPart) -> WidgetAnswerValue? = { _ in WidgetAnswerValue.words("  ship it  ") }
    guard case let .keep(zapisany) = WidgetQuestionDraft.step(q, draft: d, requestId: rid, at: 2, send: false, value: slowa) else {
      Issue.record("dyktowanie w ostatniej części nie może wysłać"); return
    }
    let karta = zapisany.shown(q)
    #expect(karta.step == 2 && karta.stepAnswer == .text("ship it") && karta.draftComplete)
    #expect(WidgetQuestionDraft.sendsParts(karta), "karta pokazuje „Send”")
    #expect(WidgetQuestionDraft.saidLine(karta) == "“ship it”")
    // Komplet dopiero kliknięciem „Send” w tej części.
    #expect(WidgetQuestionDraft.submit(q, draft: zapisany, requestId: rid, at: 2)
      == .send(zapisany, [.option(1), .options([0]), .text("ship it")]))
    #expect(d.shown(q).draftComplete == false)
    // Dyktowanie w części środkowej: przechodzi dalej jak klik (nie ma czego wysłać).
    var e = try #require(WidgetQuestionDraft(question: q))
    _ = e.answer(.option(0), at: 0, send: true)
    guard case let .keep(e2) = WidgetQuestionDraft.step(q, draft: e, requestId: rid, at: 1, send: false, value: slowa) else {
      Issue.record("środkowa część"); return
    }
    #expect(e2.step == 2)
    // Dyktowanie zaczęte w części, której już nie ma (po „Back”): nic się nie zapisuje.
    var wstecz = e2
    _ = wstecz.back()
    #expect(WidgetQuestionDraft.step(q, draft: wstecz, requestId: rid, at: 2, send: false, value: slowa) == .moved)
    #expect(WidgetQuestionDraft.otherPartText == "Your answer was for another part — nothing saved.")
  }

  @Test func odpowiedzZKliknieciaIWlasnychSlow() {
    let one = WidgetQuestionPart(text: "A?", options: [.init(label: "x"), .init(label: "y")])
    let many = WidgetQuestionPart(text: "B?", options: [.init(label: "x"), .init(label: "y")], multi: true)
    #expect(WidgetAnswerValue.choice([1], part: one) == .option(1))
    #expect(WidgetAnswerValue.choice([0, 1], part: one) == nil, "część z jednym wyborem: jedna opcja")
    #expect(WidgetAnswerValue.choice([2], part: one) == nil)
    #expect(WidgetAnswerValue.choice([], part: many) == nil)
    #expect(WidgetAnswerValue.choice([1, 1], part: many) == nil)
    #expect(WidgetAnswerValue.choice([1, 0], part: many) == .options([0, 1]))
    #expect(WidgetAnswerValue.choice([1], part: many) == .options([1]), "wybór wielokrotny zawsze tablicą")
    #expect(WidgetAnswerValue.words("  later  ") == .text("later"))
    #expect(WidgetAnswerValue.words("   ") == nil)
    #expect(WidgetAnswerValue.words(String(repeating: "a", count: WidgetAnswerValue.textMax + 1)) == nil)
  }

  @Test func cialoKompletuJednaDecyzja() throws {
    let body = WidgetCommands.answerBody(agentId: "c:abc", answers: [.option(1), .options([2, 0]), .text("ok")],
                                         requestId: "r-1", viewerId: "v-1")
    let o = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(o["id"] as? String == "c:abc" && o["requestId"] as? String == "r-1" && o["viewerId"] as? String == "v-1")
    let a = try #require(o["answers"] as? [Any])
    #expect(a.count == 3 && a[0] as? Int == 1 && a[1] as? [Int] == [0, 2] && a[2] as? String == "ok")
    #expect(o["option"] == nil && o["text"] == nil, "dokładnie jedno z option | text | answers")
  }

  @Test func kartaStoiNaCzesciZeSzkicuBezKlawiszyOdpowiedzi() throws {
    let m = try dwaPytania()
    let id = try #require(m.mine?.visible.first)
    let raw = try #require(m.rows[id]?.question)
    let pierwsza = try #require(karta(m, id))
    guard case let .question(q0) = pierwsza.content else { Issue.record("brak karty"); return }
    #expect(q0.step == 0 && q0.answerable)
    #expect(pierwsza.line.action == .open(id), "klik w linię rozkłada kartę, nie skacze do terminala")
    #expect(WidgetAutoOpen.opensOnItsOwn(m.rows[id]))

    var d = try #require(WidgetQuestionDraft(question: raw))
    _ = d.answer(.option(0), at: 0, send: true)
    let druga = try #require(karta(m, id, drafts: [id: d]))
    guard case let .question(q1) = druga.content else { Issue.record("brak karty"); return }
    #expect(q1.step == 1 && q1.text == "Which package manager should I use?" && q1.lastStep)
    #expect(WidgetOpenCard.identity(pierwsza) != WidgetOpenCard.identity(druga), "nowa część = uzbrojenie od nowa")
    #expect(!pierwsza.card.footer && druga.card.footer, "rząd z „Back” dopiero od drugiej części, pierwsza bez pustego rzędu")

    // Ostatnia część po dyktowaniu: karta z „Send” to nowa karta (przycisk uzbraja się od nowa).
    var mowa = d
    _ = mowa.answer(.text("pnpm please"), at: 1, send: false)
    let zSend = try #require(karta(m, id, drafts: [id: mowa]))
    guard case let .question(q3) = zSend.content else { Issue.record("brak karty"); return }
    #expect(q3.step == 1 && WidgetQuestionDraft.sendsParts(q3))
    #expect(WidgetOpenCard.identity(zSend) != WidgetOpenCard.identity(druga))

    // Żaden klawisz nie wybiera części ani nie wysyła kompletu; odłożenie i terminal zostają.
    for k in ["↵", "1", "2", "3", "send 1", "⌘⌫"] {
      #expect(WidgetOpenCard.route(k, open: druga, picked: 1) == .none, "\(k)")
    }
    #expect(WidgetOpenCard.route("esc", open: druga) == .later)
    #expect(WidgetOpenCard.route(WidgetLines.answerInTerminal, open: druga) == .terminal)
    let linia = WidgetOpenCard.keyLine(druga)
    #expect(!(linia.left + linia.right).contains { $0.word == WidgetLines.answerInTerminal || $0.key == "↵" })

    // Szkic innej decyzji tego agenta: karta na pierwszej części.
    var obcy = raw; obcy.requestId = "00000000-0000-4000-8000-000000000000"
    let stary = try #require(WidgetQuestionDraft(question: obcy))
    guard case let .question(q2)? = karta(m, id, drafts: [id: stary])?.content else { Issue.record("brak karty"); return }
    #expect(q2.step == 0)
  }
}
