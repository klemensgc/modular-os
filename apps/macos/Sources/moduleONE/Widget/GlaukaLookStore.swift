// Look z kliknięcia (WP-SUPERAGENT-CC §16.2): widoczny stan Look na lewej powierzchni sowy — faza (`GlaukaLookSession`)
// i miniatura zrzutu. Pisze wyłącznie `GlaukaPetController`, rysuje `GlaukaLoopRows` w rozmowie. Karty szkicu pod
// wcięciem, nasłuchu „patrzy i słucha” i skrótu Look już nie ma (2.10.0).
import Combine
import CoreGraphics
import MOCore

final class GlaukaLookStore: ObservableObject {
  @Published var look = GlaukaLookSession()
  @Published var thumb: CGImage?
}

/// Odpowiedzi na pytanie o sekret (tylko kursor) i anulowanie (× albo `esc`).
struct GlaukaLookActions {
  var secret: (GlaukaSecretChoice) -> Void = { _ in }
  var cancel: () -> Void = {}
}
