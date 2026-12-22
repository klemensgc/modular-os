// Strażnik nazw (WP-3.0 §9): człowiek czyta „Superagent” (z kim rozmawia) i „the owl” (rysunek), nigdy „Glauka”.
// Nazwa zostaje w kodzie, w kluczach ustawień i w dzienniku.
import Foundation
import Testing
@testable import MOCore

@Suite struct WidoczneNazwyTests {
  private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  /// Klucze zapisu, nie teksty.
  private let keys: Set<String> = ["hideGlaukaFromCapture"]

  @Test func zadenTekstNieMowiGlauka() throws {
    let literal = try Regex(#""((?:[^"\\]|\\.)*)""#, as: (Substring, Substring).self)
    let dir = root.appendingPathComponent("Sources")
    let files = try #require(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
      .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && !$0.lastPathComponent.contains(".generated.") }
    #expect(files.count > 200)
    for f in files {
      for (n, line) in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n").enumerated()
      where line.contains("Glauka") {
        let code = line.trimmingCharacters(in: .whitespaces)
        if code.hasPrefix("//") || code.contains("log(\"") { continue }
        for m in code.matches(of: literal) {
          let text = String(m.output.1.replacing(try Regex(#"\\\([^)]*\)"#), with: ""))
          if text.contains("Glauka"), !keys.contains(text) { Issue.record("\(f.lastPathComponent):\(n + 1): \(text)") }
        }
      }
    }
    for f in ["Resources/Pets/glauka/pet.json", "Resources/Info.plist"] {
      #expect(try !String(contentsOf: root.appendingPathComponent(f), encoding: .utf8).contains("Glauka"), "\(f)")
    }
  }
}
