// R3 (kontrakt R3 §2.2): jedyny punkt styku torów W1 (pas, skrzydła, linie) i W2 (Glauka-pet, kapsuła). W2 oddaje
// przywołanie Glauki („Talk to Glauka”), to, czy rozmowa jest otwarta, i stan Look z kliknięcia (autopilot R3 —
// linia superagenta, „Auto”, odliczanie — usunięty w 2.10.0, WP-SUPERAGENT-CC §16.3); W1 oddaje skrzydło śledzonych z dołem bieżącej skorupy (sowa
// z kapsułą zjeżdża pod linię samoczynną). Wątek główny.
import AppKit
import Combine
import MOCore
import SwiftUI

/// Co zajmuje lewe skrzydło w pełnym rozmiarze (S2).
enum WidgetLeftOccupant: String, Equatable { case workflowEnd, focus, workflow, pinned, empty }

/// Strona śledzonych w punktach ekranu (W1 → W2): pet siada przy niej, chowa się przy `focusActive`. FOLLOW §5.1: przy
/// „Dots · Following” leży po prawej (`onRight`), a pet idzie za nią. `shellBottom` = dolna krawędź bieżącej skorupy
/// (y ekranu): przy rozmowie i linii samoczynnej sowa z kapsułą stoi pod nią (§8.4).
struct WidgetLeftWingInfo: Equatable {
  var frame: CGRect = .zero
  var occupant: WidgetLeftOccupant = .empty
  var focusActive = false
  var onRight = false
  var shellBottom: CGFloat?
}

final class WidgetR3Bridge: ObservableObject {
  static let shared = WidgetR3Bridge()
  // W1 → W2
  /// W1 przekazuje gotową migawkę po każdym udanym odczycie `GET /api/agents?monitor=1`.
  var onSnapshot: ((AgentsPollSnapshot) -> Void)?
  @Published var leftWing = WidgetLeftWingInfo()
  // W2 → W1
  /// Pet G1 działa: W1 chowa śpiącą mini-Glaukę w lewym skrzydle.
  @Published var petActive = false
  /// Licznik wczytań sowy z arkusza Glauki (`GlaukaAdvisorLook.setOwl`): widoki z jej twarzą przerysowują się po nim.
  @Published var owlRevision = 0
  /// Etap 3: agent, który odpowiada innym (`mpRuns` z `/api/agents`): wiersze z „Stop” na liście.
  @Published var mpRuns: [MPRunLine] = []
  /// Rozmowa z Glauką otwarta (kapsuła na ekranie): najechanie nie rozwija linii (§8.4).
  @Published var conversationOpen = false
  /// „Talk to Glauka” (menu prawego kliku pasa): sowa się wysuwa i od razu otwiera kapsułę.
  var talk: (() -> Void)?
  /// WIDGET-R4: przycisk Glauki w widgecie — ta sama rozmowa w trybie głosu: pierwszy klik zaczyna nagranie (fala
  /// kapsuły), drugi kończy i wysyła. Nil = Glauka niedostępna (pet nie wpięty).
  var talkVoice: (() -> Void)?
  /// W2 → W1: rozmowa nagrywa głos (nil = nie); tekst = transkrypcja na żywo („” = jeszcze nic).
  @Published var glaukaListening: String?
  // F2-APP (autopilot etap 1, projekt §3): sowa schowana do pasa = mała głowa na lewym końcu pasa (W1 rysuje śpiącą
  // Glaukę, gdy `petActive` jest fałszem), bursztynowa kropka przy niej, gdy coś czeka; klik w głowę = powrót.
  /// W2 → W1: sowa schowana do pasa przez właściciela.
  @Published var glaukaHidden = false
  /// W2 → W1: schowana, a coś na właściciela czeka (bursztynowa kropka przy głowie).
  @Published var glaukaPending = false
  /// W2 → W1: sowa przeciągana nad wcięciem — głowa w pasie podświetla cel upuszczenia.
  @Published var glaukaDropTarget = false
  /// W1 → W2: klik w głowę w pasie / „Show Glauka” w pasku stanu.
  var showGlauka: (() -> Void)?
  /// „Hide Glauka” w pasku stanu.
  var hideGlauka: (() -> Void)?
  /// W2: Look z kliknięcia (zrzut w toku, pytanie o sekret) na lewej powierzchni sowy; pisze wyłącznie sterownik
  /// Glauki. Zrzut w toku albo pytanie o sekret = `glaukaLookUp` (linia samoczynna ustępuje jak przed kartą).
  let glaukaLook = GlaukaLookStore()
  @Published private(set) var glaukaLookUp = false

  init() {
    // Pochodna stanu Look: jedno źródło (`glaukaLook.look`), bez osobnego zapisu w sterowniku.
    glaukaLook.$look.map(\.active).removeDuplicates().assign(to: &$glaukaLookUp)
  }
}
