// WP-3.0-OBSERWACJA: agenci i workflowy Claude Code przy wcięciu. Układ ze zrzutu odtworzony na zmyślonych danych:
// nieśledzona rozmowa ma skończony przebieg (2 agentów) i biegnący (3 agentów naraz w trzech fazach). Do tego fazy
// równoległe, nieudany agent, agenci w tle, cisza, „+N”, zamrożona wysokość i demon bez nowych pól.
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private let now: Double = 50_000_000
private let min60: Double = 60_000

private func agentJSON(_ id: String, _ label: String, phase: String? = "a", state: String = "running", ago: Double = 4,
                       moved: Double = 0.2, action: String? = "Reading notes.md", tokens: Int = 259_000) -> [String: Any] {
  var o: [String: Any] = ["id": id, "label": label, "state": state, "startedAt": now - ago * min60,
                          "movedAt": now - moved * min60, "tokens": tokens, "model": "demo"]
  if let phase { o["phase"] = phase } else { o["type"] = "general-purpose" }
  if let action { o["action"] = action }
  return o
}

private let plan: [String: Any] = [
  "id": "wf_plan", "name": "demo-plan", "state": "done", "outcome": "completed", "total": 2, "done": 2,
  "startedAt": now - 20 * min60, "updatedAt": now - 6 * min60, "endedAt": now - 6 * min60,
  "phases": [["title": "Plan", "total": 1, "done": 1, "running": 0], ["title": "Review", "total": 1, "done": 1, "running": 0]],
]

private func build(agents: [[String: Any]]? = nil) -> [String: Any] {
  ["id": "wf_build", "name": "demo-build", "state": "running", "total": 3, "done": 0, "startedAt": now - 4 * min60,
   "updatedAt": now - 1_000, "tokens": 777_000,
   "phases": ["Engine", "Service", "App"].map { ["title": $0, "total": 1, "done": 0, "running": 1] },
   "agents": agents ?? [agentJSON("a1", "engine", phase: "Engine"), agentJSON("a2", "service", phase: "Service"),
                        agentJSON("a3", "app", phase: "App", action: nil)]]
}

private func snapshot(workflows: [[String: Any]], subagents: [[String: Any]] = [], group: String = "working",
                      planEnd: Bool = true, seen: Bool = false, follow: [[String: Any]] = []) throws -> AgentsSnapshot {
  var row: [String: Any] = ["id": "p:1", "sessionId": "s1", "name": "Deck", "group": group, "inPlugin": true,
                            "lastActive": now - 1_000, "workflows": workflows]
  if !subagents.isEmpty { row["subagents"] = subagents }
  let ends: [[String: Any]] = planEnd ? [[
    "id": "wf_plan", "rowId": "p:1", "sessionId": "s1", "name": "demo-plan", "outcome": "completed",
    "startedAt": now - 20 * min60, "endedAt": now - 6 * min60, "phases": ["done": 2, "total": 2],
    "agents": ["done": 2, "total": 2], "seenAt": seen ? now - min60 : NSNull(),
  ]] : []
  let root: [String: Any] = ["now": now, "agents": [row], "mine": ["visible": ["p:1"], "others": []],
                             "workflowEnds": ends, "follow": ["max": 5, "items": follow]]
  return try AgentsSnapshot.decode(JSONSerialization.data(withJSONObject: root))
}

private func state(_ s: AgentsSnapshot, reason: WidgetExpandReason? = nil, hidden: WidgetHiddenWorkflows = .init(),
                   interaction: WidgetInteraction = WidgetInteraction(), edit: (inout WidgetR3Context) -> Void = { _ in }) -> WidgetViewState {
  let m = WidgetModel(snapshot: s)
  var r3 = WidgetR3Context()
  r3.follow = m.follow
  r3.glaukaCharacter = false
  r3.hidden = hidden
  edit(&r3)
  return WidgetViewState.make(model: m, reason: reason, flow: AlarmFlow(), link: .up, interaction: interaction, r3: r3)
}

private func band(_ s: WidgetViewState) -> [WidgetFollowLine] {
  for i in s.left + s.right { if case let .followRows(l, _) = i { return l } }
  return []
}

private func endMarks(_ s: WidgetViewState) -> [String] {
  (s.left + s.right).compactMap { if case let .endMark(id, _, _, _) = $0 { return id }; return nil }
}

private func card(_ s: AgentsSnapshot, _ i: WidgetInteraction = WidgetInteraction()) throws -> WidgetLine {
  try #require(state(s, reason: .hover, interaction: i).body?.lines?.lines.first)
}

@Suite("Obserwacja agentów · pas przy wcięciu")
struct ObserwacjaPasTests {
  /// Układ ze zrzutu: pas pokazuje 0/3 biegnącego przebiegu, nie „✓ 2/2” skończonego. Rozmowa nie jest śledzona.
  @Test(arguments: [false, true]) func ukladZeZrzutu(seen: Bool) throws {
    let s = state(try snapshot(workflows: [plan, build()], seen: seen))
    let l = try #require(band(s).first)
    #expect(l.id == "p:1" && l.live && l.label == "0/3" && l.line && l.hue == .cu)
    #expect(l.phases?.map(\.state) == [.phaseNow, .phaseNow, .phaseNow])
    #expect(endMarks(s).isEmpty && s.leftKind == .workflow)
  }

  /// To samo u śledzonej: jeden przebieg z liczbą, a nie odcinki starego i nowego. Śledzone ma pierwszeństwo przed
  /// biegnącą pracą innych rozmów.
  @Test func sledzona() throws {
    let item: [String: Any] = ["key": "agent:s1", "kind": "agent", "id": "p:1", "name": "Deck", "at": 1, "present": true,
                               "state": "working", "agents": ["p:1"],
                               "progress": ["kind": "workflow", "id": "wf_build", "label": "1/3", "fraction": 0]]
    let s = state(try snapshot(workflows: [plan, build()], follow: [item]))
    let l = try #require(band(s).first)
    #expect(!l.live && l.segments == nil && l.label == "0/3" && s.leftKind == .focus)
    var other = item
    (other["key"], other["id"], other["agents"], other["state"]) = ("agent:s9", "p:9", ["p:9"], "idle")
    other["progress"] = nil
    #expect(band(state(try snapshot(workflows: [build()], planEnd: false, follow: [other]))).map(\.id) == ["p:9"])
  }

  /// Koniec, po którym nic nowego nie ruszyło, stoi jak dotąd; liczba to agenci. Równoległy przebieg, który ruszył
  /// przed końcem, nie zabiera człowiekowi znaku tego końca: oba są odcinkami jednej linii.
  @Test func koniecZostaje() throws {
    #expect(endMarks(state(try snapshot(workflows: [plan], group: "done"))) == ["wf_plan"])
    var early = build()
    early["startedAt"] = now - 15 * min60
    #expect(band(state(try snapshot(workflows: [plan, early]))).first?.segments?.map(\.state) == [.done, .running])
  }

  /// Wznowiony przebieg biegnie pod tym samym `id`, które księga zna jako skończone; rozmowa mogła też dostać nowe
  /// `rowId`. W obu przypadkach stary koniec znika od razu.
  @Test func wznowionyINoweIdWiersza() throws {
    var again = build()
    again["id"] = "wf_plan"
    let s = state(try snapshot(workflows: [again]))
    #expect(endMarks(s).isEmpty && band(s).first?.label == "0/3" && band(s).first?.segments == nil)
    var snap = try snapshot(workflows: [plan, build()])
    snap.workflowEnds?[0].rowId = "p:0"
    #expect(endMarks(state(snap)).isEmpty && band(state(snap)).first?.label == "0/3")
  }

  /// „Dismiss” zdejmuje wiersz nieśledzonej do końca przebiegu i nie przywraca starego końca.
  @Test func dismiss() throws {
    let snap = try snapshot(workflows: [plan, build()])
    let sign = try #require(band(state(snap)).first?.sign)
    var h = WidgetHiddenWorkflows()
    h.hide(sign)
    let s = state(snap, hidden: h)
    #expect(band(s).isEmpty && endMarks(s).isEmpty)
    h.prune(WidgetModel(snapshot: snap))
    #expect(h.runs == ["wf_build"])
  }

  /// Agent w tle bez workflowu: linia bez miary i bez liczby (Claude Code też jej nie podaje), także po skończonej
  /// turze rozmowy; da się go zdjąć. Skończony agent nie zajmuje pasa.
  @Test func agentWTle() throws {
    let bg = agentJSON("b1", "Check the docs", phase: nil, ago: 21)
    let snap = try snapshot(workflows: [], subagents: [bg], group: "done", planEnd: false)
    let s = state(snap)
    let l = try #require(band(s).first)
    #expect(l.line && l.label == nil && l.fraction == nil && l.phases == nil && l.hue == .cu && l.runIds == ["b1"])
    var h = WidgetHiddenWorkflows()
    h.hide(try #require(l.sign))
    h.prune(WidgetModel(snapshot: snap))
    #expect(h.runs == ["b1"] && band(state(snap, hidden: h)).isEmpty)
    let done = agentJSON("b1", "Check the docs", phase: nil, state: "done")
    #expect(band(state(try snapshot(workflows: [], subagents: [done], group: "done", planEnd: false))).isEmpty)
  }

  /// Ukryta rozmowa nie wchodzi do pasa; słowa pod pasem mówią liczbą agentów i bez „Following:”.
  @Test func ukrytaISlowa() throws {
    let snap = try snapshot(workflows: [plan, build()])
    #expect(band(state(snap) { $0.hiddenAgents = ["p:1"] }).isEmpty)
    var i = WidgetInteraction()
    i.wingHover = WidgetWingHover(target: .follow("p:1"), x: 10)
    #expect(state(snap, interaction: i).tabHover?.name == "Workflow running · demo-build · 0/3 agents")
    let bg = agentJSON("b1", "Check the docs", phase: nil)
    let one = try snapshot(workflows: [], subagents: [bg], planEnd: false)
    #expect(state(one, interaction: i).tabHover?.name == "Agent running · Check the docs")
    i.wingHover = WidgetWingHover(target: .end("wf_plan"), x: 10)
    let ended = try snapshot(workflows: [plan], group: "done")
    #expect(state(ended, interaction: i).tabHover?.name == "Workflow finished · demo-plan · 2/2 agents")
  }
}

@Suite("Obserwacja agentów · rozwinięta karta")
struct ObserwacjaKartaTests {
  @Test func przebiegIAgenci() throws {
    let l = try card(try snapshot(workflows: [plan, build()]))
    let rows = l.stackFit.rows
    #expect(l.stackRows == 4 && rows.count == 4 && l.height == WidgetLineLayout.listRow + 4 * WidgetLineLayout.stackRow)
    guard case let .run(r) = rows[0], case let .step(a) = rows[1], case let .step(c) = rows[3] else {
      Issue.record("układ wierszy: \(rows)")
      return
    }
    #expect(r.shortName == "demo-build" && r.facts == ["0/3 agents", "4m", "777k tokens"])
    #expect(a == WidgetAgentRow(id: "a1", label: "engine", note: "Reading notes.md", clock: "4m"))
    #expect(c.label == "app" && c.note == nil)
  }

  /// Cisza od 5 minut zamiast czynności, tuż przed progiem jeszcze czynność; nieudany zostaje, skończony znika.
  @Test func ciszaPorazkaKoniec() throws {
    let agents = [agentJSON("q", "engine", ago: 12, moved: 7), agentJSON("n", "service", moved: 4.9),
                  agentJSON("f", "app", state: "failed"), agentJSON("d", "docs", state: "done")]
    let rows = try card(try snapshot(workflows: [build(agents: agents)], planEnd: false)).stackFit.rows
    #expect(rows.dropFirst() == [
      .step(WidgetAgentRow(id: "q", label: "engine", note: "quiet 7m", tone: .quiet, clock: "12m")),
      .step(WidgetAgentRow(id: "n", label: "service", note: "Reading notes.md", clock: "4m")),
      .step(WidgetAgentRow(id: "f", label: "app", note: "failed", tone: .failed)),
    ])
  }

  /// Agent w tle to taki sam wiersz bez nagłówka, przed przebiegiem.
  @Test func agentWTle() throws {
    let bg = agentJSON("b1", "Check the docs", phase: nil, ago: 21)
    let only = try card(try snapshot(workflows: [], subagents: [bg], planEnd: false))
    let row = WidgetStackRow.agent(WidgetAgentRow(id: "b1", label: "Check the docs", note: "Reading notes.md", clock: "21m"))
    #expect(only.stackFit.rows == [row])
    let both = try card(try snapshot(workflows: [build()], subagents: [bg], planEnd: false))
    #expect(both.stackFit.rows.first == row && both.stackFit.rows.count == 5)
  }

  /// Sześciu naraz: cztery wiersze i „+2”; cichy z końca listy nie ginie w „+N”.
  @Test func szesciu() throws {
    let six = (1...6).map { agentJSON("a\($0)", "part \($0)", moved: $0 == 6 ? 8 : 0.1) }
    let l = try card(try snapshot(workflows: [build(agents: six)], planEnd: false))
    let ids = l.stackFit.rows.compactMap { r -> String? in if case let .step(a) = r { return a.id }; return nil }
    #expect(l.stackRows == 6 && ids == ["a1", "a2", "a3", "a6"] && l.stackFit.rows.last == .more(2))
  }

  /// Najechanie trzyma wysokość: ubyło agentów = puste wiersze, przybyło = „+N”.
  @Test func bezSkokow() throws {
    var i = WidgetInteraction()
    let three = try snapshot(workflows: [build()], planEnd: false)
    i.freeze.hold(state(three, reason: .hover).body?.lines)
    let one = try card(try snapshot(workflows: [build(agents: [agentJSON("a1", "engine")])], planEnd: false), i)
    #expect(one.stackRows == 4 && one.stackFit.rows.suffix(2) == [.blank, .blank])
    let six = try card(try snapshot(workflows: [build(agents: (1...6).map { agentJSON("a\($0)", "part") })], planEnd: false), i)
    #expect(six.stackRows == 4 && six.stackFit.rows.count == 4 && six.stackFit.rows.last == .more(4))
    let none = try card(try snapshot(workflows: [], planEnd: false), i)
    #expect(none.stackFit.rows == Array(repeating: .blank, count: 4))
  }

  /// Jeden zamrożony wiersz pokazuje treść, nie samo „+N”.
  @Test func jedenWiersz() {
    let crew = (1...3).map { WidgetAgentRow(id: "b\($0)", label: "b\($0)") }
    #expect(WidgetWorkflowStack.fit([], crew: crew, rows: 1).rows == [.agent(crew[0])])
    #expect(WidgetWorkflowStack.fit([], crew: crew, rows: 2).rows == [.agent(crew[0]), .more(2)])
    #expect(WidgetWorkflowStack.fit([], crew: crew, rows: 0).rows.isEmpty)
    var m = WidgetWorkflowMini(id: "w", name: "build")
    m.agents = crew
    #expect(WidgetWorkflowStack.fit([m], rows: 1).rows == [.run(m)])
  }
}

@Suite("Obserwacja agentów · dane usługi")
struct ObserwacjaDekoderTests {
  /// Usługa bez nowych pól: liczba agentów i nazwa przebiegu są, wierszy agentów, tokenów i zgadywania nie ma.
  @Test func staraUsluga() throws {
    var old = build()
    old["agents"] = nil
    old["tokens"] = nil
    old["running"] = [["label": "engine", "phase": "Engine", "tool": "npm run secret"]]
    let snap = try snapshot(workflows: [plan, old])
    #expect(band(state(snap)).first?.label == "0/3")
    let rows = try card(snap).stackFit.rows
    guard rows.count == 1, case let .run(r) = rows[0] else { Issue.record("\(rows)"); return }
    #expect(r.facts == ["0/3 agents", "4m"])
  }

  /// Zły kształt wpisu gubi tylko ten wpis albo to pole, nigdy wiersz rozmowy.
  @Test func zlyKsztalt() throws {
    var odd = agentJSON("ok", "engine\n  part", action: "__init__.py")
    odd["tokens"] = "many"
    odd["movedAt"] = ["x"]
    let agents: [[String: Any]] = [odd, ["label": "no id", "state": "running"], agentJSON("x", "x", state: "paused")]
    let snap = try snapshot(workflows: [build(agents: agents)], planEnd: false)
    #expect(snap.droppedRows == 0)
    let a = try #require(snap.agents.first?.workflowRuns.first?.agents)
    #expect(a.map(\.id) == ["ok"] && a[0].label == "engine part" && a[0].action == "__init__.py")
    #expect(a[0].tokens == nil && a[0].movedAt == nil && a[0].quietMs(now: now) == nil)
    #expect(snap.agents.first?.workflow?.name == "demo-build")
  }

  /// Sama nazwa narzędzia jako zdanie; opis i nazwa pliku bez zmian; nieznane narzędzie po swojemu.
  @Test func czynnosc() {
    let raw = ["Bash", "mcp__demo__send", "Run the tests", "notes.md", "Oracle"]
    #expect(raw.map { WidgetSubagent(id: "a", action: $0).doing }
      == ["Running a command", "Using a tool", "Run the tests", "notes.md", "Oracle"])
    #expect(WidgetSubagent(id: "a").doing == nil)
  }

  @Test func tokeny() {
    #expect([940, 777_000, 289_100, 999_600, 1_240_000, 2_000_000].map(WidgetTokenCount.text)
      == ["940 tokens", "777k tokens", "289k tokens", "1M tokens", "1.2M tokens", "2M tokens"])
  }

  /// Fazy równoległe: bieżąca jest każda z pracującym agentem, domknięta zielona także za nimi, nierozpoczęta pusta.
  @Test func fazyRownolegle() throws {
    func ph(_ t: Int, _ d: Int, _ r: Int) -> WidgetWorkflowPhase { WidgetWorkflowPhase(total: t, done: d, running: r) }
    let w = WidgetWorkflow(total: 5, done: 2, phases: [ph(2, 1, 1), ph(1, 1, 0), ph(2, 0, 2), ph(0, 0, 0)], id: "w")
    let s = try #require(WidgetWorkflowPhases.segments(w))
    #expect(s.map(\.state) == [.phaseNow, .phaseDone, .phaseNow, .phaseNext] && s[0].fraction == 0.5)
    #expect(w.fraction == 1.5 / 4)
  }
}

/// Prawdziwa odpowiedź usługi z piaskownicy (pisze ją i pilnuje jej kształtu `core/packages/daemon/src/
/// agent-observe.integration.test.ts`) przez dekoder aplikacji aż do pasa i karty.
@Suite("Obserwacja agentów · styk z usługą")
struct ObserwacjaStykTests {
  private func live() throws -> AgentsSnapshot {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    return try AgentsSnapshot.decode(Data(contentsOf: root
      .appendingPathComponent("core/packages/daemon/src/core/fixtures/api-agents-observe.json")))
  }

  @Test func odpowiedzUslugi() throws {
    let snap = try live()
    let a = try #require(snap.agents.first)
    #expect(snap.droppedRows == 0 && a.workflowRuns.map(\.id) == ["wf_build-1", "wf_plan-1"])
    let run = a.workflowRuns[0]
    #expect(run.tokens == 777_100 && run.agents.map(\.id) == ["e1", "a1", "s1"] && a.workflowRuns[1].agents.map(\.state) == [.done, .done])
    #expect(run.agents.allSatisfy { $0.phase != nil && $0.startedAt != nil && $0.movedAt != nil && $0.tokens != nil && $0.model == "opus 5.6" })
    let bg = try #require(a.subagents.first)
    #expect(bg.type == "general-purpose" && bg.title == "Rename the pages" && bg.action == "plan.md" && bg.tokens == 289_100)

    let s = state(snap)
    let l = try #require(band(s).first)
    #expect(l.live && l.label == "0/3" && l.phases?.map(\.state) == [.phaseNow, .phaseNow, .phaseNow, .phaseNext] && endMarks(s).isEmpty)
    let rows = try card(snap).stackFit.rows
    guard rows.count == 5, case let .agent(b) = rows[0], case let .run(r) = rows[1] else { Issue.record("\(rows)"); return }
    #expect(b.clock == "21m" && b.note == "plan.md" && r.shortName == "demo-build" && r.facts == ["0/3 agents", "4m", "777k tokens"])
    #expect(rows.dropFirst(2).map { if case let .step(x) = $0 { return "\(x.label): \(x.note ?? "")" }; return "" }
      == ["engine: Build the engine", "app: Card.swift", "service: Running a command"])
  }
}
