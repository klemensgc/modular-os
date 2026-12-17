// Wcięcie wersji testowej, trasa kliknięcia: akcja wiersza „Others” (ta sama, którą woła przycisk w widoku) rozwija
// i zwija szufladę w miejscu; widok z filtrami (tryb `.more`) jest nieosiągalny żadną drogą kontrolera. Ustawienia
// wcięcia (`NotchLayoutStore`) kontroler obserwuje: zmiana silnika i ciszy przelicza listę od razu, także pod kursorem.
import CoreGraphics
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite("Wcięcie · Others w miejscu, bez widoku z filtrami")
struct WciecieOthersAppTests {
  @Test func klikOthersRozwijaIZwija() {
    let c = WidgetController()
    let a = c.makeActions()
    #expect(!c.interaction.othersOpen && c.interaction.mode == .lines)
    a.more()
    #expect(c.interaction.othersOpen && c.interaction.mode == .lines)
    a.more()
    #expect(!c.interaction.othersOpen && c.interaction.mode == .lines)
  }

  @Test func ustawieniaWcieciaPrzeliczajaListeOdRazu() throws {
    let now: Double = 50_000_000
    func agent(_ id: String, _ group: String, ago: Double, provider: String? = nil) -> WidgetAgent {
      var a = WidgetAgent(id: id, name: id, group: group, lastActive: now - ago, inPlugin: true)
      a.provider = provider
      return a
    }
    let c = WidgetController()
    c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    let screen = NotchScreenInfo(
      displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
      auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
      auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))
    c.useGeometryForTests(try #require(NotchGeometry(screen: screen)))
    c.linkChanged(.up)
    var s = AgentsSnapshot(now: now, agents: [agent("cc", "working", ago: 1_000),
                                              agent("cx", "working", ago: 2_000, provider: "codex"),
                                              agent("old", "done", ago: 2 * WidgetQuiet.after)])
    s.mine = WidgetMine(visible: ["cc", "cx", "old"])
    s.mine?.unseenKnown = true
    s.glauka = false
    c.received(s)
    c.toggleKeepOpen()
    func ids() -> [String] { c.viewState.body?.lines?.lines.compactMap(\.agentId) ?? [] }
    #expect(ids() == ["cc", "cx"] && c.viewState.body?.lines?.more?.count == 1)
    c.layoutStore.update { $0.agents = .claude }
    #expect(ids() == ["cc"] && c.viewState.body?.lines?.more?.count == 1, "Codex znika z listy i z „Others”")
    c.layoutStore.update { $0.agents = .both; $0.quiet = .keep }
    #expect(ids() == ["cc", "cx", "old"] && c.viewState.body?.lines?.more == nil, "cisi na dole listy")
    c.layoutStore.update { $0.quiet = .hide }
    #expect(ids() == ["cc", "cx"] && c.viewState.body?.lines?.more == nil, "cisi znikają")
  }

  @Test func widokZFiltramiNieosiagalny() {
    #expect(WidgetController.moreViewEnabled == false)
    let c = WidgetController()
    c.setMode(.more)
    #expect(c.interaction.mode == .lines)
    // „‹ back” i nagłówek rozłożonej linii prowadzą do listy, nie do widoku z filtrami.
    let a = c.makeActions()
    a.back()
    a.openHeader()
    #expect(c.interaction.mode == .lines)
  }
}
