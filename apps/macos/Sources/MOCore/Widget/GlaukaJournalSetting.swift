// Przełącznik „Keep a work journal” (WP-GLAUKA-ROZMOWA §5.5, §5.6, §10): odczyt z `GET /api/capabilities`
// i `GET /api/settings`, zapis `POST /api/settings {glauka:{journal}}`. Bez AppKit.
import Foundation

/// `commander.glauka` z `GET /api/capabilities` i sekcja `glauka.journal` ustawień demona. Brak klucza = stary demon
/// (przełącznik „Keep a work journal” niewidoczny).
public enum GlaukaJournalSetting {
  /// `commander.glauka.journal` (`on`|`off`); nil = demon bez dziennika.
  public static func fromCapabilities(_ data: Data) -> Bool? {
    guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let c = o["commander"] as? [String: Any], let g = c["glauka"] as? [String: Any],
          let j = g["journal"] as? String else { return nil }
    return j == "on"
  }

  /// `glauka.journal` z `GET /api/settings` (obiekt obok `settings`, nie w środku); nil = brak sekcji.
  public static func fromSettings(_ data: Data) -> Bool? {
    guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let g = o["glauka"] as? [String: Any], let n = g["journal"] as? NSNumber,
          CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
    return n.boolValue
  }

  /// `POST /api/settings {glauka:{journal}}` (boolean `glauka` to dawny włącznik komentarzy — inne pole).
  public static func body(on: Bool) -> Data { (try? JSONSerialization.data(withJSONObject: ["glauka": ["journal": on]], options: [.sortedKeys])) ?? Data("{}".utf8) }
}
