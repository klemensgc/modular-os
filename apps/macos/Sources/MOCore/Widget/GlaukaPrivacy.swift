// Autopilot Glauki, etap 1, szlif Z10 i Z16 (projekt §2 stan 1b, §10): czyste części prywatności pętli Look.
// • `GlaukaShotLedger` — spis zrzutów Look zapisanych przez aplikację (nazwa → chwila zapisu). Katalog zrzutów jest
//   wspólny ze zwykłymi zrzutami (`ScreenShot`) i nazwy mają ten sam kształt, więc sprzątanie przy starcie kasuje
//   wyłącznie pozycje z tego spisu starsze niż 15 minut (usługa i tak odrzuca starsze), nigdy cudze pliki.
// • `GlaukaLockReaction` — co robi blokada ekranu albo zmiana sesji.
// Bez AppKit; testy: GlaukaPrivacyTests. Logi tylko klasami (liczby), nigdy nazwy plików.
import Foundation

public struct GlaukaShotLedger: Equatable, Sendable {
  /// 15 min (ms): starszy zrzut Look jest już bezużyteczny (usługa go nie przyjmie).
  public static let maxAgeMs: Double = 15 * 60_000
  public private(set) var shots: [String: Double]

  public init(shots: [String: Double] = [:]) { self.shots = shots }

  public mutating func add(_ name: String, at now: Double) { shots[name] = now }
  public mutating func remove(_ name: String?) { if let name { shots[name] = nil } }

  /// Start aplikacji: pozycje starsze niż `maxAgeMs` (albo z przyszłości — zegar przestawiony) do skasowania;
  /// znikają też ze spisu. Pliki, których już nie ma (`exists` = false), wypadają ze spisu bez kasowania.
  public mutating func sweep(now: Double, exists: (String) -> Bool) -> [String] {
    var stale: [String] = []
    for (name, at) in shots {
      if !exists(name) { shots[name] = nil; continue }
      if now - at >= GlaukaShotLedger.maxAgeMs || at > now + 60_000 {
        stale.append(name)
        shots[name] = nil
      }
    }
    return stale.sorted()
  }
}

/// Z10b: reakcja na blokadę ekranu / zmianę sesji (kolejność ma znaczenie: najpierw Look, potem zrzut i rozmowa).
public enum GlaukaLockStep: Equatable, Sendable {
  case cancelLook
  case deleteShot
  case closeConversation
}

public enum GlaukaLockReaction {
  public static func steps(lookActive: Bool, hasShot: Bool, conversationOpen: Bool) -> [GlaukaLockStep] {
    var s: [GlaukaLockStep] = []
    if lookActive { s.append(.cancelLook) }
    if hasShot { s.append(.deleteShot) }
    if conversationOpen { s.append(.closeConversation) }
    return s
  }
}
