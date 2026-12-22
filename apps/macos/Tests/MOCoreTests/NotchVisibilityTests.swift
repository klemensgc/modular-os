// Ukrywanie przy wcięciu (`NotchVisibility`): znak ukrytego Maca schodzi z pasa (reszta i `+N` jak przy mniejszej
// liczbie Maków), stan przeżywa restart (izolowany magazyn ustawień), ukryty Mac nie jest odpytywany o agentów,
// usunięta para czyści wpis, ukryta sowa nie wraca, także gdy coś czeka (pytanie od osoby, prośba do agenta, prośba
// o sparowanie) — to liczy `waitingCount` dla licznika w pasku menu; podmenu „Visible in the notch” (kolejność,
// znaczniki, stan nieaktywny, brak pozycji bez par).
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private let pMini = "peer_0000000000000011"
private let pStudio = "peer_0000000000000012"
private let pNora = "peer_0000000000000013"
private let t0: Double = 1_800_000_000_000

/// Izolowany magazyn ustawień (osobna domena, sprzątana po teście).
private final class Defaults {
  let name = "test.notch.\(UUID().uuidString)"
  let d: UserDefaults
  init() { d = UserDefaults(suiteName: name)! }
  deinit { d.removePersistentDomain(forName: name) }
}

private final class Transport: MultiplayerTransport {
  var replies: [String: MultiplayerCallResult] = [:]
  var calls: [String] = []
  func call(method: String, path: String, body: Data?, done: @escaping (MultiplayerCallResult) -> Void) {
    let key = "\(method) \(path)"
    calls.append(key)
    done(replies[key] ?? .refused(status: 404, code: "not found"))
  }
  func json(_ o: Any) -> MultiplayerCallResult { .ok(try! JSONSerialization.data(withJSONObject: o)) }
}

private func own(_ t: Transport, _ macs: [(String, String, String)]) -> MultiplayerCallResult {
  t.json(["ok": true, "macs": macs.map { p, n, state in
    ["peerId": p, "displayName": n, "address": "https://\(n).example.ts.net:8443", "state": state,
     "keyId": NSNull(), "words": NSNull(), "roleHere": "own"] as [String: Any]
  }])
}

private func peer(_ id: String, _ name: String, state: String = "active", same: Bool = false) -> [String: Any] {
  ["peerId": id, "login": same ? "owner@example.test" : "\(name.lowercased())@example.test", "displayName": name,
   "address": "https://\(name.lowercased()).example.ts.net:8443", "state": state, "keyId": String(repeating: "B", count: 43),
   "words": "maple · river · 47", "candidateKeyId": NSNull(), "candidateWords": NSNull(), "alwaysOpenQuestions": false,
   "createdAt": t0, "updatedAt": t0, "version": "1.1.0-beta.1+1", "role": same ? "own" : "person", "sameLogin": same]
}

private func peers(_ o: [[String: Any]]) -> [MultiplayerPeer] {
  try! MultiplayerDecode.peers(try! JSONSerialization.data(withJSONObject: ["ok": true, "peers": o]))
}

private func cell(_ id: String, _ label: String, _ name: String) -> MacSignCell {
  MacSignCell(peerId: id, label: label, name: name)
}

private func macsIn(_ s: WidgetViewState) -> (cells: [MacWingCell], more: Int) {
  for i in s.right { if case let .macs(w) = i { return (w.cells, w.more) } }
  return ([], 0)
}

@Suite struct NotchVisibilityTests {
  @Test func domyslnieKropkiObokWcieciaAWyborPrzetrwaRestart() {
    let defaults = Defaults()
    let store = NotchVisibilityStore(storage: defaults.d)
    var changes = 0
    let id = store.observe { changes += 1 }
    #expect(!store.keepMenuBarClear && !NotchVisibilityStore.positionDefault)
    #expect(NotchVisibilityCopy.keepMenuBarClear == "Fit to notch")
    store.toggle(.position)
    #expect(changes == 1 && NotchVisibilityStore(storage: defaults.d).keepMenuBarClear)
    store.removeObserver(id)
    store.toggle(.position)
    #expect(!store.keepMenuBarClear && changes == 1)
    #expect(!NotchVisibilityStore(storage: defaults.d).keepMenuBarClear)
  }

  /// „Fit to notch” domyślnie wyłączone (2.14.2): bez zapisu false; jawnie zapisany wybór zostaje, także true zapisane
  /// przez 2.14.0/2.14.1, gdy domyślnie było włączone. Zmiana domyślnej niczego w ustawieniach nie zapisuje.
  @Test func bezZapisuWylaczoneZapisanyWyborZostaje() {
    let empty = Defaults()
    #expect(empty.d.object(forKey: NotchVisibilityStore.positionKey) == nil)
    let fresh = NotchVisibilityStore(storage: empty.d)
    #expect(!fresh.keepMenuBarClear && !fresh.fitsNotch(physicalNotch: true))
    #expect(empty.d.object(forKey: NotchVisibilityStore.positionKey) == nil, "odczyt domyślnej niczego nie zapisuje")

    let on = Defaults()
    on.d.set(true, forKey: NotchVisibilityStore.positionKey)
    let kept = NotchVisibilityStore(storage: on.d)
    #expect(kept.keepMenuBarClear && kept.fitsNotch(physicalNotch: true))

    let off = Defaults()
    off.d.set(false, forKey: NotchVisibilityStore.positionKey)
    #expect(!NotchVisibilityStore(storage: off.d).keepMenuBarClear)
  }

  /// „Fit to notch” bez fizycznego wcięcia niczego nie dopasowuje: ikona w pasku menu zostaje przy liczbie próśb, tak
  /// jak geometria zostaje przy pasie zastępczym (`NotchGeometry.fitsNotch`).
  @Test func dopasowanieTylkoPrzyFizycznymWcieciu() {
    let defaults = Defaults()
    let store = NotchVisibilityStore(storage: defaults.d)
    #expect(!store.fitsNotch(physicalNotch: true))
    store.setKeepMenuBarClear(true)
    #expect(store.keepMenuBarClear)
    #expect(store.fitsNotch(physicalNotch: true))
    #expect(!store.fitsNotch(physicalNotch: false))
    store.setKeepMenuBarClear(false)
    #expect(!store.fitsNotch(physicalNotch: true) && !store.fitsNotch(physicalNotch: false))
  }

  /// Hide na znaku Maca: tylko ten znak schodzi, pozostałe zostają z tymi samymi etykietami; `+N` przeliczone; stan
  /// przeżywa restart (nowy magazyn na tej samej domenie ustawień); „Show” z menu przywraca.
  @Test func hideMacaPrzetrwaRestart() {
    let box = Defaults()
    let store = NotchVisibilityStore(storage: box.d)
    var changes = 0
    store.observe { changes += 1 }
    let base = WidgetViewState.empty
    let two = [cell(pMini, "1", "Mac mini"), cell(pStudio, "2", "Studio")]
    let all = base.withPeers(two, budget: 400, visibility: store.value)
    #expect(macsIn(all).cells == [.mac(two[0]), .mac(two[1])], "wszystko widać: pas jak dotąd")
    #expect(all == base.withPeers(two, budget: 400), "bez ukryć ta sama droga co przed zmianą")

    store.setMac(pMini, hidden: true)
    #expect(changes == 1)
    let one = base.withPeers(two, budget: 400, visibility: store.value)
    #expect(macsIn(one).cells == [.mac(two[1])], "Studio zostaje z etykietą 2")
    #expect(one.rightWing < all.rightWing)

    // Restart: nowy magazyn czyta ten sam zapis.
    let again = NotchVisibilityStore(storage: box.d)
    #expect(again.value.hiddenMacs == [pMini])

    // Pięć Maków w wąskim budżecie: ukrycie dwóch zmniejsza `+N`.
    let five = (1...5).map { cell("peer_00000000000000\(20 + $0)", "\($0)", "Mac \($0)") }
    let budget = MacWing.cellsWidth(3)
    let before = base.withPeers(five, budget: budget, visibility: NotchVisibility())
    let hid = NotchVisibility(hiddenMacs: [five[0].peerId, five[1].peerId])
    let after = base.withPeers(five, budget: budget, visibility: hid)
    #expect(macsIn(before).more > 0 && macsIn(after).more == 0 && macsIn(after).cells.count == 3)

    again.toggle(.mac(pMini))
    #expect(again.value.hiddenMacs.isEmpty && NotchVisibilityStore(storage: box.d).value.hiddenMacs.isEmpty)
  }

  /// Ukryty Mac nie jest odpytywany o agentów (zero wywołań `own/{id}/agents`), ale zostaje na liście (etykiety
  /// i ślad „From <Mac>” bez zmian); para usunięta z `GET own` czyści wpis.
  @Test func ukrytyMacBezOdczytowIUsunietaParaCzysci() {
    let box = Defaults()
    let store = NotchVisibilityStore(storage: box.d)
    store.setMac(pStudio, hidden: true)
    let t = Transport()
    var now: Double = 0
    let d = OwnBandDriver(client: MultiplayerClient(transport: t), isOn: { true }, macsOn: { true }, clock: { now },
                          visibility: store)
    t.replies["GET own"] = own(t, [(pMini, "mini", "active"), (pStudio, "studio", "active")])
    t.replies["GET own/\(pMini)/agents"] = t.json(["ok": true, "agents": [[String: Any]]()])
    t.replies["GET outbox"] = t.json(["ok": true, "outbox": [[String: Any]]()])
    d.tick(open: false)
    #expect(t.calls == ["GET own", "GET own/\(pMini)/agents", "GET outbox"])
    #expect(!t.calls.contains("GET own/\(pStudio)/agents"))
    let cells = d.cells(desk: nil, openPeer: nil)
    #expect(cells.map(\.label) == ["1", "2"], "sterownik zna oba Maki; ukrycie filtruje dopiero pas")
    #expect(store.value.visibleMacs(cells).map(\.peerId) == [pMini])

    // Para w innym stanie zostaje (wpis też), usunięta znika.
    t.replies["GET own"] = own(t, [(pMini, "mini", "active"), (pStudio, "studio", "paused")])
    now = OwnBand.restMs
    d.tick(open: false)
    #expect(t.calls.filter { $0 == "GET own" }.count == 2 && store.value.hiddenMacs == [pStudio])
    t.replies["GET own"] = own(t, [(pMini, "mini", "active")])
    now = 2 * OwnBand.restMs
    d.tick(open: false)
    #expect(store.value.hiddenMacs.isEmpty && NotchVisibilityStore(storage: box.d).value.hiddenMacs.isEmpty)
  }

  /// Sekcja „Visible in the notch” okna „Customize your notch” (dawne podmenu, WP-NOTCH-DOPASOWANIE §8.4): Maki w kolejności z Ustawień; zaznaczony = widać; klik przełącza (te same klucze); przy wyłączonym dodatku
  /// Other Macs Maki nieaktywne z jednym zdaniem; bez par i bez Multiplayera sekcji nie ma. W menu ikony podmenu już nie
  /// ma: stoi tam „Customize notch…”.
  @Test func sekcjaVisibleInTheNotchWOknie() {
    let macs = [NotchMenu.Mac(peerId: pMini, name: "Mac mini"), NotchMenu.Mac(peerId: pStudio, name: "Studio")]
    #expect(NotchMenu.make(macs: [], macsOn: true, visibility: NotchVisibility()) == nil)
    let v = NotchVisibility(hiddenMacs: [pStudio])
    let m = NotchMenu.make(macs: macs, macsOn: true, visibility: v)!
    #expect(m.items.map(\.title) == ["Mac mini", "Studio"])
    #expect(m.items.map(\.checked) == [true, false] && m.items.allSatisfy(\.enabled) && m.note == nil)
    let off = NotchMenu.make(macs: macs, macsOn: false, visibility: v)!
    #expect(off.items.map(\.enabled) == [false, false] && off.note == NotchVisibilityCopy.macsOff)
    #expect(NotchMenu.make(macs: macs, macsOn: false, visibility: v)?.items.count == 2)

    let box = Defaults()
    let store = NotchVisibilityStore(storage: box.d)
    store.toggle(m.items[0].target)
    store.toggle(m.items[1].target)
    #expect(store.value == NotchVisibility(hiddenMacs: [pMini, pStudio]))

    // Własne Maki z listy par przy wyłączonym dodatku: aktywne pary, które nie są osobami.
    let own = NotchMenu.ownMacs(peers: peers([peer(pMini, "Mac mini", same: true), peer(pNora, "Nora"),
                                              peer(pStudio, "Studio", state: "paused", same: true)]))
    #expect(own == [NotchMenu.Mac(peerId: pMini, name: "Mac mini")])

    // Bez Multiplayera sekcji nie ma; zapis na tych samych kluczach co dawne podmenu.
    #expect(NotchMenu.build(multiplayerOn: false, macsPlugin: true, bandMacs: macs, peers: nil,
                            store: store) == nil)
    #expect(NotchVisibilityStore.macsKey == "notch.hiddenMacs")
    #expect(CustomizeNotchCopy.visibleTitle == "Visible in the notch")
    // Menu ikony: „Customize notch…” zamiast podmenu, przy parze i bez.
    let e = StatusMenuLayout.entries(StatusMenuInput())
    #expect(e.contains(.customizeNotch) && StatusMenuLayout.customizeNotch == "Customize notch…")
  }
  /// Usunięta para czyści wpis ukrycia także przy wyłączonym dodatku Other Macs (`GET own` nie jest wtedy czytany):
  /// sekcja „Visible in the notch” okna „Customize your notch” czyści go odczytem wszystkich par (`GET peers`). Para
  /// w innym stanie zostaje; brak odczytu niczego nie zmienia.
  @Test func usunietaParaCzysciPrzyWylaczonymDodatku() {
    let box = Defaults()
    let store = NotchVisibilityStore(storage: box.d)
    store.setMac(pStudio, hidden: true)
    store.forget(peers: nil)
    #expect(store.value.hiddenMacs == [pStudio], "przed odczytem par nic nie znika")
    store.forget(peers: peers([peer(pMini, "Mini", same: true), peer(pStudio, "Studio", state: "paused", same: true)]))
    #expect(store.value.hiddenMacs == [pStudio], "para wstrzymana zostaje")
    store.forget(peers: peers([peer(pMini, "Mini", same: true)]))
    #expect(store.value.hiddenMacs.isEmpty && NotchVisibilityStore(storage: box.d).value.hiddenMacs.isEmpty)
  }

  /// Podpięcie czyszczenia w sekcji panelu (`NotchMenu.build`, woła je `CustomizeNotchMode.visibility()` przy każdym
  /// wejściu w tryb z menu; wywołanie z modelu trybu: `CustomizeWidocznoscAppTests`): przy wyłączonym dodatku
  /// Other Macs budowa sekcji usuwa wpis pary, której już nie ma, i bierze Maki z listy par; przy włączonym zostawia
  /// wpisy (czyści je `GET own`) i bierze znaki pasa; bez Multiplayera nie ma sekcji ani czyszczenia.
  @Test func budowaPodmenuCzysciWpisyPrzyWylaczonymDodatku() {
    let box = Defaults()
    let store = NotchVisibilityStore(storage: box.d)
    store.setMac(pStudio, hidden: true)
    store.setMac(pMini, hidden: true)
    let list = peers([peer(pMini, "Mini", same: true)])
    #expect(NotchMenu.build(multiplayerOn: false, macsPlugin: false, bandMacs: [], peers: list,
                            store: store) == nil)
    #expect(store.value.hiddenMacs == [pMini, pStudio], "bez Multiplayera nic nie znika")
    let on = NotchMenu.build(multiplayerOn: true, macsPlugin: true, bandMacs: [NotchMenu.Mac(peerId: pMini, name: "Mini")],
                             peers: list, store: store)
    #expect(store.value.hiddenMacs == [pMini, pStudio], "przy włączonym dodatku wpisy czyści GET own")
    #expect(on?.items.map(\.enabled) == [true])
    let off = NotchMenu.build(multiplayerOn: true, macsPlugin: false, bandMacs: [], peers: list,
                              store: store)
    #expect(store.value.hiddenMacs == [pMini], "wpis usuniętej pary znika przy budowie sekcji")
    #expect(NotchVisibilityStore(storage: box.d).value.hiddenMacs == [pMini], "zapisane w ustawieniach")
    #expect(off?.items.map(\.title) == ["Mini"])
    #expect(off?.items.first?.checked == false && off?.note == NotchVisibilityCopy.macsOff)
  }
}
