// Pomocnik testów po WP-SUPERAGENT-CC §7.2 (D10): zgoda, wysyłka i włączenie są wyłącznie kliknięciem (`MPStroke.click`).
// Testy, które dawniej szły klawiszem zgody (⌘↵), klikają teraz pozycję zgody z linii tak, jak robi to widok
// (`perform` akcji z pozycji). Klawisze, które dalej coś robią (np. `⌘↵ reset key`), zostają klawiszami.
// Że sam klawisz zgody nie wykonuje, sprawdza `ConsentKeysTests`.
import Foundation
@testable import MOCore

extension MultiplayerPanel {
  /// Klik w pozycję zgody, która dawniej stała na klawiszu `s`; bez takiej pozycji zwykły klawisz.
  func tap(_ s: MPStroke) {
    let m = model
    if m.keys.contains(where: { $0.stroke == s }) { press(s); return }
    if let k = m.keys.first(where: { $0.stroke == .click && $0.action.consents }) { perform(k.action) } else { press(s) }
  }
}
