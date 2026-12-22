// Ustawienia sowy poza `WidgetSettings`: obraz przy skrócie Look i pole nagrywania skrótu. Czyste typy.
import Foundation

/// Ustawienia F4-APP trzymane w `UserDefaults` (domena aplikacji; w testach własny `suiteName`).
public final class GlaukaDeskPrefs: @unchecked Sendable {
  public static let shared = GlaukaDeskPrefs(defaults: .standard)
  static let neverImagesKey = "glauka.neverSendImages"
  let defaults: UserDefaults

  public init(defaults: UserDefaults) { self.defaults = defaults }

  /// „Never send images”: Look wysyła sam tekst odczytany lokalnie (Vision), bez obrazu. Domyślnie wyłączone.
  public var neverSendImages: Bool {
    get { defaults.bool(forKey: GlaukaDeskPrefs.neverImagesKey) }
    set { defaults.set(newValue, forKey: GlaukaDeskPrefs.neverImagesKey) }
  }

  /// Tryb obrazu dla `look` w szkicu: usługa tekstowa albo „Never send images” = bez obrazu.
  public static func noImage(serviceLook: String?, neverSendImages: Bool) -> Bool { serviceLook == "text" || neverSendImages }
}

public enum GlaukaShortcutKeys {
  /// Kody klawiszy ANSI (Carbon kVK_ANSI_*) dla liter i cyfr.
  public static let names: [UInt32: String] = [
    0x00: "a", 0x0B: "b", 0x08: "c", 0x02: "d", 0x0E: "e", 0x03: "f", 0x05: "g", 0x04: "h", 0x22: "i", 0x26: "j",
    0x28: "k", 0x25: "l", 0x2E: "m", 0x2D: "n", 0x1F: "o", 0x23: "p", 0x0C: "q", 0x0F: "r", 0x01: "s", 0x11: "t",
    0x20: "u", 0x09: "v", 0x0D: "w", 0x07: "x", 0x10: "y", 0x06: "z",
    0x1D: "0", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7", 0x1C: "8", 0x19: "9",
  ]

  public static func code(for name: String) -> UInt32? { names.first { $0.value == name }?.key }

  public enum Recorded: Equatable, Sendable {
    case ok(GlaukaHotkey)
    /// Sam klawisz albo sam ⇧: wpisywałby tekst.
    case needsModifier
    /// ⌘+litera (bez ⌃/⌥/⇧): zabrałby skrót programom (⌘C, ⌘V…).
    case reserved
    case unsupportedKey
  }

  /// Wynik naciśnięcia w polu nagrywania (Esc i Delete obsługuje widok).
  public static func record(keyCode: UInt32, option: Bool, command: Bool, control: Bool, shift: Bool) -> Recorded {
    guard names[keyCode] != nil else { return .unsupportedKey }
    guard option || command || control else { return .needsModifier }
    if command && !option && !control && !shift { return .reserved }
    return .ok(GlaukaHotkey(keyCode: keyCode, option: option, command: command, control: control, shift: shift))
  }

  public static func sentence(_ r: Recorded) -> String? {
    switch r {
    case .ok: return nil
    case .needsModifier: return "Add ⌥, ⌃ or ⌘ to the key."
    case .reserved: return "⌘ with one letter belongs to apps. Add ⌥, ⌃ or ⇧."
    case .unsupportedKey: return "Use a letter or a digit."
    }
  }

  /// `storage` → skrót (np. „ctrl+opt+k”), z tymi samymi regułami co nagrywanie.
  public static func parse(_ s: String) -> GlaukaHotkey? {
    let parts = s.split(separator: "+").map(String.init)
    guard let key = parts.last, let code = code(for: key) else { return nil }
    let mods = Set(parts.dropLast())
    guard mods.isSubset(of: ["ctrl", "opt", "shift", "cmd"]), mods.count == parts.count - 1 else { return nil }
    if case let .ok(hk) = record(keyCode: code, option: mods.contains("opt"), command: mods.contains("cmd"),
                                 control: mods.contains("ctrl"), shift: mods.contains("shift")) { return hk }
    return nil
  }
}
