// Które znaki Twoich Maków widać przy wcięciu (prawy klik na znaku „Hide from the notch” i sekcja „Visible in the
// notch” panelu „Customize your notch”) oraz „Fit to notch” i „Black notch”. Czysta logika i mały magazyn w ustawieniach
// aplikacji (`UserDefaults`), bez AppKit.
//
// Zasady (testy w `NotchVisibilityTests`):
//   · ukrycie to wyłącznie widok: para zostaje, prompty z tamtego Maca i karta sterowania działają jak dotąd;
//   · ukryty Mac jest zapisany po identyfikatorze pary (`peerId`), nie po nazwie; wpis znika razem z parą;
//   · ukryty Mac nie jest odpytywany o agentów (`OwnBand.own(_:hidden:)`), a jego etykieta (`1`, `2`…) zostaje ta sama;
//   · nazwy Maków zostają w aplikacji; nic stąd nie wychodzi przez polecenie `modularos-app`.
import Foundation

/// Słowa ukrywania przy wcięciu (wzór: „Hide” przy sesjach agentów).
public enum NotchVisibilityCopy {
  /// Pozycja menu prawego kliku na znaku Maca.
  public static let hide = "Hide from the notch"
  /// Tytuł sekcji panelu „Customize your notch” (dawne podmenu w menu ikony modularOS).
  public static let menuTitle = "Visible in the notch"
  public static let keepMenuBarClear = "Fit to notch"
  /// Czarne pole u góry ekranu bez wcięcia (2.14.3): tylko na ekranie bez fizycznego wcięcia, w miejscu „Fit to notch”.
  public static let blackNotch = "Black notch"
  public static let blackNotchHelp = "Shows a black notch at the top of this screen, like a MacBook’s."
  /// Zdanie pod nieaktywnymi pozycjami Maków przy wyłączonym dodatku Other Macs.
  public static let macsOff = "Turn on \(Plugins.info(.otherMacs).title) in \(AgentCopy.settingsPath(.plugins)) to show your Macs here."
  /// Ciche słowo przy wierszu ukrytego Maca w Settings › Plugins › Other Macs.
  public static let hiddenWord = "Hidden from the notch"
}

/// Stan widoczności: ukryte Maki po `peerId`.
public struct NotchVisibility: Equatable, Sendable, Codable {
  public var hiddenMacs: Set<String>

  public init(hiddenMacs: Set<String> = []) {
    self.hiddenMacs = hiddenMacs
  }

  public func macHidden(_ peerId: String) -> Bool { hiddenMacs.contains(peerId) }

  /// Znaki do pasa: bez ukrytych Maków (kolejność i etykiety pozostałych bez zmian).
  public func visibleMacs(_ cells: [MacSignCell]) -> [MacSignCell] {
    hiddenMacs.isEmpty ? cells : cells.filter { !hiddenMacs.contains($0.peerId) }
  }

  /// Wpisy par, których już nie ma (`ids` = wszystkie pary własnych Maków z odczytu, w każdym stanie).
  public func pruned(keeping ids: Set<String>) -> NotchVisibility {
    var v = self
    v.hiddenMacs.formIntersection(ids)
    return v
  }
}

/// Zapis w ustawieniach aplikacji. Wątek główny.
public final class NotchVisibilityStore {
  public static let macsKey = "notch.hiddenMacs"
  public static let positionKey = "notch.keepMenuBarClear"
  /// „Fit to notch” bez zapisanego wyboru: wyłączone.
  public static let positionDefault = false
  /// „Black notch” (2.14.3): czarne pole na ekranie bez wcięcia. Jedno ustawienie dla wszystkich ekranów bez wcięcia.
  public static let blackNotchKey = "notch.blackNotch"
  /// Bez zapisanego wyboru wyłączone: po aktualizacji nic się nie zmienia.
  public static let blackNotchDefault = false
  public static let shared = NotchVisibilityStore(storage: .standard)

  private let storage: UserDefaults
  /// Obserwatorzy pod zamkiem: aplikacja rejestruje ich z wątku głównego, ale `shared` dzielą testy biegnące
  /// równolegle (każdy `SettingsController` dopisuje się w `init` i wypisuje w `deinit`); bez zamka równoległy zapis
  /// do słownika kończył przebieg testów sygnałem 11.
  private let lock = NSLock()
  private var observers: [UUID: () -> Void] = [:]

  public private(set) var value: NotchVisibility
  public private(set) var keepMenuBarClear: Bool
  public private(set) var blackNotch: Bool

  public init(storage: UserDefaults) {
    self.storage = storage
    // „Fit to notch” domyślnie wyłączone (decyzja właściciela, 2.14.2): bez zapisu wcięcie wygląda jak przed 2.14,
    // z kropkami obok wcięcia, bo w spoczynku dopasowane wcięcie nie pokazuje czekającego agenta. Zapisany wybór
    // (także true z 2.14.0/2.14.1) zostaje.
    keepMenuBarClear = storage.object(forKey: Self.positionKey) as? Bool ?? Self.positionDefault
    blackNotch = storage.object(forKey: Self.blackNotchKey) as? Bool ?? Self.blackNotchDefault
    let macs = storage.stringArray(forKey: Self.macsKey) ?? []
    value = NotchVisibility(hiddenMacs: Set(macs.filter(MultiplayerClient.safeId)))
  }

  /// Zmiana stanu (pas przelicza się od razu).
  @discardableResult
  public func observe(_ f: @escaping () -> Void) -> UUID {
    let id = UUID()
    lock.withLock { observers[id] = f }
    return id
  }

  public func removeObserver(_ id: UUID) { lock.withLock { observers[id] = nil } }

  private func notify() {
    for o in lock.withLock({ Array(observers.values) }) { o() }
  }

  public func setMac(_ peerId: String, hidden: Bool) {
    guard MultiplayerClient.safeId(peerId) else { return }
    var v = value
    if hidden { v.hiddenMacs.insert(peerId) } else { v.hiddenMacs.remove(peerId) }
    set(v)
  }

  public func setKeepMenuBarClear(_ on: Bool) {
    guard keepMenuBarClear != on else { return }
    keepMenuBarClear = on
    storage.set(on, forKey: Self.positionKey)
    notify()
  }

  /// „Black notch”: geometria przelicza się od razu (obserwator w `WidgetController`), także na ekranie z wcięciem,
  /// gdzie niczego nie zmienia.
  public func setBlackNotch(_ on: Bool) {
    guard blackNotch != on else { return }
    blackNotch = on
    storage.set(on, forKey: Self.blackNotchKey)
    notify()
  }

  /// „Fit to notch” działa wyłącznie przy fizycznym wcięciu (`NotchGeometry.fitsNotch`: bez kamery pas zastępczy zostaje
  /// szeroki). Ta sama zasada dla ikony w pasku menu (kropka zamiast liczby próśb), opisu na stronie Notch i pozycji
  /// w prawym kliku, żeby jedno ustawienie nie miało dwóch opisów na Macu bez wcięcia.
  public func fitsNotch(physicalNotch: Bool) -> Bool { keepMenuBarClear && physicalNotch }

  /// Przełączniki dopasowania i widoczności. Zmiana szerokości nie zmienia widoczności urządzeń.
  public func toggle(_ item: NotchMenuItem.Target) {
    switch item {
    case .position: setKeepMenuBarClear(!keepMenuBarClear)
    case .blackNotch: setBlackNotch(!blackNotch)
    case let .mac(id): setMac(id, hidden: !value.macHidden(id))
    }
  }

  /// Odczyt par własnych Maków (wszystkie stany): wpisy usuniętych par znikają.
  public func forget(keeping ids: Set<String>) { set(value.pruned(keeping: ids)) }

  /// Odczyt wszystkich par (`GET peers`, każdy stan i rodzaj) przy wyłączonym dodatku Other Macs, kiedy `GET own` nie
  /// jest czytany: wpisy par, których już nie ma, znikają. nil = par jeszcze nie odczytano (nic się nie zmienia).
  public func forget(peers: [MultiplayerPeer]?) {
    guard let peers else { return }
    forget(keeping: Set(peers.map(\.peerId)))
  }

  private func set(_ v: NotchVisibility) {
    guard v != value else { return }
    value = v
    storage.set(v.hiddenMacs.sorted(), forKey: Self.macsKey)
    notify()
  }
}

// MARK: - sekcja „Visible in the notch” panelu „Customize your notch”

/// Przycisk sekcji „Visible in the notch”: zaznaczony = widać przy wcięciu.
public struct NotchMenuItem: Equatable, Sendable {
  public enum Target: Equatable, Sendable {
    case position
    /// „Black notch” (tylko ekran bez wcięcia).
    case blackNotch
    case mac(String)
  }

  public var target: Target
  public var title: String
  public var checked: Bool
  public var enabled: Bool
}

/// Sekcja „Visible in the notch” panelu „Customize your notch”: każdy aktywnie sparowany własny Mac z nazwą;
/// przy wyłączonym dodatku Other Macs pozycje Maków są nieaktywne, a pod nimi stoi jedno zdanie.
public struct NotchMenu: Equatable, Sendable {
  public var items: [NotchMenuItem]
  /// Zdanie pod pozycjami (nil = bez zdania).
  public var note: String?

  /// Własny Mac w sekcji.
  public struct Mac: Equatable, Sendable {
    public var peerId: String
    public var name: String
    public init(peerId: String, name: String) {
      self.peerId = peerId
      self.name = name
    }
  }

  /// nil = sekcji w oknie nie ma (żadnej pary).
  public static func make(macs: [Mac], macsOn: Bool, visibility v: NotchVisibility) -> NotchMenu? {
    var items: [NotchMenuItem] = []
    for m in macs {
      let name = m.name.isEmpty ? "Mac" : m.name
      items.append(NotchMenuItem(target: .mac(m.peerId), title: name, checked: !v.macHidden(m.peerId), enabled: macsOn))
    }
    guard !items.isEmpty else { return nil }
    return NotchMenu(items: items, note: macsOn || macs.isEmpty ? nil : NotchVisibilityCopy.macsOff)
  }

  /// Sekcja panelu trybu dopasowania (`CustomizeNotchMode.visibility()`, przy każdym wejściu i po każdym kliku): bez Multiplayera nil. Przy wyłączonym dodatku Other Macs
  /// (`GET own` stoi) najpierw czyści w magazynie wpisy par, których już nie ma w odczycie wszystkich par, a Maki bierze
  /// z tej listy; przy włączonym bierze znaki pasa (`bandMacs`), a wpisy czyści odczyt `GET own`.
  public static func build(multiplayerOn: Bool, macsPlugin: Bool, bandMacs: [Mac], peers: [MultiplayerPeer]?,
                           store: NotchVisibilityStore) -> NotchMenu? {
    guard multiplayerOn else { return nil }
    if !macsPlugin { store.forget(peers: peers) }
    let macs = macsPlugin ? bandMacs : ownMacs(peers: peers ?? [])
    return make(macs: macs, macsOn: macsPlugin, visibility: store.value)
  }

  /// Własne Maki z listy par (`GET peers`), gdy sterownik znaków nie czyta (`GET own` stoi przy wyłączonym dodatku).
  public static func ownMacs(peers: [MultiplayerPeer]) -> [Mac] {
    peers.filter { $0.state == "active" && MultiplayerPane.isOwn($0) }
      .map { Mac(peerId: $0.peerId, name: OwnText.clean($0.displayName, 40)) }
  }
}
