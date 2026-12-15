// Sowa pracuje, gdy odpowiadający czyta dla osoby (WP-SUPERAGENT-CC §1.4, §10.4: `mpRuns[].state` queued|working):
// migawka dekoduje stany, nastrój bazowy to `.working` także nocą i przy nieobecności; `review` i `needs-owner` nie są
// pracą (czekają na człowieka), więc sowa wtedy nie animuje. Czysty model, bez okna.
import Foundation
import Testing
@testable import MOCore

@Suite struct GlaukaPetAnsweringTests {
  private func snap(_ runs: [String], away: Bool = false) -> GlaukaPetSnapshot {
    var s = GlaukaPetSnapshot(now: 3_600_000, rows: [], mineVisible: [], ends: [], focusTabs: 0, mpRuns: runs)
    if away { s.awayState = "away"; s.awaySince = 0 }
    return s
  }

  @Test func migawkaCzytaStanyMpRuns() throws {
    let d = try JSONSerialization.data(withJSONObject: ["now": 1, "agents": [], "mpRuns": [
      ["taskId": "mpi_1", "name": "Nora", "state": "working", "since": 1, "peerId": "peer_1", "now": NSNull()],
      ["taskId": "mpi_2", "name": "Sam", "state": "review", "since": 1],
    ]])
    let s = try #require(GlaukaPetSnapshot.decode(d))
    #expect(s.mpRuns == ["working", "review"] && s.answering)
    let old = try #require(GlaukaPetSnapshot.decode(try JSONSerialization.data(withJSONObject: ["now": 1, "agents": []])))
    #expect(old.mpRuns.isEmpty && !old.answering)
  }

  @Test func queuedIWorkingToPraca() {
    for st in ["queued", "working"] {
      var m = GlaukaPetModel()
      m.observe(snap([st]), now: 0, hour: 12)
      #expect(m.mood(now: 0) == .working, "\(st)")
    }
    for st in ["review", "needs-owner"] {
      var m = GlaukaPetModel()
      m.observe(snap([st]), now: 0, hour: 12)
      #expect(m.mood(now: 0) == .calm, "\(st) czeka na człowieka")
    }
  }

  @Test func odpowiadajacyBudziSoweNocaIPrzyNieobecnosci() {
    var night = GlaukaPetModel()
    night.observe(snap([]), now: 0, hour: 2)
    #expect(night.mood(now: 0) == .sleeping)
    night.observe(snap(["working"]), now: 1_000, hour: 2)
    #expect(night.mood(now: 1_000) == .working)
    var away = GlaukaPetModel()
    away.observe(snap(["queued"], away: true), now: 0, hour: 12)
    #expect(away.mood(now: 0) == .working)
    away.observe(snap([], away: true), now: 1_000, hour: 12)
    #expect(away.mood(now: 1_000) == .sleeping)
  }
}
