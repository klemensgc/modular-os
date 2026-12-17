// Pole własnej odpowiedzi w karcie pytania (decyzja 1, 2.13.0): prawdziwy `WidgetController` (usługa podmieniona na
// nagrywającego klienta, nic nie wychodzi z procesu), geometria ekranu bez panelu i okna. Klik w pole zaczyna pisanie
// i trzyma skorupę; tekst nic nie wysyła; koniec pisania zapisuje go w szkicu; „Send” wysyła jednoczęściowe jako `text`;
// zmiana decyzji w trakcie pisania: nic nie idzie, „Question changed — nothing was sent.”; kafel czyści tekst; trasa
// `OpenLineView.perform` niesie id, decyzję i część z karty.
import AppKit
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite("Wcięcie · pole własnej odpowiedzi w karcie")
struct PoleOdpowiedziAppTests {
  private static let now: Double = 70_000_000
  private static let screen = NotchScreenInfo(
    displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))

  private final class Posts {
    var raw: [(path: String, body: [String: Any])] = []
    var answers: [[String: Any]] { raw.filter { $0.path == "/api/answer" }.map(\.body) }
  }

  private static func question(_ rid: String) -> WidgetAgentQuestion {
    WidgetAgentQuestion(text: "Which docs format?", options: [WidgetQuestionOption(label: "Markdown"),
                                                             WidgetQuestionOption(label: "OpenAPI")], requestId: rid)
  }

  private func snapshot(_ q: WidgetAgentQuestion?) -> AgentsSnapshot {
    var a = WidgetAgent(id: "p:9", name: "Docs", group: q == nil ? "working" : "needs",
                        detailKind: q == nil ? "doing" : "asked", detailText: "Working", lastActive: Self.now - 5_000,
                        inPlugin: true)
    a.sessionId = "S9"
    a.question = q
    var s = AgentsSnapshot(now: Self.now, agents: [a])
    s.mine = WidgetMine(visible: ["p:9"], others: [])
    s.mine?.unseenKnown = true
    s.glauka = false
    return s
  }

  private func controller() throws -> (WidgetController, Posts) {
    let c = WidgetController()
    c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    let posts = Posts()
    c.commands = WidgetCommandClient { path, body, done in
      posts.raw.append((path, (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]))
      done(200, Data("{\"ok\":true}".utf8))
    }
    c.linkChanged(.up)
    c.useGeometryForTests(try #require(NotchGeometry(screen: Self.screen)))
    c.received(snapshot(Self.question("rq_1")))
    // Karta rozłożona kliknięciem (uzbrojona od razu).
    let line = try #require(WidgetLines.body(model: c.model, interaction: WidgetInteraction(), link: .up, follow: nil,
                                             r3: WidgetR3Context(), keepOpen: false).lines.first { $0.agentId == "p:9" })
    c.lineTapped(line)
    return (c, posts)
  }

  private func card(_ c: WidgetController) -> WidgetAgentQuestion? {
    guard case let .question(q)? = c.viewState.body?.lines?.open?.content else { return nil }
    return q
  }

  @Test func pisanieNicNieWysylaAKoniecZapisujeWSzkicu() throws {
    let (c, posts) = try controller()
    let a = c.makeActions()
    let q0 = try #require(card(c))
    #expect(q0.fieldShown && !q0.fieldEditing && c.interaction.answerField.editing == nil)
    // Pole nigdy nie zaczyna samo: bez kliknięcia nie ma pisania ani klawiatury.
    a.answerFieldText("p:9", "ignored")
    #expect(c.interaction.answerField.texts.isEmpty)
    // Klik w pole: pisanie w tej części, skorupa trzymana rozwinięta.
    a.answerFieldBegin("p:9", "rq_1", 0)
    #expect(c.interaction.answerField.editing == WidgetAnswerField.Editing(agentId: "p:9", requestId: "rq_1", step: 0))
    #expect(card(c)?.fieldEditing == true && c.machine.listening)
    a.answerFieldText("p:9", "AsciiDoc, please")
    let piszacy = try #require(card(c))
    #expect(piszacy.fieldText == "AsciiDoc, please" && WidgetQuestionDraft.textButton(piszacy) == "Send")
    #expect(posts.answers.isEmpty, "pisanie nic nie wysyła")
    // Esc: koniec pisania, tekst zostaje w szkicu i w polu, nadal nic nie poszło.
    a.answerFieldEnd("p:9")
    #expect(c.interaction.answerField.editing == nil && !c.machine.listening)
    #expect(c.interaction.drafts["p:9"]?.values == [.text("AsciiDoc, please")])
    #expect(card(c)?.fieldText == "AsciiDoc, please" && card(c)?.fieldEditing == false)
    #expect(posts.answers.isEmpty)
    // „Send” (klik): jednoczęściowe jako `text` z decyzją z karty.
    a.answerTextSend("p:9", "rq_1", 0)
    let sent = try #require(posts.answers.first)
    #expect(sent["text"] as? String == "AsciiDoc, please" && sent["requestId"] as? String == "rq_1")
    #expect(sent["answers"] == nil && sent["option"] == nil && sent["id"] as? String == "p:9")
  }

  @Test func zmianaPytaniaWTrakciePisaniaNicNieWysyla() throws {
    let (c, posts) = try controller()
    let a = c.makeActions()
    a.answerFieldBegin("p:9", "rq_1", 0)
    a.answerFieldText("p:9", "for the old question")
    // Usługa trzyma już inną decyzję: pisanie znika, tekst nie przechodzi, linia o zmianie.
    c.received(snapshot(Self.question("rq_2")))
    #expect(c.interaction.answerField.editing == nil && c.interaction.answerField.texts.isEmpty)
    #expect(c.interaction.sends["p:9"] == .failed(WidgetCommands.staleText))
    #expect(card(c)?.fieldText == nil)
    // „Send” z karty starej decyzji: nic nie idzie.
    a.answerTextSend("p:9", "rq_1", 0)
    #expect(posts.answers.isEmpty)
  }

  @Test func kafelCzysciTekstIWysylaOpcje() throws {
    let (c, posts) = try controller()
    let a = c.makeActions()
    a.answerFieldBegin("p:9", "rq_1", 0)
    a.answerFieldText("p:9", "maybe")
    a.answerOption("p:9", [1], "rq_1")
    #expect(c.interaction.answerField.editing == nil && c.interaction.answerField.texts.isEmpty)
    let sent = try #require(posts.answers.first)
    #expect(sent["option"] as? Int == 1 && sent["text"] == nil)
  }

  @Test func trasaKartyNiesieDecyzjeICzesc() throws {
    let (c, _) = try controller()
    let open = try #require(c.viewState.body?.lines?.open)
    var calls: [String] = []
    var a = WidgetActions()
    a.answerFieldBegin = { id, rid, step in calls.append("begin \(id) \(rid ?? "-") \(step)") }
    a.answerFieldText = { id, t in calls.append("text \(id) \(t)") }
    a.answerFieldEnd = { id in calls.append("end \(id)") }
    a.answerTextSend = { id, rid, step in calls.append("send \(id) \(rid ?? "-") \(step)") }
    for act: WidgetOpenCard.Action in [.fieldBegin, .fieldText("hi"), .fieldEnd, .sendText] {
      OpenLineView.perform(act, open: open, picked: [], actions: a)
    }
    #expect(calls == ["begin p:9 rq_1 0", "text p:9 hi", "end p:9", "send p:9 rq_1 0"])
  }
}
