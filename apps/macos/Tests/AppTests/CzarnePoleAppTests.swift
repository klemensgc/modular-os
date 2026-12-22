// „Black notch” w aplikacji (2.14.3, WP-NOTCH-DOPASOWANIE §16): przełącznik stoi wyłącznie na ekranie bez fizycznego
// wcięcia — w nagłówku panelu „Customize your notch” (tryb z menu), na stronie Notch w miejscu „Fit to notch” i w prawym
// kliku na widgecie; geometria przelicza się od razu po zmianie ustawienia, a skorupa w spoczynku przykrywa pole. Na
// ekranie z wcięciem nic się nie zmienia. Bez okien na ekranie, bez `UserDefaults.standard` (magazyny na własnych
// domenach), bez usługi.
import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

private final class MemFlags: FlagStorage {
  /// Multiplayer domyślnie włączony; tu wyłączony, żeby okno nie budowało panelu Multiplayera (prawdziwy pęk kluczy).
  var d: [String: Any] = ["experimental.multiplayer": false]
  func object(forKey k: String) -> Any? { d[k] }
  func set(_ v: Any?, forKey k: String) { d[k] = v }
  func removeObject(forKey k: String) { d[k] = nil }
}

private func tempStore() -> WidgetSettingsStore {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("settings-black-\(UUID().uuidString)")
  try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  return WidgetSettingsStore(path: WidgetSettingsStore.path(inDockDir: dir.path))
}

private final class Defaults {
  let name = "test.notch.black.app.\(UUID().uuidString)"
  let d: UserDefaults
  init() { d = UserDefaults(suiteName: name)! }
  deinit { d.removePersistentDomain(forName: name) }
}

@MainActor
@Suite("Black notch · ekran bez wcięcia", .serialized)
struct CzarnePoleAppTests {
  private static let notchScreen = NotchScreenInfo(
    displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 37)
  private static let external = NotchScreenInfo(
    displayID: 9, isBuiltin: false, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), safeAreaTop: 0,
    auxiliaryTopLeft: nil, auxiliaryTopRight: nil, menuBarHeight: 24)

  private func virtual(black: Bool) throws -> NotchGeometry {
    var m = NotchMetrics()
    m.blackNotch = black
    return try #require(NotchGeometry.virtual(screen: Self.external, metrics: m))
  }

  /// Zmiana ustawienia w locie: ta sama droga co `WidgetScreenWatcher.refresh` (ekrany + magazyn → geometria). Na ekranie
  /// bez wcięcia pole pojawia się i znika; przy wcięciu wcięcie i ramki zostają te same.
  @Test func geometriaPrzeliczaSieOdRazu() throws {
    let box = Defaults()
    let store = NotchVisibilityStore(storage: box.d)
    let before = try #require(WidgetScreenWatcher.geometry([Self.external], store: store))
    #expect(!before.showsBlackNotch && before.notch.width == 0)
    let notchBefore = try #require(WidgetScreenWatcher.geometry([Self.notchScreen, Self.external], store: store))
    store.toggle(.blackNotch)
    let after = try #require(WidgetScreenWatcher.geometry([Self.external], store: store))
    #expect(after != before && after.showsBlackNotch && after.notch.width == 186 && after.notch.midX == 1280)
    let notchAfter = try #require(WidgetScreenWatcher.geometry([Self.notchScreen, Self.external], store: store))
    #expect(!notchAfter.isVirtual && notchAfter.notch == notchBefore.notch)
    #expect(notchAfter.shellFrames(expanded: false, bodyHeight: 0, left: 40, right: 60)
      == notchBefore.shellFrames(expanded: false, bodyHeight: 0, left: 40, right: 60))
    // Monitor odłączony, został MacBook z wcięciem: wcięcie; podłączony z powrotem bez MacBooka: znowu pole.
    #expect(try #require(WidgetScreenWatcher.geometry([Self.notchScreen], store: store)).isVirtual == false)
    #expect(try #require(WidgetScreenWatcher.geometry([Self.external], store: store)).showsBlackNotch)
    store.toggle(.blackNotch)
    #expect(try #require(WidgetScreenWatcher.geometry([Self.external], store: store)) == before)
  }

  /// Panel widgetu z polem: skorupa w spoczynku przykrywa całe pole, klik w pole trafia w widget, obok — nie.
  @Test func skorupaWSpoczynkuPrzykrywaPole() throws {
    let c = WidgetController()
    let panel = NotchPanel()
    let g = try virtual(black: true)
    c.useGeometryForTests(g, panel: panel)
    #expect(!panel.isVisible)
    #expect(panel.shellOnScreen.contains(g.notch) && panel.shellOnScreen.maxY == Self.external.frame.maxY)
    #expect(c.store.canvas.camera == nil && c.store.canvas.ear == g.metrics.ear)
    #expect(panel.mouseArea(contains: CGPoint(x: g.notch.midX, y: g.notch.midY)))
    #expect(!panel.mouseArea(contains: CGPoint(x: panel.shellOnScreen.minX - 40, y: g.notch.midY)))
    // Bez kropek agentów skorupa w spoczynku = samo pole 186 pt (nie 242 pt z bokami pasa), krawędzie dokładnie w krawędziach pola.
    #expect(panel.shellOnScreen == g.notch)
    let plain = try virtual(black: false)
    c.useGeometryForTests(plain, panel: panel)
    #expect(panel.shellOnScreen.width == 56)
  }

  /// Panel „Customize your notch”: na ekranie bez wcięcia w nagłówku „Black notch” (stan z geometrii), „Fit to notch”
  /// nie ma; przy wcięciu odwrotnie; onboarding bez przełączników. Klik przełącza ustawienie i przelicza geometrię.
  @Test func przelacznikWPaneluTylkoBezWciecia() throws {
    let c = WidgetController()
    let panel = NotchPanel()
    let black = try virtual(black: true)
    let plain = try virtual(black: false)
    c.useGeometryForTests(plain, panel: panel)
    let m = CustomizeNotchModel(store: NotchLayoutStore(storage: nil))
    var toggled: [NotchMenuItem.Target] = []
    m.toggleVisible = { [weak c] target in
      toggled.append(target)
      c?.useGeometryForTests(target == .blackNotch && c?.geometry == plain ? black : plain, panel: panel)
    }
    #expect(c.enterCustomize(m))
    #expect(m.blackNotch == false && m.fitToNotch == nil)
    m.toggleVisible(.blackNotch)
    #expect(toggled == [.blackNotch] && m.blackNotch == true && m.fitToNotch == nil)
    #expect(panel.shellOnScreen.contains(black.notch))
    m.toggleVisible(.blackNotch)
    #expect(m.blackNotch == false)
    // Ekran z wcięciem (np. otwarta klapa MacBooka w trakcie trybu): „Fit to notch”, bez „Black notch”.
    c.useGeometryForTests(try #require(NotchGeometry(screen: Self.notchScreen)), panel: panel)
    #expect(m.blackNotch == nil && m.fitToNotch == false)
    c.useGeometryForTests(black, panel: panel)
    #expect(m.blackNotch == true && m.fitToNotch == nil)
    c.exitCustomize()
    #expect(!panel.isVisible)
  }

  /// Prawy klik na widgecie: bez wcięcia „Black notch” (z podpowiedzią) zamiast „Fit to notch”; przy wcięciu bez zmian.
  @Test func prawyKlikBezWcieciaPokazujePole() throws {
    let c = WidgetController()
    c.useGeometryForTests(try virtual(black: false), panel: NotchPanel())
    let menu = NSMenu()
    c.appendKeepOpen(menu)
    let titles = menu.items.map(\.title)
    #expect(titles.contains(NotchVisibilityCopy.blackNotch) && !titles.contains(NotchVisibilityCopy.keepMenuBarClear))
    let item = try #require(menu.items.first { $0.title == NotchVisibilityCopy.blackNotch })
    #expect(item.toolTip == NotchVisibilityCopy.blackNotchHelp)
    #expect(item.state == (NotchVisibilityStore.shared.blackNotch ? .on : .off))

    let n = WidgetController()
    n.useGeometryForTests(try #require(NotchGeometry(screen: Self.notchScreen)), panel: NotchPanel())
    let physical = NSMenu()
    n.appendKeepOpen(physical)
    let t = physical.items.map(\.title)
    #expect(t.contains(NotchVisibilityCopy.keepMenuBarClear) && !t.contains(NotchVisibilityCopy.blackNotch))
  }

  /// Strona Notch: bez wcięcia wiersz „black notch” w miejscu „fit to notch”, domyślnie wyłączony; klik zapisuje
  /// (trwale) i odświeża wiersz; zmiana z zewnątrz (panel, prawy klik) też. Przy wcięciu wiersza nie ma.
  @Test func stronaNotchBezWcieciaMaWierszPola() throws {
    let box = Defaults()
    let visibility = NotchVisibilityStore(storage: box.d)
    let store = tempStore()
    let c = SettingsController(store: store, plugins: Plugins(storage: MemFlags(), widget: store), visibility: visibility,
                               physicalNotch: false)
    func items() -> [SettingsItem] { SettingsRows.model(c.state.with(section: .customize), c.actions).items }
    #expect(items().map(\.id) == ["widget", "blackNotch", "customizeNotch", "dots", "following", "newProject"])
    let row = try #require(items().first { $0.id == "blackNotch" })
    #expect(!row.on && row.enabled && row.label == "black notch")
    #expect(row.help.first?.text == NotchVisibilityCopy.blackNotchHelp)
    row.space(c.actions)
    #expect(visibility.blackNotch && c.state.blackNotch && !visibility.keepMenuBarClear)
    #expect(NotchVisibilityStore(storage: box.d).blackNotch)
    #expect(try #require(items().first { $0.id == "blackNotch" }).on)
    visibility.toggle(.blackNotch)
    let off = try #require(items().first { $0.id == "blackNotch" })
    #expect(!c.state.blackNotch && !off.on)

    let notched = SettingsController(store: store, plugins: Plugins(storage: MemFlags(), widget: store),
                                     visibility: visibility, physicalNotch: true)
    let ids = SettingsRows.model(notched.state.with(section: .customize), notched.actions).items.map(\.id)
    #expect(ids.contains("position") && !ids.contains("blackNotch"))
  }

  /// Okno Settings otwarte, ekrany się zmieniają (odłączony MacBook, został monitor bez wcięcia, i z powrotem): strona
  /// Notch od razu pokazuje właściwy wiersz, bez ponownego otwierania okna.
  @Test func stronaNotchSledziZmianeEkranow() throws {
    let box = Defaults()
    let visibility = NotchVisibilityStore(storage: box.d)
    let store = tempStore()
    let c = SettingsController(store: store, plugins: Plugins(storage: MemFlags(), widget: store), visibility: visibility,
                               physicalNotch: true)
    func ids() -> [String] { SettingsRows.model(c.state.with(section: .customize), c.actions).items.map(\.id) }
    #expect(ids().contains("position") && !ids().contains("blackNotch"))
    var notch = false
    c.physicalNotchProbe = { notch }
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    #expect(!c.state.physicalNotch && ids().contains("blackNotch") && !ids().contains("position"))
    notch = true
    c.screensChanged()
    #expect(c.state.physicalNotch && ids().contains("position") && !ids().contains("blackNotch"))
  }
}
