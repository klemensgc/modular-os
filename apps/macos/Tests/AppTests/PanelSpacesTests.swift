import AppKit
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor @Suite struct PanelSpacesTests {
  @Test func paneleMogaDolaczycDoObcegoPelnegoEkranu() {
    let demo = CustomizeNotchModel(store: NotchLayoutStore(storage: nil))
    let panels: [NSPanel] = [NotchPanel(), RightSurfacePanel(root: EmptyView()), CustomizeNotchPanel(model: demo)]
    for p in panels {
      #expect(p.collectionBehavior.contains([.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]))
      #expect(!p.collectionBehavior.contains(.moveToActiveSpace))
      #expect(p.styleMask.contains(.nonactivatingPanel))
      #expect(!p.hidesOnDeactivate && !p.isVisible && !p.isKeyWindow)
    }
  }

  /// Aplikacja paska menu jest prawie zawsze nieaktywna, a wtedy AppKit domyślnie nie pokazuje podpowiedzi. Strona pełnego
  /// widoku ich potrzebuje; lista przy wcięciu nie może ich mieć, bo okienko potrafi tam utknąć (próba na żywo, 28.12.2026).
  @Test func podpowiedziSystemoweTylkoPrzyOtwartymPelnymWidoku() {
    let p = NotchPanel(), host = FullViewHost(web: FullViewWeb(frame: .zero))
    p.contentView?.addSubview(host)
    #expect(!p.allowsToolTipsWhenApplicationIsInactive)
    host.reveal(still: true)
    #expect(p.allowsToolTipsWhenApplicationIsInactive)
    host.fade(still: true)
    #expect(!p.allowsToolTipsWhenApplicationIsInactive)
  }

  /// Podpowiedzi widoku od lewej do prawej na wysokości `y`. Pytamy AppKit drogą, którą sam bierze tekst okienka;
  /// nil = system jej nie ma i nie ma czego sprawdzić.
  private func hints(_ view: some View, _ size: CGSize, y: CGFloat) -> [String]? {
    let host = NSHostingView(rootView: view.frame(width: size.width))
    let panel = NotchPanel()
    panel.setFrame(CGRect(origin: .zero, size: size), display: false)
    host.frame = CGRect(origin: .zero, size: size)
    panel.contentView = host
    host.layoutSubtreeIfNeeded()
    let manager = NSSelectorFromString("_dynamicToolTipManager"), text = NSSelectorFromString("dynamicToolTipStringAtPoint:trackingRect:")
    guard host.responds(to: manager), let m = host.perform(manager)?.takeUnretainedValue() as? NSObject, m.responds(to: text) else { return nil }
    typealias Ask = @convention(c) (AnyObject, Selector, CGPoint, UnsafeMutablePointer<CGRect>) -> Unmanaged<NSString>?
    let ask = unsafeBitCast(m.method(for: text), to: Ask.self)
    var seen: [String] = []
    for x in stride(from: 2.0, to: size.width, by: 2) {
      var r = CGRect.zero
      let t = ask(m, text, CGPoint(x: x, y: y), &r)?.takeUnretainedValue() as String? ?? "nic"
      if seen.last != t { seen.append(t) }
    }
    return seen
  }

  /// Podpowiedź na całym wierszu wygrywa w SwiftUI z podpowiedziami jego części, więc wiersz ma ją pod treścią.
  @Test func podpowiedziCzasuPinezkiILogoNieGinaPodPodpowiedziaWiersza() throws {
    var a = WidgetAgent(id: "c:1", name: "Fix the login form", group: "working", detailKind: "doing", detailText: "Working", lastActive: 400_000, inPlugin: false)
    a.project = WidgetProjectRef(id: "p:site", label: "website")
    var line = WidgetLine(id: "c:1", kind: .agent, agentId: "c:1", name: "Fix the login form")
    line.action = .terminal("c:1")
    line.listRow = true
    line.face = WidgetRowFace.make(a, row: WidgetList.row(a, pin: WidgetPin(), now: 700_000, send: nil, other: false), status: "", now: 700_000, parts: .default)
    let size = CGSize(width: 500, height: line.height)
    guard let seen = hints(LineRowView(line: line, hovered: true, animate: false, actions: WidgetController().makeActions()), size, y: size.height / 2) else { return }
    #expect(seen.first == "Open terminal" && seen.contains("Claude Code"), "\(seen)")
    // Czas i pinezka mówią same, w wierszu: systemowe okienko nad nimi dałoby to samo zdanie drugi raz.
    let face = try #require(line.face)
    #expect(RowPart.age.hint(face, .off) == "Last activity 5 min ago")
    #expect(RowPart.pin.hint(face, .off) == WidgetFollowCopy.followHelp && RowPart.pin.hint(face, .on) == WidgetFollowCopy.unfollow)
    #expect(!seen.contains(WidgetFollowCopy.followHelp) && !seen.contains("Last activity 5 min ago"), "\(seen)")
  }

  /// Minuty i pinezka stoją obok siebie: zdanie o jednej nie może zostać, gdy kursor jest już na drugiej.
  @Test func kursorNadMinutamiIPinezkaJestZawszeNaJednejCzesci() {
    var seen: [String] = []
    let w = NSPanel(contentRect: NSRect(x: 300, y: 200, width: 200, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
    let age = HoverSpot.Spot(frame: NSRect(x: 150, y: 0, width: 30, height: 34)), pin = HoverSpot.Spot(frame: NSRect(x: 110, y: 0, width: 24, height: 24))
    age.on = { seen.append("age \($0)") }
    pin.on = { seen.append("pin \($0)") }
    w.contentView?.addSubview(age)
    w.contentView?.addSubview(pin)
    defer { HoverSpot.pointer = nil; age.removeFromSuperview(); pin.removeFromSuperview() }
    HoverSpot.pointer = CGPoint(x: 460, y: 210)
    #expect(seen == ["age true"] && age.inside && !pin.inside)
    HoverSpot.pointer = CGPoint(x: 420, y: 210)
    #expect(!age.inside && pin.inside && Set(seen) == ["age true", "age false", "pin true"])
    HoverSpot.pointer = nil
    #expect(!age.inside && !pin.inside)
    #expect(age.hitTest(NSPoint(x: 160, y: 10)) == nil)
  }

  /// Rozłożona karta pytania objaśnia minuty tak samo jak zwinięty wiersz.
  @Test func minutyWNaglowkuKartyMowiaIleCzeka() throws {
    var a = WidgetAgent(id: "c:1", name: "Fix the login form", group: "needs", lastActive: 400_000)
    a.question = WidgetAgentQuestion(text: "Which one?", options: [WidgetQuestionOption(label: "A"), WidgetQuestionOption(label: "B")], requestId: "rq_1")
    var s = AgentsSnapshot(now: 700_000, agents: [a])
    s.mine = WidgetMine(visible: ["c:1"], others: [])
    let open = try #require(WidgetLines.body(model: WidgetModel(snapshot: s), interaction: WidgetInteraction(mode: .open("c:1")), link: .up,
                                             follow: nil, r3: WidgetR3Context(), keepOpen: false).open)
    let size = CGSize(width: 500, height: open.card.card), card = R2CardView(open: open, actions: WidgetController().makeActions(), picked: .constant([]))
    guard let seen = hints(card, size, y: R2CardLayout.header / 2) else { return }
    #expect(seen.contains("Waiting for 5 min"), "\(seen)")
  }

  @Test func odtworzenieBezPrzejmowaniaKlawiatury() {
    typealias Cause = RightSurfaceController.LayoutCause
    for requested in [false, true] {
      #expect(!Cause.spaceChange.takeKeyboard(requested: requested))
      #expect(Cause.refresh.takeKeyboard(requested: requested) == requested)
    }
    #expect(Cause.spaceChange.raise(visible: true, active: false, covered: false))
    #expect(Cause.spaceChange.raise(visible: true, active: true, covered: true))
    #expect(Cause.spaceChange.raise(visible: false, active: true, covered: false))
    #expect(!Cause.spaceChange.raise(visible: true, active: true, covered: false))
    #expect(!Cause.refresh.raise(visible: true, active: false, covered: true))
  }

  @Test func pokazListeDrugiRazJejNieZamyka() throws {
    let screen = NotchScreenInfo(isBuiltin: false, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                 safeAreaTop: 0, auxiliaryTopLeft: nil, auxiliaryTopRight: nil)
    let c = WidgetController()
    c.useGeometryForTests(try #require(NotchGeometry.virtual(screen: screen)))
    c.previewExpand()
    #expect(!c.keepOpen)
    let demo = CustomizeNotchModel(store: NotchLayoutStore(storage: nil))
    demo.close = { [weak c] in c?.exitCustomize() }
    #expect(c.enterCustomize(demo))
    c.showAgentsFromMenu()
    #expect(c.keepOpen && c.customize == nil)
    c.showAgentsFromMenu()
    #expect(c.keepOpen)
    c.collapse()
    #expect(!c.keepOpen)
    c.restoreAfterSpaceChange()
    #expect(!c.keepOpen)
  }

  /// Zmiana Space (i wybudzenie ekranu) podnosi tylko widget, który działa: przed startem i po `stop()` (widget
  /// wyłączony) nic się nie pokazuje i nie wychodzi na wierzch.
  @Test func powrotPoZmianieSpaceNiczegoNiePokazujeBezDzialajacegoWidgetu() throws {
    let screen = NotchScreenInfo(isBuiltin: false, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                 safeAreaTop: 0, auxiliaryTopLeft: nil, auxiliaryTopRight: nil)
    let c = WidgetController()
    let panel = NotchPanel()
    c.useGeometryForTests(try #require(NotchGeometry.virtual(screen: screen)), panel: panel)
    c.restoreAfterSpaceChange()
    #expect(!panel.isVisible)
    c.stop()
    c.restoreAfterSpaceChange()
    #expect(!panel.isVisible && !panel.isKeyWindow)
  }
}
