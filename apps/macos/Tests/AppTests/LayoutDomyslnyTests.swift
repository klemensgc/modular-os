// Strona śledzonych przy braku zapisu: układ domyślny „Dots · Following” (kropki po lewej, śledzone po prawej). Wybór
// zapisuje jawną wartość w pliku, w obie strony.
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

private func tempStore() -> (WidgetSettingsStore, String) {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("layout-domyslny-\(UUID().uuidString)")
  try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  return (WidgetSettingsStore(path: WidgetSettingsStore.path(inDockDir: dir.path)), dir.path)
}

@Test func stronyBezZapisuToKropkiZLewejAWyborJestJawny() throws {
  let (store, dir) = tempStore()
  defer { try? FileManager.default.removeItem(atPath: dir) }
  #expect(store.value.sides == .dotsFollowing && !FileManager.default.fileExists(atPath: store.path))
  store.update { $0.sides = .followingDots }
  #expect(WidgetSettingsStore(path: store.path).value.sides == .followingDots)
  store.update { $0.sides = .dotsFollowing }
  #expect(WidgetSettingsStore(path: store.path).value.sidesChoice == .dotsFollowing, "wybór równy domyślnemu też jawny")
}
