// Klucze API w aplikacji: jeden `KeyVault` na pęku kluczy (`KeychainSecretStore`) dla Ustawień i głosu. Na zewnątrz
// wychodzi tylko `KeyStatus` (maska `sk_…••••`). Start i Ustawienia nie czytają wartości (`shownStatus`); wartość czyta
// pierwsze użycie głosu (`accessOnce`, najwyżej raz na sesję, odmowa bez ponawiania). Log tylko klasami.
import Foundation
import MOCore

final class AppKeys: ObservableObject {
  static let shared = AppKeys()

  /// Jedyna droga do sejfu: stan bez odczytu wartości, `accessOnce` przy użyciu, gesty.
  let keys: AppKeyState
  @Published private(set) var elevenlabs: KeyStatus = .none

  private init() {
    let store = KeychainSecretStore()
    store.log = { log($0) }
    let vault = KeyVault(store: store)
    vault.log = { log($0) }
    keys = AppKeyState(vault: vault, provider: .elevenlabs)
    elevenlabs = keys.shown
    keys.onChange = { [weak self] s in self?.elevenlabs = s }
  }

  func refresh() { keys.refresh() }

  /// Wklejka z pola (Ustawienia). Wartość nie zostaje nigdzie poza pękiem kluczy.
  @discardableResult
  func save(_ raw: String) -> KeySaveResult { keys.save(raw) }

  func remove() { keys.remove() }

  /// Klucz do wypowiedzi aplikacji (nil = brak, nieczytelny albo wybrany głos Maca).
  func appKey(cloudVoice: Bool) -> String? { keys.appKey(cloudVoice: cloudVoice) }
}
