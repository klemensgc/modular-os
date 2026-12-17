// Nazwy agentów przy wcięciu (2.14.1, WP-NOTCH-DOPASOWANIE §15): pytanie 6 „How are agents
// named?” (Project · task / Task only / Project only) zapisane w tych samych częściach wiersza co dawniej (stary JSON
// czyta się bez straty), podświetlenie pytanie ↔ nazwa i podgląd na próbę w trybie dopasowania; własna nazwa sesji
// (ołówek): czyszczenie tekstu, zapis po sesji, nazwa w wierszu, Follow, kropce i menu sygnetu, nazwa od usługi
// zostaje do dopasowań (karta Multiplayera), porządek po 30 dniach, pole nazwy (Enter/klik obok zapisuje, Esc anuluje,
// pusta = automatyczna), klawiatura tylko na czas pisania, dziennik bez treści nazw. Bez okien, bez usługi.
import Foundation
import Testing
@testable import MOCore

private final class Defaults {
  let name = "test.notch.naming.\(UUID().uuidString)"
  let d: UserDefaults
  init() { d = UserDefaults(suiteName: name)! }
  deinit { d.removePersistentDomain(forName: name) }
}

/// Katalog tymczasowy w /private/tmp (sprzątany po teście).
private final class TempDir {
  let path = "/private/tmp/mo-nazwy-\(UUID().uuidString)"
  deinit { try? FileManager.default.removeItem(atPath: path) }
  var file: String { WidgetSessionNamesStore.path(inDockDir: path) }
}

private let day: Double = 24 * 3_600_000
private let t0: Double = 1_765_872_000_000

private func agent(_ id: String, name: String = "Fix the login form", sid: String? = nil, project: String? = "modularos",
                   group: String = "working") -> WidgetAgent {
  var a = WidgetAgent(id: id, name: name, group: group, lastActive: t0, inPlugin: false)
  a.sessionId = sid
  if let project { a.project = WidgetProjectRef(id: "p:" + project, label: project) }
  return a
}

private func face(_ a: WidgetAgent, _ row: NotchLayout.Row = .default) -> WidgetRowFace {
  WidgetRowFace.make(a, row: WidgetList.row(a, pin: WidgetPin(), now: t0, send: nil, other: false), status: "",
                     now: t0, parts: row)
}

@Suite("Nazwy agentów przy wcięciu (2.14.1)")
struct NazwyAgentowTests {
  // MARK: pytanie 6

  @Test func pytanieSzesteINazwaWZapisie() {
    #expect(CustomizeQuestion.name.rawValue == 6 && CustomizeQuestion.name.title == "How are agents named?")
    #expect(CustomizeQuestion.name.answer(.default) == "Project · task", "domyślnie jak dotąd")
    var l = NotchLayout.default
    l = CustomizeQuestion.name.choosing("task", in: l)
    #expect(l.naming == .task && !l.row.project && l.row.task)
    l = CustomizeQuestion.name.choosing("project", in: l)
    #expect(l.naming == .project && l.row.project && !l.row.task)
    #expect(CustomizeQuestion.name.choosing("nonsense", in: l) == l, "nieznana wartość = bez zmian")
    l = CustomizeQuestion.name.choosing("projectTask", in: l)
    #expect(l == .default)
    // Podpowiedź za wyborem i za próbą.
    #expect(CustomizeNotch.hint(.name, .default) == "The project first, then what the agent works on.")
    #expect(CustomizeNotch.hint(.name, .default, trial: "task") == "Just what the agent works on. Longer names fit.")
    #expect(CustomizeNotchCopy.renameTip == "Hover a row and click ✎ to rename it.")
    // Pytanie 5 nie ma już Project/Task: przełączniki nazwy nie zmieniają podpowiedzi pytania 5.
    #expect(CustomizeNotch.hint(.row, NotchLayout(row: NotchLayout.Row(task: false)))
              == "Status is off: the dot already says it, so nothing gets cut.")
  }

  @Test func migracjaStaregoZapisuBezStraty() {
    // Zapis sprzed 2.14.1 (przełączniki Project/Task w pytaniu 5) czyta się jako odpowiedź pytania 6.
    #expect(NotchLayout.decode("{\"v\":1,\"row\":{\"project\":false}}").naming == .task)
    #expect(NotchLayout.decode("{\"v\":1,\"row\":{\"task\":false,\"status\":true}}").naming == .project)
    #expect(NotchLayout.decode("{\"v\":1,\"agents\":\"codex\"}").naming == .projectTask)
    // Oba wyłączone (ręczna edycja): jak dotąd wiersz pokazuje sam projekt (`Row.normalized`).
    #expect(NotchLayout.decode("{\"row\":{\"project\":false,\"task\":false}}").naming == .project)
    // Kształt zapisu bez nowego pola (wersja 1, starsza aplikacja czyta to samo).
    var l = NotchLayout.default
    l.naming = .task
    #expect(NotchLayout.version == 1 && !l.json.contains("naming") && l.json.contains("\"project\":false"))
    #expect(NotchLayout.decode(l.json) == l)
    // Przez magazyn: przeżywa nowy magazyn, „Reset” wraca do „Project · task”.
    let fx = Defaults()
    let st = NotchLayoutStore(storage: fx.d)
    st.set(CustomizeQuestion.name.choosing("project", in: st.value))
    #expect(NotchLayoutStore(storage: fx.d).value.naming == .project)
    st.reset()
    #expect(st.value.naming == .projectTask)
  }

  @Test func podswietlenieIPodgladNaProbe() {
    var w = CustomizeState(mode: .full)
    let l = NotchLayout.default
    // Od strony pytań: „Task only” na próbę, pierścień wokół nazwy, podpowiedź za próbą.
    w.hover(CustomizeLink(.name, part: "task"))
    #expect(w.preview(l).naming == .task && w.previewing && w.mark(l) == .name)
    #expect(w.hint(.name, l) == "Just what the agent works on. Longer names fit.")
    #expect(w.on(.name, l) && w.lit(.name, part: "task", l))
    // Od strony wcięcia: nazwa wskazuje pytanie 6, ale wiersze nie skaczą pod kursorem.
    w.hover(CustomizeMark.name.link)
    #expect(w.on(.name, l) && w.preview(l) == l && !w.previewing)
    // Całe pytanie: pierścień bez próby.
    w.hover(CustomizeLink(.name))
    #expect(w.mark(l) == .name && w.preview(l) == l)
  }

  @Test func sesjePrzykladoweIdaZaOdpowiedzia() {
    let both = CustomizeNotchDemo.body(.default).lines.compactMap(\.face)
    #expect(!both.isEmpty && both.allSatisfy { $0.project != nil && $0.task != nil && $0.separator })
    let task = CustomizeNotchDemo.body(NotchLayout.default.with { $0.naming = .task }).lines.compactMap(\.face)
    #expect(task.allSatisfy { $0.project == nil && $0.task != nil && $0.taskLeads })
    let proj = CustomizeNotchDemo.body(NotchLayout.default.with { $0.naming = .project }).lines.compactMap(\.face)
    #expect(proj.allSatisfy { $0.project != nil && $0.task == nil })
    // Sesje przykładowe nie mają własnych nazw (nic z prawdziwych sesji).
    #expect(CustomizeNotchDemo.snapshot().agents.allSatisfy { !$0.isRenamed })
  }

  // MARK: własna nazwa sesji

  @Test func czyszczenieNazwy() {
    #expect(WidgetSessionName.clean("  Login   form \n fix ") == "Login form fix")
    #expect(WidgetSessionName.clean("a\u{0}b\u{7}c\u{1B}[31m") == "abc[31m", "znaki sterujące odpadają")
    #expect(WidgetSessionName.clean("\u{202E}evil\u{200F}") == "evil", "zmiana kierunku pisma odpada")
    #expect(WidgetSessionName.clean("   \n\t ") == nil && WidgetSessionName.clean("") == nil, "pusta = automatyczna")
    let long = String(repeating: "x", count: 80)
    #expect(WidgetSessionName.clean(long)?.count == WidgetSessionName.max && WidgetSessionName.max == 60)
    #expect(WidgetSessionName.clean("Zażółć gęślą jaźń 🦉") == "Zażółć gęślą jaźń 🦉")
  }

  @Test func zapisPoSesjiINazwaWMigawce() {
    let st = WidgetSessionNamesStore(path: nil, nowMs: t0)
    var snap = AgentsSnapshot(now: t0, agents: [agent("c:1", sid: "S1"), agent("c:2", name: "Other", sid: "S2")])
    snap.follow = WidgetFollowState(items: [WidgetFollowItem(key: "agent:S1", kind: .agent, id: "c:1", name: "Fix the login form")])
    snap.groups = WidgetGroupsState(source: .agents, items: [WidgetGroup(id: "g1", kind: .agent, name: "Fix the login form", agents: ["c:1"])])
    #expect(st.set(rowId: "c:1", in: snap, name: "  Login\tbug ", nowMs: t0))
    #expect(st.value.entries["s:S1"]?.name == "Login bug", "klucz = sesja, nie wiersz")
    #expect(!st.set(rowId: "c:9", in: snap, name: "x", nowMs: t0), "brak wiersza")
    let named = snap.withNames(st.value)
    let a = named.agents[0]
    #expect(a.name == "Login bug" && a.autoName == "Fix the login form" && a.isRenamed)
    #expect(!named.agents[1].isRenamed && named.agents[1].name == "Other")
    #expect(named.follow?.items.first?.name == "Login bug" && named.groups?.items.first?.name == "Login bug")
    // Drugie nałożenie nie gubi nazwy automatycznej.
    #expect(named.withNames(st.value).agents[0].autoName == "Fix the login form")
    // Nazwa równa automatycznej i pusta = powrót do automatycznej.
    #expect(st.set(rowId: "c:1", in: snap, name: "", nowMs: t0) && st.value.isEmpty)
    #expect(!st.set(rowId: "c:1", in: snap, name: "Fix the login form", nowMs: t0) && st.value.isEmpty)
    #expect(snap.withNames(st.value) == snap)
  }

  @Test func etykietaSkroconaDoSamegoZadaniaZostajeNazwa() {
    // Pole startuje od „projekt · zadanie”; człowiek zostawia samo zadanie (równe nazwie automatycznej) i Enter.
    let st = WidgetSessionNamesStore(path: nil, nowMs: t0)
    let snap = AgentsSnapshot(now: t0, agents: [agent("c:1", sid: "S1")])
    var f = WidgetRenameField()
    f.begin(rowId: "c:1", current: "modularos · Fix the login form")
    f.type("Fix the login form", rowId: "c:1")
    let c = f.commit()
    #expect(c?.edited == true && c?.shown == "modularos · Fix the login form")
    #expect(st.set(rowId: "c:1", in: snap, name: c?.name, shown: c?.shown, nowMs: t0))
    #expect(st.value.entries["s:S1"]?.name == "Fix the login form")
    let a = snap.withNames(st.value).agents[0]
    let fa = face(a)
    #expect(fa.project == nil && fa.task == "Fix the login form", "wiersz pokazuje samo zadanie, bez projektu")
    // Pole startujące od samej nazwy automatycznej (pytanie 6: samo zadanie) dalej nic nie zamraża.
    let st2 = WidgetSessionNamesStore(path: nil, nowMs: t0)
    #expect(!st2.set(rowId: "c:1", in: snap, name: "Fix the login form", shown: "Fix the login form", nowMs: t0))
    #expect(st2.value.isEmpty)
    // Pusta nazwa nadal wraca do automatycznej, niezależnie od etykiety.
    #expect(st.set(rowId: "c:1", in: snap, name: nil, shown: "Fix the login form", nowMs: t0) && st.value.isEmpty)
  }

  @Test func wlasnaNazwaZastepujeCalaEtykiete() {
    let st = WidgetSessionNamesStore(path: nil, nowMs: t0)
    let snap = AgentsSnapshot(now: t0, agents: [agent("c:1", sid: "S1")])
    #expect(face(snap.agents[0]).project == "modularos" && face(snap.agents[0]).task == "Fix the login form")
    st.set(rowId: "c:1", in: snap, name: "Login bug", nowMs: t0)
    let a = snap.withNames(st.value).agents[0]
    // Każda odpowiedź pytania 6: sama własna nazwa, półgruba (pierwsza część), bez projektu.
    for n in NotchLayout.Naming.allCases {
      let l = NotchLayout.default.with { $0.naming = n }
      let f = face(a, l.row)
      #expect(f.project == nil && f.task == "Login bug" && f.taskLeads && !f.separator, "\(n)")
    }
    // Wiersz listy i karta (nazwa linii) też bez etykiety miejsca.
    #expect(WidgetList.row(a, pin: WidgetPin(), now: t0, send: nil, other: false).name == "Login bug")
    // Dwie sesje w tym samym miejscu: własna nazwa nie dostaje „projekt · tytuł”.
    let b = agent("c:2", name: "Second", sid: "S2")
    let names = WidgetList.distinctNames([a, b, agent("c:3", name: "Third", sid: "S3")])
    #expect(names["c:1"] == nil && names["c:2"] != nil)
  }

  @Test func menuSygnetuIKartaMultiplayera() {
    let st = WidgetSessionNamesStore(path: nil, nowMs: t0)
    var snap = AgentsSnapshot(now: t0, agents: [agent("c:1", sid: "S1", group: "needs")])
    snap.mine = WidgetMine(visible: ["c:1"], others: [])
    st.set(rowId: "c:1", in: snap, name: "Login bug", nowMs: t0)
    let named = snap.withNames(st.value)
    #expect(MenuAgents.from(named).waiting.map(\.name) == ["Login bug"])
    // Karta prośby z Multiplayera niesie nazwę od usługi: dopasowanie idzie po nazwie automatycznej.
    #expect(RightRequest.doing("Fix the login form", agents: named.agents) != nil)
    #expect(RightRequest.doing("Login bug", agents: named.agents) == nil)
  }

  @Test func kluczWierszaPrzechodziNaSesjeIPorzadek() {
    let dir = TempDir()
    let st = WidgetSessionNamesStore(path: dir.file, nowMs: t0)
    let early = AgentsSnapshot(now: t0, agents: [agent("t:7", sid: nil)])
    st.set(rowId: "t:7", in: early, name: "Terminal job", nowMs: t0)
    #expect(st.value.entries["r:t:7"]?.name == "Terminal job")
    // Sesja się pojawiła: nazwa idzie za sesją.
    let later = AgentsSnapshot(now: t0, agents: [agent("t:7", sid: "S7")])
    st.observe(later, nowMs: t0 + 1000)
    #expect(st.value.entries["r:t:7"] == nil && st.value.entries["s:S7"]?.name == "Terminal job")
    // Obecna sesja odświeża ostatnie zobaczenie (najwyżej raz na dobę), nieobecna znika po 30 dniach.
    st.observe(later, nowMs: t0 + 2 * day)
    #expect(st.value.entries["s:S7"]?.seen == t0 + 2 * day)
    let gone = AgentsSnapshot(now: t0, agents: [])
    #expect(!st.observe(gone, nowMs: t0 + 20 * day))
    #expect(st.value.entries["s:S7"] != nil, "20 dni bez sesji: zostaje")
    #expect(st.observe(gone, nowMs: t0 + 33 * day))
    #expect(st.value.isEmpty, "ponad 30 dni bez sesji: znika")
  }

  @Test func plikLokalny0600IPorzadekPrzyStarcie() throws {
    let dir = TempDir()
    let st = WidgetSessionNamesStore(path: dir.file, nowMs: t0)
    let snap = AgentsSnapshot(now: t0, agents: [agent("c:1", sid: "S1")])
    st.set(rowId: "c:1", in: snap, name: "Login bug", nowMs: t0)
    let attrs = try FileManager.default.attributesOfItem(atPath: dir.file)
    #expect((attrs[.posixPermissions] as? Int) == 0o600)
    #expect(WidgetSessionNamesStore(path: dir.file, nowMs: t0 + day).value == st.value, "przeżywa restart")
    // Start po 31 dniach: stary wpis znika od razu; wpis z ręki przechodzi przez te same reguły co pole.
    #expect(WidgetSessionNamesStore(path: dir.file, nowMs: t0 + 31 * day).value.isEmpty)
    let raw = "{\"entries\":{\"s:X\":{\"name\":\"a\\u0007b\",\"seen\":\(t0)},\"s:Y\":{\"name\":\"  \",\"seen\":\(t0)}}}"
    try raw.write(toFile: dir.file, atomically: true, encoding: .utf8)
    let back = WidgetSessionNamesStore(path: dir.file, nowMs: t0)
    #expect(back.value.entries.mapValues(\.name) == ["s:X": "ab"])
    // Zły plik = brak nazw, bez wyjątku.
    try "not json".write(toFile: dir.file, atomically: true, encoding: .utf8)
    #expect(WidgetSessionNamesStore(path: dir.file, nowMs: t0).value.isEmpty)
  }

  @Test func obserwatorBudziSieTylkoPrzyZmianieNazw() {
    let st = WidgetSessionNamesStore(path: nil, nowMs: t0)
    var calls = 0
    st.observe { calls += 1 }
    let snap = AgentsSnapshot(now: t0, agents: [agent("c:1", sid: "S1")])
    st.set(rowId: "c:1", in: snap, name: "A", nowMs: t0)
    st.set(rowId: "c:1", in: snap, name: "A", nowMs: t0)
    st.observe(snap, nowMs: t0 + 2 * day)   // samo ostatnie zobaczenie
    #expect(calls == 1)
  }

  // MARK: pole nazwy i klawiatura

  @Test func polePisaniaEnterKlikObokEsc() {
    var f = WidgetRenameField()
    let first = f.begin(rowId: "c:1", current: "modularos · Fix")
    #expect(first == nil)
    #expect(f.isEditing("c:1") && f.text == "modularos · Fix", "bieżąca nazwa w polu")
    f.type("  Login\u{7} bug  ", rowId: "c:1")
    f.type("ignored", rowId: "c:2")
    let c = f.commit()
    #expect(c?.rowId == "c:1" && c?.name == "Login bug" && c?.edited == true && f.editing == nil)
    // Zapis bez zmiany tekstu (też tylko spacje dookoła): nic do zapisania.
    f.begin(rowId: "c:1", current: "modularos · Fix")
    let same = f.commit()
    #expect(same?.rowId == "c:1" && same?.edited == false && f.editing == nil)
    f.begin(rowId: "c:1", current: "modularos · Fix")
    f.type(" modularos · Fix ", rowId: "c:1")
    let spaced = f.commit()
    #expect(spaced?.edited == false)
    // Pusta = automatyczna.
    f.begin(rowId: "c:1", current: "x")
    f.type("   ", rowId: "c:1")
    let empty = f.commit()
    #expect(empty != nil && empty?.name == nil && empty?.edited == true)
    // Esc: bez zapisu.
    f.begin(rowId: "c:1", current: "x")
    f.type("Nope", rowId: "c:1")
    let cancelled = f.cancel()
    let after = f.commit()
    #expect(cancelled == "c:1" && after == nil)
    // Do 60 znaków już w polu.
    f.begin(rowId: "c:1", current: String(repeating: "y", count: 90))
    #expect(f.text.count == 60)
    f.type(String(repeating: "z", count: 90), rowId: "c:1")
    #expect(f.text.count == 60)
    // Inny ołówek kończy poprzednie pisanie.
    let ended = f.begin(rowId: "c:2", current: "b")
    #expect(ended == "c:1")
    // Klik obok w trakcie pisania zapisuje; klik w pole i klik, który dopiero otworzył pole, nie.
    f.pointerDown(inText: true)
    let inField = f.pointerUpEnds()
    #expect(!inField)
    f.pointerDown(inText: false)
    let beside = f.pointerUpEnds()
    #expect(beside)
    _ = f.cancel()
    f.pointerDown(inText: false)
    f.begin(rowId: "c:3", current: "c")
    let opening = f.pointerUpEnds()
    #expect(!opening, "klik ołówka otwiera pole, nie zamyka go")
  }

  @Test func klawiaturaTylkoNaCzasPisania() {
    #expect(!WidgetKeyboardNeed.accepts(plusCompose: false, answerFieldEditing: false, renaming: false))
    #expect(WidgetKeyboardNeed.accepts(plusCompose: false, answerFieldEditing: false, renaming: true))
    #expect(!WidgetKeyboardNeed.accepts(plusCompose: false, answerFieldEditing: false), "stara sygnatura bez zmian")
    #expect(WidgetKeyboardNeed.accepts(plusCompose: true, answerFieldEditing: false))
    // Enter w polu nazwy zapisuje (świadome odstępstwo), w polu karty dalej nic nie wysyła.
    #expect(!WidgetKeyboardNeed.swallowsReturn(answerFieldEditing: false, renaming: true))
    #expect(WidgetKeyboardNeed.swallowsReturn(answerFieldEditing: true, renaming: false))
  }

  @Test func polePokazujeSieTylkoWWierszuPisania() {
    var i = WidgetInteraction()
    i.rename.begin(rowId: "c:1", current: "Fix")
    i.rename.type("Login", rowId: "c:1")
    let s = AgentsSnapshot(now: t0, agents: [agent("c:1", sid: "S1"), agent("c:2", name: "B", sid: "S2")])
      .with { $0.mine = WidgetMine(visible: ["c:1", "c:2"], others: []) }
    let b = renameBody(s, i)
    #expect(b["c:1"] == "Login" && b["c:2"] == nil)
  }

  @Test func dziennikBezTresciNazw() {
    let ownName = "Secret-name-7f3a"
    #expect(WidgetSessionNames.logClass(ownName) == "named" && WidgetSessionNames.logClass(nil) == "cleared")
    #expect(!WidgetSessionNames.logClass(ownName).contains(ownName))
  }
}

/// `rename` wierszy listy (stan widoku liczony poza ramką testu: stos wątku testu jest mały).
private func renameBody(_ s: AgentsSnapshot, _ i: WidgetInteraction) -> [String: String] {
  let m = WidgetModel(snapshot: s)
  let v = WidgetViewState.make(model: m, reason: .hover, flow: AlarmFlow(), link: .up, interaction: i, r3: WidgetR3Context())
  var out: [String: String] = [:]
  for l in (v.body?.lines?.lines ?? []) + (v.body?.lines?.drawer ?? []) { if let r = l.rename { out[l.id] = r } }
  return out
}

private extension NotchLayout {
  func with(_ f: (inout NotchLayout) -> Void) -> NotchLayout {
    var x = self
    f(&x)
    return x
  }
}

private extension AgentsSnapshot {
  func with(_ f: (inout AgentsSnapshot) -> Void) -> AgentsSnapshot {
    var x = self
    f(&x)
    return x
  }
}
