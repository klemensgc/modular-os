// WP-3.0-OBSERWACJA: kadry pasa i rozwiniętej karty z agentami (prawdziwy `WidgetView`, ImageRenderer 2×, bez okien
// i bez usługi, dane zmyślone). Pliki PNG tylko z MO_OBSERWACJA_RENDERY=<katalog>; bez niej test sprawdza, że kadry
// się rysują i że klik w nieśledzoną rozmowę w pasie otwiera jej terminal.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

private let now: Double = 50_000_000
private let minute: Double = 60_000

@MainActor
@Suite("Obserwacja agentów · kadry i klik")
struct ObserwacjaAgentowRenderTests {
  private func step(_ i: Int, _ label: String, _ action: String?, ago: Double, moved: Double = 0.1,
                    state: WidgetSubagent.State = .running, type: String? = nil) -> WidgetSubagent {
    WidgetSubagent(id: "a\(i)", label: label, type: type, state: state, startedAt: now - ago * minute,
                   movedAt: now - moved * minute, action: action)
  }

  private func build(_ agents: [WidgetSubagent], done: Int = 0, tokens: Int = 777_000, ago: Double = 4) -> WidgetWorkflow {
    let running = agents.filter(\.isRunning).count
    let ph = [WidgetWorkflowPhase(total: max(1, running - 2), done: 0, running: max(1, running - 2)),
              WidgetWorkflowPhase(total: 1, done: 0, running: 1), WidgetWorkflowPhase(total: 1, done: 0, running: 1)]
    var w = WidgetWorkflow(total: agents.count + done, done: done, phases: ph, id: "wf_b", name: "release-3-build",
                           startedAt: now - ago * minute, updatedAt: now)
    w.agents = agents
    w.tokens = tokens
    return w
  }

  private func snapshot(_ run: WidgetWorkflow?, crew: [WidgetSubagent] = [], endUnseen: Bool = true) -> AgentsSnapshot {
    var a = WidgetAgent(id: "p:1", name: "Nightly build", group: "working", lastActive: now - 2 * minute, inPlugin: true)
    a.project = WidgetProjectRef(id: "app", label: "billing-app")
    a.workflow = run
    a.workflowRuns = run.map { [$0] } ?? []
    a.subagents = crew
    var b = WidgetAgent(id: "p:2", name: "Pricing page", group: "working", lastActive: now - 5 * minute, inPlugin: true)
    b.project = WidgetProjectRef(id: "web", label: "website")
    var c = WidgetAgent(id: "p:3", name: "Release notes", group: "done", lastActive: now - 12 * minute, inPlugin: true)
    c.project = WidgetProjectRef(id: "docs", label: "docs")
    var s = AgentsSnapshot(now: now, agents: [a, b, c])
    s.mine = WidgetMine(visible: ["p:1", "p:2", "p:3"], others: [])
    s.glauka = false
    s.follow = WidgetFollowState()
    s.tabs = [WidgetTab(id: "t1", name: "Main", order: 0, state: .working, open: 2),
              WidgetTab(id: "t2", name: "Docs", order: 1, state: .done, open: 1)]
    s.workflowEnds = run != nil && endUnseen
      ? [WidgetWorkflowEnd(id: "wf_p", rowId: "p:1", name: "release-3-plan", startedAt: now - 30 * minute,
                           endedAt: now - 6 * minute, phasesDone: 2, phasesTotal: 2, agentsDone: 2, agentsTotal: 2)] : []
    return s
  }

  private func image(_ s: AgentsSnapshot, _ reason: WidgetExpandReason?) throws -> (CGImage, WidgetViewState) {
    let g = try #require(NotchGeometry(screen: NotchScreenInfo(
      displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
      auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
      auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))))
    let m = WidgetModel(snapshot: s)
    var r3 = WidgetR3Context()
    r3.follow = m.follow
    r3.bandHeight = g.bandHeight
    r3.glaukaCharacter = false
    func make() -> WidgetViewState {
      WidgetViewState.make(model: m, reason: reason, flow: AlarmFlow(), link: .up, interaction: WidgetInteraction(), r3: r3)
    }
    var st = make()
    let (lw, rw) = (g.wingWidth(st.leftWing), g.wingWidth(st.rightWing))
    r3.listWidth = max(200, g.expandedWidth(left: lw, right: rw) - 2 * WidgetLineLayout.rowEdge)
    st = make()
    let shell = st.presentation == .expanded ? g.expandedShell(bodyHeight: st.bodyHeight, left: lw, right: rw)
      : g.restingShell(left: lw, right: rw)
    let panel = g.panelFrame(forShell: shell)
    let anchors = g.wingAnchors(left: lw, right: rw)
    let canvas = WidgetCanvas(shellWidth: shell.width, shellHeight: shell.height, bandHeight: g.bandHeight, radius: 14, ear: 9,
                              leftWing: lw, rightWing: rw, bandPadding: g.metrics.bandPadding, shellX: shell.minX - panel.minX,
                              leftWingX: anchors.left.minX - panel.minX, rightWingX: anchors.right.minX - panel.minX)
    let v = ZStack(alignment: .top) {
      Color(white: 0.16)
      WidgetView(state: st, canvas: canvas, animate: false)
        .frame(width: panel.width, height: canvas.shellHeight)
    }
    .frame(width: 560, height: max(80, canvas.shellHeight + 24))
    .environment(\.colorScheme, .dark)
    let r = ImageRenderer(content: v)
    r.scale = 2
    return (try #require(r.cgImage), st)
  }

  private var three: [WidgetSubagent] {
    [step(1, "engine", "Bash", ago: 4), step(2, "service", "agents-route.ts", ago: 4),
     step(3, "notch", "Read WidgetLines.swift", ago: 3)]
  }

  private var scenes: [(String, AgentsSnapshot)] {
    let bg = step(9, "Update the public site copy", "Run the worker tests", ago: 21, type: "general-purpose")
    let quiet = [step(1, "engine", "Run the engine tests", ago: 12, moved: 7), three[1],
                 step(3, "notch", nil, ago: 9, state: .failed)]
    let six = three + [step(4, "review the migration of settings from older versions", "Search the settings store", ago: 2),
                       step(5, "docs", "README.md", ago: 2), step(6, "site", "Build the site", ago: 1)]
    return [("zrzut", snapshot(build(three))), ("agent-w-tle", snapshot(nil, crew: [bg])),
            ("workflow-i-agent-w-tle", snapshot(build(three), crew: [bg])),
            ("cisza-i-porazka", snapshot(build(quiet, ago: 12), endUnseen: false)),
            ("szesciu", snapshot(build(six, done: 5, tokens: 1_840_000, ago: 74), endUnseen: false)),
            ("dwa-przebiegi", snapshot(build(six, done: 5, tokens: 1_840_000, ago: 25)))]
  }

  @Test func kadry() throws {
    let dir = ProcessInfo.processInfo.environment["MO_OBSERWACJA_RENDERY"] ?? ""
    if !dir.isEmpty { try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
    for (name, s) in scenes {
      for (suffix, reason) in [("pas", WidgetExpandReason?.none), ("karta", .hover)] {
        let (img, st) = try image(s, reason)
        #expect(st.followLine("p:1")?.live == true, "\(name)")
        guard !dir.isEmpty else { continue }
        let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(suffix).png"))
      }
    }
  }

  /// Klik w nieśledzoną rozmowę w pasie = jej terminal; menu proponuje „Pin”, a dwuklik zdejmuje znak bez żądań.
  @Test func klikWNiesledzona() throws {
    let c = WidgetController()
    var paths: [String] = []
    c.commands = WidgetCommandClient { path, _, done in
      paths.append(path)
      done(200, Data("{\"ok\":true}".utf8))
    }
    var focused: [String] = []
    c.linkChanged(.up)
    c.received(snapshot(build(three)))
    let l = try #require(c.viewState.followLine("p:1"))
    #expect(l.live && l.label == "0/3")
    let menu = c.followMenu(id: l.id, kind: l.kind, name: l.name, state: .working, customize: false, sign: l.sign)
    #expect(menu.items.map(\.title) == ["Dismiss", "", WidgetFollowCopy.follow])
    c.followRowClick("p:1", clickCount: 1)
    focused = paths
    c.followRowClick("p:1", clickCount: 2)
    #expect(c.viewState.followLine("p:1") == nil && paths == focused && c.hiddenWorkflows.runs == ["wf_b"])
  }
}
