import Foundation
import MOCore
import Testing

@Suite struct GlaukaLeftRowsTests {
  /// Look z kliknięcia (WP-SUPERAGENT-CC §16.2, §16.6): bez skrótu i bez ↵ — pytanie o sekret ma pozycje tylko dla
  /// kursora, jedyny klawisz to esc (anuluje, niczego nie wysyła).
  @Test func lookKeys() {
    let secret = GlaukaLookRow.keys(phase: .askingSecret(kinds: ["key"]))
    #expect(secret.text == "send text only|send anyway|esc cancel")
    #expect(secret.left.allSatisfy { $0.key.isEmpty || $0.key == "esc" })
    #expect(!secret.text.contains("↵") && !secret.text.contains("⌘") && !secret.text.contains("space"))
    #expect(GlaukaLookRow.keys(phase: .shooting).text == "esc cancel")
    #expect(GlaukaLookRow.looking == "Looking…")
  }
}
