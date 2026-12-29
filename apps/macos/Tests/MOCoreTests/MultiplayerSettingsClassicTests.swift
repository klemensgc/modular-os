// Settings › Plugins › Multiplayer w oknie klasycznym na atrapach: prawdziwy `MultiplayerPanel` z atrapą usługi
// (`FakeMPTransport`) i atrapą pęku kluczy (`PanelHarness`). Kolejność części strony, przyciski wiersza z fokusem
// w jego części (z wycofaniami i `retry` także przy zdaniu stanu), każdy wiersz z fokusem kolumny na stronie, stan
// wyłączony z „Turn on”, ekran pod stroną. Liczby „This week” z wierszy skrzynek i czytnik wyłącznie z odczytami.
// Bez sieci, bez usługi, bez prawdziwego pęku kluczy.
import Foundation
import Testing
@testable import MOCore

private let keyA = String(repeating: "A", count: 43)
private let keyB = String(repeating: "B", count: 43)
private let nora = "peer_0000000000000001"
private let sam = "peer_0000000000000002"
private let mini = "peer_0000000000000003"

private func status() -> [String: Any] {
  ["ok": true, "enabled": true, "listening": true, "gate": "listening", "selfAddress": "https://laptop.example.ts.net:8443",
   "keyId": keyA, "words": "cedar · violin · 27", "acceptRequests": true, "reviewAnswers": false,
   "ownControl": false, "selfLogin": "owner@example.test", "counts": ["peers": 1, "inbox": 0, "outbox": 0]]
}

private func peer(_ id: String, _ name: String, _ state: String, login: String = "owner@example.test",
                  same: Bool = true) -> [String: Any] {
  ["peerId": id, "login": login, "displayName": name, "address": "https://\(name).example.ts.net:8443",
   "state": state, "keyId": keyB, "words": "maple · river · 47", "candidateKeyId": NSNull(), "candidateWords": NSNull(),
   "alwaysOpenQuestions": false, "createdAt": 1_800_000_000_000, "updatedAt": 1_800_000_000_000,
   "version": "1.0.0-beta.5+123", "role": "person", "sameLogin": same]
}

private func on(_ peers: [[String: Any]]) -> PanelHarness {
  let p = PanelHarness(peers: peers, status: status())
  p.on()
  return p
}

private func peerLink(_ id: String, _ name: String, _ state: String, login: String?, same: Bool) -> [String: Any] {
  var p = peer(id, name, state, login: login ?? "", same: same)
  p["login"] = login ?? NSNull()
  p["viaLink"] = true
  return p
}

@Suite struct MultiplayerSettingsClassicTests {
  @Test func kolejnoscStatusWaitingMacsInviteDetails() {
    let p = on([peer(nora, "nora", "invited-in"), peer(mini, "mini", "active", login: "owner@example.test", same: true)])
    let page = MultiplayerSettingsClassic.page(p.m)
    #expect(page.groups.map(\.part) == [.status, .waiting, .connected, .invite, .connection])
    #expect(page.group(.connected)?.title == "Your other Macs" && page.group(.connection)?.title == "Details")
    #expect(page.switchOn == true)
    // Bez niczego do decyzji części Waiting nie ma.
    let calm = on([peer(mini, "mini", "active", login: "owner@example.test", same: true)])
    #expect(MultiplayerSettingsClassic.page(calm.m).groups.map(\.part) == [.status, .connected, .invite, .connection])
    // Kod tego Maca i polecenie Tailscale w szczegółach połączenia.
    let conn = page.group(.connection)?.lines ?? []
    #expect(conn.contains(.kv(key: "code", value: "cedar · violin · 27", strong: true)))
  }

  /// Strona jest o własnych Makach; kto szuka na niej kolegi, dowiaduje się, którędy.
  @Test func stanMowiCzyjeMakiIKtoredyDoLudzi() {
    let calm = on([peer(mini, "mini", "active", login: "owner@example.test", same: true)])
    #expect(MultiplayerSettingsClassic.page(calm.m).group(.status)?.intro == ["On. For your own Macs only. To reach a teammate, type /ask."])
    #expect(MultiplayerSettingsClassic.page(calm.m, codex: true).group(.status)?.intro == ["On. For your own Macs only. To reach a teammate, type $ask."])
    #expect(MultiplayerSettingsClassic.statusSentence("experimental · off") == "Off, nothing listens. For your own Macs only. To reach a teammate, type /ask.")
    #expect(Plugins.info(.otherMacs).help == "See the agents on your own other Macs, next to the dots.")
  }

  /// Każda para stoi dokładnie w jednej części strony.
  @Test func kazdaParaWJednejCzesci() {
    let states = ["invited-in", "invited-out", "unconfirmed", "key-changed", "paused", "active"]
    var list: [[String: Any]] = []
    for (i, s) in states.enumerated() {
      list.append(peer("peer_p\(i)", "p\(i)", s))
      list.append(peer("peer_m\(i)", "m\(i)", s, login: "owner@example.test", same: true))
    }
    list.append(peerLink("peer_link", "link", "invited-out", login: nil, same: false))
    let p = on(list)
    let lists = try! #require(p.m.classic)
    let ids = lists.all.map(\.peerId)
    #expect(Set(ids).count == ids.count)
    #expect(Set(ids) == Set(list.map { $0["peerId"] as! String }))
  }

  /// Prośba o sparowanie widać bez fokusu: kod do porównania i oba przyciski na karcie; bez ruchu fokusu.
  @Test func prosbaOSparowanieWidocznaBezFokusu() {
    let p = on([peer(mini, "MacBook Pro", "invited-in", login: "owner@example.test", same: true)])
    #expect(p.panel.input.focus == .title)
    let page = MultiplayerSettingsClassic.page(p.m)
    let card = try! #require(page.lists?.waiting.first)
    #expect(card.peerId == mini)
    #expect(card.notes.contains { $0.style == .code && $0.text == "maple · river · 47" })
    #expect(card.keys.contains { $0.action == .accept(mini) && $0.stroke == .click })
    #expect(card.keys.contains { $0.action == .decline(mini) })
    #expect(!card.keys.contains { if case .move = $0.action { return true } else { return false } })
  }

  /// Te same akcje co kolumna: przyciski każdej pary to pozycje linii klawiszy jej wiersza z fokusem.
  @Test func przyciskiParTeSameCoLiniaKlawiszyKolumny() {
    let list = [peer(nora, "nora", "invited-in"), peer(sam, "sam", "active"),
                peer(mini, "mini", "unconfirmed", login: "owner@example.test", same: true),
                peer("peer_0000000000000004", "studio", "paused", login: "owner@example.test", same: true),
                peer("peer_0000000000000005", "sam two", "key-changed")]
    let p = on(list)
    for x in list {
      let id = x["peerId"] as! String
      let entry = try! #require(p.m.classic?.all.first { $0.peerId == id })
      p.panel.focus(entry.focus)
      // Remove karty nowego klucza stoi w menu „…” (`more`), ale to dalej ta sama pozycja kolumny.
      #expect(entry.keys + entry.more == MultiplayerSettingsClassic.buttons(p.m.keys), "\(id)")
      p.panel.focus(.title)
    }
  }

  /// Zdanie stanu (odmowa usługi) nie zabiera wycofań: przy zdaniu `remove` dalej stoi jako przycisk.
  @Test func zdanieStanuNieZabieraWycofan() {
    let p = on([peer(nora, "nora", "active")])
    p.panel.focus(.mac(nora))
    p.t.replies["POST peers/pause"] = .refused(status: 503, code: "not-saved")
    p.panel.perform(.pause(nora))
    let page = MultiplayerSettingsClassic.page(p.m)
    let g = page.group(.connected)
    #expect(g?.sentence != nil)
    #expect(g?.keys.contains { $0.action == .remove(nora) } == true)
    #expect(g?.keys.contains { $0.action == .retry } == true)
  }

  /// Etap 5: słowa stanu na stronie jak w czacie — bez „paired” i „invited”.
  @Test func slowaStanuJakCzat() {
    func state(_ id: String, _ st: String, _ kv: [String: Any] = [:]) -> String? {
      var x = peer(id, "Nora", st)
      for (k, v) in kv { x[k] = v }
      return on([x]).m.classic?.all.first { $0.peerId == id }?.state
    }
    #expect(state(nora, "active") == "Connected")
    #expect(state(nora, "paused") == "Paused")
    #expect(state(nora, "invited-out") == "Waiting for Nora")
    #expect(state(nora, "active", ["needsUpdate": "they"]) == "Needs an update")
    #expect(state(nora, "active", ["gone": true]) == "Disconnected")
    // Własny Mac też: rola tutaj nie zmienia słowa (mówi to przełącznik).
    var mine = peer(mini, "Laptop", "active", login: "owner@example.test", same: true)
    mine["role"] = "own"
    #expect(on([mine]).m.classic?.macs.first?.state == "Connected")
    for raw in ["paired", "paused", "invited", "sends prompts here", "role kept", "waiting for them"] {
      #expect(!["paired", "invited"].contains(MultiplayerSettingsClassic.rowState(raw, name: "Nora").lowercased()), "\(raw)")
    }
    // Przyciski mówią tym samym językiem co stan.
    #expect(MultiplayerSettingsClassic.word(MPKey(.space, "space", "pause", .pause(nora))) == "Pause")
    #expect(MultiplayerSettingsClassic.word(MPKey(.cmdEnter, "⌘↵", "resume", .resume(nora))) == "Resume")
  }

  /// Własny Mac
  /// ma przy sobie przełącznik „Let this Mac send prompts here”, a strona nie ma już globalnego wiersza promptów.
  @Test func tylkoTwojeMakiZPrzelacznikiem() {
    var laptop = peer(mini, "Laptop", "active", login: "owner@example.test", same: true)
    laptop["role"] = "own"
    let studio = peer("peer_0000000000000004", "Studio", "active", login: "owner@example.test", same: true)
    let p = on([laptop, peer(nora, "Nora", "active", login: "nora@example.test", same: false), studio])
    let l = try! #require(p.m.classic)
    #expect(l.macs.map(\.name) == ["Laptop", "Nora", "Studio"])
    // `ownControl:false` w usłudze: rola Laptopa zachowana, ale przełącznik pokazuje stan prawdziwy (wyłączony).
    #expect(l.macs.map(\.prompts) == [false, nil, false], "Mac z innego konta: bez przełącznika, zostaje Remove")
    var st = status()
    st["ownControl"] = true
    let q = PanelHarness(peers: [laptop, studio], status: st)
    q.on()
    #expect(q.m.classic?.macs.map(\.prompts) == [true, false])
    #expect(MultiplayerSettingsClassic.Copy.macPrompts == "Let this Mac send prompts here")
    #expect(MultiplayerSettingsClassic.Copy.yourMacs == "Your other Macs")
    // Pozycje roli w rozwinięciu wiersza robi przełącznik; Remove i give up zostają.
    #expect(MultiplayerSettingsClassic.isRoleKey(MPKey(.space, "space", "allow prompts", .armRole(mini))))
    #expect(MultiplayerSettingsClassic.isRoleKey(MPKey(.space, "space", "turn off", .dropRole(mini))))
    #expect(!MultiplayerSettingsClassic.isRoleKey(MPKey(.cmdDelete, "⌘⌫", "remove", .remove(mini))))
  }

  /// Etap 5: przełącznik przy Macu to jeden gest. Włączenie: rola temu Macowi i `ownControl` w tym samym geście, role
  /// zachowane na innych Makach zdjęte (włącza się dokładnie ten); wyłączenie: tylko rola tego Maca.
  @Test func przelacznikPrzyMacuJedenGest() {
    let studioId = "peer_0000000000000004"
    let laptop = peer(mini, "Laptop", "active", login: "owner@example.test", same: true)
    var studio = peer(studioId, "Studio", "active", login: "owner@example.test", same: true)
    studio["role"] = "own"
    let p = on([laptop, studio, peer(nora, "Nora", "active", login: "nora@example.test", same: false)])
    p.t.replies["POST settings"] = p.t.json(["ok": true])
    p.t.replies["POST peers/own"] = p.t.json(["ok": true])
    p.panel.macPrompts(mini, on: true)
    let own = p.t.calls.filter { $0.path == "peers/own" }.map(\.body)
    #expect(own.contains { $0["peerId"] as? String == mini && $0["on"] as? Bool == true && $0["keyId"] as? String == keyB })
    #expect(own.contains { $0["peerId"] as? String == studioId && $0["on"] as? Bool == false })
    #expect(p.t.calls.contains { $0.path == "settings" && $0.body["ownControl"] as? Bool == true })
    #expect(p.confirms.isEmpty, "bez okna i bez uzbrajania")
    // Osoba (inny login) nie dostaje roli.
    let before = p.t.calls.count
    p.panel.macPrompts(nora, on: true)
    #expect(p.t.calls.count == before)
    // Wyłączenie: tylko rola tego Maca, `ownControl` bez zmian.
    var st = status()
    st["ownControl"] = true
    var lap = laptop
    lap["role"] = "own"
    let q = PanelHarness(peers: [lap], status: st)
    q.on()
    q.t.replies["POST peers/own"] = q.t.json(["ok": true])
    q.panel.macPrompts(mini, on: false)
    #expect(q.t.calls.filter { $0.path == "peers/own" }.map { $0.body["on"] as? Bool } == [false])
    #expect(!q.t.posts.contains("settings"))
  }

  /// Etap 5: karta nowego klucza to jedna linia i jeden przycisk; Remove w menu „…”; kod i jedno zdanie dopiero pod
  /// „Compare code”, gdy Tailscale nie potwierdza tej samej osoby.
  @Test func kartaNowegoKluczaJednaLinia() {
    var k = peer(nora, "Nora", "key-changed")
    k["candidateKeyId"] = String(repeating: "C", count: 43); k["candidateWords"] = "oak · lamp · 12"
    var m = peer(mini, "Laptop", "key-changed", login: "owner@example.test", same: true)
    m["candidateKeyId"] = String(repeating: "D", count: 43); m["candidateWords"] = "pine · cup · 3"
    let p = on([k, m])
    let w = try! #require(p.m.classic?.waiting)
    let nc = try! #require(w.first { $0.peerId == nora })
    #expect(nc.title == "Nora set up modularOS again" && nc.state.isEmpty && nc.notes.isEmpty)
    #expect(nc.keys.map(\.action) == [.confirmKey(nora)] && nc.more.map(\.action) == [.remove(nora)])
    #expect(nc.keys.map(MultiplayerSettingsClassic.word) == ["Trust new key"])
    #expect(nc.compare.first == MPClassicNote(.code, "oak · lamp · 12", label: "Code", tone: .tx))
    #expect(nc.compare.count == 2 && nc.compare[1].style == .text)
    #expect(!nc.compare.contains { $0.text.contains("maple") }, "starego kodu nie ma")
    let mc = try! #require(w.first { $0.peerId == mini })
    #expect(mc.title == "Laptop set up modularOS again" && mc.notes.isEmpty && mc.more.map(\.action) == [.remove(mini)])
    #expect(mc.compare.first?.text == "pine · cup · 3")
    // Jedno kliknięcie tylko z flagą i loginem `whois` tej samej osoby.
    defer { MultiplayerSettingsClassic.tailscaleIdentity = false }
    MultiplayerSettingsClassic.tailscaleIdentity = false
    #expect(!MultiplayerSettingsClassic.trustInOneClick(nc, whois: "owner@example.test"))
    MultiplayerSettingsClassic.tailscaleIdentity = true
    #expect(MultiplayerSettingsClassic.trustInOneClick(nc, whois: "Owner@Example.test"))
    #expect(!MultiplayerSettingsClassic.trustInOneClick(nc, whois: nil))
    #expect(!MultiplayerSettingsClassic.trustInOneClick(nc, whois: "eve@example.test"))
    // Karta bez porównania (np. prośba o parę) nigdy nie jest „nowym kluczem”.
    let ask = on([peer(sam, "Sam", "invited-in", login: "sam@example.test")])
    let a = try! #require(ask.m.classic?.waiting.first)
    #expect(a.compare.isEmpty && a.more.isEmpty && !MultiplayerSettingsClassic.trustInOneClick(a, whois: "sam@example.test"))
  }

  @Test func wylaczonyJednaCzescZTurnOnIPoleceniem() {
    let p = PanelHarness(peers: [peer(nora, "nora", "invited-in")])
    p.panel.opened()
    let page = MultiplayerSettingsClassic.page(p.m)
    #expect(page.groups.map(\.part) == [.status])
    #expect(page.switchOn == false)
    let g = page.groups[0]
    #expect(g.keys.first?.action == .turnOn)
    #expect(g.lines.contains { if case .command = $0 { return true } else { return false } })
    #expect(page.lists == nil, "wyłączony Multiplayer nie pokazuje niczego od osób")
  }

  @Test func przelacznikWylaczaAResetWSzczegolach() {
    let p = on([])
    p.panel.focus(.title)
    let page = MultiplayerSettingsClassic.page(p.m)
    #expect(page.group(.status)?.keys.contains { $0.action == .turnOff } == true)
    #expect(page.group(.connection)?.keys.contains { $0.action == .armReset } == true)
  }

  /// Twarda linia: przycisk zgody, podniesienia zaufania albo zmiany pary nie bierze fokusu klawiatury, więc ani
  /// Enter, ani spacja go nie uruchomią. Pada, gdy decyzja przepuści którąkolwiek z tych akcji.
  @Test func przyciskiZgodyBezFokusuKlawiatury() {
    let consent: [MPAction] = [.turnOn, .accept("x"), .confirmPair("x"), .confirmKey("x"), .resume("x"), .armRole("x"),
                               .grantRole("x"), .ownControl(true), .armOwnControl, .acceptRequests(true), .armReset,
                               .confirmReset, .decline("x"), .remove("x"), .cancelInvite("x"), .invite,
                               .turnOff, .pause("x")]
    for a in consent { #expect(!MultiplayerSettingsClassic.takesKeyboardFocus(a), "\(a)") }
    #expect(MultiplayerSettingsClassic.takesKeyboardFocus(.copyAddress))
  }

  @Test func przyciskSlowoBezKlawisza() {
    #expect(MultiplayerSettingsClassic.word(MPKey(.cmdEnter, "⌘↵", "codes match · pair", .accept("x"))) == "Code matches, pair")
    #expect(MultiplayerSettingsClassic.word(MPKey(.esc, "esc", "", .cancel)) == "Back")
    #expect(MultiplayerSettingsClassic.sentence("not saved · nothing changed") == "Not saved. Nothing changed.")
  }
}
