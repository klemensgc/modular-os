// `session.place` z modelu listy przy wcięciu (`WidgetSessionPlaces.place`): odpowiedź zgadza się z tym, co rysuje
// `WidgetLines.body` — lista bez limitu wierszy (prototyp B), „Hide”, Terminal.app i sesje w tle, cisza (> 60 min,
// także przy ustawieniu „hide”), zamrożona rozwinięta lista, filtr projektu, filtr silnika, zamknięte gestem. Tryb kart
// wtyczki nikogo już nie spycha pod „Others”. Ramka `app.*` niesie pełną sesję tylko w `from.sid`.
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private let now: Double = 30_000_000

private func sid(_ id: String) -> String { "S-\(id.uppercased())-0000" }

private func agent(_ id: String, _ group: String, card: Int?, via: String? = nil) -> WidgetAgent {
  var a = WidgetAgent(id: id, name: "Nora \(id) deck", group: group, elapsedMs: group == "working" ? 300_000 : nil,
                      lastActive: now - 10_000, inPlugin: card != nil)
  a.cardOrder = card
  a.sessionId = sid(id)
  a.followedVia = via
  return a
}

/// Karty w kolejności `spec`; `others` = wiersze, które usługa trzyma w „Others”; `stale` = bez ruchu od dwóch godzin.
private func snapshot(_ spec: [(String, String)], cards: Bool = true, others: [WidgetAgent] = [], pinned: [String] = [],
                      follow: WidgetFollowState? = nil, via: [String: String] = [:], stale: Set<String> = []) -> AgentsSnapshot {
  let rows = spec.enumerated().map { n, x in
    var a = agent(x.0, x.1, card: cards ? n : nil, via: via[x.0])
    if stale.contains(x.0) { a.lastActive = now - 2 * WidgetQuiet.after }
    return a
  }
  var s = AgentsSnapshot(now: now, agents: rows + others)
  s.mine = WidgetMine(visible: rows.map(\.id), others: others.map(\.id),
                      pins: Dictionary(uniqueKeysWithValues: pinned.map { ($0, WidgetPin(pinned: true, bell: false)) }))
  s.mine?.unseenKnown = true
  s.follow = follow
  return s
}

private func place(_ id: String, _ s: AgentsSnapshot, _ i: WidgetInteraction = WidgetInteraction(),
                   r3: WidgetR3Context = .twoMacs, closed: Set<String> = []) -> WidgetSessionPlace {
  let m = WidgetModel(snapshot: s.withHidden(r3.hiddenAgents))
  return WidgetSessionPlaces.place(of: sid(id), model: m, interaction: i, follow: nil, r3: r3, closed: closed)
}

private func drawn(_ s: AgentsSnapshot, _ i: WidgetInteraction = WidgetInteraction(), r3: WidgetR3Context = .twoMacs) -> [String] {
  WidgetLines.body(model: WidgetModel(snapshot: s.withHidden(r3.hiddenAgents)), interaction: i, link: .up, follow: nil,
                   r3: r3, keepOpen: false).lines.map(\.id)
}

private let seven: [(String, String)] = [("a", "idle"), ("b", "done"), ("c", "idle"), ("d", "done"), ("e", "idle"),
                                         ("f", "idle"), ("g", "working")]

@Suite("session.place z modelu listy")
struct SesjaMiejsceTests {
  @Test func bezLimituWierszyCiszaZgadzaSieZLista() {
    let s = snapshot(seven, pinned: ["g"])
    #expect(drawn(s) == ["g", "a", "b", "c", "d", "e", "f"])
    for id in ["a", "b", "c", "d", "e", "f", "g"] { #expect(place(id, s) == .onList, "\(id)") }
    // Cisi (skończeni i bezczynni ponad godzinę): pod „Others” z powodem quiet; przypięty nigdy nie jest cichy.
    let q = snapshot(seven, pinned: ["e"], stale: ["d", "e", "f"])
    #expect(drawn(q) == ["a", "b", "c", "g", "e"])
    #expect(place("d", q) == .quiet && place("f", q) == .quiet && place("e", q) == .onList)
    // Ustawienie „hide”: cisi znikają, poza listą.
    var r3 = WidgetR3Context.twoMacs
    r3.layout = NotchLayout(quiet: .hide)
    #expect(place("d", q, r3: r3) == .notListed)
    // Filtr silnika: sesja Codexa przy „Claude Code only” poza listą.
    var codex = q
    codex.agents[0].provider = "codex"
    r3.layout = NotchLayout(agents: .claude)
    #expect(!drawn(codex, r3: r3).contains("a") && place("a", codex, r3: r3) == .notListed)
  }

  @Test func hideToHiddenNawetGdyMiejscaStarcza() {
    var r3 = WidgetR3Context.twoMacs
    r3.hiddenAgents = ["b"]
    let s = snapshot([("a", "idle"), ("b", "working"), ("c", "idle")])
    #expect(!drawn(s, r3: r3).contains("b"))
    #expect(place("b", s, r3: r3) == .hidden)
    #expect(place("a", s, r3: r3) == .onList)
  }

  @Test func terminalAppICiszaPodOthers() {
    var term = WidgetAgent(id: "c:\(sid("t"))", name: "Sam", group: "working", lastActive: now - 1_000, inPlugin: false)
    term.sessionId = sid("t")
    var quiet = WidgetAgent(id: "p:9:1", name: "Old", group: "idle", lastActive: now - 18_000_000, inPlugin: true)
    quiet.sessionId = sid("q")
    // Bez kart: Terminal.app pracuje, więc stoi na liście (prototyp B), cichy wiersz wtyczki zszedł do „Others”.
    let s = snapshot([("a", "idle")], cards: false, others: [term, quiet])
    #expect(WidgetSessionPlaces.place(of: sid("t"), model: WidgetModel(snapshot: s), interaction: WidgetInteraction(),
                                      follow: nil, r3: .twoMacs) == .onList)
    #expect(WidgetSessionPlaces.place(of: sid("q"), model: WidgetModel(snapshot: s), interaction: WidgetInteraction(),
                                      follow: nil, r3: .twoMacs) == .quiet)
    // Tryb kart: powód ten sam (cisza), tryb kart nikogo nie spycha.
    let k = snapshot([("a", "idle"), ("b", "idle")], others: [quiet])
    #expect(WidgetSessionPlaces.place(of: sid("q"), model: WidgetModel(snapshot: k), interaction: WidgetInteraction(),
                                      follow: nil, r3: .twoMacs) == .quiet)
    // Przebieg w tle: pod „Others”, nie karta.
    var bg = term
    bg.client = "background"
    let t = snapshot([("a", "idle")], cards: false, others: [bg])
    #expect(WidgetSessionPlaces.place(of: sid("t"), model: WidgetModel(snapshot: t), interaction: WidgetInteraction(),
                                      follow: nil, r3: .twoMacs) == .notACard)
    // Rozmowa w tle, którą da się otworzyć (K0-135): na liście, a po „Quiet after” cicha jak każda inna.
    bg.attachable = true
    func bgPlace(_ after: NotchLayout.QuietAfter) -> WidgetSessionPlace {
      var r3 = WidgetR3Context.twoMacs
      r3.layout = NotchLayout(quietAfter: after)
      return WidgetSessionPlaces.place(of: sid("t"), model: WidgetModel(snapshot: snapshot([("a", "idle")], cards: false, others: [bg])),
                                       interaction: WidgetInteraction(), follow: nil, r3: r3)
    }
    #expect(bgPlace(.hour1) == .onList)
    bg.group = "done"
    bg.lastActive = now - 2 * 3_600_000
    #expect(bgPlace(.hour1) == .quiet && bgPlace(.hours4) == .onList && bgPlace(.never) == .onList)
  }

  @Test func zamrozonaListaFiltrZamknieteINieznane() {
    // Rozwinięta lista trzyma swoje wiersze: nowa sesja dochodzi na jej dół (prototyp B), więc jest na liście.
    var i = WidgetInteraction()
    i.freeze.hold(WidgetLines.body(model: WidgetModel(snapshot: snapshot([("a", "idle"), ("b", "idle")])), interaction: i,
                                   link: .up, follow: nil, r3: .twoMacs, keepOpen: false))
    let s = snapshot([("a", "idle"), ("b", "idle"), ("c", "working")])
    #expect(drawn(s, i) == ["a", "b", "c"] && place("c", s, i) == .onList)
    #expect(place("c", s) == .onList)
    // Filtr jednego projektu.
    var f = snapshot([("a", "idle"), ("b", "idle")])
    f.filter = WidgetFilterState(projectId: "P1", label: "Acme", visible: ["a"])
    var r3 = WidgetR3Context.twoMacs
    r3.filterProject = "P1"
    #expect(place("b", f, r3: r3) == .otherProject)
    #expect(place("a", f, r3: r3) == .onList)
    // Zamknięta gestem: usługa już jej nie podaje.
    var gone = snapshot([("a", "idle")])
    gone.agents.append(agent("z", "done", card: nil))
    #expect(place("z", gone, closed: [sid("z")]) == .closedByPerson)
    #expect(place("z", gone) == .notListed)
    var d = WidgetInteraction()
    d.dismissed = ["a"]
    #expect(place("a", snapshot([("a", "done"), ("b", "idle")]), d) == .closedByPerson)
    #expect(place("nobody", gone) == .notListed)
  }

  @Test func wartosciBezNazwIZListyOperacji() {
    let spec = AgentOperations.spec(.sessionPlace)
    #expect(Set(spec.values) == Set(WidgetSessionPlace.allCases.map(\.rawValue)))
    #expect(spec.label == WidgetSessionPlace.label)
    for p in WidgetSessionPlace.allCases { #expect(p.rawValue.range(of: "^[a-z/-]+$", options: .regularExpression) != nil) }
  }

  // MARK: tryb kart: śledzona grupa niczego już nie wybiera

  @Test func agentWSledzonejGrupieNieSchodziPodOthersPrzedNiesledzonymi() {
    let tab = WidgetFollowState(items: [WidgetFollowItem(key: "tab:T1", kind: .group, id: "tab:T1", name: "Deck", at: 1,
                                                         agents: ["e", "f"])])
    let via = ["e": "tab:T1", "f": "tab:T1"]
    let s = snapshot(seven, follow: tab, via: via)
    // Bez limitu wierszy wszyscy niecisi stoją na liście, w kolejności usługi przy remisie ostatniego ruchu.
    #expect(drawn(s) == ["a", "b", "c", "d", "e", "f", "g"], "\(drawn(s))")
    for id in ["c", "d", "e", "f"] { #expect(place(id, s) == .onList, "\(id)") }
    #expect(drawn(snapshot(seven, cards: false, follow: tab, via: via)) == drawn(snapshot(seven, cards: false, follow: tab)))
  }

  // MARK: ramka

  @Test func ramkaNiesiePelnaSesjeTylkoWFromSid() throws {
    let base: [String: Any] = ["id": "r", "changes": [["key": "session.pinned", "value": "on", "sid": "S-OTHER-0000"]],
                               "ask": false, "origin": "local", "sid": "S-OTHER-0000"]
    var a = base
    a["from"] = ["sid8": "s-a-0000", "agent": "claude", "folder": "x", "sid": sid("a")]
    let r = try AppOpsWire.parseDo(args: a).get()
    #expect(r.from.session == sid("a") && r.changes == [AppOpsChange(key: .sessionPinned, value: "on")])
    // Ramka usługi sprzed `session.*` (bez `sid`): przechodzi, sesji nie ma.
    a["from"] = ["sid8": "s-a-0000", "agent": "claude", "folder": "x"]
    #expect(try AppOpsWire.parseDo(args: a).get().from.session == nil)
    // Zły kształt sesji i człowiek w Terminalu: brak sesji.
    a["from"] = ["sid8": "", "agent": "claude", "folder": "", "sid": "../x"]
    #expect(try AppOpsWire.parseDo(args: a).get().from.session == nil)
    a["from"] = ["sid8": "", "agent": "terminal", "folder": "", "sid": sid("a")]
    #expect(try AppOpsWire.parseDo(args: a).get().from.session == nil)
    // Odczyt: `from` tylko w ramce z kluczami sesji; ramka bez `from` jak dotąd.
    #expect(AppOpsWire.readCaller(args: ["keys": ["notch.sound"]]) == nil)
    #expect(AppOpsWire.readCaller(args: ["keys": ["session.place"],
                                        "from": ["sid8": "s", "agent": "codex", "folder": "", "sid": sid("b")]])?.session == sid("b"))
    #expect(try AppOpsWire.parseRead(args: ["keys": ["notch.sound", "session.place"]]).get() == [.notchSound, .sessionPlace])
  }

  @Test func ukrycieSesjiZdejmujeTylkoTeSesje() {
    let store = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    let s = snapshot([("a", "idle"), ("b", "idle")])
    var g = s
    g.groups = WidgetGroupsState(source: .agents, setting: .agents, items: [
      WidgetGroup(id: "tab:T1", kind: .tab, name: "Deck", order: 0, state: .idle, open: 2, agents: ["a", "b"])])
    #expect(store.hide(group: "tab:T1", in: g, nowMs: 0))
    #expect(store.isHidden(session: sid("a")) && store.isHidden(session: sid("b")))
    #expect(store.show(session: sid("a")))
    #expect(!store.isHidden(session: sid("a")) && store.isHidden(session: sid("b")), "druga sesja zbioru zostaje ukryta")
    #expect(!store.show(session: sid("a")))
    #expect(store.showAll() && store.value.isEmpty)
  }
}
