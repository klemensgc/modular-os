// Czy Codex jest na tym Macu: katalog `~/.codex` albo `codex` w PATH powłoki logowania (raz na przebieg aplikacji).
import Foundation
import MOCore

enum CodexPresence {
  private static var pathHit: Bool?

  static var codexDir: Bool {
    var dir: ObjCBool = false
    let p = (NSHomeDirectory() as NSString).appendingPathComponent(".codex")
    return FileManager.default.fileExists(atPath: p, isDirectory: &dir) && dir.boolValue
  }

  /// Odpowiedź od razu: katalog Codexa albo wynik wcześniejszego sprawdzenia PATH (`detect`).
  static var known: Bool { codexDir || pathHit == true }

  /// Wynik na wątku głównym.
  static func detect(_ done: @escaping (Bool) -> Void) {
    if codexDir { done(true); return }
    if let hit = pathHit { done(hit); return }
    DispatchQueue.global(qos: .utility).async {
      let path = LoginShellEnv.current().env["PATH"]
      let hit = CodexChoice.onPath(path) { FileManager.default.isExecutableFile(atPath: $0) }
      DispatchQueue.main.async {
        pathHit = hit
        done(hit)
      }
    }
  }
}
