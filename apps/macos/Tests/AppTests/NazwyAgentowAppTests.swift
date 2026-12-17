// Własna nazwa sesji przy wcięciu (2.14.1, WP-NOTCH-DOPASOWANIE §15): prawdziwy `WidgetController`
// (usługa podmieniona na nagrywającego klienta, nic nie wychodzi z procesu), geometria ekranu bez panelu i okna.
// Ołówek zaczyna pisanie i trzyma skorupę; tekst bez kliknięcia ołówka nic nie robi; Enter (commit) zapisuje nazwę po
// sesji i od razu zmienia wiersz i menu sygnetu; Esc nic nie zmienia; pusta nazwa wraca do automatycznej; klik w inny
// wiersz tylko zapisuje; w trybie dopasowania ołówek nic nie robi; do usługi nie idzie żadne zapytanie z nazwą.
import AppKit
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite("Wcięcie · własna nazwa sesji (2.14.1)")
struct NazwyAgentowAppTests {
  private static let now: Double = 70_000_000
  private static let screen = NotchScreenInfo(
    displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))

  private final class Posts { var raw: [(path: String, body: String)] = [] }

  private func snapshot() -> AgentsSnapshot {
    func agent(_ id: String, _ name: String, _ sid: String, ago: Double) -> WidgetAgent {
      var a = WidgetAgent(id: id, name: name, group: "working", detailKind: "doing", detailText: "Working",
                          lastActive: Self.now - ago, inPlugin: false)
      a.sessionId = sid
      a.project = WidgetProjectRef(id: "p:modularos", label: "modularos")
      return a
    }
    var s = AgentsSnapshot(now: Self.now, agents: [agent("c:1", "Fix the login form", "S1", ago: 1_000),
                                                   agent("c:2", "Write the changelog", "S2", ago: 2_000)])
    s.mine = WidgetMine(visible: ["c:1", "c:2"], others: [])
    s.mine?.unseenKnown = true
    s.glauka = false
    return s
  }

  private func controller() throws -> (WidgetController, Posts) {
    let c = WidgetController()
    c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    c.sessionNames = WidgetSessionNamesStore(path: nil, nowMs: WidgetController.wallMs())
    let posts = Posts()
    c.commands = WidgetCommandClient { path, body, done in
      posts.raw.append((path, String(decoding: body, as: UTF8.self)))
      done(200, Data("{\"ok\":true}".utf8))
    }
    c.useGeometryForTests(try #require(NotchGeometry(screen: Self.screen)))
    c.linkChanged(.up)
    c.received(snapshot())
    c.toggleKeepOpen()
    return (c, posts)
  }

  private func line(_ c: WidgetController, _ id: String) -> WidgetLine? {
    c.viewState.body?.lines?.lines.first { $0.id == id }
  }

  @Test func olowekPoleZapisIMenu() throws {
    let (c, posts) = try controller()
    #expect(c.machine.presentation == .expanded)
    var menu: AgentsSnapshot?
    c.onSnapshotForMenu = { menu = $0 }
    let a = c.makeActions()
    // Pole nigdy nie zaczyna samo: tekst bez kliknięcia ołówka nic nie robi.
    a.renameText("c:1", "ignored")
    #expect(c.interaction.rename.editing == nil && line(c, "c:1")?.rename == nil)
    // Klik ołówka: pole z bieżącą etykietą, skorupa trzymana rozwinięta (klawiatura liczona z tego samego stanu).
    a.renameBegin("c:1")
    #expect(c.interaction.rename.isEditing("c:1") && line(c, "c:1")?.rename == "modularos · Fix the login form")
    #expect(c.machine.listening)
    a.renameText("c:1", "Login\u{7} bug")
    #expect(line(c, "c:1")?.rename == "Login\u{7} bug")
    // Enter: zapis po sesji, wiersz i menu sygnetu od razu, skorupa już nie trzymana.
    a.renameCommit("c:1")
    #expect(c.interaction.rename.editing == nil && !c.machine.listening)
    #expect(c.sessionNames.value.entries["s:S1"]?.name == "Login bug")
    let f = try #require(line(c, "c:1")?.face)
    #expect(f.project == nil && f.task == "Login bug")
    #expect(menu.map(MenuAgents.from)?.sessions.contains { $0.id == "c:1" && $0.title == "Login bug" } == true)
    // Kolejna migawka z usługi (ta sama nazwa automatyczna): własna nazwa zostaje.
    c.received(snapshot())
    #expect(line(c, "c:1")?.face?.task == "Login bug" && line(c, "c:2")?.face?.project == "modularos")
    // Esc: bez zmian.
    a.renameBegin("c:1")
    #expect(line(c, "c:1")?.rename == "Login bug")
    a.renameText("c:1", "Nope")
    a.renameCancel("c:1")
    #expect(c.sessionNames.value.entries["s:S1"]?.name == "Login bug" && line(c, "c:1")?.face?.task == "Login bug")
    // Pusta nazwa: powrót do automatycznej.
    a.renameBegin("c:1")
    a.renameText("c:1", "   ")
    a.renameCommit("c:1")
    #expect(c.sessionNames.value.isEmpty)
    #expect(line(c, "c:1")?.face?.project == "modularos" && line(c, "c:1")?.face?.task == "Fix the login form")
    // Nic z tego nie poszło do usługi.
    #expect(posts.raw.isEmpty)
  }

  /// Ołówek bez pisania nic nie zapisuje: pole startuje od pokazywanej etykiety (projekt · zadanie, samo zadanie, sam
  /// projekt), która nie jest własną nazwą — inaczej wiersz przestałby śledzić zadanie i pytanie 6.
  @Test func olowekBezZmianyNicNieZapisuje() throws {
    let (c, posts) = try controller()
    let a = c.makeActions()
    // „Project · task”: Enter bez zmiany.
    a.renameBegin("c:1")
    #expect(line(c, "c:1")?.rename == "modularos · Fix the login form")
    a.renameCommit("c:1")
    #expect(c.interaction.rename.editing == nil && c.sessionNames.value.isEmpty)
    // Klik obok bez zmiany.
    a.renameBegin("c:1")
    c.lineTapped(try #require(line(c, "c:2")))
    #expect(c.interaction.rename.editing == nil && c.sessionNames.value.isEmpty)
    // „Task only” i „Project only”: to samo.
    for naming in [NotchLayout.Naming.task, .project] {
      var l = c.layoutStore.value
      l.naming = naming
      c.layoutStore.set(l)
      a.renameBegin("c:1")
      #expect(line(c, "c:1")?.rename == (naming == .task ? "Fix the login form" : "modularos"))
      a.renameCommit("c:1")
      #expect(c.sessionNames.value.isEmpty)
    }
    // Wiersz dalej śledzi pytanie 6 i nazwę od usługi.
    var l = c.layoutStore.value
    l.naming = .projectTask
    c.layoutStore.set(l)
    #expect(line(c, "c:1")?.face?.project == "modularos" && line(c, "c:1")?.face?.task == "Fix the login form")
    // Już nazwany wiersz: ołówek i Enter bez zmiany zostawiają własną nazwę.
    a.renameBegin("c:1")
    a.renameText("c:1", "Login bug")
    a.renameCommit("c:1")
    a.renameBegin("c:1")
    a.renameCommit("c:1")
    #expect(c.sessionNames.value.entries["s:S1"]?.name == "Login bug")
    #expect(posts.raw.isEmpty)
  }

  @Test func klikWInnyWierszTylkoZapisuje() throws {
    let (c, posts) = try controller()
    let a = c.makeActions()
    a.renameBegin("c:1")
    a.renameText("c:1", "Login bug")
    let other = try #require(line(c, "c:2"))
    c.lineTapped(other)
    #expect(c.interaction.rename.editing == nil && c.sessionNames.value.entries["s:S1"]?.name == "Login bug")
    #expect(c.interaction.mode == .lines, "klik zapisał nazwę i nic więcej (bez karty, bez terminala)")
    #expect(posts.raw.isEmpty)
    // Drugi ołówek w trakcie pisania: poprzednie pisanie zapisane, nowe zaczyna się w drugim wierszu.
    a.renameBegin("c:1")
    a.renameText("c:1", "Login bug 2")
    a.renameBegin("c:2")
    #expect(c.interaction.rename.isEditing("c:2") && c.sessionNames.value.entries["s:S1"]?.name == "Login bug 2")
    a.renameCancel("c:2")
    #expect(c.sessionNames.value.entries["s:S2"] == nil)
  }

  @Test func trybDopasowaniaBezZmianyNazw() throws {
    let (c, _) = try controller()
    let m = CustomizeNotchModel(mode: .full, store: c.layoutStore)
    #expect(c.enterCustomize(m))
    let a = c.makeActions()
    a.renameBegin("a")
    a.renameBegin("c:1")
    #expect(c.interaction.rename.editing == nil && c.sessionNames.value.isEmpty)
    // Pytanie 6 przebudowuje sesje przykładowe od razu.
    m.choose(.name, "task")
    #expect(c.layoutStore.value.naming == .task)
    #expect((c.viewState.body?.lines?.lines ?? []).compactMap(\.face).allSatisfy { $0.project == nil })
    m.reset()
    c.exitCustomize()
  }
}
