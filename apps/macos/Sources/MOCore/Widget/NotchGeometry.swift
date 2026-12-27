// Geometria widgetu przy wcięciu (WP-DESKTOP DT-3; K0-76, K0-77): z danych ekranu (`frame`, `safeAreaInsets.top`,
// `auxiliaryTopLeftArea`/`auxiliaryTopRightArea`) liczy prostokąt wcięcia i ramki skorupy widgetu w spoczynku
// i po rozwinięciu. Bez AppKit: `WidgetScreenWatcher` w celu aplikacji przepisuje `NSScreen` na `NotchScreenInfo`,
// a ten plik wybiera ekran i liczy ramki (testy na danych z kilku ekranów).
//
// Układ współrzędnych: globalny układ AppKit (początek w lewym dolnym rogu ekranu głównego, y w górę), w punktach.
// Pasy `auxiliaryTop*Area` przyjmujemy w obu możliwych układach (globalnym albo względem `frame` ekranu): na ekranie
// w (0,0) to to samo, dla ekranu wbudowanego poza (0,0) nie zostało zmierzone (DT-zwiad §2.8, unknown), więc
// `normalizedAux` sprawdza, który odczyt mieści się w górnym pasie ekranu.
//
// Wymiary z makiet (Notch): boki pasa 18 pt, uszy 9 pt, promienie
// dolnych rogów 14 / 22 pt. Wysokość pasa NIE jest stałą 32 pt z makiet: wynika z `safeAreaInsets.top` ekranu (na 16″
// w trybie „więcej miejsca” 38 pt).
//
// Tryb kompaktowy: w spoczynku tylko fizyczne wcięcie. Po rozwinięciu skrzydła są pierwszym wierszem
// panelu pod kamerą. Część panelu na wysokości paska menu pozostaje szerokości wcięcia.
//
// Skrzydła w trybie szerokim (WIDGET2): treść po obu stronach wcięcia leży CAŁA poza
// prostokątem wcięcia, z odstępem `notchGap` (10 pt) od jego krawędzi. Wcześniej skorupa miała stałe 376 pt, a prawa
// strona pasa (wyrównana do prawej, bez limitu szerokości) rosła w lewo, pod wcięcie.
//
// Niesymetryczna skorupa (ANIM): skrzydła zajmują minimum miejsca i rosną z treścią; lewe i prawe skrzydło mają NIEZALEŻNE szerokości z własnej treści. W spoczynku lewa krawędź skorupy =
// `notch.minX − (notchGap + lewe + bandPadding)`, prawa = `notch.maxX + notchGap + prawe + bandPadding`; puste skrzydło
// nie rezerwuje miejsca (`wingMinWidth` 0). MINIMAL-A (16.11, §2.2): rozwinięta skorupa ma TE SAME krawędzie boczne
// co pas w spoczynku (skorupa nie drga na boki), najmniej 400 pt; promień 14 w obu stanach; sufit 240 pt z pasem.
// Panel (okno) ma stałą szerokość z zapasem na skrzydła (`panelWingReserve`), wyśrodkowaną na wcięciu: skorupa
// zmienia szerokość płynnie WEWNĄTRZ okna (SwiftUI), a okno nie skacze przy każdej zmianie skrzydeł; przezroczysta
// reszta okna przepuszcza kliknięcia (`shellContains`, `NotchPanel.updateMouse`).
import CoreGraphics

/// Dane jednego ekranu potrzebne widgetowi (odpis `NSScreen` bez AppKit).
public struct NotchScreenInfo: Equatable, Sendable {
  /// `CGDirectDisplayID` (0 = nieznany); tylko do rozpoznania tego samego ekranu po zmianie konfiguracji.
  public var displayID: UInt32
  /// `CGDisplayIsBuiltin`.
  public var isBuiltin: Bool
  public var frame: CGRect
  /// `safeAreaInsets.top` (0 = ekran bez wcięcia albo tryb „poniżej kamery”).
  public var safeAreaTop: CGFloat
  public var auxiliaryTopLeft: CGRect?
  public var auxiliaryTopRight: CGRect?
  /// Wysokość paska menu. Zero oznacza brak pomiaru albo ukryty pasek.
  public var menuBarHeight: CGFloat

  public init(displayID: UInt32 = 0, isBuiltin: Bool, frame: CGRect, safeAreaTop: CGFloat,
              auxiliaryTopLeft: CGRect?, auxiliaryTopRight: CGRect?, menuBarHeight: CGFloat = 0) {
    self.displayID = displayID
    self.isBuiltin = isBuiltin
    self.frame = frame
    self.safeAreaTop = safeAreaTop
    self.auxiliaryTopLeft = auxiliaryTopLeft
    self.auxiliaryTopRight = auxiliaryTopRight
    self.menuBarHeight = menuBarHeight
  }
}

/// Stałe wyglądu skorupy (makiety 14.11). Jedno miejsce: DT-6 rysuje widok z tych samych liczb.
public struct NotchMetrics: Equatable, Sendable {
  /// Ogranicz widget na wysokości menu do obrysu fizycznego wcięcia.
  public var fitToNotch = false
  /// „Black notch” (2.14.3): na ekranie bez fizycznego wcięcia pas zastępczy dostaje czarne „wcięcie” szerokości
  /// `blackNotchWidth` na środku górnej krawędzi; bez tego „wcięcie” zastępcze ma szerokość 0. Fizycznego wcięcia nie
  /// dotyczy.
  public var blackNotch = false
  /// Szerokość czarnego pola: wcięcie MacBooka Pro 14″/16″ w skalowaniu domyślnym (1512 i 1728 pt szerokości ekranu)
  /// ma ok. 185 pt. Zmierzone 17.12 na 16″ w trybie „więcej miejsca” (2056×1329): pasy `auxiliaryTop*Area` 0…918
  /// i 1138…2056, czyli 220×38 pt, co w skalowaniu domyślnym daje 220 × 1728 / 2056 ≈ 185 pt. Bierzemy 186 pt
  /// (parzyste): pole wyśrodkowane na ekranie o parzystej szerokości ma krawędzie w całych punktach, więc na monitorze
  /// 1× nie rozmywa się na pół piksela, a okno panelu nie przesuwa skorupy o 0,5 pt przy zaokrągleniu początku okna.
  /// Wysokość pola = pasek menu ekranu (jak `virtual`): na MacBooku wcięcie ma wysokość paska, a wyższe pole
  /// zasłoniłoby paski tytułu okien pod paskiem menu.
  public var blackNotchWidth: CGFloat = 186
  /// Najmniejsza szerokość rozwiniętej skorupy: 360 pt, jak powierzchnie. Szerszy pas zostaje szeroki: rozwinięta
  /// skorupa ma te same krawędzie boczne co pas w spoczynku, także w widoku wszystkich agentów i przy rozłożonej karcie.
  public var expandedWidth: CGFloat = 360
  /// Wcięcie poziome pasa od zewnętrznej krawędzi skorupy (`.band{padding:0 18px}`).
  public var bandPadding: CGFloat = 18
  /// Najmniejszy odstęp treści skrzydła od krawędzi fizycznego wcięcia (WIDGET2: ≥ 10 pt).
  public var notchGap: CGFloat = 10
  /// Najmniejsza szerokość skrzydła: 0 — puste skrzydło nie rezerwuje miejsca.
  public var wingMinWidth: CGFloat = 0
  /// Zapas okna panelu na każde skrzydło (pt): okno ma stałą szerokość, a skorupa zmienia się w nim płynnie. Szersza
  /// treść (rzadko: długa liczba + 3 alarmy) poszerza okno.
  public var panelWingReserve: CGFloat = 120
  /// „Uszy” łączące skorupę z paskiem menu (`.fl`/`.fr`: 9 pt poza skorupą).
  public var ear: CGFloat = 9
  /// Promień dolnych rogów: 14 pt w spoczynku i po rozwinięciu (MINIMAL-A §2.2; rozwinięty był 22 pt).
  public var restingRadius: CGFloat = 14
  public var expandedRadius: CGFloat = 14
  /// Sufit całej skorupy razem z pasem; miara prawej powierzchni.
  public var shellCeiling: CGFloat = 240
  /// Sufit skorupy z listą albo kartą (`WidgetLineLayout.listCeiling`, najwyżej 80 % ekranu).
  public var listCeiling: CGFloat = WidgetLineLayout.listCeiling
  /// Domyślna wysokość treści pod pasem w stanie rozwiniętym (focus + „kto czeka” + Glauka/mikrofon w makiecie);
  /// widok DT-6 podaje własną wysokość treści do `expandedShell(bodyHeight:)`.
  public var defaultBodyHeight: CGFloat = 167
  /// Margines od krawędzi ekranu, którego skorupa nie przekracza.
  public var screenMargin: CGFloat = 8
  /// Pełny widok (ROZSTRZYGNIECIA 46): ta sama skorupa, szersza i wysoka na część ekranu, razem z pasem. Wysokość jest
  /// stała: treść się w niej przewija.
  public var fullWidth: CGFloat = 620
  public var fullScreenShare: CGFloat = 0.76
  public var fullCeiling: CGFloat = 820

  public init() {}
}

/// Skorupa narysowana i ramka dla postaci Glauki (`NotchGeometry.shellFrames`).
public struct NotchShellFrames: Equatable, Sendable {
  public let shell: CGRect
  public let figure: CGRect
  /// Wspólna krawędź kamery i rozwiniętego panelu. Obok niej pasek należy do systemu.
  public let camera: CGRect?
}

/// Wcięcie wybranego ekranu i ramki skorupy widgetu (globalny układ AppKit).
public struct NotchGeometry: Equatable, Sendable {
  public let screen: NotchScreenInfo
  /// Prostokąt samego wcięcia (kamera): od prawej krawędzi lewego pasa do lewej krawędzi prawego, wysokość
  /// `safeAreaInsets.top`, przyklejony do górnej krawędzi ekranu.
  public let notch: CGRect
  public let metrics: NotchMetrics
  /// Pas zastępczy na ekranie bez wcięcia: „wcięcie” o szerokości 0 na środku górnej krawędzi, wysokość
  /// = pasek menu. Skrzydła stykają się na środku (odstęp `2 × notchGap`), reszta geometrii bez zmian. Z „Black notch”
  /// (`metrics.blackNotch`) „wcięcie” zastępcze ma szerokość `metrics.blackNotchWidth`: skorupa zawsze je przykrywa,
  /// więc w spoczynku widać czarne pole (bez treści skrzydeł dokładnie pole, `bareBlackNotch`), a skrzydła stoją po
  /// jego bokach jak przy fizycznym wcięciu.
  public let isVirtual: Bool

  /// Czarne pole na ekranie bez wcięcia (`metrics.blackNotch` na pasie zastępczym).
  public var showsBlackNotch: Bool { isVirtual && notch.width > 0 }

  /// Bez kamery zostaje dotychczasowy pas zastępczy, żeby nadal można było trafić w widget. Czarne pole też nie
  /// podlega „Fit to notch”: przełącznika nie ma na ekranie bez wcięcia, więc ukryte ustawienie niczego nie zmienia.
  public var fitsNotch: Bool { metrics.fitToNotch && !isVirtual }

  /// Wysokość pasa widgetu = wysokość wcięcia (`safeAreaInsets.top`), nie stała z makiety.
  public var bandHeight: CGFloat { notch.height }

  /// Wysokość pasa zastępczego, gdy ekran nie podał wysokości paska menu (ukryty pasek, brak odczytu).
  public static let fallbackBandHeight: CGFloat = 24

  /// Liczy geometrię; nil, gdy ekran nie ma wcięcia albo jego dane są niespójne (wtedy `virtual(screen:)`).
  public init?(screen: NotchScreenInfo, metrics: NotchMetrics = NotchMetrics()) {
    guard let notch = NotchGeometry.notchRect(screen) else { return nil }
    self.screen = screen
    self.notch = notch
    self.metrics = metrics
    self.isVirtual = false
  }

  private init(screen: NotchScreenInfo, notch: CGRect, metrics: NotchMetrics) {
    self.screen = screen
    self.notch = notch
    self.metrics = metrics
    self.isVirtual = true
  }

  /// Pas zastępczy u góry na środku ekranu bez wcięcia: widget działa tak samo, tylko nie chowa się
  /// obok wcięcia. Wysokość = pasek menu ekranu (między 18 a 1/4 wysokości ekranu), inaczej `fallbackBandHeight`.
  /// Szerokość „wcięcia” = 0, z „Black notch” `metrics.blackNotchWidth` (najwyżej 1/4 szerokości ekranu), wyśrodkowane.
  /// nil tylko dla ekranu o zerowym rozmiarze.
  public static func virtual(screen: NotchScreenInfo, metrics: NotchMetrics = NotchMetrics()) -> NotchGeometry? {
    let f = screen.frame
    guard f.width > 0, f.height > 0 else { return nil }
    let mb = screen.menuBarHeight
    let h = (mb >= 18 && mb < f.height / 4) ? mb : fallbackBandHeight
    let w = metrics.blackNotch ? max(0, min(metrics.blackNotchWidth, (f.width / 4).rounded(.down))) : 0
    // Krawędzie pola w całych punktach (ekran o nieparzystej szerokości: pół punktu w lewo od środka).
    let x = w > 0 ? (f.midX - w / 2).rounded(.down) : f.midX
    return NotchGeometry(screen: screen, notch: CGRect(x: x, y: f.maxY - h, width: w, height: h), metrics: metrics)
  }

  /// Dolna krawędź paska czasem leży o punkt niżej niż krawędź kamery. Przy ukrytym menu
  /// dalej obowiązuje wysokość wcięcia. Nie wyznaczamy pozycji z rozmiaru okna aplikacji.
  private var expandedTop: CGFloat {
    guard fitsNotch else { return notch.maxY }
    let menu = screen.menuBarHeight
    guard menu > notch.height, menu < screen.frame.height / 4 else { return notch.minY }
    return screen.frame.maxY - menu
  }

  /// Prostokąt wcięcia albo nil (brak `safeAreaInsets.top`, brak któregoś pasa, wcięcie ujemne lub absurdalnie szerokie).
  public static func notchRect(_ s: NotchScreenInfo) -> CGRect? {
    let f = s.frame
    guard s.safeAreaTop > 0, s.safeAreaTop < f.height / 4, f.width > 0, f.height > 0,
          let rawL = s.auxiliaryTopLeft, let rawR = s.auxiliaryTopRight,
          let l = normalizedAux(rawL, in: f), let r = normalizedAux(rawR, in: f) else { return nil }
    let minX = l.maxX, maxX = r.minX
    let width = maxX - minX
    // Wcięcie leży między pasami i zajmuje mniej niż połowę szerokości ekranu (realnie ok. 10–15 %).
    guard width >= 1, width < f.width / 2, minX > f.minX, maxX < f.maxX else { return nil }
    return CGRect(x: minX, y: f.maxY - s.safeAreaTop, width: width, height: s.safeAreaTop)
  }

  /// Pas `auxiliaryTop*Area` w układzie globalnym: jeśli prostokąt mieści się w górnej części ekranu, jest już
  /// globalny; jeśli nie, a mieści się po przesunięciu o `frame.origin`, był względny. Inaczej nil.
  static func normalizedAux(_ a: CGRect, in f: CGRect) -> CGRect? {
    guard a.width > 0, a.height > 0 else { return nil }
    if fitsTop(a, f) { return a }
    let shifted = a.offsetBy(dx: f.minX, dy: f.minY)
    return fitsTop(shifted, f) ? shifted : nil
  }

  private static func fitsTop(_ a: CGRect, _ f: CGRect) -> Bool {
    let eps: CGFloat = 0.5
    return a.minX >= f.minX - eps && a.maxX <= f.maxX + eps && a.maxY <= f.maxY + eps && a.maxY >= f.maxY - eps
      && a.minY >= f.minY - eps
  }

  // MARK: ramki skorupy

  /// Szerokość skrzydła po dolnym limicie (`wingMinWidth`).
  public func wingWidth(_ wing: CGFloat) -> CGFloat { max(metrics.wingMinWidth, wing) }

  /// Czarne pole w spoczynku bez treści skrzydeł: skorupa = samo pole (186 pt, wielkość wcięcia MacBooka), bez odstępów
  /// i boków pasa. Boki dochodzą dopiero z treścią skrzydła (kropki agentów), jak przy fizycznym wcięciu.
  public func bareBlackNotch(left: CGFloat, right: CGFloat) -> Bool {
    showsBlackNotch && wingWidth(left) <= 0 && wingWidth(right) <= 0
  }

  /// Szerokość skorupy w spoczynku: wcięcie + po każdej stronie (odstęp + skrzydło + bok pasa).
  public func restingWidth(left: CGFloat, right: CGFloat) -> CGFloat {
    if fitsNotch || bareBlackNotch(left: left, right: right) { return notch.width }
    return notch.width + 2 * (metrics.notchGap + metrics.bandPadding) + wingWidth(left) + wingWidth(right)
  }

  /// Symetryczny skrót (oba skrzydła tej samej szerokości).
  public func restingWidth(wing: CGFloat) -> CGFloat { restingWidth(left: wing, right: wing) }

  /// Krawędzie rozwiniętej skorupy jako odległości od środka wcięcia (MINIMAL-A §2.2): te same co pas w spoczynku,
  /// gdy pas ma ≥ `metrics.expandedWidth` (360 pt). Węższy pas rośnie do 360: brakujące punkty dostaje najpierw
  /// krótsza strona, aż strony się zrównają, resztę dzielimy po równo. Żadna krawędź nie przesuwa się do środka.
  public func expandedHalves(left: CGFloat, right: CGFloat) -> (left: CGFloat, right: CGFloat) {
    if fitsNotch {
      // W nagłówku pod kamerą oba skrzydła dzielą jeden wiersz bez pustego miejsca na obiektyw.
      let row = wingWidth(left) + wingWidth(right) + 2 * (metrics.bandPadding + metrics.notchGap)
      let half = max(metrics.expandedWidth, notch.width, row) / 2
      return (half, half)
    }
    var l = notch.width / 2 + metrics.notchGap + wingWidth(left) + metrics.bandPadding
    var r = notch.width / 2 + metrics.notchGap + wingWidth(right) + metrics.bandPadding
    var deficit = metrics.expandedWidth - (l + r)
    guard deficit > 0 else { return (l, r) }
    let even = min(deficit, abs(l - r))
    if l < r { l += even } else { r += even }
    deficit -= even
    l += deficit / 2
    r += deficit / 2
    return (l, r)
  }

  /// Szerokość rozwiniętej skorupy: pas spoczynku, nie mniej niż 360 pt.
  public func expandedWidth(left: CGFloat, right: CGFloat) -> CGFloat {
    let h = expandedHalves(left: left, right: right)
    return h.left + h.right
  }

  public func expandedWidth(wing: CGFloat) -> CGFloat { expandedWidth(left: wing, right: wing) }

  /// Spoczynek z pustymi skrzydłami.
  public var restingWidth: CGFloat { restingWidth(left: 0, right: 0) }
  public var expandedWidth: CGFloat { expandedWidth(left: 0, right: 0) }
  public var restingShell: CGRect { restingShell(left: 0, right: 0) }

  /// Skorupa w spoczynku (sam pas, przyklejony do górnej krawędzi), NIESYMETRYCZNA: każde skrzydło od swojej strony
  /// wcięcia. Przesunięta tylko wtedy, gdy wyszłaby poza ekran.
  public func restingShell(left: CGFloat, right: CGFloat) -> CGRect {
    if fitsNotch || bareBlackNotch(left: left, right: right) { return notch }
    let minX = notch.minX - (metrics.notchGap + wingWidth(left) + metrics.bandPadding)
    return place(minX: minX, width: restingWidth(left: left, right: right), height: bandHeight)
  }

  public func restingShell(wing: CGFloat) -> CGRect { restingShell(left: wing, right: wing) }

  /// Skorupa rozwinięta: pas + treść (`bodyHeight`, domyślnie z makiety), krawędzie z `expandedHalves`; całość nie
  /// wyższa niż sufit listy (`listCeiling`, najwyżej 80 % wysokości ekranu).
  public func expandedShell(bodyHeight: CGFloat? = nil, left: CGFloat, right: CGFloat) -> CGRect {
    let body = min(max(0, bodyHeight ?? metrics.defaultBodyHeight), maxBodyHeight)
    let h = expandedHalves(left: left, right: right)
    return place(minX: notch.midX - h.left, width: h.left + h.right, height: bandHeight + body)
  }

  /// Połowy pełnego widoku od środka wcięcia: po równo, a gdy skrzydła są szersze, jego krawędź idzie za nimi (pas
  /// zostaje w całości na skorupie).
  private func fullHalves(left: CGFloat, right: CGFloat) -> (left: CGFloat, right: CGFloat) {
    let h = expandedHalves(left: left, right: right), half = metrics.fullWidth / 2
    return (max(half, h.left), max(half, h.right))
  }

  /// Skorupa pełnego widoku: ta sama góra, promień i uszy co lista, w całości na ekranie, także małym.
  public func fullShell(left: CGFloat, right: CGFloat) -> CGRect {
    let f = screen.frame, h = fullHalves(left: left, right: right)
    let tall = min(metrics.fullCeiling, (f.height * metrics.fullScreenShare).rounded(.down),
                   expandedTop - f.minY - metrics.screenMargin)
    return place(minX: notch.midX - h.left, width: h.left + h.right, height: max(bandHeight, tall))
  }

  /// Strona w pełnym widoku: od pasa do wiersza z ikoną zwijania, na całą szerokość skorupy.
  public func fullPage(inShell s: CGRect) -> CGRect {
    let foot = WidgetLineLayout.fullFoot
    return CGRect(x: s.minX, y: s.minY + foot, width: s.width, height: max(0, s.height - bandHeight - foot))
  }

  /// Najwyższa treść pod pasem: sufit listy (`listCeiling`, najwyżej 80 % ekranu) minus pas.
  public var maxBodyHeight: CGFloat {
    max(0, min(metrics.listCeiling, WidgetLineLayout.ceiling(screenHeight: screen.frame.height)) - bandHeight)
  }

  public func expandedShell(bodyHeight: CGFloat? = nil, wing: CGFloat = 0) -> CGRect {
    expandedShell(bodyHeight: bodyHeight, left: wing, right: wing)
  }

  /// Ramka skorupy dla postaci Glauki (`WidgetController.onShellFrame`): skorupa poszerzona do krawędzi, do których
  /// rozwija się po najechaniu (pas węższy od 360 pt rośnie na boki). Dom postaci (`GlaukaFloatPlacement.home`) liczony
  /// od tej ramki stoi obok rozwiniętej skorupy, więc rozwinięcie nie spycha postaci w dół. Wysokość = skorupa.
  public func figureShell(_ shell: CGRect, left: CGFloat, right: CGFloat) -> CGRect {
    let reach = expandedShell(bodyHeight: 0, left: left, right: right)
    let minX = min(shell.minX, reach.minX), maxX = max(shell.maxX, reach.maxX)
    return CGRect(x: minX, y: shell.minY, width: maxX - minX, height: shell.height)
  }

  /// Ramki widgetu z jednego miejsca (`WidgetController.applyFrame`): `shell` = skorupa narysowana (panel, pole
  /// kliknięcia), `figure` = ramka podawana postaci Glauki (`onShellFrame`), z której kontroler postaci liczy dom, cel
  /// upuszczenia i strefę omijania (`GlaukaWidgetZone`). W spoczynku i po rozwinięciu `figure` ma te same krawędzie
  /// boczne, więc postać stoi w tym samym miejscu.
  public func shellFrames(expanded: Bool, full: Bool = false, bodyHeight: CGFloat, left: CGFloat, right: CGFloat) -> NotchShellFrames {
    let shell = full ? fullShell(left: left, right: right)
      : expanded ? expandedShell(bodyHeight: bodyHeight, left: left, right: right)
      : restingShell(left: left, right: right)
    let bottom = expanded || full ? expandedTop : notch.minY
    let camera = CGRect(x: notch.minX, y: bottom, width: notch.width, height: notch.maxY - bottom)
    return NotchShellFrames(shell: shell, figure: figureShell(shell, left: left, right: right),
                            camera: fitsNotch ? camera : nil)
  }

  /// Ramka panelu: stała szerokość z zapasem na skrzydła (`panelWingReserve`), wyśrodkowana na wcięciu, z uszami;
  /// szersza tylko wtedy, gdy skorupa + uszy się nie mieszczą. Wysokość = skorupa (rozwinięcie rośnie w dół). Zapas
  /// obejmuje też pełny widok: okno, które zmieniłoby szerokość w chwili rozwinięcia, przesunęłoby skorupę o skok.
  public func panelFrame(forShell s: CGRect) -> CGRect {
    // AppKit zaokrągla początek okna do punktu. Zaokrąglamy na zewnątrz tylko przezroczysty
    // kontener. Obraz i pole kliknięcia zachowują granice kamery, np. 771,5…956,5.
    let f = screen.frame
    if fitsNotch {
      let row = s.union(notch)
      // W spoczynku samo wcięcie; rozwinięte ma od razu szerokość pełnego widoku.
      guard s.minY < notch.minY else { return row.integral }
      let w = min(metrics.fullWidth, f.width - 2 * (metrics.screenMargin + metrics.ear))
      return row.union(CGRect(x: notch.midX - w / 2, y: s.minY, width: w, height: s.height)).intersection(f).integral
    }
    let reserve = max(notch.width / 2 + metrics.notchGap + metrics.panelWingReserve + metrics.bandPadding,
                      min(metrics.fullWidth, f.width - 2 * (metrics.screenMargin + metrics.ear)) / 2)
    let half = max(reserve, notch.midX - s.minX, s.maxX - notch.midX) + metrics.ear
    var x = notch.midX - half
    let w = min(2 * half, f.width)
    x = min(max(x, f.minX), f.maxX - w)
    return CGRect(x: x, y: s.minY, width: w, height: s.height)
  }

  /// Ramka o szerokości `width`, lewą krawędzią w `minX`, przyklejona do góry ekranu; przesunięta w granice ekranu
  /// (margines + ucho), wcięcie zawsze zostaje pod skorupą.
  private func place(minX: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
    let f = screen.frame
    let w = min(width, f.width - 2 * (metrics.screenMargin + metrics.ear))
    let x = min(max(minX, f.minX + metrics.screenMargin + metrics.ear), f.maxX - metrics.screenMargin - metrics.ear - w)
    let h = min(height, max(0, expandedTop - f.minY))
    return CGRect(x: x, y: expandedTop - h, width: w, height: h)
  }

  /// Odległość górnej krawędzi prostokąta od górnej krawędzi ekranu (0 = skorupa zaczyna się na samej górze ekranu,
  /// wcięcie zlewa się ze skorupą). Ramki liczone z `screen.frame`, nigdy z `visibleFrame` (ten kończy się pod paskiem
  /// menu, czyli dokładnie tam, gdzie wcięcia już nie ma — błąd 14.11).
  public func topInset(of r: CGRect) -> CGFloat { screen.frame.maxY - r.maxY }

  /// Czy punkt (układ ekranu) trafia w korpus skorupy: prostokąt bez obszarów poza łukami rogów. Wszystko
  /// inne w ramce panelu (uszy, zapas na czas zwijania, rogi) przepuszcza kliknięcia do paska menu pod spodem.
  public static func shellContains(_ p: CGPoint, shell s: CGRect, radius: CGFloat, roundTop: Bool = false) -> Bool {
    guard s.width > 0, s.height > 0, p.x >= s.minX, p.x <= s.maxX, p.y >= s.minY, p.y <= s.maxY else { return false }
    let r = max(0, min(radius, s.width / 2, roundTop ? s.height / 2 : s.height))
    let edge = roundTop ? min(p.y - s.minY, s.maxY - p.y) : p.y - s.minY
    guard r > 0, edge < r else { return true }
    let cx: CGFloat
    if p.x < s.minX + r { cx = s.minX + r } else if p.x > s.maxX - r { cx = s.maxX - r } else { return true }
    let dx = p.x - cx, dy = edge - r
    return dx * dx + dy * dy <= r * r
  }

  /// Prostokąt z globalnego układu AppKit (y w górę od dołu ekranu głównego) w układ Quartz/`CGWindowList`
  /// (y w dół od góry ekranu głównego). `primaryHeight` = wysokość `NSScreen.screens[0].frame`. Do pomiaru okna
  /// na żywo (uprząż `NOTCH-pozycja`) i testów.
  public static func quartzRect(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
    CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
  }

  /// Skrzydła pasa (układ ekranu): lewe od wewnętrznej krawędzi lewego boku pasa, prawe do wewnętrznej krawędzi
  /// prawego; szerokości `wingWidth(left)`, `wingWidth(right)`. W spoczynku strefa kończy się dokładnie `notchGap`
  /// przed wcięciem; w rozwiniętej (szerszej, wyśrodkowanej) skorupie dalej od wcięcia.
  public func wingZones(inShell s: CGRect, left: CGFloat, right: CGFloat) -> (left: CGRect, right: CGRect) {
    let y = s.maxY - bandHeight
    let (lw, rw) = (wingWidth(left), wingWidth(right))
    let l = CGRect(x: s.minX + metrics.bandPadding, y: y, width: lw, height: bandHeight)
    let r = CGRect(x: s.maxX - metrics.bandPadding - rw, y: y, width: rw, height: bandHeight)
    return (l, r)
  }

  public func wingZones(inShell s: CGRect, wing: CGFloat) -> (left: CGRect, right: CGRect) {
    wingZones(inShell: s, left: wing, right: wing)
  }

  /// Skrzydła pasa przyklejone do WCIĘCIA, nie do skorupy (R2, D1: „elementy pasa nie zmieniają pozycji przy
  /// rozwinięciu — skorupa rośnie wokół nich”): lewe kończy się `notchGap` przed wcięciem, prawe zaczyna `notchGap`
  /// za nim, w spoczynku i po rozwinięciu w tych samych punktach ekranu. W spoczynku = `wingZones(inShell:
  /// restingShell(...))`; rozwinięta skorupa (≥ pas) zawsze je obejmuje.
  public func wingAnchors(left: CGFloat, right: CGFloat) -> (left: CGRect, right: CGRect) {
    if fitsNotch {
      return wingZones(inShell: expandedShell(bodyHeight: 0, left: left, right: right), left: left, right: right)
    }
    let y = notch.minY
    let (lw, rw) = (wingWidth(left), wingWidth(right))
    return (CGRect(x: notch.minX - metrics.notchGap - lw, y: y, width: lw, height: bandHeight),
            CGRect(x: notch.maxX + metrics.notchGap, y: y, width: rw, height: bandHeight))
  }
}

/// Wybór ekranu widgetu. najpierw ekran wbudowany z wcięciem; bez niego pas
/// zastępczy u góry na środku — na ekranie wbudowanym bez wcięcia, a bez ekranu wbudowanego (zamknięta klapa, Mac
/// stacjonarny) na pierwszym ekranie z listy (`NSScreen.screens[0]` = ekran z paskiem menu), który nie jest małym
/// ekranem modułu (`minVirtualWidth`). Brak widgetu tylko bez żadnego ekranu.
public enum NotchScreenPick {
  /// Najmniejsza szerokość ekranu dla pasa zastępczego: ekran moduleONE (800×800) nigdy nie dostaje widgetu.
  public static let minVirtualWidth: CGFloat = 1024

  /// Ekran z prawdziwym wcięciem: pierwszy wbudowany, dla którego da się policzyć wcięcie. Zewnętrzny monitor nigdy,
  /// nawet gdyby zgłosił `safeAreaInsets`.
  public static func chooseNotch(_ screens: [NotchScreenInfo], metrics: NotchMetrics = NotchMetrics()) -> NotchGeometry? {
    for s in screens where s.isBuiltin {
      if let g = NotchGeometry(screen: s, metrics: metrics) { return g }
    }
    return nil
  }

  /// Geometria widgetu: wcięcie, a bez niego pas zastępczy.
  public static func choose(_ screens: [NotchScreenInfo], metrics: NotchMetrics = NotchMetrics()) -> NotchGeometry? {
    if let g = chooseNotch(screens, metrics: metrics) { return g }
    let candidate = screens.first(where: \.isBuiltin) ?? screens.first(where: { $0.frame.width >= minVirtualWidth })
    return candidate.flatMap { NotchGeometry.virtual(screen: $0, metrics: metrics) }
  }

  /// Dlaczego nie ma prawdziwego wcięcia (log i zdanie informacyjne; widget i tak działa na pasie zastępczym).
  public enum Absence: String, Sendable { case noBuiltin = "no-builtin", noNotch = "no-notch" }

  public static func absence(_ screens: [NotchScreenInfo]) -> Absence? {
    if chooseNotch(screens) != nil { return nil }
    return screens.contains(where: \.isBuiltin) ? .noNotch : .noBuiltin
  }
}

/// Poziom okna widgetu (NOTCH-pozycja, 14.11). Skorupa zaczyna się na y = 0 ekranu, czyli w pasie menu: okno musi
/// leżeć NAD paskiem menu (`kCGMainMenuWindowLevel` 24) i ikonami paska (`kCGStatusWindowLevel` 25), inaczej pasek
/// menu je przykrywa, a AppKit spycha ramkę pod pasek (stąd skorupa „pod wcięciem” na y = 39).
/// Pod rozwijanymi menu (`kCGPopUpMenuWindowLevel` 101) i monitami systemu, więc otwarte menu aplikacji i ikon paska
/// rysują się nad skorupą.
public enum NotchWindowLevel {
  /// `mainMenu + 3` = 27 (DT-zwiad §2.8).
  public static var panel: Int { Int(CGWindowLevelForKey(.mainMenuWindow)) + 3 }
  /// Najniższy poziom, przy którym skorupa jest nad ikonami paska menu.
  public static var minimum: Int { Int(CGWindowLevelForKey(.statusWindow)) + 1 }
  /// Rozwijane menu (paska i aplikacji) — widget musi zostać pod nimi.
  public static var popUpMenu: Int { Int(CGWindowLevelForKey(.popUpMenuWindow)) }
}
