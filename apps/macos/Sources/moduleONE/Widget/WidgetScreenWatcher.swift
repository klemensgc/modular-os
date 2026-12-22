// Obserwator ekranów widgetu (WP-DESKTOP DT-4; K0-76): jedyne miejsce w Widget/, które czyta `NSScreen` (strażnik
// planu: `grep -rn 'NSScreen' Sources/moduleONE/Widget/` → tylko ten plik). Przepisuje ekrany na `NotchScreenInfo`
// (MOCore) i wybiera ekran przez `NotchScreenPick`: wbudowany z wcięciem, a bez niego pas zastępczy u góry na środku
// ekranu; nil tylko bez żadnego ekranu.
// Odświeżenie przy zmianie konfiguracji ekranów i trybu skalowania (`didChangeScreenParametersNotification`),
// po wybudzeniu ekranów i z `CGDisplayRegisterReconfigurationCallback` (przychodzi per ekran, bywa poza wątkiem
// głównym) — jak `ModuleScreen` (E/Display/ModuleScreen.swift:44-62). Zmiany sklejane w jedno przeliczenie
// (0,25 s: macOS wysyła serię powiadomień przy podpięciu monitora); `onChange` tylko przy innej geometrii.
import AppKit
import MOCore

final class WidgetScreenWatcher {
  /// Nowa geometria (nil = brak ekranu z wcięciem). Wołane na wątku głównym, bez powtórek.
  var onChange: ((NotchGeometry?) -> Void)?
  private(set) var current: NotchGeometry?
  private var observers: [NSObjectProtocol] = []
  private var pending = false
  private var started = false
  /// Jeden callback CG na proces (rejestracja jest globalna, bez wyrejestrowania przy `stop`).
  private static var cgInstalled = false
  private static weak var active: WidgetScreenWatcher?

  /// Start (idempotentny): od razu liczy geometrię i woła `onChange`, jeśli jest inna niż nil albo poprzednia.
  func start() {
    guard !started else { return }
    started = true
    WidgetScreenWatcher.active = self
    let nc = NotificationCenter.default
    observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                    queue: .main) { [weak self] _ in self?.scheduleRefresh() })
    observers.append(NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.scheduleRefresh() })
    if !WidgetScreenWatcher.cgInstalled {
      WidgetScreenWatcher.cgInstalled = true
      CGDisplayRegisterReconfigurationCallback({ _, _, _ in
        let go: () -> Void = { WidgetScreenWatcher.active?.scheduleRefresh() }
        if Thread.isMainThread { go() } else { DispatchQueue.main.async { go() } }
      }, nil)
    }
    refresh()
  }

  func stop() {
    guard started else { return }
    started = false
    for o in observers {
      NotificationCenter.default.removeObserver(o)
      NSWorkspace.shared.notificationCenter.removeObserver(o)
    }
    observers.removeAll()
    if WidgetScreenWatcher.active === self { WidgetScreenWatcher.active = nil }
    current = nil
  }

  private func scheduleRefresh() {
    guard started, !pending else { return }
    pending = true
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
      guard let self else { return }
      self.pending = false
      self.refresh()
    }
  }

  /// Przelicza teraz (wątek główny).
  func refresh() {
    guard started else { return }
    let screens = WidgetScreenWatcher.snapshot()
    let g = WidgetScreenWatcher.geometry(screens)
    lastAbsence = NotchScreenPick.absence(screens)
    guard g != current else { return }
    current = g
    onChange?(g)
  }

  /// Dlaczego nie ma prawdziwego wcięcia (pas zastępczy) z ostatniego przeliczenia (do logu klasowego).
  private(set) var lastAbsence: NotchScreenPick.Absence?

  /// Ekrany i ustawienia w geometrię (testy: te same dane bez `NSScreen`).
  static func geometry(_ screens: [NotchScreenInfo], store: NotchVisibilityStore = .shared) -> NotchGeometry? {
    var metrics = NotchMetrics()
    metrics.fitToNotch = store.keepMenuBarClear
    metrics.blackNotch = store.blackNotch
    return NotchScreenPick.choose(screens, metrics: metrics)
  }

  /// Jest ekran z fizycznym wcięciem (ta sama zasada co geometria widgetu: `NotchScreenPick.chooseNotch`). Bez niego
  /// „Fit to notch” nie ma czego dopasować: ustawienie znika ze strony Notch i z prawego kliku (jak w „Customize your
  /// notch”), a ikona w pasku menu pokazuje liczbę próśb zamiast kropki.
  static func hasPhysicalNotch() -> Bool {
    NotchScreenPick.chooseNotch(snapshot()) != nil
  }

  /// Ekrany w kolejności `NSScreen.screens` jako dane MOCore.
  static func snapshot() -> [NotchScreenInfo] {
    // Grubość pozycji statusu (np. 22 pt) może być mniejsza od paska ekranu z kamerą (33 pt).
    // Widoczny obszar służy wyłącznie do pomiaru menu. Wcięcie zawsze liczymy z pełnego ekranu.
    let menuBarHeight = max(NSApp?.mainMenu?.menuBarHeight ?? 0, NSStatusBar.system.thickness)
    return NSScreen.screens.map { s in
      let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
      let menu = s.safeAreaInsets.top > 0 ? s.frame.maxY - s.visibleFrame.maxY : menuBarHeight
      return NotchScreenInfo(displayID: id, isBuiltin: id != 0 && CGDisplayIsBuiltin(id) != 0, frame: s.frame,
                             safeAreaTop: s.safeAreaInsets.top, auxiliaryTopLeft: s.auxiliaryTopLeftArea,
                             auxiliaryTopRight: s.auxiliaryTopRightArea,
                             menuBarHeight: menu)
    }
  }
}
