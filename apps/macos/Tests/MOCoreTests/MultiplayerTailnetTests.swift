// Etap 5 Multiplayera: Maki tej samej sieci z `tailscale status --json`, `whois` tylko dla adresów Tailscale, link
// z `modularos://` (tylko karta), krok pierwszego startu i flagi. Czyste funkcje; nic nie uruchamia Tailscale.
import Foundation
import Testing
@testable import MOCore

private func status(_ peers: [[String: Any]], selfUser: Int = 1) -> Data {
  var p: [String: Any] = [:]
  for (i, x) in peers.enumerated() { p["nodekey:\(i)"] = x }
  let o: [String: Any] = [
    "Self": ["DNSName": "studio.tail1.ts.net.", "UserID": selfUser, "OS": "macOS"],
    "Peer": p,
    "User": ["1": ["LoginName": "klem@example.test", "DisplayName": "Klem"],
             "2": ["LoginName": "Nora@Example.test", "DisplayName": "Nora"]],
  ]
  return try! JSONSerialization.data(withJSONObject: o)
}

private func mac(_ host: String, user: Int, os: String = "macOS", tags: [String] = [], expired: Bool = false,
                 online: Bool = true, dns: String? = nil) -> [String: Any] {
  ["HostName": host, "DNSName": dns ?? "\(host.lowercased()).tail1.ts.net.", "UserID": user, "OS": os, "Tags": tags,
   "Expired": expired, "Online": online, "TailscaleIPs": ["100.101.1.\(host.count)", "fd7a:115c:a1e0::1"]]
}

@Suite struct MultiplayerTailnetTests {
  @Test func listaMacowTejSamejSieci() {
    let d = status([mac("NoraBook", user: 2), mac("Laptop", user: 1), mac("Phone", user: 1, os: "iOS"),
                    mac("Server", user: 1, tags: ["tag:server"]), mac("Old", user: 1, expired: true),
                    mac("Studio", user: 1, dns: "studio.tail1.ts.net."), mac("Off", user: 1, online: false),
                    mac("Elsewhere", user: 1, dns: "elsewhere.example.com.")])
    let c = MultiplayerNearby.candidates(fromStatusJSON: d)
    #expect(c.map(\.macName) == ["Laptop", "Off"], "to samo konto, macOS, bez tagów, nie wygasłe, *.ts.net, bez tego Maca")
    #expect(c[0].address == "https://laptop.tail1.ts.net:8443")
    #expect(c[0].ip == "100.101.1.6")
    #expect(!c[1].online)
    #expect(MultiplayerNearby.candidates(fromStatusJSON: Data("nie json".utf8)).isEmpty)
  }

  @Test func listaNajwyzej16() {
    let d = status((0..<30).map { mac("M\($0)", user: 1) })
    #expect(MultiplayerNearby.candidates(fromStatusJSON: d).count == MultiplayerNearby.max)
  }

  @Test func wierszeTylkoDlaModularOS() {
    let a = MPNearbyMac(address: "https://a.t.ts.net:8443", macName: "A", login: "a@x", ip: nil)
    let b = MPNearbyMac(address: "https://b.t.ts.net:8443", macName: "B", login: "b@x", ip: nil)
    let c = MPNearbyMac(address: "https://c.t.ts.net:8443", macName: "C", login: "c@x", ip: nil)
    let d = MPNearbyMac(address: "https://d.t.ts.net:8443", macName: "D", login: "d@x", ip: nil)
    let rows = MultiplayerNearby.rows([a, b, c, d], answers: [
      MPNearbyAnswer(address: a.address, state: .modularos, keyId: String(repeating: "k", count: 43)),
      MPNearbyAnswer(address: b.address, state: .older), MPNearbyAnswer(address: c.address, state: .none),
    ], paired: [d.address])
    // Etap 5: Mac, który ma tu parę, na liście „+ Invite” nie stoi (połączonych się nie zaprasza).
    #expect(rows.map(\.state) == [.ready, .older])
    #expect(rows.map(\.mac.macName) == ["A", "B"])
    // Para usunięta: adresu nie ma już wśród par, więc Mac wraca na listę.
    let back = MultiplayerNearby.rows([a, d], answers: [
      MPNearbyAnswer(address: a.address, state: .modularos, keyId: String(repeating: "k", count: 43)),
      MPNearbyAnswer(address: d.address, state: .modularos, keyId: String(repeating: "m", count: 43)),
    ], paired: [])
    #expect(back.map(\.mac.macName) == ["A", "D"])
  }

  @Test func whoisTylkoDlaAdresowTailscale() {
    #expect(TailscaleWhois.args("100.64.0.1") == ["whois", "--json", "100.64.0.1"])
    #expect(TailscaleWhois.args("100.127.255.255") != nil)
    #expect(TailscaleWhois.args("fd7a:115c:a1e0:ab12::1") != nil)
    for bad in ["100.63.0.1", "100.128.0.1", "10.0.0.1", "192.168.1.1", "fd7a:115c:a1e1::1", "100.64.0.1; rm -rf /",
                "--json", "", "100.64.0", "100.64.0.1.5", "nora.tail1.ts.net", "-100.64.0.1", "100.64.0.256"] {
      #expect(TailscaleWhois.args(bad) == nil, "\(bad)")
    }
  }

  @Test func loginZWhois() {
    let ok = try! JSONSerialization.data(withJSONObject: ["Node": ["Name": "x"], "UserProfile": ["LoginName": "Nora@Example.test"]])
    #expect(TailscaleWhois.login(fromJSON: ok) == "nora@example.test")
    let tagged = try! JSONSerialization.data(withJSONObject: ["Node": ["Tags": ["tag:a"]], "UserProfile": ["LoginName": "n@x.test"]])
    #expect(TailscaleWhois.login(fromJSON: tagged) == nil, "węzeł z tagiem nie należy do człowieka")
    #expect(TailscaleWhois.login(fromJSON: Data("{}".utf8)) == nil)
    #expect(TailscaleWhois.same("NORA@example.test", "nora@example.test"))
    #expect(!TailscaleWhois.same(nil, "nora@example.test"))
    #expect(!TailscaleWhois.same("eve@example.test", "nora@example.test"))
  }

  @Test func probeWolaWhoisTylkoZAdresemTailscale() {
    final class Rec: TailscaleRunner, @unchecked Sendable {
      var calls: [[String]] = []
      func run(path: String, args: [String], env: [String: String], timeout: TimeInterval) -> (status: Int32, out: Data)? {
        calls.append(args)
        return (0, try! JSONSerialization.data(withJSONObject: ["UserProfile": ["LoginName": "nora@example.test"]]))
      }
    }
    let r = Rec()
    let p = TailscaleProbe(runner: r, pathEnv: nil, isExecutable: { $0 == TailscaleProbe.appBinary })
    #expect(p.whoisLogin(ip: "100.100.1.2") == "nora@example.test")
    #expect(p.whoisLogin(ip: "8.8.8.8") == nil)
    #expect(r.calls == [["whois", "--json", "100.100.1.2"]])
  }

  @Test func flagiDomyslnieWylaczone() {
    let s = MemoryFlagStorage()
    #expect(!MultiplayerFlags.identityOn(s))
    MultiplayerFlags.setIdentity(true, s)
    #expect(MultiplayerFlags.identityOn(s))
  }

  @Test func klientNiesieTozsamoscTylkoGdyJest() {
    final class T: MultiplayerTransport {
      var bodies: [String: [String: Any]] = [:]
      func call(method: String, path: String, body: Data?, done: @escaping (MultiplayerCallResult) -> Void) {
        bodies[path] = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        done(.ok(Data(#"{"ok":true,"nearby":[{"address":"https://a.t.ts.net:8443","state":"older"}]}"#.utf8)))
      }
    }
    let t = T()
    let c = MultiplayerClient(transport: t)
    c.confirmKey(peerId: "p", keyId: "k") { _ in }
    #expect(t.bodies["peers/confirm-key"]?.keys.sorted() == ["keyId", "peerId"])
    c.confirmKey(peerId: "p", keyId: "k", tsLogin: "nora@example.test") { _ in }
    #expect(t.bodies["peers/confirm-key"]?["identity"] as? String == "tailscale")
    c.invite(address: "https://a.t.ts.net:8443", displayName: "A") { _ in }
    #expect(t.bodies["peers/invite"]?.keys.sorted() == ["address", "displayName"])
    var got: [MPNearbyAnswer] = []
    c.nearby(addresses: ["https://a.t.ts.net:8443"]) { r in got = (try? r.get()) ?? [] }
    #expect(got == [MPNearbyAnswer(address: "https://a.t.ts.net:8443", state: .older)])
  }

  @Test func nearbyCzekaDluzejNizZwyklaTrasa() {
    #expect(LocalMultiplayerTransport.limitMs(method: "POST", path: "peers/nearby") == LocalMultiplayerTransport.peerWaitTimeoutMs)
  }
}

@Suite(.serialized) struct MultiplayerTrustNewKeyPageTests {
  /// Przy fladze tożsamości karta nowego klucza zostaje w „Waiting for you” z jednym przyciskiem „Trust new key”.
  @Test func kartaNowegoKluczaZFlagaZostajeNaGorze() {
    let x: [String: Any] = ["peerId": "peer_0000000000000001", "login": "owner@example.test", "displayName": "Studio",
                            "address": "https://nora.example.ts.net:8443", "state": "key-changed",
                            "keyId": String(repeating: "B", count: 43), "words": "maple · river · 47",
                            "candidateKeyId": String(repeating: "C", count: 43), "candidateWords": "oak · lamp · 12",
                            "alwaysOpenQuestions": false, "createdAt": 1, "updatedAt": 1, "version": "2.6.2",
                            "role": "person", "sameLogin": true]
    let st: [String: Any] = ["ok": true, "enabled": true, "listening": true, "gate": "listening",
                             "selfAddress": "https://laptop.example.ts.net:8443", "keyId": String(repeating: "A", count: 43),
                             "words": "cedar · violin · 27", "acceptRequests": true, "reviewAnswers": false, "ownControl": false,
                             "selfLogin": "owner@example.test", "counts": ["peers": 1, "inbox": 0, "outbox": 0]]
    MultiplayerSettingsClassic.tailscaleIdentity = true
    defer { MultiplayerSettingsClassic.tailscaleIdentity = false }
    let p = PanelHarness(peers: [x], status: st)
    p.on()
    let l = MultiplayerSettingsClassic.page(p.m).lists
    let e = l?.waiting.first
    #expect(e?.title == "Studio set up modularOS again")
    #expect(e?.keys.contains { if case .confirmKey = $0.action { return true } else { return false } } == true)
  }
}
