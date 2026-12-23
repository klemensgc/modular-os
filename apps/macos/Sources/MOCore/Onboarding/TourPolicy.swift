// Kiedy oprowadzenie otwiera się samo (WP-ONBOARDING-WCIECIE §2, K0-130): raz, i nigdy w cudzą robotę. Jeden warunek dla
// nowej instalacji i dla Maca po aktualizacji: brak klucza. Czyste funkcje; stan ekranu zbiera `TourController`.
import Foundation

public enum TourPolicy {
  public static let seenKey = "onboarding.tour.seen"
  /// Numer oprowadzenia, które ta wersja uważa za obejrzane.
  public static let current = 1

  public static func seen(_ s: FlagStorage) -> Bool { (s.object(forKey: seenKey) as? Int ?? 0) >= current }
  /// W chwili pokazania: zamknięcie w połowie, awaria i restart nie otwierają go drugi raz.
  public static func markSeen(_ s: FlagStorage, engine: Bool = true) {
    s.set(current, forKey: seenKey)
    if engine { s.removeObject(forKey: shortKey) } else { s.set(true, forKey: shortKey) }
  }

  /// Obejrzane bez silnika, czyli bez poleceń, Tailscale i sowy: te karty należą się raz, gdy silnik się pojawi.
  static let shortKey = "onboarding.tour.short"
  public static func owesRest(_ s: FlagStorage) -> Bool { s.object(forKey: shortKey) as? Bool ?? false }

  /// Silnik starszy niż aplikacja nie zbuduje bazy w tle, a aktualizuje się sam w ciągu doby. Oprowadzenie jest jedno,
  /// więc czeka na nowy, ale nie dłużej niż dwie doby (wyłączone aktualizacje).
  static let engineSinceKey = "onboarding.tour.engineSince"
  public static let engineLimit: TimeInterval = 48 * 3600
  public static func awaitsEngine(_ status: EngineStatus, _ s: FlagStorage, now: Date) -> Bool {
    if status == .checking { return true }
    guard case let .running(e) = status, e.build == nil else { return false }
    let since = s.object(forKey: engineSinceKey) as? Double ?? now.timeIntervalSince1970
    s.set(since, forKey: engineSinceKey)
    return abs(now.timeIntervalSince1970 - since) < engineLimit
  }

  /// Co się dzieje w tej chwili; wszystko domyślnie spokojne.
  public struct Moment: Equatable, Sendable {
    public var testRun = false
    /// Jest ekran, na którym panel może stanąć.
    public var hasScreen = true
    /// Wybór „Use this app” idzie przed oprowadzeniem.
    public var choosesApp = false
    public var restartsForUpdate = false
    /// Silnik jest starszy niż aplikacja albo dopiero wstaje (`awaitsEngine`).
    public var engineLate = false
    /// Wcięcie zwinięte albo wyłączone.
    public var notchAtRest = true
    public var appAsks = false
    public var autoLine = false
    public var plusOpen = false
    public var customizes = false
    /// Ktoś ogląda ten ekran (udostępnianie, nagranie zdalne) albo jest on klonowany.
    public var screenShared = false
    public var fullScreen = false
    /// Zablokowany albo zgaszony: nikt by karty nie zobaczył, a otwiera się raz.
    public var screenLocked = false

    public init() {}
  }

  public enum Wait: String, Equatable, Sendable, CaseIterable {
    case testRun, noScreen, choice, update, engine, locked, shared, fullScreen, customize, ask, line, plus, notch
  }

  /// Pierwszy powód czekania; nil = można pokazać.
  public static func wait(_ m: Moment) -> Wait? {
    let reasons: [(Bool, Wait)] = [
      (m.testRun, .testRun), (!m.hasScreen, .noScreen), (m.choosesApp, .choice), (m.restartsForUpdate, .update),
      (m.engineLate, .engine),
      (m.screenLocked, .locked), (m.screenShared, .shared), (m.fullScreen, .fullScreen), (m.customizes, .customize),
      (m.appAsks, .ask), (m.autoLine, .line), (m.plusOpen, .plus), (!m.notchAtRest, .notch),
    ]
    return reasons.first { $0.0 }?.1
  }

  public static func quiet(_ m: Moment) -> Bool { wait(m) == nil }

  /// Karta, która otwarła się sama, ustępuje też później: nie stoi na udostępnianym ekranie ani nad pełnym ekranem.
  public static func hushes(_ m: Moment) -> Bool { m.screenShared || m.fullScreen }

  // MARK: pełny ekran

  /// Okno z listy systemu: warstwa i ramka (początek układu w lewym górnym rogu). Bez tytułów, więc bez pytania o zgodę.
  public struct Window: Equatable, Sendable {
    public var layer: Int
    public var frame: CGRect
    public init(layer: Int, frame: CGRect) { self.layer = layer; self.frame = frame }
  }

  /// Poziom paska menu (`kCGMainMenuWindowLevel`).
  static let menuBarLayer = 24

  /// Czy zwykłe okno zajmuje cały ekran. Na ekranie z kamerą pełny ekran zaczyna się pod nią (`cameraHeight`) i wygląda
  /// jak okno powiększone przy schowanym Docku; różni je pasek menu, którego przy pełnym ekranie nie ma.
  public static func fullScreen(_ windows: [Window], screen: CGRect, cameraHeight: CGFloat = 0) -> Bool {
    let menuBar = windows.contains { $0.layer == menuBarLayer && $0.frame.minY <= screen.minY + 1 && $0.frame.width >= screen.width - 1
      && $0.frame.minX <= screen.minX + 1 && $0.frame.maxX >= screen.maxX - 1 }
    return windows.contains { w in
      guard w.layer == 0, w.frame.minX <= screen.minX + 1, w.frame.maxX >= screen.maxX - 1, w.frame.maxY >= screen.maxY - 1 else { return false }
      return w.frame.minY <= screen.minY + 1 || (!menuBar && w.frame.minY <= screen.minY + cameraHeight + 1)
    }
  }
}
