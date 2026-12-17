// Panel „Customize your notch” (WP-NOTCH-DOPASOWANIE §8.4): sekcja „Visible in the notch” wchłonęła dawne podmenu
// i przejęła jego czyszczenie. Model trybu (bez panelu) przy wejściu z menu buduje sekcję tą samą drogą co panel
// (`NotchMenu.build` na izolowanym magazynie): wpis ukrycia pary, której już nie ma, znika z ustawień, ukryty
// istniejący Mac zostaje ukryty. Onboarding sekcji nie buduje i niczego nie czyści.
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

private let pMini = "peer_0000000000000021"
private let pStary = "peer_0000000000000022"

private func para(_ id: String, _ name: String) -> [String: Any] {
  ["peerId": id, "login": "owner@example.test", "displayName": name,
   "address": "https://\(name.lowercased()).example.ts.net:8443", "state": "active", "keyId": String(repeating: "B", count: 43),
   "words": "maple · river · 47", "candidateKeyId": NSNull(), "candidateWords": NSNull(), "alwaysOpenQuestions": false,
   "createdAt": 1_800_000_000_000.0, "updatedAt": 1_800_000_000_000.0, "version": "1.1.0-beta.1+1", "role": "own", "sameLogin": true]
}

@MainActor @Suite("Customize · Visible in the notch czyści martwe pary")
struct CustomizeWidocznoscAppTests {
  @Test func otwarcieZMenuCzysciMartwaPareIZostawiaUkrytegoMaca() throws {
    let name = "test.customize.\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    defer { d.removePersistentDomain(forName: name) }
    let vis = NotchVisibilityStore(storage: d)
    vis.setMac(pMini, hidden: true)
    vis.setMac(pStary, hidden: true)
    let peers = try MultiplayerDecode.peers(JSONSerialization.data(withJSONObject: ["ok": true, "peers": [para(pMini, "Mini")]]))
    var builds = 0
    func model(_ mode: CustomizeMode) -> CustomizeNotchModel {
      let m = CustomizeNotchModel(mode: mode, store: NotchLayoutStore(storage: nil))
      m.buildVisibility = {
        builds += 1
        return NotchMenu.build(multiplayerOn: true, macsPlugin: false, bandMacs: [], peers: peers, intents: [:], people: false,
                               store: vis)
      }
      m.toggleVisible = { vis.toggle($0) }
      return m
    }

    // Onboarding: bez sekcji, bez czyszczenia.
    let onb = model(.onboarding)
    onb.open(.onboarding)
    #expect(builds == 0 && onb.visibility == nil && vis.value.hiddenMacs == [pMini, pStary])

    // Tryb z menu: martwa para znika (także w ustawieniach), istniejący ukryty Mac zostaje ukryty.
    let m = model(.full)
    m.open(.full)
    #expect(builds == 1)
    #expect(vis.value.hiddenMacs == [pMini])
    #expect(NotchVisibilityStore(storage: d).value.hiddenMacs == [pMini])
    let item = try #require(m.visibility?.items.first)
    #expect(m.visibility?.items.map(\.title) == ["Mini"] && item.checked == false && item.enabled == false)
    // Dodatek Other Macs wyłączony: przełącznik nieaktywny niczego nie zmienia.
    m.toggleVisible(item)
    #expect(vis.value.hiddenMacs == [pMini] && builds == 1)
  }
}
