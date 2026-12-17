import AppKit
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor @Suite struct PanelSpacesTests {
  @Test func paneleMogaDolaczycDoObcegoPelnegoEkranu() {
    let demo = CustomizeNotchModel(mode: .full, store: NotchLayoutStore(storage: nil))
    let panels: [NSPanel] = [NotchPanel(), RightSurfacePanel(root: EmptyView()), CustomizeNotchPanel(model: demo)]
    for p in panels {
      #expect(p.collectionBehavior.contains([.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]))
      #expect(!p.collectionBehavior.contains(.moveToActiveSpace))
      #expect(p.styleMask.contains(.nonactivatingPanel))
      #expect(!p.hidesOnDeactivate && !p.isVisible && !p.isKeyWindow)
    }
  }

  @Test func odtworzenieBezPrzejmowaniaKlawiatury() {
    typealias Cause = RightSurfaceController.LayoutCause
    for requested in [false, true] {
      #expect(!Cause.spaceChange.takeKeyboard(requested: requested))
      #expect(Cause.refresh.takeKeyboard(requested: requested) == requested)
      #expect(Cause.openPeople.takeKeyboard(requested: requested))
    }
    #expect(Cause.spaceChange.raise(visible: true, active: false, covered: false))
    #expect(Cause.spaceChange.raise(visible: true, active: true, covered: true))
    #expect(Cause.spaceChange.raise(visible: false, active: true, covered: false))
    #expect(!Cause.spaceChange.raise(visible: true, active: true, covered: false))
    #expect(!Cause.refresh.raise(visible: true, active: false, covered: true))
    #expect(Cause.openPeople.raise(visible: true, active: true, covered: false))
  }

  @Test func pokazListeDrugiRazJejNieZamyka() throws {
    let screen = NotchScreenInfo(isBuiltin: false, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                 safeAreaTop: 0, auxiliaryTopLeft: nil, auxiliaryTopRight: nil)
    let c = WidgetController()
    c.useGeometryForTests(try #require(NotchGeometry.virtual(screen: screen)))
    c.previewExpand()
    #expect(!c.keepOpen)
    let demo = CustomizeNotchModel(mode: .full, store: NotchLayoutStore(storage: nil))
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
