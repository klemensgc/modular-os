// Pełny widok (ROZSTRZYGNIECIA 46): rozmiar skorupy na każdym rodzaju ekranu, kto wygrywa w maszynie stanów, kiedy strona
// może wziąć klawiaturę i co jest klikiem poza panelem.
import CoreGraphics
import Testing
@testable import MOCore

private func screen(_ w: CGFloat, _ h: CGFloat, notch: CGFloat = 0, top: CGFloat = 0, origin: CGPoint = .zero, menu: CGFloat = 24) -> NotchScreenInfo {
  let side = (w - notch) / 2
  return NotchScreenInfo(
    displayID: 1, isBuiltin: notch > 0, frame: CGRect(origin: origin, size: CGSize(width: w, height: h)), safeAreaTop: top,
    auxiliaryTopLeft: notch > 0 ? CGRect(x: origin.x, y: origin.y + h - top, width: side, height: top) : nil,
    auxiliaryTopRight: notch > 0 ? CGRect(x: origin.x + side + notch, y: origin.y + h - top, width: side, height: top) : nil, menuBarHeight: menu)
}

@Suite("Pełny widok · rozmiar")
struct FullViewGeometryTests {
  private func geometry(_ s: NotchScreenInfo, black: Bool = false, fit: Bool = false) throws -> NotchGeometry {
    var m = NotchMetrics()
    m.blackNotch = black
    m.fitToNotch = fit
    return try #require(NotchGeometry(screen: s, metrics: m) ?? NotchGeometry.virtual(screen: s, metrics: m))
  }

  @Test(arguments: [
    (screen(1512, 982, notch: 185, top: 32), false, CGFloat(746)),             // 14″
    (screen(2056, 1329, notch: 220, top: 38), false, 820),                     // 16″, sufit
    (screen(1280, 832, notch: 180, top: 32), false, 632),                      // mały Mac w skalowaniu
    (screen(1920, 1080), false, 820),                                          // ekran bez wcięcia
    (screen(1440, 900), true, 684),                                            // czarne pole zamiast wcięcia
    (screen(2560, 1440, origin: CGPoint(x: -400, y: 1329)), true, 820),        // ekran zewnętrzny nad Makiem
    (screen(1024, 640), false, 486),
  ])
  func stoiPodKameraWCalosciNaEkranie(_ s: NotchScreenInfo, _ black: Bool, _ height: CGFloat) throws {
    let g = try geometry(s, black: black)
    let full = g.fullShell(left: 40, right: 12), list = g.expandedShell(left: 40, right: 12)
    #expect(full.width == 620 && full.height == height && full.midX == g.notch.midX)
    #expect(full.maxY == s.frame.maxY && full.maxY == list.maxY, "ta sama góra co lista")
    #expect(full.contains(list) && s.frame.insetBy(dx: g.metrics.screenMargin, dy: 0).contains(full))
    #expect(full.minY >= s.frame.minY + g.metrics.screenMargin)
    let wings = g.wingAnchors(left: 40, right: 12), frames = g.shellFrames(expanded: true, full: true, bodyHeight: 0, left: 40, right: 12)
    #expect(frames.shell == full && full.contains(wings.left) && full.contains(wings.right))
    let page = g.fullPage(inShell: full)
    #expect(page.maxY == full.maxY - g.bandHeight && page.minY == full.minY + WidgetLineLayout.fullFoot && page.width == full.width)
    // Okno nie zmienia szerokości między pasem, listą i pełnym widokiem, więc skorupa nie skacze w bok.
    let panels = [g.restingShell(left: 40, right: 12), list, full].map(g.panelFrame)
    #expect(Set(panels.map(\.minX)).count == 1 && Set(panels.map(\.width)).count == 1 && panels[2].contains(full.insetBy(dx: -g.metrics.ear, dy: 0)))
  }

  @Test func waskiEkranZwezaZamiastUcinac() throws {
    let s = screen(600, 400), g = try geometry(s), full = g.fullShell(left: 0, right: 0)
    #expect(full.width == 600 - 2 * (8 + 9) && full.height == 304 && s.frame.contains(full))
    #expect(s.frame.contains(g.panelFrame(forShell: full)))
  }

  @Test func szerszeSkrzydlaPrzesuwajaKrawedz() throws {
    let g = try geometry(screen(1512, 982, notch: 185, top: 32)), full = g.fullShell(left: 300, right: 0)
    #expect(full.minX == g.expandedShell(left: 300, right: 0).minX && full.maxX == g.notch.midX + 310)
  }

  /// „Fit to notch”: na pasku menu zostaje sama kamera, pełny widok zaczyna się pod nim.
  @Test func podPaskiemMenu() throws {
    let s = screen(1512, 982, notch: 185, top: 32, menu: 33), g = try geometry(s, fit: true)
    let f = g.shellFrames(expanded: true, full: true, bodyHeight: 0, left: 40, right: 12)
    #expect(f.shell.maxY == 982 - 33 && f.shell.height == 746 && f.camera?.minY == f.shell.maxY && f.camera?.width == 185)
    let list = g.panelFrame(forShell: g.expandedShell(left: 40, right: 12)), panel = g.panelFrame(forShell: f.shell)
    #expect(list.minX == panel.minX && list.width == panel.width && panel.contains(f.shell))
  }
}

@Suite("Pełny widok · maszyna stanów")
struct FullViewMachineTests {
  @Test func nicGoNiePodmienia() {
    var m = WidgetStateMachine()
    m.handle(.mouseEntered, now: 0)
    let r1 = m.handle(.full(true), now: 1)
    #expect(r1 && m.reason == .full && m.presentation == .expanded)
    m.handle(.mouseExited, now: 2)
    let r2 = m.tick(now: 90_000)
    #expect(!r2 && m.reason == .full, "zjechanie kursora nie zamyka")
    for e in [WidgetEvent.alarm, .line(untilMs: 95_000), .listen(true), .click, .open(true)] { m.handle(e, now: 90_001) }
    #expect(m.reason == .full)
    m.handle(.full(false), now: 90_002)
    #expect(m.reason == .pinned, "po zamknięciu stoi to, co czekało")
    m.handle(.click, now: 90_003)
    #expect(m.reason == .listening)
  }

  @Test func zamknietyWracaDoSpoczynku() {
    var m = WidgetStateMachine()
    m.handle(.mouseEntered, now: 0)
    m.handle(.full(true), now: 1)
    m.handle(.full(false), now: 2)
    #expect(m.presentation == .resting && m.hover == .suppressed, "kursor nad wcięciem nie otwiera od razu listy")
    m.handle(.mouseExited, now: 3)
    m.handle(.mouseEntered, now: 4)
    #expect(m.reason == .hover)
    m.handle(.full(true), now: 5)
    m.handle(.collapse, now: 6)
    #expect(m.presentation == .resting && !m.full)
    let r3 = m.handle(.backToList, now: 7)
    #expect(!r3 && m.presentation == .resting, "bez pełnego widoku nic nie znaczy")
  }

  /// Ikona zwijania stoi daleko pod listą: lista czeka na kursor, a dopiero potem działa jak zawsze.
  @Test func ikonaZostawiaListe() {
    var m = WidgetStateMachine()
    m.handle(.full(true), now: 0)
    m.handle(.backToList, now: 100)
    m.handle(.mouseExited, now: 110)
    #expect(m.reason == .hover && m.nextDeadline == 100 + WidgetTiming.backToListMs)
    m.handle(.mouseEntered, now: 2_000)
    let r4 = m.tick(now: 60_000)
    #expect(!r4 && m.reason == .hover)
    m.handle(.mouseExited, now: 60_001)
    #expect(m.presentation == .resting)
    m.handle(.full(true), now: 60_002)
    m.handle(.backToList, now: 60_003)
    let r5 = m.tick(now: 60_003 + WidgetTiming.backToListMs)
    #expect(r5 && m.presentation == .resting)
  }
}

@Suite("Pełny widok · klawiatura i kliknięcia")
struct FullViewInputTests {
  @Test func stronaNieBierzeKlawiaturySama() {
    var k = PageKeyboard()
    k.field(true, now: 0)
    #expect(!k.holds, "bez kliknięcia w stronę pole nic nie znaczy")
    k.press(now: 1_000)
    #expect(!k.holds, "samo kliknięcie też nie")
    k.field(true, now: 1_000 + PageKeyboard.clickMs + 1)
    #expect(!k.holds, "dawny klik nie jest zgodą na później")
    k.press(now: 5_000)
    k.field(true, now: 5_020)
    #expect(k.holds)
  }

  @Test func oddajePoWyjsciuZPola() {
    var k = PageKeyboard()
    k.press(now: 0)
    k.field(true, now: 10)
    k.field(false, now: 100)
    k.field(true, now: 130)                              // z pola do pola
    #expect(k.holds && k.releaseAt == nil)
    k.field(false, now: 10_000)
    k.tick(now: 10_000 + PageKeyboard.graceMs - 1)
    #expect(k.holds)
    k.tick(now: 10_000 + PageKeyboard.graceMs)
    #expect(!k.holds)
    k.field(true, now: 12_000)                           // odpowiedź usługi wraca do pola, a człowiek pisze już gdzie indziej
    #expect(!k.holds)
  }

  @Test func inneMiejsceZabieraOdRazu() {
    var k = PageKeyboard()
    k.press(now: 0)
    k.field(true, now: 10)
    k.drop()
    k.field(true, now: 20)
    #expect(!k.holds && k == PageKeyboard())
  }

  @Test func przeladowanieWTrakciePisania() {
    var k = PageKeyboard()
    k.press(now: 0)
    k.field(true, now: 10)
    k.reloading(now: 5_000)
    k.field(true, now: 6_000)
    #expect(k.holds && k.releaseAt == nil, "pole wróciło po przeładowaniu")
    k.reloading(now: 7_000)
    k.tick(now: 7_000 + PageKeyboard.reloadGraceMs)
    #expect(!k.holds, "strona wstała bez pola")
  }

  @Test func klikPozaPanelemAPrzeciaganiePliku() {
    var o = OutsideClick()
    o.down(CGPoint(x: 10, y: 10), inShell: false)
    let r6 = o.up(CGPoint(x: 12, y: 9))
    #expect(r6)
    let r7 = o.up(CGPoint(x: 12, y: 9))
    #expect(!r7, "jedno puszczenie, jeden klik")
    o.down(CGPoint(x: 10, y: 10), inShell: false)
    let r8 = o.up(CGPoint(x: 700, y: 400))
    #expect(!r8, "plik przeciągnięty z Findera")
    o.down(CGPoint(x: 10, y: 10), inShell: true)
    let r9 = o.up(CGPoint(x: 10, y: 10))
    #expect(!r9, "okienko systemu nad panelem")
  }
}

@Suite("Pełny widok · plik niesiony nad wcięciem")
struct FileCarryTests {
  /// Ruch wzdłuż górnej krawędzi co 16 ms z daną prędkością (pt/s); true = widok się otworzył.
  private func pass(_ c: inout FileCarry, speed: CGFloat, for ms: Int = 160) -> Bool {
    stride(from: 0, through: ms, by: 16).contains { t in
      if let at = c.standsAt, at <= t { return c.stood(now: t) }
      return c.over(CGPoint(x: 600 + speed * CGFloat(t) / 1000, y: 970), now: t)
    }
  }

  @Test func przejazdNieOtwieraAZwolnienieTak() {
    var c = FileCarry()
    let fast = pass(&c, speed: 900)
    #expect(!fast && c.active)
    c.left()
    #expect(c.standsAt == nil && c.active, "plik wyjechał, ale przeciąganie trwa")
    var slow = FileCarry()
    let opens = pass(&slow, speed: 200)
    #expect(opens)
  }

  @Test func postojOtwieraRaz() {
    var c = FileCarry()
    let p = CGPoint(x: 700, y: 970), at = 1_000 + WidgetEntryGate.dwellMs
    let entry = c.over(p, now: 1_000)
    #expect(!entry && c.standsAt == at)
    let early = [c.over(p, now: at - 1), c.stood(now: at - 1)]
    #expect(early == [false, false])
    let stood = c.stood(now: at)
    #expect(stood && c.standsAt == nil)
    let again = [c.stood(now: at + 500), c.over(CGPoint(x: 701, y: 970), now: at + 600)]
    #expect(again == [false, false], "dalszy ruch nad panelem nie otwiera drugi raz")
    c.left()
    let back = c.over(p, now: 5_000)
    #expect(!back && c.standsAt == 5_000 + WidgetEntryGate.dwellMs, "nowe wejście liczy się od nowa")
  }

  @Test func koniecZamykaTylkoSwojWidok() {
    for (opened, stays, closes) in [(true, false, true), (true, true, false), (false, false, false), (false, true, false)] {
      var c = FileCarry()
      _ = c.over(.zero, now: 0)
      if opened { c.openedView() }
      c.left()
      let end = c.ended(stays: stays), late = c.ended(stays: false)
      #expect(end == closes && !late && c == FileCarry(), "drugi sygnał końca nic nie robi")
    }
  }
}
