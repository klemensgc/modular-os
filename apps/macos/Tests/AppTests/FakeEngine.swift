// Silnik superagenta na niby: polecenie `modularos` w tymczasowym domu zapisuje argumenty i tekst, odpowiada podanym
// JSON-em. Prawdziwego silnika testy nie dotykają.
import Foundation
@testable import MOCore
@testable import moduleONE

@MainActor
final class FakeEngine {
  let home = "/private/tmp/mo-engine-\(UUID().uuidString)"
  lazy var link = EngineLink(commands: EngineCommands(home: home))

  init(running: Bool = true) {
    try? FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
    answer(#"{"ok":true,"to":"running","id":"say1"}"#)
    state(running: running)
  }

  deinit { try? FileManager.default.removeItem(atPath: home) }

  func answer(_ json: String) {
    let tool = home + "/.local/bin/modularos"
    let script = "#!/bin/bash\n# silnik\ncd \"${0%/*}\"\n{ printf '%s|' \"$*\"; tr '\\n' ' '; echo; } >> calls\necho '\(json)'\n"
    try? script.write(toFile: tool, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
  }

  /// `app.json` silnika; `said` = zdanie superagenta na wiadomość o tym id; `running: false` = silnika nie ma; `more` nadpisuje pola.
  func state(running: Bool = true, said: (id: String, text: String)? = nil, more: [String: Any] = [:]) {
    guard running else { return link.received(nil) }
    let at = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    var o: [String: Any] = ["v": 1, "engine": "3.0.0", "at": at, "network": "ok", "waiting": [Any](), "sent": [Any](), "back": [Any](),
                            "superagent": ["open": true, "client": "claude", "session": "S-SUPER-0001"]]
    if let said { o["said"] = ["id": said.id, "text": said.text, "at": at] }
    link.received(try? JSONSerialization.data(withJSONObject: o.merging(more) { $1 }))
  }

  /// „argumenty|tekst” każdego wywołania.
  var calls: [String] {
    ((try? String(contentsOfFile: home + "/.local/bin/calls", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
  }

  static func wait(_ ok: () -> Bool) async -> Bool {
    for _ in 0..<200 where !ok() { try? await Task.sleep(for: .milliseconds(20)) }
    return ok()
  }
}
