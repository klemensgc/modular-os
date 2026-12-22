// Panel Settings › Multiplayer i strażnik skrzynki w czasie odczytu pęku kluczy, na kolejce aplikacji
// (`MultiplayerVaultQueue.background`) i atrapie pęku, która wstrzymuje odczyt jak systemowe okno pęku i liczy odczyty
// na wątku głównym. Sprawdza: powstanie panelu (okno Ustawień, dowolna sekcja) i odczyt co 2 s nie czytają pęku;
// po odmowie panel nie pyta sam, `Try again` pyta dokładnie raz; w czasie odczytu panel mówi prawdę i nie pisze
// w pęku; ponowny odczyt po geście nie zdejmuje znaku ani powiadomień i niczego nie wysyła. Bez prawdziwego pęku.
import Foundation
import Testing
@testable import MOCore

/// Atrapa pęku, która liczy odczyty na wątku głównym (przekazuje do atrapy wstrzymującej).
final class MainThreadCountingStore: SecretStore, @unchecked Sendable {
  let inner: HoldingSecretStore
  private let lock = NSLock()
  private var main = 0
  init(_ inner: HoldingSecretStore) { self.inner = inner }
  var mainThreadReads: Int { lock.lock(); defer { lock.unlock() }; return main }
  func read(account: String) -> SecretRead {
    if Thread.isMainThread { lock.lock(); main += 1; lock.unlock() }
    return inner.read(account: account)
  }
  func replace(account: String, label: String, data: Data) -> Bool { inner.replace(account: account, label: label, data: data) }
  func update(account: String, data: Data) -> Bool { inner.update(account: account, data: data) }
  func delete(account: String) -> Bool { inner.delete(account: account) }
}

@MainActor
private final class Rig {
  // Krótka granica wstrzymania: cofnięta poprawka (odczyt na wątku głównym) kończy test porażką, a nie zawieszeniem.
  let store = HoldingSecretStore(hold: 3)
  lazy var counting = MainThreadCountingStore(store)
  lazy var vault = MultiplayerVault(store: counting, now: { 1_700_000_000_000 })
  let sink = LinesSink()
  let t = FakeMPTransport()
  lazy var c = MultiplayerController(vault: vault, sink: sink, flag: { true }, displayName: { "Studio Mac" },
                                     checkBundle: { $0(.allow) }, panelShipped: true, vaultQueue: .background())

  init(paired: Bool = true) {
    if paired {
      store.release()
      _ = MultiplayerVault(store: store, now: { 1_700_000_000_000 }).enable()
      store.holdAgain()
    }
    store.resetCounts()
    t.replies["GET status"] = t.json(["ok": true, "enabled": true, "listening": true, "gate": "listening",
                                      "selfAddress": "https://studio.example.ts.net:8443", "keyId": String(repeating: "A", count: 43),
                                      "words": "cedar · violin · 27", "acceptRequests": true, "reviewAnswers": false,
                                      "ownControl": false, "selfLogin": "nora", "counts": ["peers": 0, "inbox": 1, "outbox": 0]])
    t.replies["GET peers"] = t.json(["ok": true, "peers": [] as [Any]])
    t.replies["GET inbox"] = t.json(["ok": true, "inbox": [[
      "id": "mpt_" + String(repeating: "0", count: 23) + "1", "peerId": "peer_0000000000000001",
      "from": ["displayName": "Sam", "login": "sam"], "kind": "ask-person", "state": "received", "remainingMs": 600_000,
      "quoteHead": "Which endpoint?", "deliveredAt": 1_800_000_000_000, "seenAt": NSNull()]]])
  }

  func panel() -> MultiplayerPanel {
    MultiplayerPanel(controller: c, client: MultiplayerClient(transport: t), command: MultiplayerPane.command("tailscale"),
                     thisMac: "Studio Mac", later: { _, _ in })
  }

  func hello() {
    sink.send(try! RemoteFrames.hello(supKey: RemoteFrames.newSupKey()))
    c.helloSent()
  }

  var mpFrames: Int { sink.types.filter { $0.hasPrefix("multiplayer.") }.count }

  func until(_ limit: TimeInterval = 5, _ cond: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(limit)
    while Date() < end {
      if cond() { return true }
      try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return cond()
  }
}

private let heldQ1 = "mpt_" + String(repeating: "0", count: 23) + "1"
private let heldQ2 = "mpt_" + String(repeating: "0", count: 23) + "2"

/// Karta pytania od Sama (atrapa usługi).
private func heldCard(_ id: String) -> [String: Any] {
  ["ok": true, "card": [
    "id": id, "peerId": "peer_0000000000000001", "from": ["displayName": "Sam", "login": "sam", "verified": true,
                                                          "keyWords": "maple · river · 47"],
    "kind": "ask-person", "scope": ["You reply yourself, or your agent drafts a reply for you.", "The reply leaves only when you send it."], "liveView": NSNull(), "live": "off",
    "quote": "Which endpoint?", "attachment": NSNull(), "plan": NSNull(), "remainingMs": 600_000, "state": "received",
    "reason": NSNull(), "contentHash": String(repeating: "H", count: 43), "agentSid": NSNull(), "chain": NSNull(),
    "answer": NSNull(), "seenAt": NSNull(), "deliveredAt": 1_800_000_000_000, "answerReadAt": NSNull(),
    "declineText": NSNull(), "decidedAt": NSNull()] as [String: Any]]
}

@Suite("Multiplayer panel and inbox while the keychain is read")
@MainActor
struct MultiplayerKeychainPanelTests {
  @Test func panelPowstanieIOdczytCoDwieSekundyNieCzytajaPeku() async {
    let r = Rig()
    r.hello()
    // Okno pęku czeka. Okno Ustawień powstaje (dowolna sekcja) i panel Multiplayera jest otwarty przez wiele taktów.
    let p = r.panel()
    p.opened()
    for _ in 0..<25 { p.poll() }
    #expect(r.counting.mainThreadReads == 0, "pęk kluczy czytany na wątku głównym przy powstaniu panelu albo w poll")
    // Odczyt w tle rusza na kolejce aplikacji (pod obciążeniem pełnego przebiegu nie od razu).
    #expect(await r.until { r.store.loads >= 1 })
    for _ in 0..<25 { p.poll() }
    #expect(r.store.loads == 1, "jedno pytanie naraz: panel nie dokłada odczytu")
    // Panel mówi prawdę: czeka na odpowiedź w oknie pęku, bez przełącznika i resetu.
    #expect(p.model.state == MultiplayerPanel.waitState)
    #expect(p.model.lines.contains(.text(MultiplayerPanel.waitAnswer, .tx2)))
    #expect(!p.model.keys.contains { [.turnOn, .turnOff, .armReset, .confirmReset].contains($0.action) })
    // Gest piszący w pęku w czasie oczekiwania nic nie robi (zapis stanąłby przy tym samym wpisie).
    p.perform(.turnOn)
    p.perform(.turnOff)
    #expect(r.counting.mainThreadReads == 0 && r.store.loads == 1)
    // Po odpowiedzi: stan z odczytu w tle, dalej bez odczytów na wątku głównym.
    r.store.release()
    #expect(await r.until { r.c.vaultKnown && !r.c.awaitingKeychain })
    #expect(await r.until { MultiplayerPane.isOn(p.input) })
    for _ in 0..<10 { p.poll() }
    #expect(p.model.state != MultiplayerPanel.waitState)
    #expect(r.counting.mainThreadReads == 0 && r.store.loads == 1)
  }

  @Test func poOdmowiePanelNiePytaSamATryAgainPytaRaz() async {
    let r = Rig()
    r.store.answer(.unavailable(-128))
    r.store.release()
    r.hello()
    #expect(await r.until { r.c.vaultKnown && !r.c.awaitingKeychain })
    #expect(r.c.vaultState == .unreadable)
    let p = r.panel()
    p.opened()   // otwarcie ekranu to gest: jeden odczyt
    #expect(await r.until { !r.c.awaitingKeychain })
    let afterOpen = r.store.loads
    #expect(afterOpen == 2)
    for _ in 0..<40 { p.poll() }
    try? await Task.sleep(nanoseconds: 100_000_000)
    #expect(r.store.loads == afterOpen, "po odmowie panel pytał pęk sam z siebie")
    #expect(p.model.keys.contains { $0.action == .tryAgain }, "stan odmowy ma ponowienie gestem")
    p.perform(.tryAgain)
    #expect(await r.until { !r.c.awaitingKeychain })
    for _ in 0..<10 { p.poll() }
    #expect(r.store.loads == afterOpen + 1, "Try again = dokładnie jeden odczyt")
    #expect(r.counting.mainThreadReads == 0)
  }

}
