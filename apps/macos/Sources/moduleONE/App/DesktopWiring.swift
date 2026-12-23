// Wpięcie WP-DESKTOP (DT-22, integrator; K0-29: jeden pisarz `AppDelegate`): widget przy wcięciu (DT-4…DT-7, DT-13),
// tor głosu (DT-8…DT-11) i ustawienia widgetu (DT-19) spięte w jednym miejscu, żeby `AppDelegate` wołał tylko `install()`.
//   · ustawienia (`WidgetSettingsStore.app`) → `WidgetSettingsApplier` → start/stop widgetu i czytanie na głos; widget
//     startuje razem z aplikacją, chyba że jest wyłączony w Ustawieniach (bez hooków i usługi pokazuje wiersze osób
//     i jeden wiersz „Connect Claude Code and Codex”);
//   · „Answer” / „Show log” → terminal agenta (UX1 P1, `WidgetController.focusAgent`); „Open board” →
//     `AppActions.openBoard` (duże okno tablicy, K0-86) tylko w trybie z tablicą testową (UX1 P2, `AppModeWiring`);
//   · sowa przy wcięciu (`GlaukaPetController`): odpowiedzi superagenta stoją przy niej (`GlaukaReplySurface`), a pytanie
//     i głos idą do niego przez silnik (`SuperagentSay`).
// Log tylko klasami (K0-32). Wątek główny.
import AppKit
import Combine
import MOCore
import SwiftUI

extension WidgetController: WidgetSwitching {
  func startWidget() { start(port: { AppConfig.paths.port }) }
  func stopWidget() { stop() }
}

extension SpeechCoordinator: SpeechSwitching {}

final class DesktopWiring {
  static let shared = DesktopWiring()

  private(set) var applier: WidgetSettingsApplier?
  private var subscriptions = Set<AnyCancellable>()
  private var settingsObserver: UUID?
  private var installed = false

  /// Po `VoiceBridge.install()` (krok 9) i przed `AppUpdater.start` (krok 12). Idempotentne.
  func install() {
    guard !installed else { return }
    installed = true
    let voice = WidgetVoice.shared
    voice.install(port: AppConfig.paths.port)

    let w = WidgetController.shared
    w.onOpenBoard = { _ in AppActions.shared.openBoard?() }
    w.boardAvailable = AppModeWiring.shared.current.showsBoardWindow
    // Kierunek A: wiersz głosu rozłożonego pytania = dyktowanie odpowiedzi do agenta.
    w.onAnswerMic = { id, rid in WidgetVoice.shared.micClicked(answerTo: id, requestId: rid) }
    voice.onAnswerText = { id, rid, text in WidgetController.shared.answerText(id, requestId: rid, text) }
    w.onHidden = {
      WidgetVoice.shared.widgetHidden()
      GlaukaPetController.shared.widgetHidden()
    }
    GlaukaPetController.shared.install()
    EngineLink.shared.observe { [weak w] in
      w?.peopleChanged()
      GlaukaPetController.shared.saidArrived()
    }
    EngineLink.shared.start()
    TourController.shared.install()

    // Ramka skorupy mówi pecie, czy widget stoi na ekranie (nil = schowany) — decyduje W1, nie migawka.
    w.onShellFrame = { r in GlaukaPetController.shared.widgetShell(r) }
    // Prawa powierzchnia (lista agentów Twojego Maca) stoi za skorupą; okno powstaje dopiero przy włączonym Multiplayerze.
    RightSurfaceController.shared.install(widget: w)
    // Zmiana Space nie musi zmienić parametrów ekranu. Po animacji odtwarzamy tylko otwarte panele.
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
      .merge(with: workspace.publisher(for: NSWorkspace.screensDidWakeNotification))
      .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
      .sink { [weak w] _ in
        w?.restoreAfterSpaceChange()
        RightSurfaceController.shared.restoreAfterSpaceChange()
        CustomizeNotchMode.current?.fit(afterSpaceChange: true)
        TourController.shared.spaceChanged()
      }
      .store(in: &subscriptions)
    voice.$mic
      .sink { m in DispatchQueue.main.async { DesktopWiring.dictationChanged(m) } }
      .store(in: &subscriptions)
    voice.$mic
      .sink { m in
        DispatchQueue.main.async {
          WidgetController.shared.setVoiceTarget(m.state.busy ? WidgetVoice.shared.answerTarget : nil)
        }
      }
      .store(in: &subscriptions)

    let a = WidgetSettingsApplier(widget: w, speech: voice.speech)
    applier = a
    a.apply(WidgetSettingsStore.app.value)
    settingsObserver = WidgetSettingsStore.app.observe { [weak a] s in a?.apply(s) }
    log("widget.wiring gotowy enabled=\(WidgetSettingsStore.app.value.widgetEnabled ? 1 : 0)")
  }

  /// Dyktowanie. Odpowiedź agentowi (kierunek A, WP-MINIMAL-A §4.5 pkt 4): stan mikrofonu w wierszu głosu
  /// rozłożonego pytania (częściowa transkrypcja albo notka mikrofonu w tej samej linii, bez dodatkowej wysokości).
  private static func dictationChanged(_ m: WidgetVoiceModel) {
    let w = WidgetController.shared
    guard !WidgetVoice.shared.capsuleTarget else { return w.setVoiceLine(nil, busy: false) }
    let text = m.partial.flatMap { $0.isEmpty ? nil : $0 } ?? (m.state == .idle ? m.notice?.text : nil)
    w.setVoiceLine(text, busy: m.state.busy && WidgetVoice.shared.answerTarget != nil)
  }
}
