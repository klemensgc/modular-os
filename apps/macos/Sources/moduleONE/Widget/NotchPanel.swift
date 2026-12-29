// Natywny panel widgetu przy wcięciu (WP-DESKTOP DT-4; K0-76, K0-78): nieaktywujący, bez ramki, nad paskiem menu,
// na wszystkich Spaces i obok aplikacji pełnoekranowych; nigdy nie bierze klawiatury (nie kradnie fokusu) i nie
// jest w `WindowRegistry` (rejestracja przestawiłaby aplikację na `.regular`; DT-zwiad §2.1). Bez treści
// `NotchShellView` rysuje sam kształt skorupy (czerń makiet `#000`, uszy 9 pt, zaokrąglone dolne rogi); z treścią
// (DT-6: `install(content:)`, host SwiftUI na całą ramkę panelu) kształt i jego animację rysuje SwiftUI, a widok
// AppKit zostaje warstwą myszy: pole kliknięcia i śledzenia = skorupa docelowa (`shellRect`), reszta panelu
// (uszy, zapas na czas zwijania) przepuszcza kliknięcia.
//
// Mysz: obszar śledzenia = skorupa (bez uszu), `.activeAlways` (aplikacja jest `.accessory` i prawie nigdy
// aktywna); zgłoszenia wejścia/wyjścia są odszumiane (`reportedInside`) i po każdej zmianie ramki sprawdzane
// z prawdziwą pozycją kursora, bo AppKit przy zmianie rozmiaru okna pod kursorem nie zawsze wysyła parę
// entered/exited. Klik = `.click` (pierwszy klik działa bez aktywacji: `acceptsFirstMouse`). Przezroczyste uszy nie
// mają obszaru śledzenia; poza ramką panelu kliknięcia trafiają do aplikacji pod spodem.
//
// Poziom: `mainMenu + 3` (= 27, `NotchWindowLevel.panel`; nad paskiem menu i ikonami paska, pod rozwijanymi menu
// `popUpMenu` = 101 i pod monitami systemu; DT-zwiad §2.8). Zachowanie przy pełnym ekranie, Spaces, blokadzie
// i udostępnianiu ekranu: H-D12.
//
// Pozycja (NOTCH-pozycja, 14.11): skorupa zaczyna się na y = 0 ekranu i obejmuje wcięcie. Dwie rzeczy psuły to
// w DT-4: (1) `isFloatingPanel = true` ustawione PO `level` przestawia poziom na `.floating` (3), więc okno było pod
// paskiem menu; (2) AppKit przy pokazaniu i zmianie ramki woła `constrainFrameRect(_:to:)`, który okno poniżej
// poziomu paska menu spycha pod pasek (y = 39 od góry). Teraz: poziom ustawiany na końcu i bez `isFloatingPanel`,
// `constrainFrameRect` zwraca ramkę bez zmian (liczona z `screen.frame` w `NotchGeometry`, nie z `visibleFrame`).
//
// Kliknięcia poza skorupą: okno jest szersze od skorupy (uszy, zapas na czas zwijania) i leży na pasku menu, więc
// przezroczysta część nie może zjadać kliknięć. Panel przełącza `ignoresMouseEvents` według pozycji kursora
// (monitory `mouseMoved` lokalny i globalny — mysz nie wymaga zgody Dostępności): kursor nad korpusem skorupy
// (`NotchGeometry.shellContains`) → panel bierze mysz, poza nim → kliknięcia idą do paska menu pod spodem.
//
// Najechanie (WIDGET2): podział ról. Monitory (globalny
// i lokalny) TYLKO przełączają przepuszczanie kliknięć; najechanie zgłasza obszar śledzenia skorupy, gdy panel
// przyjmuje mysz. Jedyny wyjątek: w chwili przełączenia na „przyjmuje” kursor jest już w skorupie, a AppKit nie wyśle
// wtedy `mouseEntered` (obszar był głuchy przy `ignoresMouseEvents`), więc `syncHover` raz uzgadnia stan od razu —
// bez czekania na kolejny ruch. Wyjście ze skorupy (obszar śledzenia) przestawia przepuszczanie od razu.
//
// TEMPO: maszyna rozwija bez opóźnienia i zwija od razu po zjechaniu. Zgłoszenie wejścia
// przechodzi przez `WidgetEntryGate` (MOCore): wejście bez fizycznego ruchu (zmiana ramki pod stojącym kursorem) czeka
// na ruch, wejście z boku po pasku menu albo w pełnym pędzie czeka, aż kursor w skorupie zwolni albo stanie
// (`dwellMs`). Każdy odczyt pozycji (`updateMouse`) karmi bramkę; zwykłe wejście od dołu otwiera od razu.
//
// R3 S1 (skupienie): wciśnięcie, przeciąganie i puszczenie lewego przycisku oraz prawy klik przechodzą najpierw przez
// `onGesture` (kontroler: kropka taba po stronie kropek, linia skupienia po stronie śledzonych — strony z `WidgetSides`).
// Obsłużone zdarzenie nie trafia do SwiftUI.
// W trakcie przeciągania (`gestureActive`) panel nie przepuszcza kliknięć (kursor bywa nad wcięciem, poza skorupą),
// a najechanie jest zamrożone — zwinięty widget się nie rozwija, rozwinięty się nie zwija.
//
// Klawiatura (2.13.0, WP-NOTCH-DOPASOWANIE §3.4): panel przyjmuje ją wyłącznie na czas pisania w polu — „+” albo pole
// własnej odpowiedzi w karcie pytania. Ile, liczy kontroler (`WidgetKeyboardNeed`); panel tylko wykonuje
// (`acceptsKeys`). W trakcie pisania w karcie panel zgłasza kliknięcia (w polu tekstowym albo obok,
// `onFieldPointer`) i utratę statusu okna kluczowego (`onResignKey`), a Return połyka (`swallowsReturn`): Enter, ⌘↵
// i ⇧↵ niczego nie wysyłają. Klawiaturę zawsze oddaje `releaseKey()`; nigdy `NSApp.activate`.
//
// Pełny widok (ROZSTRZYGNIECIA 46): strona (`FullViewHost`) stoi nad hostem SwiftUI, w prostokącie skorupy docelowej pod
// pasem. Mysz wciśnięta na stronie należy do strony aż do puszczenia, a klawisze, gdy strona ma fokus, idą do niej bez
// żadnego połykania. Niesiony plik bierze `FileDropView` nad stroną; panel przestaje przepuszczać mysz także w trakcie
// przeciągania z innej aplikacji, bo monitory słuchają `leftMouseDragged`.
import AppKit
import MOCore

final class NotchPanel: NSPanel {
  static let level = NSWindow.Level(rawValue: NotchWindowLevel.panel)

  /// Zdarzenia myszy dla `WidgetStateMachine` (wątek główny).
  var onEvent: ((WidgetEvent) -> Void)?
  /// Każdy ruch kursora nad panelem i wyjście z niego (R2: najechanie wiersza listy i kropki tabu liczy kontroler;
  /// `nil` = kursor poza skorupą). Punkt w układzie ekranu.
  var onPointerMove: ((CGPoint?) -> Void)?
  /// R3 S1: zdarzenie myszy (lewy przycisk: wciśnięcie, ruch, puszczenie; prawy klik) i punkt ekranu; true = obsłużone.
  var onGesture: ((NSEvent, CGPoint) -> Bool)?
  /// TEMPO: widget rozwinięty (alarm, karta, kłódka) — bramka wejścia przepuszcza wtedy każdy ruch. Ustawia kontroler.
  var shellExpanded = false
  /// TEMPO: wysokość pasa menu (pas widgetu) dla bramki wejścia. Ustawia kontroler.
  var bandHeight: CGFloat = 38
  private var gate = WidgetEntryGate()
  private var dwellItem: DispatchWorkItem?
  /// Trwa przeciąganie kropki: mysz zostaje przy panelu, najechanie zamrożone.
  var gestureActive = false {
    didSet {
      guard gestureActive != oldValue else { return }
      if !gestureActive { updateMouse(sync: true) }
    }
  }
  let shell = NotchShellView()

  init() {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
               backing: .buffered, defer: true)
    collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    hidesOnDeactivate = false
    isMovable = false
    isMovableByWindowBackground = false
    becomesKeyOnlyIfNeeded = true
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    ignoresMouseEvents = false
    isReleasedWhenClosed = false
    animationBehavior = .none
    contentView = shell
    shell.onEvent = { [weak self] e in self?.shellEvent(e) }
    shell.onPointer = { [weak self] in self?.updateMouse() }
    shell.frozen = { [weak self] in self?.gestureActive ?? false }
    // Na końcu i bez `isFloatingPanel = true`: ten setter przestawia poziom na `.floating` (3) — błąd 14.11.
    level = NotchPanel.level
  }

  /// Ramka bez poprawek AppKit: domyślna implementacja spycha okno poniżej poziomu paska menu pod pasek
  /// (`visibleFrame`), a skorupa ma zaczynać się na y = 0 ekranu, w pasie wcięcia.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

  private var mouseMonitors: [Any] = []

  /// Człowiek wcisnął przycisk myszy na stronie pełnego widoku.
  var onPagePress: (() -> Void)?
  /// Panel przestał być oknem kluczowym (dla strony; pola wcięcia mają `onResignKey`).
  var onPageResign: (() -> Void)?
  private var pressInPage = false

  /// Fokus klawiatury jest na stronie pełnego widoku.
  private var pageTypes: Bool {
    guard acceptsKeys, let page = shell.page, let v = firstResponder as? NSView else { return false }
    return v.isDescendant(of: page)
  }

  /// Fokus schodzi ze strony: następne pole panelu nie dzieli z nią klawiszy.
  func leavePage() {
    if let page = shell.page, let v = firstResponder as? NSView, v.isDescendant(of: page) { makeFirstResponder(nil) }
  }

  /// Zdarzenie myszy należy do strony: wciśnięte na niej, a przeciągnięcie i puszczenie razem z tym wciśnięciem.
  private func pageOwns(_ e: NSEvent) -> Bool {
    switch e.type {
    case .leftMouseDown, .rightMouseDown:
      pressInPage = shell.pageTakes(e.locationInWindow)
      if pressInPage { onPagePress?() }
      return pressInPage
    case .leftMouseDragged: return pressInPage
    case .leftMouseUp:
      defer { pressInPage = false }
      return pressInPage
    default: return false
    }
  }

  /// ⌘C, ⌘X, ⌘V, ⌘A, ⌘Z i ⇧⌘Z w polu strony. Aplikacja paska menu bywa nieaktywna, więc skrót nie może zależeć od jej menu.
  private func pageEdit(_ e: NSEvent) -> Bool {
    let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
    guard pageTypes, mods == .command || mods == [.command, .shift], let v = firstResponder else { return false }
    let action: Selector
    switch (e.charactersIgnoringModifiers?.lowercased(), mods == .command) {
    case ("c", true): action = #selector(NSText.copy(_:))
    case ("x", true): action = #selector(NSText.cut(_:))
    case ("v", true): action = #selector(NSText.paste(_:))
    case ("a", true): action = #selector(NSText.selectAll(_:))
    case ("z", true): v.undoManager?.undo(); return true
    case ("z", false): v.undoManager?.redo(); return true
    default: return false
    }
    return v.tryToPerform(action, with: self)
  }

  override func sendEvent(_ event: NSEvent) {
    if pageOwns(event) || (pageTypes && (event.type == .keyDown || event.type == .keyUp)) { return super.sendEvent(event) }
    // Pole karty: wciśnięcie przed SwiftUI (w polu tekstowym czy obok), puszczenie po nim (akcja przycisku już poszła).
    if acceptsKeys, event.type == .leftMouseDown {
      onFieldPointer?(true, inTextField(event))
    }
    if event.type == .leftMouseUp, onFieldPointer != nil {
      DispatchQueue.main.async { [weak self] in self?.onFieldPointer?(false, false) }
    }
    switch event.type {
    case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown:
      if let g = onGesture, g(event, NSEvent.mouseLocation) { return }
    case .keyDown:
      // Pole karty: Return (także z ⌘ i ⇧) nic nie wysyła i nic nie zatwierdza; tylko kończenie kompozycji IME idzie
      // do pola.
      // Przytrzymany Return też nie: wysłałby po tekście człowieka następny szkic.
      if acceptsKeys, swallowsReturn || event.isARepeat, event.keyCode == 36 || event.keyCode == 76, !composing { return }
      if swallowsKeys { return }
      // Pole „+” (nowy agent) albo pole karty: klawisze idą do pola tekstowego zwykłą drogą.
      if acceptsKeys { break }
      // Panel nie bierze klawiatury, więc system klawiszy tu nie przysyła. Gdyby klawisz tu trafił, idzie trasą
      // rozłożonej karty (`OpenLineKeys`), z tymi samymi strażnikami co klik, i nie przechodzi dalej.
      _ = onKey?(event)
      return
    case .keyUp:
      if acceptsKeys { break }
      return
    default:
      break
    }
    super.sendEvent(event)
  }

  /// Klawisz podany panelowi (wątek główny); true = obsłużony.
  var onKey: ((NSEvent) -> Bool)?
  /// Pole karty: wciśnięcie (`true`, czy w polu tekstowym) i puszczenie przycisku myszy (`false`).
  var onFieldPointer: ((_ down: Bool, _ inText: Bool) -> Void)?
  /// Panel przestał być oknem kluczowym (klik w inną aplikację, schowanie).
  var onResignKey: (() -> Void)?
  /// W trakcie pisania w polu karty: Return połykany.
  var swallowsReturn = false
  /// Słowa do osoby właśnie wychodzą: panel trzyma klawiaturę, a klawisze nie trafiają ani do pola, ani do innej aplikacji.
  var swallowsKeys = false
  override func performKeyEquivalent(with event: NSEvent) -> Bool { pageEdit(event) || swallowsKeys || super.performKeyEquivalent(with: event) }

  /// Punkt zdarzenia trafia w pole tekstowe (pole karty albo „+”, także w jego edytor).
  private func inTextField(_ event: NSEvent) -> Bool {
    guard let root = contentView else { return false }
    var v = root.hitTest(root.convert(event.locationInWindow, from: nil))
    while let x = v {
      if x is NSText || x is NSTextField { return true }
      v = x.superview
    }
    return false
  }

  /// Edytor pola ma niezatwierdzoną kompozycję (IME): Return ją kończy, nie wysyła.
  private var composing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() ?? false }

  /// Kto trzyma klawiaturę, widać w dzienniku (bez treści).
  override func becomeKey() {
    super.becomeKey()
    log("widget.keyboard take notch")
  }

  override func resignKey() {
    super.resignKey()
    log("widget.keyboard give notch")
    onPageResign?()
    onResignKey?()
  }

  /// Wyłącznie na czas pisania w polu („+” albo pole karty; liczy `WidgetKeyboardNeed`): panel może przyjąć klawiaturę,
  /// nie aktywując aplikacji (panel nieaktywujący). Poza polem panel nigdy nie jest kluczowy i nie kradnie fokusu.
  var acceptsKeys = false {
    didSet {
      guard acceptsKeys != oldValue else { return }
      if acceptsKeys { if isVisible { makeKey() } } else { releaseKey() }
    }
  }

  override var canBecomeKey: Bool { acceptsKeys }

  /// Oddaje klawiaturę (schowanie i ponowne pokazanie zdejmuje status kluczowego okna).
  private func releaseKey() {
    guard isKeyWindow else { return }
    orderOut(nil)
    if !mouseMonitors.isEmpty { stageFrontRegardless() }
  }
  override var canBecomeMain: Bool { false }

  /// Ustawia ramkę panelu i skorupę docelową (pole myszy). `panelFrame` może być większy niż skorupa + uszy:
  /// przy zwijaniu panel zostaje duży, aż SwiftUI skończy animację kształtu (`WidgetController`).
  func apply(panelFrame: CGRect, shellFrame: CGRect, cornerRadius: CGFloat, ear: CGFloat, camera: CGRect? = nil) {
    if frame != panelFrame {
      let grew = panelFrame.height > frame.height
      setFrame(panelFrame, display: false)
      // WIDGET-R4: host SwiftUI ma stałą wysokość, więc rośnięcie okna w dół (garb Glauki pod skorupą) nie unieważnia
      // jego rysunku — odsłonięty pas zostawał nieodmalowany (garb ucięty na zrzucie 2b). Wymuszamy odmalowanie.
      if grew {
        shell.content?.needsDisplay = true
        // Ponownie po ruchu skorupy (0,2 s): SwiftUI odmalowuje tylko unieważnione części warstwy.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
          self?.shell.content?.needsDisplay = true
          self?.shell.content?.setNeedsDisplay(self?.shell.content?.bounds ?? .zero)
        }
      }
    }
    shell.layout(shell: shellFrame.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY), radius: cornerRadius, ear: ear,
                 camera: camera?.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY))
    updateMouse(sync: true)
  }

  func show(raise: Bool = false) {
    guard raise || !isVisible || !isOnActiveSpace else { return }
    stageFrontRegardless()
    installMouseMonitors()
    updateMouse(sync: true)
  }

  func hide() {
    removeMouseMonitors()
    if isVisible { orderOut(nil) }
    shell.resetHover()
    gate.exit()
    dwellItem?.cancel()
    dwellItem = nil
  }

  /// Skorupa docelowa w układzie ekranu (pole myszy).
  var shellOnScreen: CGRect { shell.shellRect.offsetBy(dx: frame.minX, dy: frame.minY) }

  /// Ta sama strefa dla ruchu, oczekiwania na postój i kliknięć. Ramka okna obejmuje też obie
  /// części paska obok kamery, ale mysz nad nimi należy do systemu.
  func mouseArea(contains point: CGPoint) -> Bool {
    shell.mouseArea(contains: convertPoint(fromScreen: point))
  }

  /// Kursor nad korpusem skorupy → panel bierze mysz; poza nim → przepuszcza kliknięcia (pasek menu pod spodem).
  /// Najechanie uzgadnia tylko przy przełączeniu (albo `sync`: zmiana ramki, pokazanie) — resztę robi obszar śledzenia.
  func updateMouse(sync: Bool = false) {
    let p = NSEvent.mouseLocation
    let waiting = gate.hold != .none
    let moved = gate.sample(p, now: NotchPanel.nowMs())
    // R3 S1: w trakcie przeciągania panel trzyma mysz (kursor bywa nad wcięciem, poza skorupą).
    let inside = isVisible && (gestureActive || mouseArea(contains: p))
    let flip = ignoresMouseEvents == inside
    if flip { ignoresMouseEvents = !inside }
    // R2: strefa wyłączona z rozwijania (kropki tabów w spoczynku, D4) zmienia się w obrębie skorupy, więc przy
    // wyłączeniu uzgadniamy najechanie przy każdym ruchu nad skorupą (tanie: porównanie z ostatnim zgłoszeniem).
    if flip || sync || (inside && shell.hoverExclusion != nil) { shell.syncHover() }
    // TEMPO: wejście czekało (stojący kursor, przelot) — ten ruch może je otworzyć.
    if waiting, moved { reconsiderEntry(at: p) }
    if inside || flip { onPointerMove?(inside ? p : nil) }
  }

  // MARK: TEMPO — bramka wejścia

  private static func nowMs() -> Int { Int(ProcessInfo.processInfo.systemUptime * 1000) }

  /// Zdarzenia skorupy: wejście przez bramkę, reszta bez zmian.
  private func shellEvent(_ e: WidgetEvent) {
    switch e {
    case .mouseEntered:
      let now = NotchPanel.nowMs()
      // Obszar śledzenia AppKit potrafi zgłosić wejście przed monitorem ruchu: punkt z tej samej chwili.
      gate.sample(NSEvent.mouseLocation, now: now)
      if gate.enter(shell: shellOnScreen, strip: bandHeight, expanded: shellExpanded, now: now) == .open {
        onEvent?(.mouseEntered)
      } else {
        armDwell()
      }
    case .mouseExited:
      gate.exit()
      dwellItem?.cancel()
      dwellItem = nil
      onEvent?(e)
    default:
      onEvent?(e)
    }
  }

  private func reconsiderEntry(at p: CGPoint) {
    let inside = mouseArea(contains: p)
    if gate.reconsider(inside: inside, shell: shellOnScreen, strip: bandHeight, expanded: shellExpanded,
                       now: NotchPanel.nowMs()) {
      dwellItem?.cancel()
      dwellItem = nil
      onEvent?(.mouseEntered)
    } else {
      armDwell()
    }
  }

  /// Wejście w przelocie: postój kursora w skorupie przez `WidgetEntryGate.dwellMs` też rozwija.
  private func armDwell() {
    dwellItem?.cancel()
    dwellItem = nil
    guard let at = gate.dwellDeadline else { return }
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.dwellItem = nil
      let p = NSEvent.mouseLocation
      guard self.isVisible, !self.gestureActive, self.mouseArea(contains: p) else {
        self.gate.exit()
        return
      }
      if self.gate.dwell(now: NotchPanel.nowMs()) { self.onEvent?(.mouseEntered) } else { self.armDwell() }
    }
    dwellItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(1, at - NotchPanel.nowMs())), execute: item)
  }

  private func installMouseMonitors() {
    guard mouseMonitors.isEmpty else { return }
    let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.updateMouse() }) {
      mouseMonitors.append(g)
    }
    if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
      self?.updateMouse()
      return e
    }) {
      mouseMonitors.append(l)
    }
  }

  private func removeMouseMonitors() {
    for m in mouseMonitors { NSEvent.removeMonitor(m) }
    mouseMonitors.removeAll()
  }
}

/// Kształt skorupy: czarny prostokąt z zaokrąglonymi dolnymi rogami i wklęsłymi „uszami” u góry (makiety `.fl/.fr`).
final class NotchShellView: NSView {
  var onEvent: ((WidgetEvent) -> Void)?
  /// Obszar śledzenia zgłosił wejście albo wyjście kursora: panel uzgadnia przepuszczanie kliknięć od razu.
  var onPointer: (() -> Void)?
  /// Punkt (układ ekranu) w skorupie, który NIE rozwija widgetu (R2, D4: kropki tabów w spoczynku pokazują tylko
  /// nazwę tabu); nil = cała skorupa rozwija.
  var hoverExclusion: ((CGPoint) -> Bool)?
  /// R3 S1: najechanie zamrożone (przeciąganie kropki) — bez zgłoszeń wejścia/wyjścia.
  var frozen: (() -> Bool)?
  /// Kolor skorupy bez treści SwiftUI (makiety `.shell{background:#000}` = `WidgetTokens.shell`).
  var fill: NSColor = .black { didSet { needsDisplay = true } }
  /// Treść (host SwiftUI, DT-6); nil = sam kształt rysowany tutaj.
  private(set) var content: NSView?
  /// Strona pełnego widoku nad treścią i jej prostokąt (układ widoku); schowana trzyma ostatni rozmiar.
  private(set) var page: NSView?
  /// Cel dla niesionego pliku, zawsze na wierzchu.
  let files = FileDropView()

  func install(page v: NSView) {
    page?.removeFromSuperview()
    v.autoresizingMask = []
    addSubview(v, positioned: .below, relativeTo: files)
    page = v
  }

  func placePage(_ r: CGRect) {
    if let page, page.frame != r { page.frame = r }
  }

  /// Punkt okna, w którym mysz bierze strona.
  func pageTakes(_ inWindow: CGPoint) -> Bool {
    let p = convert(inWindow, from: nil)
    return page?.hitTest(p) != nil && mouseArea(contains: p)
  }
  /// ROZWIJANIE (16.11): stała wysokość hosta SwiftUI (pt), górna krawędź = górna krawędź okna; nil = host na całą
  /// ramkę widoku. Okno przy rozwinięciu od razu dostaje docelową wysokość (38 → 320 pt); gdy host rósł razem z nim,
  /// SwiftUI animował rozmiar korzenia (ta sama transakcja co `canvas`) i trzymał go wyśrodkowanego w nowym oknie —
  /// skorupa i pas rosły ze środka okna w górę i w dół (zmierzone: pas 141…179 pt w pierwszej klatce, wszystkie powody
  /// rozwinięcia). Ze stałą wysokością host nie widzi zmiany rozmiaru: rośnie tylko skorupa, w dół od pasa, a okno
  /// jedynie odsłania albo przycina część hosta. Układ hosta (y w dół od jego górnej krawędzi) = układ okna od góry,
  /// więc ramki wierszy i kotwice skrzydeł się nie zmieniają.
  var contentHeight: CGFloat? { didSet { if contentHeight != oldValue { placeContent() } } }
  /// WIDGET-R4: garb przycisku Glauki wystaje tyle pod dolną krawędź skorupy (0 = brak) — ta część też bierze mysz
  /// (klik w garb, kursor nad garbem nie zwija skorupy).
  var bumpBelow: CGFloat = 0 { didSet { if bumpBelow != oldValue { updateTrackingAreas() } } }
  /// Część garbu pod skorupą (układ widoku, y w górę); nil = brak.
  var bumpRect: CGRect? {
    guard bumpBelow > 0, shellRect.width > 0 else { return nil }
    let d = WidgetGlaukaButton.diameter
    return CGRect(x: shellRect.minX + (shellRect.width / 2).rounded() - d / 2, y: shellRect.minY - bumpBelow,
                  width: d, height: bumpBelow)
  }
  /// Układ widoku, y w górę. Od kamery do panelu można przejechać bez opuszczania widgetu.
  func mouseArea(contains p: CGPoint) -> Bool {
    if let c = cameraRect, p.y >= c.minY {
      return p.x >= c.minX && p.x < c.maxX && p.y <= c.maxY
    }
    return NotchGeometry.shellContains(p, shell: shellRect, radius: radius, roundTop: cameraRect != nil)
      || (bumpRect?.contains(p) ?? false)
  }

  private(set) var shellRect: CGRect = .zero
  private var cameraRect: CGRect?
  var cornerRadius: CGFloat { radius }
  private var radius: CGFloat = 14
  private var ear: CGFloat = 9
  private var tracking: NSTrackingArea?
  private var reportedInside = false

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    files.frame = bounds
    files.autoresizingMask = [.width, .height]
    files.inPanel = { [weak self] p in self.map { $0.mouseArea(contains: $0.convert(p, from: nil)) } ?? false }
    files.pageAt = { [weak self] p in self?.pageTakes(p) == true ? self?.page as? FullViewHost : nil }
    addSubview(files)
  }

  /// Wkłada treść (host SwiftUI): szerokość widoku, wysokość `contentHeight` przypięta do górnej krawędzi (bez
  /// `contentHeight` — cała ramka). Od tej chwili kształt rysuje treść, a ten widok tylko łapie mysz.
  func install(content v: NSView) {
    content?.removeFromSuperview()
    v.autoresizingMask = []
    addSubview(v, positioned: .below, relativeTo: page ?? files)
    content = v
    placeContent()
    needsDisplay = true
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    placeContent()
  }

  /// Ramka hosta: górna krawędź = górna krawędź widoku (układ y w górę), wysokość stała (nie mniejsza niż widok).
  private func placeContent() {
    guard let c = content else { return }
    let h = max(bounds.height, contentHeight ?? bounds.height)
    let f = CGRect(x: 0, y: bounds.height - h, width: bounds.width, height: h)
    if c.frame != f { c.frame = f }
  }

  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  func layout(shell: CGRect, radius: CGFloat, ear: CGFloat, camera: CGRect? = nil) {
    guard shell != shellRect || radius != self.radius || ear != self.ear || camera != cameraRect else { return }
    shellRect = shell
    cameraRect = camera
    self.radius = radius
    self.ear = ear
    updateTrackingAreas()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard content == nil, shellRect.width > 0, shellRect.height > 0 else { return }
    fill.setFill()
    NotchShellView.path(shell: shellRect, radius: radius, ear: ear).fill()
  }

  /// Skorupa + uszy w układzie widoku (y w górę; górna krawędź skorupy = górna krawędź ekranu).
  static func path(shell s: CGRect, radius: CGFloat, ear: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    let r = max(0, min(radius, s.width / 2, s.height))
    // Korpus: góra prosta, dolne rogi zaokrąglone.
    p.move(to: CGPoint(x: s.minX, y: s.maxY))
    p.line(to: CGPoint(x: s.maxX, y: s.maxY))
    p.line(to: CGPoint(x: s.maxX, y: s.minY + r))
    p.appendArc(withCenter: CGPoint(x: s.maxX - r, y: s.minY + r), radius: r, startAngle: 0, endAngle: -90, clockwise: true)
    p.line(to: CGPoint(x: s.minX + r, y: s.minY))
    p.appendArc(withCenter: CGPoint(x: s.minX + r, y: s.minY + r), radius: r, startAngle: -90, endAngle: -180, clockwise: true)
    p.close()
    guard ear > 0, s.height >= ear else { return p }
    // Lewe ucho: kwadrat ear×ear na lewo od skorupy przy górnej krawędzi minus ćwiartka koła o środku w jego
    // lewym dolnym rogu (wklęsłe przejście paska menu w skorupę).
    p.move(to: CGPoint(x: s.minX - ear, y: s.maxY))
    p.line(to: CGPoint(x: s.minX, y: s.maxY))
    p.line(to: CGPoint(x: s.minX, y: s.maxY - ear))
    p.appendArc(withCenter: CGPoint(x: s.minX - ear, y: s.maxY - ear), radius: ear, startAngle: 0, endAngle: 90, clockwise: false)
    p.close()
    // Prawe ucho (lustro).
    p.move(to: CGPoint(x: s.maxX + ear, y: s.maxY))
    p.line(to: CGPoint(x: s.maxX, y: s.maxY))
    p.line(to: CGPoint(x: s.maxX, y: s.maxY - ear))
    p.appendArc(withCenter: CGPoint(x: s.maxX + ear, y: s.maxY - ear), radius: ear, startAngle: 180, endAngle: 90, clockwise: true)
    p.close()
    return p
  }

  // MARK: mysz

  override func updateTrackingAreas() {
    if let t = tracking { removeTrackingArea(t) }
    tracking = nil
    if shellRect.width > 0, shellRect.height > 0 {
      var bounds = shellRect
      if let cameraRect { bounds = bounds.union(cameraRect) }
      if let bumpRect { bounds = bounds.union(bumpRect) }
      let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
      addTrackingArea(t)
      tracking = t
    }
    super.updateTrackingAreas()
  }

  override func mouseEntered(with event: NSEvent) {
    syncHover()
    onPointer?()
  }

  override func mouseExited(with event: NSEvent) {
    // Po zmianie ramki AppKit potrafi zgłosić wyjście ze starego obszaru już nad nowym.
    syncHover()
    onPointer?()
  }

  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    guard mouseArea(contains: p) else { return }
    report(inside: true)
    onEvent?(.click)
  }

  /// Uzgadnia zgłoszony stan najechania z prawdziwą pozycją kursora (po zmianie ramki albo pokazaniu panelu).
  func syncHover() {
    guard let w = window, w.isVisible else { return }
    let screenPoint = NSEvent.mouseLocation
    let local = convert(w.convertPoint(fromScreen: screenPoint), from: nil)
    report(inside: mouseArea(contains: local) && !(hoverExclusion?(screenPoint) ?? false))
  }

  /// Panel schowany: bez zdarzeń (maszyna dostaje `.collapse` od kontrolera).
  func resetHover() { reportedInside = false }

  private func report(inside: Bool) {
    guard inside != reportedInside, !(frozen?() ?? false) else { return }
    reportedInside = inside
    onEvent?(inside ? .mouseEntered : .mouseExited)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    guard mouseArea(contains: local) else { return nil }
    return super.hitTest(point)
  }
}
