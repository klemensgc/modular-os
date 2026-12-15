// Etap 4 / WP-MP6: „Install /ask” (Claude Code i Codex) — stan i kliki (`AskCommandModel`, MOCore) z prawdziwym CLI
// usługi (`HooksMonitor.shared.cli`) i trasą `agent/settings` panelu People. Jeden egzemplarz dla czterech miejsc: People
// pod wcięciem (`RightSurfacePeopleView.askRow`), wiersz „/ask” grupy „Your agent” w Settings › Multiplayer
// (`MultiplayerAgentAnswerSection`), „Turn on” karty pierwszego startu
// i polecenie `modularos` (`do ask.install`, `do ask.uninstall`, `get ask.command` w `AppOpsSettingsBackend`).
import Foundation
import MOCore
import SwiftUI

final class AskCommandInstall: ObservableObject {
  static let shared = AskCommandInstall()

  @Published private(set) var phase: AskCommandModel.Phase = .unknown
  /// Część Codexa z ostatniego `ask-link` i czy część Claude Code jest (wiersz „/ask” w ustawieniach).
  @Published private(set) var codex: String?
  @Published private(set) var claude = false

  /// Obecność katalogu .claude nie dowodzi instalacji. Używamy tego samego PATH co demon i tych samych
  /// znanych lokalizacji, które sprawdza ekran konfiguracji. Sprawdzanie plików tylko w tle.
  static func codexOnly(codexDirectory: Bool, claudeOnDisk: Bool, path: String?, executable: (String) -> Bool) -> Bool {
    guard !claudeOnDisk,
          path?.split(separator: ":").contains(where: { executable(String($0) + "/claude") }) != true else { return false }
    return codexDirectory || CodexChoice.onPath(path, exists: executable)
  }

  private lazy var model: AskCommandModel = {
    let m = AskCommandModel(deps: AskCommandModel.Deps(
      codexOnly: {
        Self.codexOnly(codexDirectory: CodexPresence.codexDir, claudeOnDisk: HubController.claudeOnDisk(home: NSHomeDirectory()),
                       path: HooksMonitor.shared.cli?.environment["PATH"], executable: { FileManager.default.isExecutableFile(atPath: $0) })
      },
      askLink: { c, only in HooksMonitor.shared.cli.map { $0.askLink(c, codexOnly: only) } },
      commandInstalled: { only in
        guard let cli = HooksMonitor.shared.cli, case let .success(s) = cli.agentLinkStatus(codexOnly: only) else { return nil }
        return s.command == "installed" || s.command == "outdated"
      },
      installCommand: { only in
        guard let cli = HooksMonitor.shared.cli,
              case let .success(doc) = cli.agentLink(.install(dryRun: false, expect: nil), codexOnly: only) else { return false }
        return doc.result == .installed || doc.result == .unchanged
      },
      agentAsks: { on, done in RightSurfaceStore.shared.people.setAgentAsks(on) { ok in DispatchQueue.main.async { done(ok) } } },
      readAgentAsks: { done in RightSurfaceStore.shared.people.readAgentAsks { on in DispatchQueue.main.async { done(on) } } },
      background: { DispatchQueue.global(qos: .userInitiated).async(execute: $0) },
      main: { DispatchQueue.main.async(execute: $0) }))
    m.changed = { [weak self, weak m] in
      guard let self, let m else { return }
      self.phase = m.phase
      self.codex = m.codex
      self.claude = m.claude
    }
    return m
  }()

  private init() {}

  func refresh() { model.refresh() }
  func install(done: ((Bool) -> Void)? = nil) { model.install(done: done) }
  func uninstall(force: Bool = false, done: ((Bool) -> Void)? = nil) { model.uninstall(force: force, done: done) }
  /// `get ask.command` (w tle; nil = nie wiadomo).
  func commandWord(_ done: @escaping (String?) -> Void) { model.commandWord(done) }
}
