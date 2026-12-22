// „Black notch” (2.14.3, WP-NOTCH-DOPASOWANIE §16): na ekranie bez fizycznego wcięcia pas zastępczy dostaje czarne
// „wcięcie” 186 pt × pasek menu na środku górnej krawędzi; widget zachowuje się przy nim jak przy fizycznym wcięciu
// (skrzydła po bokach, rozwinięcie z pola). Domyślnie wyłączone, zapis w ustawieniach aplikacji, fizycznego wcięcia nie
// dotyczy. Dane ekranów: 16″ „więcej miejsca” zmierzony 17.12 (2056×1329, wcięcie 220×38), zewnętrzny 2560×1440
// z paskiem menu 24 pt.
import CoreGraphics
import Foundation
import MOCore
import Testing

private final class Defaults {
  let name = "test.notch.black.\(UUID().uuidString)"
  let d: UserDefaults
  init() { d = UserDefaults(suiteName: name)! }
  deinit { d.removePersistentDomain(forName: name) }
}

private let mac16more = NotchScreenInfo(
  displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 2056, height: 1329), safeAreaTop: 38,
  auxiliaryTopLeft: CGRect(x: 0, y: 1291, width: 918, height: 38),
  auxiliaryTopRight: CGRect(x: 1138, y: 1291, width: 918, height: 38), menuBarHeight: 38)
private let external = NotchScreenInfo(
  displayID: 9, isBuiltin: false, frame: CGRect(x: -200, y: 1329, width: 2560, height: 1440), safeAreaTop: 0,
  auxiliaryTopLeft: nil, auxiliaryTopRight: nil, menuBarHeight: 24)
/// MacBook bez wcięcia (Air M1, 1440×900): ekran wbudowany, `safeAreaInsets.top` = 0.
private let builtinFlat = NotchScreenInfo(
  displayID: 2, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), safeAreaTop: 0,
  auxiliaryTopLeft: nil, auxiliaryTopRight: nil, menuBarHeight: 24)

private func metrics(black: Bool, fit: Bool = false) -> NotchMetrics {
  var m = NotchMetrics()
  m.blackNotch = black
  m.fitToNotch = fit
  return m
}

@Suite struct CzarnePoleTests {
  /// Bez ustawienia pas zastępczy jak dotąd: „wcięcie” o szerokości 0. Z ustawieniem: 186 pt na środku, wysokość
  /// paska menu, przyklejone do górnej krawędzi.
  @Test func poleNaSrodkuWielkosciWcieciaIWysokosciPaska() throws {
    let plain = try #require(NotchGeometry.virtual(screen: external))
    #expect(plain.notch.width == 0 && plain.notch.midX == external.frame.midX && !plain.showsBlackNotch)
    let g = try #require(NotchGeometry.virtual(screen: external, metrics: metrics(black: true)))
    #expect(g.isVirtual && g.showsBlackNotch)
    #expect(g.notch.width == 186 && NotchMetrics().blackNotchWidth == 186)
    // Krawędzie w całych punktach (ostry obraz na monitorze 1×).
    #expect(g.notch.minX == g.notch.minX.rounded() && g.notch.maxX == g.notch.maxX.rounded())
    #expect(g.notch.midX == external.frame.midX && g.notch.height == 24 && g.bandHeight == 24)
    #expect(g.notch.maxY == external.frame.maxY && g.topInset(of: g.notch) == 0)
    // Pole nie sięga pod pasek menu (paski tytułu okien zostają odsłonięte).
    #expect(g.notch.minY == external.frame.maxY - external.menuBarHeight)
  }

  /// Wąski ekran (np. wbudowany bez wcięcia w małej rozdzielczości): pole najwyżej 1/4 szerokości ekranu.
  @Test func waskiEkranOgraniczaPole() throws {
    var small = builtinFlat
    small.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
    let g = try #require(NotchGeometry.virtual(screen: small, metrics: metrics(black: true)))
    #expect(g.notch.width == 160 && g.notch.midX == 320)
    // Nieparzysta szerokość ekranu: krawędzie pola dalej w całych punktach, pół punktu w lewo od środka.
    var odd = builtinFlat
    odd.frame = CGRect(x: 0, y: 0, width: 1365, height: 768)
    let o = try #require(NotchGeometry.virtual(screen: odd, metrics: metrics(black: true)))
    #expect(o.notch.width == 186 && o.notch.minX == 589 && o.notch.midX == 682)
  }

  /// W spoczynku skorupa przykrywa całe pole (czarne „wcięcie” widać zawsze), skrzydła stoją po jego bokach z tym samym
  /// odstępem co przy fizycznym wcięciu, a rozwinięcie rośnie z pola w dół.
  @Test func skorupaPrzykrywaPoleASkrzydlaStojaPoBokach() throws {
    let g = try #require(NotchGeometry.virtual(screen: external, metrics: metrics(black: true)))
    for (l, r) in [(CGFloat(0), CGFloat(0)), (40, 0), (77, 216)] {
      let rest = g.restingShell(left: l, right: r)
      #expect(rest.contains(g.notch) && rest.maxY == external.frame.maxY && rest.height == 24)
      // Bez treści skrzydeł skorupa = samo pole; z treścią boki pasa jak przy fizycznym wcięciu.
      #expect(rest.width == (l == 0 && r == 0 ? 186 : 186 + 56 + g.wingWidth(l) + g.wingWidth(r)))
      let a = g.wingAnchors(left: l, right: r)
      #expect(a.left.maxX == g.notch.minX - g.metrics.notchGap && a.right.minX == g.notch.maxX + g.metrics.notchGap)
      let open = g.expandedShell(bodyHeight: 160, left: l, right: r)
      #expect(open.contains(g.notch) && open.maxY == external.frame.maxY && open.width >= 360)
      #expect(open.minX <= rest.minX && open.maxX >= rest.maxX)
      let panel = g.panelFrame(forShell: rest)
      #expect(panel.contains(rest) && panel.width < external.frame.width)
      #expect(g.shellFrames(expanded: false, bodyHeight: 0, left: l, right: r).camera == nil)
    }
    // Klik i najechanie w pole trafiają w widget; obok skorupy kliknięcia idą do paska menu.
    let rest = g.restingShell(wing: 0)
    #expect(NotchGeometry.shellContains(CGPoint(x: g.notch.midX, y: g.notch.midY), shell: rest, radius: 14))
    #expect(!NotchGeometry.shellContains(CGPoint(x: rest.minX - 1, y: g.notch.midY), shell: rest, radius: 14))
    #expect(!NotchGeometry.shellContains(CGPoint(x: rest.maxX + 1, y: g.notch.midY), shell: rest, radius: 14))
  }

  /// W spoczynku bez kropek agentów widać dokładnie pole wielkości wcięcia MacBooka (186 pt × pasek menu), nie szerszą
  /// skorupę z bokami pasa (uwaga z recenzji PR #400: było pole + 2 × (10 + 18), np. 241 pt). Jedno skrzydło z treścią
  /// dokłada boki po obu stronach, jak przy fizycznym wcięciu. Bez ustawienia pas zastępczy bez zmian (56 pt).
  @Test func spoczynekBezSkrzydelToSamoPole() throws {
    let g = try #require(NotchGeometry.virtual(screen: external, metrics: metrics(black: true)))
    #expect(g.bareBlackNotch(left: 0, right: 0) && !g.bareBlackNotch(left: 12, right: 0))
    #expect(g.restingShell == g.notch && g.restingWidth == 186)
    #expect(g.restingShell(left: 0, right: 0).width == 186 && g.restingShell(left: 0, right: 0).height == 24)
    let withWing: CGFloat = 186 + 56 + 12
    #expect(g.restingShell(left: 12, right: 0).width == withWing)
    #expect(g.restingWidth(left: 0, right: 20) == g.restingShell(left: 0, right: 20).width)
    // Rozwinięcie z pola: nadal najmniej 360 pt, wyśrodkowane.
    let open = g.expandedShell(bodyHeight: 120, left: 0, right: 0)
    #expect(open.width == 360 && open.midX == g.notch.midX)
    let plain = try #require(NotchGeometry.virtual(screen: external))
    #expect(!plain.bareBlackNotch(left: 0, right: 0) && plain.restingWidth == 56)
    // Fizyczne wcięcie bez zmian: boki pasa także bez skrzydeł.
    let notch = try #require(NotchGeometry(screen: mac16more))
    #expect(!notch.bareBlackNotch(left: 0, right: 0) && notch.restingWidth == 220 + 56)
  }

  /// „Fit to notch” nie dotyczy czarnego pola: przełącznika na ekranie bez wcięcia nie ma, więc zapisane `true`
  /// (np. z MacBooka z wcięciem) niczego nie zwęża.
  @Test func dopasowanieNieDotyczyPola() throws {
    let a = try #require(NotchGeometry.virtual(screen: external, metrics: metrics(black: true, fit: true)))
    let b = try #require(NotchGeometry.virtual(screen: external, metrics: metrics(black: true, fit: false)))
    #expect(!a.fitsNotch)
    #expect(a.restingShell(left: 30, right: 50) == b.restingShell(left: 30, right: 50))
    #expect(a.expandedShell(bodyHeight: 100, left: 30, right: 50) == b.expandedShell(bodyHeight: 100, left: 30, right: 50))
  }

  /// Na ekranie z fizycznym wcięciem ustawienie nic nie zmienia: to samo wcięcie, te same ramki, bez pola.
  @Test func ekranZWcieciemBezZmian() throws {
    for fit in [false, true] {
      let off = try #require(NotchScreenPick.choose([mac16more, external], metrics: metrics(black: false, fit: fit)))
      let on = try #require(NotchScreenPick.choose([mac16more, external], metrics: metrics(black: true, fit: fit)))
      #expect(!on.isVirtual && !on.showsBlackNotch && on.notch == off.notch && on.notch.width == 220)
      for (l, r) in [(CGFloat(0), CGFloat(0)), (77, 216)] {
        #expect(on.shellFrames(expanded: false, bodyHeight: 0, left: l, right: r)
          == off.shellFrames(expanded: false, bodyHeight: 0, left: l, right: r))
        #expect(on.shellFrames(expanded: true, bodyHeight: 160, left: l, right: r)
          == off.shellFrames(expanded: true, bodyHeight: 160, left: l, right: r))
        #expect(on.panelFrame(forShell: on.restingShell(left: l, right: r))
          == off.panelFrame(forShell: off.restingShell(left: l, right: r)))
      }
    }
  }

  /// Wybór ekranu bez zmian: bez wcięcia pole stoi na ekranie, który i tak dostaje pas zastępczy (wbudowany bez
  /// wcięcia, a bez wbudowanego pierwszy duży ekran); przy wcięciu na wbudowanym — wcięcie.
  @Test func poleNaEkranieBezWciecia() throws {
    let m = metrics(black: true)
    let ext = try #require(NotchScreenPick.choose([external], metrics: m))
    #expect(ext.showsBlackNotch && ext.screen == external)
    let flat = try #require(NotchScreenPick.choose([external, builtinFlat], metrics: m))
    #expect(flat.showsBlackNotch && flat.screen == builtinFlat && flat.notch.midX == 720)
    let notch = try #require(NotchScreenPick.choose([external, mac16more], metrics: m))
    #expect(!notch.showsBlackNotch && notch.screen == mac16more)
  }

  /// Ustawienie: domyślnie wyłączone (odczyt niczego nie zapisuje), zapis przeżywa restart, obserwator raz na zmianę,
  /// niezależne od „Fit to notch”. Teksty interfejsu po angielsku.
  @Test func ustawienieDomyslnieWylaczoneITrwale() {
    let box = Defaults()
    let store = NotchVisibilityStore(storage: box.d)
    #expect(!store.blackNotch && !NotchVisibilityStore.blackNotchDefault)
    #expect(box.d.object(forKey: NotchVisibilityStore.blackNotchKey) == nil, "odczyt domyślnej niczego nie zapisuje")
    #expect(NotchVisibilityStore.blackNotchKey == "notch.blackNotch")
    var changes = 0
    let id = store.observe { changes += 1 }
    store.toggle(.blackNotch)
    #expect(store.blackNotch && changes == 1 && !store.keepMenuBarClear)
    #expect(NotchVisibilityStore(storage: box.d).blackNotch)
    store.setBlackNotch(true)
    #expect(changes == 1, "bez zmiany bez powiadomienia")
    store.toggle(.position)
    #expect(store.blackNotch && store.keepMenuBarClear && changes == 2)
    store.setBlackNotch(false)
    #expect(!store.blackNotch && changes == 3 && !NotchVisibilityStore(storage: box.d).blackNotch)
    store.removeObserver(id)
    #expect(NotchVisibilityCopy.blackNotch == "Black notch")
    #expect(NotchVisibilityCopy.blackNotchHelp == "Shows a black notch at the top of this screen, like a MacBook’s.")
  }
}
