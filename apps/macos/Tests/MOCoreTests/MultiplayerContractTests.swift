// Kontrakt tras Multiplayera po stronie aplikacji: modele panelu dekodują wzorce usługi czytane wprost z `core/`
// (`core/packages/daemon/src/multiplayer/testing/contract/*.json`; jedyne źródło, kopii w aplikacji nie ma).
// Test pada, gdy wzorzec zmieni albo usunie pole, które aplikacja czyta, i gdy pole oznaczone we wzorcu jako
// `nullable` nie da się zdekodować jako null. Usługi ten test nie sprawdza: robi to `contract.test.ts` w `core/`.
import Foundation
import Testing
@testable import MOCore

private let repo = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent()
private let contractDir = repo.appendingPathComponent("core/packages/daemon/src/multiplayer/testing/contract")

private struct Pattern {
  var sample: [String: Any]
  var nullable: [String]
  var optional: [String]
}

private func pattern(_ name: String) throws -> Pattern {
  let d = try Data(contentsOf: contractDir.appendingPathComponent("\(name).json"))
  let o = try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any])
  return Pattern(sample: try #require(o["sample"] as? [String: Any]),
                 nullable: o["nullable"] as? [String] ?? [], optional: o["optional"] as? [String] ?? [])
}

/// Wstawia null (albo usuwa klucz) pod ścieżką `a.b`, `a[].b` we wszystkich elementach tablic.
private func edit(_ v: Any, _ path: [String], remove: Bool) -> Any {
  guard let head = path.first else { return v }
  if head.hasSuffix("[]") {
    let k = String(head.dropLast(2))
    guard var o = v as? [String: Any], let arr = o[k] as? [Any] else { return v }
    o[k] = arr.map { path.count == 1 ? (remove ? $0 : NSNull()) : edit($0, Array(path.dropFirst()), remove: remove) }
    return o
  }
  guard var o = v as? [String: Any] else { return v }
  if path.count == 1 {
    if remove { o[head] = nil } else { o[head] = NSNull() }
  } else if let inner = o[head] {
    o[head] = edit(inner, Array(path.dropFirst()), remove: remove)
  }
  return o
}

private func data(_ o: Any) throws -> Data { try JSONSerialization.data(withJSONObject: o) }

@Suite struct MultiplayerContractTests {
  @Test func wzorceLezaWCoreIMajaTrasyCzytanePrzezPanel() throws {
    for n in ["status", "peers", "own"] {
      #expect(FileManager.default.fileExists(atPath: contractDir.appendingPathComponent("\(n).json").path), "brak \(n).json")
    }
  }

  @Test func statusZWzorcaDekodujeSieTakzeZNullami() throws {
    let p = try pattern("status")
    let s = try MultiplayerDecode.status(try data(p.sample))
    #expect(s.gate == p.sample["gate"] as? String)
    #expect(s.words == p.sample["words"] as? String)
    #expect(s.ownControl == p.sample["ownControl"] as? Bool)
    #expect(s.acceptRequests == p.sample["acceptRequests"] as? Bool)
    for n in p.nullable {
      let d = try data(edit(p.sample, n.components(separatedBy: "."), remove: false))
      #expect((try? MultiplayerDecode.status(d)) != nil, "status: \(n) = null")
    }
    // Każde pole, które panel czyta, jest we wzorcu (zmiana nazwy po stronie usługi kładzie ten test).
    for k in ["enabled", "listening", "gate", "selfAddress", "keyId", "words", "ownControl", "selfLogin", "acceptRequests"] {
      #expect(p.sample[k] != nil, "status bez \(k)")
      let d = try data(edit(p.sample, [k], remove: true))
      if !["selfAddress", "keyId", "words", "selfLogin"].contains(k) {
        #expect((try? MultiplayerDecode.status(d)) == nil, "status bez \(k) nie powinien się zdekodować")
      }
    }
  }

  @Test func peersZWzorcaDekodujeSieTakzeZNullamiIBezPolOpcjonalnych() throws {
    let p = try pattern("peers")
    let peers = try MultiplayerDecode.peers(try data(p.sample))
    let first = try #require((p.sample["peers"] as? [[String: Any]])?.first)
    #expect(peers.count == 1)
    #expect(peers[0].peerId == first["peerId"] as? String)
    #expect(peers[0].role == first["role"] as? String)
    #expect(peers[0].candidateWords == first["candidateWords"] as? String)
    #expect(peers[0].version == first["version"] as? String)
    #expect(p.nullable.contains("peers[].version"))
    for n in p.nullable + p.optional {
      let d = try data(edit(p.sample, n.components(separatedBy: "."), remove: p.optional.contains(n)))
      #expect((try? MultiplayerDecode.peers(d)) != nil, "peers: \(n)")
    }
    for k in ["peerId", "displayName", "address", "state", "role", "sameLogin"] {
      #expect(first[k] != nil, "peers[] bez \(k)")
      let d = try data(edit(p.sample, ["peers[]", k], remove: true))
      #expect((try? MultiplayerDecode.peers(d)) == nil, "peers[] bez \(k) nie powinien się zdekodować")
    }
  }

  @Test func ownZWzorcaDekodujeSie() throws {
    let p = try pattern("own")
    let macs = try MultiplayerDecode.own(try data(p.sample))
    #expect(macs.first?.roleHere == ((p.sample["macs"] as? [[String: Any]])?.first?["roleHere"] as? String))
    for n in p.nullable {
      let d = try data(edit(p.sample, n.components(separatedBy: "."), remove: false))
      #expect((try? MultiplayerDecode.own(d)) != nil, "own: \(n) = null")
    }
  }

  /// Trasy listy „people”, które woła panel, i kształt odpowiedzi `peers/invite`/`peers/accept`, z którego panel
  /// czyta `peer.peerId`, `peer.state`, `delivered` i `hint` (z kodu usługi; wzorca tej odpowiedzi nie ma).
  @Test func trasyOsobIstniejaWUsludzeIOdpowiedzZaproszeniaSieDekoduje() throws {
    let src = try String(contentsOf: repo.appendingPathComponent("core/packages/daemon/src/multiplayer/local-routes.ts"), encoding: .utf8)
    for r in ["\"peers/invite\"", "\"peers/accept\"", "\"peers/decline\"", "\"peers/remove\"", "\"peers/confirm\"",
              "\"peers/confirm-key\"", "[\"peers/pause\", \"paused\"]", "[\"peers/resume\", \"active\"]"] {
      #expect(src.contains(r), "brak trasy \(r)")
    }
    #expect(src.contains("peer: core.peerView(out.peer), delivered: out.delivered, ...(out.hint ? { hint: out.hint } : {})"))
    #expect(src.contains("patch.acceptRequests === true"))
    let peers = try pattern("peers")
    let one = try #require((peers.sample["peers"] as? [[String: Any]])?.first)
    let body = try data(["ok": true, "peer": one, "delivered": false, "hint": "clock-skew"])
    let o = try #require(MultiplayerPairOutcome.decode(body))
    #expect(o.peer?.peerId == one["peerId"] as? String)
    #expect(o.peer?.state == one["state"] as? String)
    #expect(o.delivered == false && o.hint == "clock-skew")
    #expect(MultiplayerPairOutcome.decode(try data(["ok": true]))?.peer == nil)
  }

  @Test func odmowaNiesieKodZCiala() {
    #expect(MultiplayerDecode.errorCode(Data(#"{"ok":false,"error":"own-needs-stage-2"}"#.utf8)) == "own-needs-stage-2")
    #expect(MultiplayerDecode.errorCode(Data("forbidden".utf8)) == nil)
  }
}
