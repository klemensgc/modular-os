// Lista przy wcięciu z prototypu B (WP-NOTCH-DOPASOWANIE §6): najświeższa sesja u góry („Newest”) albo najpierw
// czekające („Needs you”), zamrożenie rozwiniętej listy, „Others” tylko dla bezczynnych (ciche > 60 min, ukryte gestem,
// przebiegi w tle) — aktywna sesja Codexa nie ląduje w „Others” także w trybie kart wtyczki — ciche na dole albo wcale,
// lista bez limitu wierszy (przewija się pod sufitem), filtr silnika (lista, „Others”, karty; menu sygnetu bez filtra),
// silnik z `provider`/`client`, wiek „Nm”/„Nh”, części wiersza (projekt nieucinany, status domyślnie wyłączony).
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private let now: Double = 50_000_000
private let min: Double = 60_000

private func agent(_ id: String, _ group: String, ago: Double, project: String = "landing", task: String? = nil,
                   provider: String? = nil, client: String? = nil) -> WidgetAgent {
  var a = WidgetAgent(id: id, name: task ?? "Task \(id)", group: group, detailKind: group == "needs" ? "asked" : "doing",
                      detailText: group == "working" ? "Testing" : "Done", lastActive: now - ago * min, inPlugin: false)
  a.project = WidgetProjectRef(id: "proj:\(project)", label: project)
  a.provider = provider
  a.client = client
  return a
}

private func asking(_ a: WidgetAgent, _ text: String = "Push to main?") -> WidgetAgent {
  var x = a
  x.question = WidgetAgentQuestion(text: text, options: [WidgetQuestionOption(label: "Yes"), WidgetQuestionOption(label: "No")],
                                   requestId: "q-\(a.id)")
  return x
}

private func model(_ agents: [WidgetAgent], visible: [String]? = nil, others: [String] = [],
                   pins: [String: WidgetPin] = [:]) -> WidgetModel {
  var s = AgentsSnapshot(now: now, agents: agents)
  s.mine = WidgetMine(visible: visible ?? agents.map(\.id).filter { !others.contains($0) }, others: others, pins: pins)
  s.mine?.unseenKnown = true
  return WidgetModel(snapshot: s)
}

private func body(_ m: WidgetModel, layout: NotchLayout = .default, interaction i: WidgetInteraction = WidgetInteraction(),
                  hidden: Set<String> = [], ceiling: CGFloat = WidgetLineLayout.listCeiling) -> WidgetLinesBody {
  var r3 = WidgetR3Context()
  r3.layout = layout
  r3.hiddenAgents = hidden
  r3.ceiling = ceiling
  return WidgetLines.body(model: m, interaction: i, link: .up, follow: nil, r3: r3, keepOpen: false)
}

private func ids(_ b: WidgetLinesBody) -> [String] { b.lines.filter { $0.kind == .agent }.map(\.id) }

private func drawer(_ m: WidgetModel, layout: NotchLayout = .default, hidden: Set<String> = []) -> [String] {
  var i = WidgetInteraction()
  i.othersOpen = true
  return body(m, layout: layout, interaction: i, hidden: hidden).drawer.map(\.id)
}

/// Prototyp B (`SESS`, wiek w minutach): 6 aktywnych i 3 ciche.
private func demo() -> [WidgetAgent] {
  [
    agent("a", "working", ago: 1, project: "billing-api", task: "Refund webhook", provider: "codex"),
    agent("b", "working", ago: 3, project: "landing", task: "Hero copy"),
    asking(agent("c", "needs", ago: 6, project: "mobile-app", task: "Offline sync", provider: "codex"), "SQLite or plain files?"),
    agent("d", "done", ago: 12, project: "research", task: "Pricing survey"),
    asking(agent("e", "needs", ago: 18, project: "landing", task: "Footer links")),
    agent("f", "done", ago: 24, project: "billing-api", task: "Invoice PDF", provider: "codex"),
    agent("g", "done", ago: 128, project: "research", task: "Competitor notes"),
    agent("h", "done", ago: 190, project: "mobile-app", task: "Icon set", provider: "codex"),
    agent("i", "done", ago: 310, project: "landing", task: "Old A/B test"),
  ]
}

@Suite("Wcięcie · kolejność i Others (prototyp B)")
struct WciecieKolejnoscTests {
  @Test func newestNajswiezszyUGory() {
    // Usługa daje inną kolejność (pilność): aplikacja układa po ostatnim ruchu.
    let m = model(demo(), visible: ["e", "c", "d", "b", "a", "f", "g", "h", "i"])
    let b = body(m)
    #expect(ids(b) == ["a", "b", "c", "d", "e", "f"])
    #expect(b.more?.count == 3 && b.more?.others == "Others · 3")
    // Karta w liście: pierwsza czekająca w swoim miejscu kolejności (nie wyrwana na górę).
    #expect(b.inlineCardId == "c")
  }

  @Test func remisPrzypietyPotemKolejnoscUslugi() {
    let m = model([agent("x", "working", ago: 5), agent("y", "working", ago: 5), agent("z", "working", ago: 5)],
                  visible: ["x", "y", "z"], pins: ["z": WidgetPin(pinned: true, bell: false)])
    #expect(ids(body(m)) == ["z", "x", "y"])
  }

  @Test func needsCzekajacePierwsze() {
    let m = model(demo())
    let b = body(m, layout: NotchLayout(order: .needs))
    #expect(ids(b) == ["c", "e", "a", "b", "d", "f"])
  }

  @Test func zamrozenieNiePrzestawia() {
    var agents = demo()
    let m0 = model(agents)
    var i = WidgetInteraction()
    i.freeze.hold(body(m0))
    // „f” rusza się (najświeższy), „a” kończy: lista pod kursorem stoi.
    agents[5].lastActive = now
    agents[0].group = "done"
    let b = body(model(agents), interaction: i)
    #expect(ids(b) == ["a", "b", "c", "d", "e", "f"])
    // Po zwinięciu (bez zamrożenia) kolejność liczy się od nowa.
    #expect(ids(body(model(agents))).first == "f")
  }

  @Test func nowyWZamrozeniuNaDoleListy() {
    var agents = demo()
    var i = WidgetInteraction()
    i.freeze.hold(body(model(agents)))
    agents.append(agent("n", "working", ago: 0, project: "landing", task: "New one"))
    let b = body(model(agents), interaction: i)
    #expect(ids(b) == ["a", "b", "c", "d", "e", "f", "n"])
    #expect(b.more?.count == 3, "nowy nie trafia do Others")
  }

  @Test func aktywnyCodexNieWOthers() {
    // Tryb kart wtyczki (karta z agentem), sesja Codexa spoza kart w „others” usługi, obejrzana tura sprzed 10 min.
    var card = agent("p:1", "working", ago: 2, project: "landing", task: "Card")
    card.cardOrder = 0
    card.inPlugin = true
    let codex = agent("c:1", "done", ago: 10, project: "billing-api", task: "Codex work", provider: "codex", client: "codex-app")
    let m = model([card, codex], visible: ["p:1"], others: ["c:1"])
    let b = body(m)
    #expect(ids(b) == ["p:1", "c:1"])
    #expect(b.more == nil)
    #expect(b.lines.last?.engine == .codex && b.lines.last?.face?.engine == .codex)
  }

  @Test func cichyPo60MinWOthers() {
    let m = model([agent("a", "done", ago: 59), agent("b", "done", ago: 60), agent("c", "idle", ago: 90),
                   agent("d", "working", ago: 500)])
    #expect(ids(body(m)) == ["a", "d"])
    #expect(drawer(m) == ["b", "c"])
  }

  @Test func przypietyNigdyCichy() {
    let m = model([agent("a", "done", ago: 300), agent("b", "done", ago: 300)], pins: ["a": WidgetPin(pinned: true, bell: false)])
    #expect(ids(body(m)) == ["a"])
    #expect(drawer(m) == ["b"])
    // Czekająca decyzja też nigdy nie jest cicha.
    #expect(ids(body(model([asking(agent("q", "needs", ago: 400))]))) == ["q"])
  }

  @Test func tloWOthers() {
    let m = model([agent("a", "working", ago: 1), agent("bg", "working", ago: 0, client: "background")])
    #expect(ids(body(m)) == ["a"])
    #expect(drawer(m) == ["bg"])
  }

  @Test func ukrytyGestemWOthers() {
    let m = model([asking(agent("a", "needs", ago: 1)), agent("b", "working", ago: 2)])
    let b = body(m, hidden: ["a"])
    #expect(ids(b) == ["b"] && b.inlineCardId == nil)
    #expect(drawer(m, hidden: ["a"]) == ["a"])
  }

  @Test func keepDoklejaNaDol() {
    let b = body(model(demo()), layout: NotchLayout(quiet: .keep))
    #expect(ids(b) == ["a", "b", "c", "d", "e", "f", "g", "h", "i"])
    #expect(b.more == nil)
  }

  @Test func hideUsuwaCiche() {
    let m = model(demo())
    let b = body(m, layout: NotchLayout(quiet: .hide))
    #expect(ids(b) == ["a", "b", "c", "d", "e", "f"] && b.more == nil)
    // W „Others” zostają tylko ukryte gestem i tło.
    #expect(drawer(m, layout: NotchLayout(quiet: .hide), hidden: ["a"]) == ["a"])
  }

  @Test func ponadPiecWierszyBezOthers() {
    let agents = (0..<14).map { agent("w\($0)", "working", ago: Double($0)) }
    let m = model(agents)
    let b = body(m, ceiling: 300)
    #expect(ids(b).count == 14 && b.more == nil)
    let bodyMax = WidgetLineLayout.bodyMax(band: 38, ceiling: 300)
    #expect(b.linesScrolls && b.height <= bodyMax)
    #expect(b.linesHeight == bodyMax - WidgetLineLayout.listPadTop - WidgetLineLayout.listPadBottom)
    // Mieści się: bez przewijania, wysokość = suma wierszy.
    let small = body(model(Array(agents.prefix(6))))
    #expect(!small.linesScrolls && small.linesHeight == 6 * WidgetLineLayout.listRow)
    #expect(small.height == WidgetLineLayout.listHeight(rows: Array(repeating: WidgetLineLayout.listRow, count: 6), title: false))
  }

  @Test func filtrSilnikaChowaWierszeIKarty() {
    let m = model(demo())
    let claude = NotchLayout(agents: .claude)
    let b = body(m, layout: claude)
    #expect(ids(b) == ["b", "d", "e"])
    #expect(b.more?.count == 2, "Others bez Codexa: g, i")
    #expect(drawer(m, layout: claude) == ["g", "i"])
    // Karta pytania Codexa nie otwiera się sama ani nie stoi w liście.
    #expect(b.inlineCardId == "e")
    var r3 = WidgetR3Context()
    r3.layout = NotchLayout(agents: .claude)
    let onlyCodexAsks = model([asking(agent("c", "needs", ago: 1, provider: "codex")), agent("b", "working", ago: 2)])
    #expect(WidgetLines.urgentCard(model: onlyCodexAsks, interaction: WidgetInteraction(), follow: nil, r3: r3) == nil)
    r3.layout = .default
    #expect(WidgetLines.urgentCard(model: onlyCodexAsks, interaction: WidgetInteraction(), follow: nil, r3: r3) == "c")
    // Śledzona sesja ukrytego silnika znika z kropek nad listą, grupa zostaje.
    let f = WidgetFollowState(items: [WidgetFollowItem(key: "agent:c", kind: .agent, id: "c"),
                                      WidgetFollowItem(key: "tab:t", kind: .group, id: "tab:t")])
    #expect(f.showing(claude, rows: m.rows).items.map(\.id) == ["tab:t"])
    #expect(f.showing(.default, rows: m.rows) == f)
  }

  @Test func menuCzekajacychBezFiltra() {
    var s = AgentsSnapshot(now: now, agents: [asking(agent("c", "needs", ago: 1, provider: "codex")), agent("b", "working", ago: 2)])
    s.mine = WidgetMine(visible: ["c", "b"])
    // Lista przy wcięciu chowa Codexa, menu sygnetu (licznik i czekający) liczy go dalej.
    #expect(ids(body(WidgetModel(snapshot: s), layout: NotchLayout(agents: .claude))) == ["b"])
    let menu = MenuAgents.from(s)
    #expect(menu.waitingMine == 1 && menu.waiting.map(\.id) == ["c"])
  }

  @Test func silnikZProviderIClient() {
    #expect(WidgetEngine.of(provider: "codex", client: nil) == .codex)
    #expect(WidgetEngine.of(provider: nil, client: "codex-app") == .codex)
    #expect(WidgetEngine.of(provider: "claude", client: "claude-app") == .claude)
    #expect(WidgetEngine.of(provider: nil, client: nil) == .claude)
    let a = agent("c", "working", ago: 1, provider: "codex")
    #expect(WidgetList.row(a, pin: WidgetPin(), now: now, send: nil, other: false).engine == .codex)
    #expect(WidgetEngine.codex.title == "Codex" && WidgetEngine.claude.title == "Claude Code")
  }

  @Test func wiekNmNh() {
    #expect(WidgetRowAge.text(ms: 0) == "<1m" && WidgetRowAge.text(ms: 59_999) == "<1m")
    #expect(WidgetRowAge.text(ms: 60_000) == "1m" && WidgetRowAge.text(ms: 59 * min) == "59m")
    #expect(WidgetRowAge.text(ms: 60 * min) == "1h" && WidgetRowAge.text(ms: 128 * min) == "2h")
    #expect(WidgetRowAge.text(ms: -5) == "<1m")
    #expect(WidgetRowAge.text(now: nil, lastActive: 1) == nil)
    let b = body(model(demo()))
    #expect(b.lines.compactMap { $0.face?.age } == ["1m", "3m", "6m", "12m", "18m", "24m"])
  }

  @Test func czesciWiersza() {
    let row = NotchLayout.Row.default
    #expect(WidgetRowFaceLayout.columns(row) == [6, 12, nil, nil, 28])
    #expect(WidgetRowFaceLayout.columns(NotchLayout.Row(logo: false, age: false)) == [6, nil, nil])
    #expect(WidgetRowFaceLayout.askLead(withLogo: true) == 34 && WidgetRowFaceLayout.askLead(withLogo: false) == 14)
    let b = body(model(demo()))
    // Projekt cały (bez wielokropka), zadanie osobno, status domyślnie wyłączony.
    let a = b.lines.first { $0.id == "a" }?.face
    #expect(a?.project == "billing-api" && a?.task == "Refund webhook" && a?.status == nil && a?.separator == true)
    #expect(a?.logo == true && a?.engine == .codex)
    // Czekająca sesja (nie karta) ma linię pytania i wiersz 50 pt; zwykły wiersz 34 pt.
    let e = b.lines.first { $0.id == "e" }
    #expect(e?.face?.ask == "Push to main?" && e?.height == WidgetLineLayout.askRow && WidgetLineLayout.askRow == 50)
    #expect(b.lines.first { $0.id == "b" }?.height == WidgetLineLayout.listRow)
    // Status włączony: zdanie wiersza; czekająca z linią pytania bez statusu, bez linii pytania pytanie w statusie.
    let on = body(model(demo()), layout: NotchLayout(row: NotchLayout.Row(status: true)))
    #expect(on.lines.first { $0.id == "a" }?.face?.status == "Testing")
    #expect(on.lines.first { $0.id == "e" }?.face?.status == nil)
    let noAsk = body(model(demo()), layout: NotchLayout(row: NotchLayout.Row(status: true, question: false)))
    let e2 = noAsk.lines.first { $0.id == "e" }
    #expect(e2?.face?.status == "Push to main?" && e2?.face?.ask == nil && e2?.height == WidgetLineLayout.listRow)
    // Bez projektu: samo zadanie (półgrube), bez separatora; bez zadania: sam projekt.
    let noProject = body(model(demo()), layout: NotchLayout(row: NotchLayout.Row(project: false))).lines.first { $0.id == "a" }?.face
    #expect(noProject?.project == nil && noProject?.task == "Refund webhook" && noProject?.taskLeads == true)
    let noTask = body(model(demo()), layout: NotchLayout(row: NotchLayout.Row(task: false))).lines.first { $0.id == "a" }?.face
    #expect(noTask?.project == "billing-api" && noTask?.task == nil && noTask?.separator == false)
    let bare = body(model(demo()), layout: NotchLayout(row: NotchLayout.Row(logo: false, age: false))).lines.first?.face
    #expect(bare?.logo == false && bare?.age == nil)
  }
}
