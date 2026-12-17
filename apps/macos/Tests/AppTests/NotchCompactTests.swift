// Ten sam panel, co w aplikacji. Bez pokazywania okna, ruchu prawdziwym kursorem ani połączenia z usługą.
import AppKit
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor @Suite struct NotchCompactTests {
  private func geometry() throws -> NotchGeometry {
    let screen = NotchScreenInfo(isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
      safeAreaTop: 32, auxiliaryTopLeft: CGRect(x: 0, y: 1085, width: 771.5, height: 32),
      auxiliaryTopRight: CGRect(x: 956.5, y: 1085, width: 771.5, height: 32), menuBarHeight: 33)
    var metrics = NotchMetrics()
    metrics.fitToNotch = true
    return try #require(NotchGeometry(screen: screen, metrics: metrics))
  }

  @Test func kameraRozwijaPanelBezPrzechwytywaniaIkonTakzePodczasZwijania() throws {
    let g = try geometry()
    let panel = NotchPanel()
    let open = g.shellFrames(expanded: true, bodyHeight: 160, left: 77, right: 216)
    let rest = g.shellFrames(expanded: false, bodyHeight: 0, left: 77, right: 216)
    let big = g.panelFrame(forShell: open.shell)
    let small = g.panelFrame(forShell: rest.shell)
    for (frames, host) in [(rest, small), (open, big), (rest, big), (rest, small)] {
      panel.apply(panelFrame: host, shellFrame: frames.shell, cornerRadius: 14, ear: 0, camera: frames.camera)
      #expect(!panel.isVisible)
      for x: CGFloat in [668, 707, 743.5, g.notch.minX - 0.5, g.notch.maxX, g.notch.maxX + 0.5, 1007.75] {
        let point = CGPoint(x: x, y: g.notch.midY)
        #expect(!panel.mouseArea(contains: point))
        #expect(panel.shell.hitTest(panel.convertPoint(fromScreen: point)) == nil)
      }
      let center = CGPoint(x: g.notch.midX, y: g.notch.midY)
      #expect(panel.mouseArea(contains: center))
      #expect(panel.mouseArea(contains: CGPoint(x: center.x, y: g.notch.minY - 0.5)) == (frames == open))
      #expect(panel.mouseArea(contains: CGPoint(x: center.x, y: open.shell.midY)) == (frames == open))
      if frames == open {
        #expect(!panel.mouseArea(contains: CGPoint(x: open.shell.minX + 1, y: open.shell.maxY - 1)))
        #expect(panel.mouseArea(contains: CGPoint(x: open.shell.minX + 14, y: open.shell.maxY - 1)))
        for y in stride(from: center.y, through: open.shell.midY, by: -0.5) {
          #expect(panel.mouseArea(contains: CGPoint(x: center.x, y: y)))
        }
        let anchors = g.wingAnchors(left: 77, right: 216)
        for wing in [anchors.left, anchors.right] {
          #expect(panel.mouseArea(contains: CGPoint(x: wing.midX, y: wing.midY)))
        }
      }
    }
  }

  @Test func dopasowaniePrzelaczaSzerokoscNaPrzykladachBezOtwieraniaSesji() throws {
    let c = WidgetController()
    let panel = NotchPanel()
    let g = try geometry()
    c.useGeometryForTests(g, panel: panel)
    let m = CustomizeNotchModel(mode: .full, store: NotchLayoutStore(storage: nil))
    let wide = try #require(NotchGeometry(screen: g.screen))
    m.toggleVisible = { [weak c] target in
      #expect(target == .position)
      c?.useGeometryForTests(wide, panel: panel)
    }
    #expect(c.enterCustomize(m))
    #expect(m.fitToNotch == true && c.store.canvas.camera?.width == g.notch.width)
    #expect(panel.shellOnScreen.maxY == g.screen.frame.maxY - g.screen.menuBarHeight)
    let mark = c.store.customize?.firstRowId
    #expect(mark != nil)
    WidgetHostRoot.actions(c.makeActions(), store: c.store).toggleKeepOpen()
    #expect(!c.keepOpen)
    m.toggleVisible(.position)
    #expect(m.fitToNotch == false && c.store.canvas.camera == nil)
    #expect(c.store.customize?.firstRowId == mark && c.viewState.presentation == .expanded)
    c.useGeometryForTests(g, panel: panel)
    #expect(m.fitToNotch == true)
    m.open(.onboarding)
    #expect(m.fitToNotch == nil)
    c.exitCustomize()
    #expect(!panel.isVisible && !c.keepOpen && panel.shellOnScreen == g.notch)
  }

  @Test func klikWKamereOtwieraIPonownieZamykaListe() throws {
    let controller = WidgetController()
    let panel = NotchPanel()
    let g = try geometry()
    controller.useGeometryForTests(g, panel: panel)
    let actions = controller.makeActions()
    #expect(!controller.keepOpen && panel.shellOnScreen == g.notch)
    #expect(panel.frame == g.notch.integral)
    #expect(controller.store.canvas.ear == 0 && controller.store.canvas.camera?.size == g.notch.size)
    actions.toggleKeepOpen()
    #expect(controller.keepOpen && controller.viewState.presentation == .expanded)
    let canvas = controller.store.canvas
    let camera = try #require(canvas.camera)
    #expect(camera.midX + panel.frame.minX == g.notch.midX)
    #expect(camera.height + canvas.shellHeight == panel.frame.height)
    #expect(panel.shellOnScreen.maxY == g.notch.maxY - camera.height)
    #expect(!panel.mouseArea(contains: CGPoint(x: 743.5, y: 1101)))
    actions.toggleKeepOpen()
    #expect(!controller.keepOpen && controller.viewState.presentation == .resting)
    #expect(panel.shellOnScreen == g.notch && !panel.isVisible)
  }

  @Test func wierszeLiczaPunktyOdGoryOknaRazemZKamera() throws {
    let panel = NotchPanel()
    let c = WidgetController()
    let g = try geometry()
    let agents = ["Calendar", "Notes"].map { WidgetAgent(id: $0, name: $0, group: "working", inPlugin: true) }
    var snap = AgentsSnapshot(now: 1_000_000, agents: agents)
    snap.mine = WidgetMine(visible: agents.map(\.id), others: [], pins: [:])
    snap.glauka = false
    c.linkChanged(.up)
    c.received(snap)
    c.useGeometryForTests(g, panel: panel)
    var actions = c.makeActions()
    var rows: [String: CGRect] = [:]
    let report = actions.rowFrames
    actions.rowFrames = { rows = $0; report($0) }
    actions.toggleKeepOpen()
    let canvas = c.store.canvas
    let camera = try #require(canvas.camera)
    let view = WidgetView(state: c.viewState, canvas: canvas, animate: false, actions: actions)
    let host = NSHostingView(rootView: view)
    panel.shell.install(content: host)
    for _ in 0..<12 where rows.count != agents.count {
      host.layoutSubtreeIfNeeded()
      RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
    #expect(!panel.isVisible && rows.count == agents.count)
    for (id, frame) in rows {
      #expect(frame.minY >= camera.height + canvas.bandHeight)
      let point = CGPoint(x: panel.frame.minX + frame.midX, y: panel.frame.maxY - frame.midY)
      #expect(panel.mouseArea(contains: point) && c.lineAt(point) == id)
    }
  }
}
