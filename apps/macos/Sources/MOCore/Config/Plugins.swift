// Rejestr dodatków (Settings › Plugins): jedna fasada nad istniejącymi magazynami, bez migracji danych.
//   · Codex → `CodexChoice` (zapisany wybór, a bez niego wykrycie Codexa na Macu),
//   · Phone → `Flags.remote` (włączenie usługi dalej żyje w pęku kluczy i rejestr go NIE czyta ani nie zmienia),
//   · Glauka → `WidgetSettings.glaukaCharacter` (plik `widget-settings.json`),
//   · pozostałe → klucze `plugins.<id>` w tym samym `FlagStorage`, domyślnie wyłączone (poza Other Macs: bez
//     klucza włączony); Dictation dodatkowo przenosi stan na flagę dyktowania Pulpitu.
// Jednorazowe wyłączenie po aktualizacji (`disableAllOnce`): przy pierwszym starcie wersji z rejestrem wszystkie
// dodatki poza Codexem i Other Macs dostają `false`, a znacznik pilnuje, żeby kolejny start niczego nie wyłączał.
// Other Macs jest włączony od razu; instalacja, w której wcześniejsza wersja zapisała mu `false` (przełącznik był wtedy
// niedostępny), dostaje go raz z powrotem. Od 3.0 ten sam dodatek włącza też samo łączenie własnych Maków (dawniej
// osobny „Multiplayer”): kto wyłączył tamten ręcznie, ma po aktualizacji wyłączony ten.
// Operacja zmienia tylko przełączniki: pary, hasła, klucze, sekrety i notatki zostają nietknięte, pęk kluczy nie jest
// czytany. Teksty po angielsku. Bez AppKit.
import Foundation

public enum PluginID: String, CaseIterable, Sendable, Identifiable {
  case codex, phone, otherMacs, voice, dictation, obsidian, secrets, glauka
  public var id: String { rawValue }
}

/// Wiersz zakładki Plugins: nazwa, jedno zdanie opisu, znaczek „beta”, dostępność przełącznika.
public struct PluginInfo: Equatable, Sendable {
  public var title: String
  public var help: String
  public var beta: Bool
  /// false = wiersz widoczny, przełącznik wygaszony (funkcja w kolejnej becie albo brak wymaganego programu).
  public var available: Bool

  public init(title: String, help: String, beta: Bool = false, available: Bool = true) {
    self.title = title
    self.help = help
    self.beta = beta
    self.available = available
  }
}

public struct Plugins {
  /// Znacznik jednorazowego wyłączenia dodatków (UserDefaults).
  public static let resetMarkerKey = "plugins.resetDone"
  /// Znacznik jednorazowego włączenia Other Macs po wersji, w której dodatek był niedostępny i zapisany jako wyłączony.
  public static let otherMacsMarkerKey = "plugins.otherMacsOnDone"
  /// Znacznik przejęcia ręcznego wyłączenia dawnego dodatku Multiplayer (3.0).
  public static let multiplayerMergedKey = "plugins.multiplayerMerged"

  /// Klucz `plugins.<id>` dla dodatków bez własnego magazynu; nil = dodatek ma magazyn z innej warstwy.
  public static func key(_ id: PluginID) -> String? {
    switch id {
    case .codex, .phone, .glauka: return nil
    case .otherMacs, .voice, .dictation, .obsidian, .secrets: return "plugins.\(id.rawValue)"
    }
  }

  /// Plik ustawień widgetu żywej aplikacji. Aplikacja ustawia go przy starcie, żeby przełącznik Glauki trafiał do
  /// tego samego obiektu, który powiadamia widok; bez niego rejestr czyta i zapisuje plik w katalogu demona.
  nonisolated(unsafe) public static var widgetStore: WidgetSettingsStore?
  /// Wykrycie Codexa (aplikacja może podstawić wynik z PATH powłoki logowania); domyślnie katalog `~/.codex`.
  nonisolated(unsafe) public static var detectCodex: () -> Bool = {
    var dir: ObjCBool = false
    let p = (NSHomeDirectory() as NSString).appendingPathComponent(".codex")
    return FileManager.default.fileExists(atPath: p, isDirectory: &dir) && dir.boolValue
  }

  public let storage: FlagStorage
  /// Ustawienia widgetu (przełącznik Glauki); nil = Glauka czytana jako wartość domyślna, zapis pomijany.
  public let widget: WidgetSettingsStore?
  private let codexDetected: () -> Bool

  public init(storage: FlagStorage, widget: WidgetSettingsStore? = nil, codexDetected: @escaping () -> Bool = { false }) {
    self.storage = storage
    self.widget = widget
    self.codexDetected = codexDetected
  }

  /// Rejestr aplikacji: `UserDefaults.standard`, plik ustawień widgetu (`widgetStore`, a bez niego plik w katalogu
  /// demona z `DockPaths`) i wykrycie Codexa.
  public static var standard: Plugins {
    Plugins(storage: UserDefaults.standard, widget: widgetStore ?? fileStore(), codexDetected: detectCodex)
  }

  private static func fileStore() -> WidgetSettingsStore? {
    guard let paths = try? DockPaths.resolve(env: ProcessInfo.processInfo.environment) else { return nil }
    return WidgetSettingsStore(path: WidgetSettingsStore.path(inDockDir: paths.dir))
  }

  private var flags: Flags { Flags(storage: storage) }

  public func isOn(_ id: PluginID) -> Bool {
    switch id {
    case .codex: return CodexChoice.selected(storage: storage, detected: codexDetected())
    case .phone: return flags.remote
    case .glauka: return widget?.value.glaukaCharacter ?? WidgetSettings.defaults.glaukaCharacter
    default:
      guard let k = Plugins.key(id) else { return false }
      return storage.object(forKey: k) as? Bool ?? (id == .otherMacs)
    }
  }

  public func set(_ id: PluginID, _ on: Bool) {
    switch id {
    case .codex: CodexChoice.save(on, storage: storage)
    case .phone: flags.remote = on
    case .glauka: widget?.update { $0.glaukaCharacter = on }
    default:
      guard let k = Plugins.key(id) else { return }
      storage.set(on, forKey: k)
      if id == .dictation { flags.pulpitDictation = on }
    }
  }

  /// Stan wszystkich dodatków w kolejności zakładki.
  public var states: [PluginID: Bool] {
    Dictionary(uniqueKeysWithValues: PluginID.allCases.map { ($0, isOn($0)) })
  }

  /// Dodatki, których jednorazowe wyłączenie nie dotyka: Codex (wykrycie) i Other Macs (włączony od razu).
  public static let keptOnReset: Set<PluginID> = [.codex, .otherMacs]

  /// Jednorazowe wyłączenie wszystkich dodatków poza `keptOnReset`. true = wyłączono teraz; false = znacznik już był.
  /// Kolejność: najpierw przełączniki, na końcu znacznik.
  @discardableResult
  public func disableAllOnce() -> Bool {
    restoreOtherMacsOnce()
    mergeMultiplayerOnce()
    guard !(storage.object(forKey: Plugins.resetMarkerKey) as? Bool ?? false) else { return false }
    for id in PluginID.allCases where !Plugins.keptOnReset.contains(id) { set(id, false) }
    storage.set(true, forKey: Plugins.resetMarkerKey)
    return true
  }

  /// Raz na instalację: ręcznie wyłączony Multiplayer = wyłączone Other Macs. Inaczej wejście dla własnych Maków
  /// otworzyłoby się po aktualizacji bez kliknięcia. Znacznik wyłączenia dodatków sprzed tego startu = wersja 2 już tu
  /// działała, więc karta przy wcięciu podpowie, gdzie są teraz pytania do ludzi (`NotchSetup.askTeam`).
  func mergeMultiplayerOnce() {
    guard !(storage.object(forKey: Plugins.multiplayerMergedKey) as? Bool ?? false) else { return }
    if storage.object(forKey: Flags.Key.multiplayer.rawValue) as? Bool == false { set(.otherMacs, false) }
    if storage.object(forKey: Plugins.resetMarkerKey) as? Bool == true { storage.set(true, forKey: NotchSetup.askTeamKey) }
    storage.set(true, forKey: Plugins.multiplayerMergedKey)
  }

  /// Raz na instalację: zapisane `false` dodatku Other Macs (z wersji, w której był niedostępny i dostawał `false`
  /// jednorazowym wyłączeniem) wraca do wartości domyślnej (włączony). Bez zapisanej wartości nic nie zapisuje poza
  /// znacznikiem. Od tej wersji ręczne wyłączenie zostaje, bo znacznik stoi już przy pierwszym starcie. Dotyka wyłącznie
  /// klucza `plugins.otherMacs`.
  func restoreOtherMacsOnce() {
    guard !(storage.object(forKey: Plugins.otherMacsMarkerKey) as? Bool ?? false) else { return }
    if let k = Plugins.key(.otherMacs), storage.object(forKey: k) as? Bool == false { storage.set(true, forKey: k) }
    storage.set(true, forKey: Plugins.otherMacsMarkerKey)
  }

  /// Wiersz zakładki Plugins; `available` dla Codexa zależy od wykrycia.
  public func info(_ id: PluginID) -> PluginInfo {
    var i = Plugins.info(id)
    if id == .codex { i.available = codexDetected() || isOn(.codex) }
    return i
  }

  /// Teksty wierszy zakładki Plugins (kolejność = `PluginID.allCases`).
  public static func info(_ id: PluginID) -> PluginInfo {
    switch id {
    case .codex: return PluginInfo(title: "Codex", help: "Show Codex agents next to Claude Code. Connect its hooks in Agents.")
    case .phone: return PluginInfo(title: "Phone", help: "Reach this Mac from your phone over a private VPN.")
    case .otherMacs:
      return PluginInfo(title: "Other Macs", help: "Show your other Macs next to the dots; click one to see its agents.")
    case .voice: return PluginInfo(title: "Voice", help: "Hear what your agents need.", beta: true)
    case .dictation: return PluginInfo(title: "Dictation", help: "Speak your answers instead of typing.", beta: true)
    case .obsidian: return PluginInfo(title: "Obsidian", help: "Your notes next to your agents.")
    case .secrets: return PluginInfo(title: "Secrets", help: "Let agents use your keys without seeing them.")
    case .glauka: return PluginInfo(title: "Owl", help: "An owl on your desktop that passes what you say to your superagent.")
    }
  }
}
