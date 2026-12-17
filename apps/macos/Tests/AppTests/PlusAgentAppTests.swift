// „+” przy kropkach wcięcia (WP-SUPERAGENT-CC §21, 2.11.0), trasa w prawdziwym `WidgetController`
// i `PlusAgentDriver`. Usługa podmieniona na nagrywający transport (nic nie wychodzi z procesu), geometria ekranu bez
// panelu i okna, wybór folderu podmieniony, menu przechwycone zamiast pętli menu systemu.
//   · „+” stoi na zewnętrznym końcu strony kropek, nie przesuwa kropek; w spoczynku niewidoczny i nie przyjmuje
//     kliknięć, po rozwinięciu widoczny w tym samym miejscu; prawy klik w „+” nie ma menu (ani „Hide”);
//   · klik w „+” otwiera pole z celem „Superagent” (pierwsza pozycja menu, domyślna przy każdym otwarciu), bez pola
//     wyboru i bez narzędzia; „Send” i Enter piszą do sesji dnia (`{from:"plus", text}`), nigdy `POST /api/spawn`;
//   · cel = folder: „Start” (tylko kliknięcie, przycisk nie bierze fokusu i nie ma skrótu) uruchamia od razu dosłowny
//     tekst z `from:"plus"` i bez `permissionMode`, raz przy podwójnym kliknięciu; Enter i spacja nic nie robią;
//   · odmowa Superagenta i błąd startu jednym zdaniem; pusta lista folderów ma „Choose folder…”.
import AppKit
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite("Wcięcie · „+” Superagent albo nowy agent")
struct PlusAgentAppTests {
  private static let now: Double = 50_000_000
  private static let screen = NotchScreenInfo(
    displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))

  /// Transport usługi: zapisuje żądania; odpowiedź z `reply` (nil = żądanie wisi, `release` odpowiada później).
  private final class Service: DaemonPoster, @unchecked Sendable {
    var calls: [(path: String, body: [String: Any])] = []
    var reply: (String, [String: Any]) -> LocalHTTPResult? = { _, _ in nil }
    var held: [@Sendable (LocalHTTPResult) -> Void] = []
    func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
      let b = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
      calls.append((path, b))
      if let r = reply(path, b) { completion(r) } else { held.append(completion) }
    }
    var spawns: [[String: Any]] { calls.filter { $0.path == "/api/spawn" }.map(\.body) }
    var asks: [[String: Any]] { calls.filter { $0.path == "/api/superagent/session" && $0.body["from"] as? String == "plus" }.map(\.body) }
  }

  /// Odpowiedź trasy sesji dnia na wiadomość z „+” (jak sowa, bez `plusId`).
  private static let sent = json(200, #"{"ok":true,"result":"sent","viaFile":false,"sid":"s","day":"2026-12-16"}"#)
  private static let spawned = json(200, #"{"ok":true,"spawnId":"s_1","provider":"claude","target":"obsidian","id":"p:9","project":{"id":"p_89abcdef","label":"notes"}}"#)

  private static func json(_ status: Int, _ s: String) -> LocalHTTPResult { .response(status: status, body: Data(s.utf8)) }

  private func controller(projects: Bool = true) throws -> (WidgetController, Service, NotchGeometry) {
    let c = WidgetController()
    c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    c.commands = WidgetCommandClient { _, _, done in done(200, Data("{\"ok\":true}".utf8)) }
    let svc = Service()
    c.plus.poster = { svc }
    c.plus.deliver = { $0() }
    c.plus.codexOn = { false }
    c.plus.pickFolder = { _ in Issue.record("systemowy wybór folderu bez prośby") }
    c.linkChanged(.up)
    let g = try #require(NotchGeometry(screen: Self.screen))
    c.useGeometryForTests(g)
    c.received(snapshot(projects: projects))
    return (c, svc, g)
  }

  /// Pozycja menu celu o napisie `title` (ta sama, którą klika człowiek).
  private func pick(_ c: WidgetController, _ title: String) throws {
    let item = try #require(c.plusMenu(folders: true).items.first { $0.title == title })
    try #require(item.target as? WidgetMenuTarget).fire()
  }

  /// Pozycja menu celu dla projektu `id` (napis z listy pola: ścieżka z „~” albo nazwa projektu).
  private func pick(_ c: WidgetController, id: String) throws {
    let label = try #require(c.plus.state.folders.first { $0.id == id }?.label)
    try pick(c, label)
  }

  /// Main pracuje w ~/site (najświeższy), Notes bezczynny w ~/notes, Release czeka; kropki = agenci; Pinned przypięty.
  private func snapshot(projects: Bool, spawn: Bool = true) -> AgentsSnapshot {
    func agent(_ id: String, _ name: String, _ group: String, last: Double, project: String) -> WidgetAgent {
      var a = WidgetAgent(id: id, name: name, group: group, detailKind: "doing", detailText: "Working",
                          lastActive: Self.now - last, inPlugin: true)
      a.sessionId = "S-\(id)"
      a.groupId = "agent:\(id)"
      a.project = WidgetProjectRef(id: project, label: project == "p_0123abcd" ? "site" : "notes")
      return a
    }
    let main = agent("p:1", "Main", "working", last: 1_000, project: "p_0123abcd")
    let notes = agent("p:2", "Notes", "idle", last: 90_000, project: "p_89abcdef")
    var pinned = agent("p:3", "Pinned", "working", last: 500_000, project: "p_89abcdef")
    pinned.followed = true
    var s = AgentsSnapshot(now: Self.now, agents: [main, notes, pinned])
    s.mine = WidgetMine(visible: ["p:1", "p:2", "p:3"], others: [])
    s.mine?.unseenKnown = true
    s.glauka = false
    s.spawnAvailable = spawn
    s.spawnProviders = ["claude"]
    s.spawnOpensTerminal = false
    s.groups = WidgetGroupsState(source: .agents, setting: .agents, items: [
      WidgetGroup(id: "agent:p:1", kind: .agent, name: "Main", order: 0, state: .working, open: 1, agents: ["p:1"]),
      WidgetGroup(id: "agent:p:2", kind: .agent, name: "Notes", order: 1, state: .idle, open: 1, agents: ["p:2"]),
    ])
    s.follow = WidgetFollowState(items: [
      WidgetFollowItem(key: "agent:S-p:3", kind: .agent, id: "p:3", name: "Pinned", at: 1, state: .working, agents: ["p:3"]),
    ])
    s.projects = projects ? [
      WidgetProjectRow(id: "p_89abcdef", label: "notes", kind: "folder", cwd: "/Users/test/notes"),
      WidgetProjectRow(id: "p_0123abcd", label: "site", kind: "folder", cwd: "/Users/test/site"),
      WidgetProjectRow(id: "p_ffff0000", label: "readonly", kind: "folder", cwd: "/Users/test/ro", canSpawn: false),
    ] : []
    return s
  }

  private func plusPoint(_ c: WidgetController, _ g: NotchGeometry) -> CGPoint? {
    let v = c.viewState
    let a = g.wingAnchors(left: g.wingWidth(v.leftWing), right: g.wingWidth(v.rightWing))
    for (items, zone) in [(v.left, a.left), (v.right, a.right)] {
      let f = WidgetBandLayout.frames(items, in: zone, leading: false)
      if let i = items.firstIndex(of: .plus), i < f.count { return CGPoint(x: f[i].midX, y: f[i].midY) }
    }
    return nil
  }

  private func tabFrames(_ c: WidgetController, _ g: NotchGeometry) -> [CGRect] {
    let v = c.viewState
    let a = g.wingAnchors(left: g.wingWidth(v.leftWing), right: g.wingWidth(v.rightWing))
    var out: [CGRect] = []
    for (items, zone) in [(v.left, a.left), (v.right, a.right)] {
      let f = WidgetBandLayout.frames(items, in: zone, leading: false)
      for (i, it) in items.enumerated() where i < f.count { if case .tab = it { out.append(f[i]) } }
    }
    return out
  }

  private func rightClick(at p: CGPoint) -> NSEvent {
    NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: 0,
                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
  }

  /// Wszystkie ramki pasa poza „+” (kropki, przypięty, sowa): te same w spoczynku i po najechaniu.
  private func bandFrames(_ c: WidgetController, _ g: NotchGeometry) -> [CGRect] {
    let v = c.viewState
    let a = g.wingAnchors(left: g.wingWidth(v.leftWing), right: g.wingWidth(v.rightWing))
    var out: [CGRect] = []
    for (items, zone) in [(v.left, a.left), (v.right, a.right)] {
      let f = WidgetBandLayout.frames(items, in: zone, leading: false)
      for (i, it) in items.enumerated() where i < f.count && it != .plus { out.append(f[i]) }
    }
    return out
  }

  @Test func plusPrzyKropkachBezMenuIPoleZFolderemDomyslnym() throws {
    let (c, svc, g) = try controller()
    let withPlus = tabFrames(c, g)
    let p = try #require(plusPoint(c, g))
    // Spoczynek: miejsce „+” stoi, znak niewidoczny i nie przyjmuje kliknięć (prawy klik nie trafia w „+”).
    #expect(c.machine.presentation == .resting && !c.viewState.plusVisible)
    #expect(!c.plusAt(p))
    let restingBand = bandFrames(c, g)
    // Najechanie (ten sam stan rozwinięcia co przypięcie): „+” widoczny w tym samym miejscu, nic się nie przesuwa.
    c.toggleKeepOpen()
    #expect(c.machine.presentation == .expanded && c.viewState.plusVisible)
    #expect(plusPoint(c, g) == p && c.plusAt(p))
    #expect(bandFrames(c, g) == restingBand)
    c.toggleKeepOpen()
    #expect(c.machine.presentation == .resting && !c.viewState.plusVisible)
    // Ta sama migawka bez możliwości uruchamiania: „+” znika, kropki stoją w tych samych punktach.
    c.received(snapshot(projects: true, spawn: false))
    #expect(plusPoint(c, g) == nil)
    #expect(tabFrames(c, g) == withPlus)
    c.received(snapshot(projects: true))
    // Usługa nie odpowiada: bez „+”.
    c.linkChanged(.down(failures: 3))
    #expect(plusPoint(c, g) == nil)
    c.linkChanged(.up)
    c.received(snapshot(projects: true))
    #expect(plusPoint(c, g) == p)
    // Prawy klik w widoczny „+”: obsłużony bez żadnego menu.
    c.toggleKeepOpen()
    var menus: [NSMenu] = []
    c.presentMenu = { m, _ in menus.append(m) }
    #expect(c.gesture(rightClick(at: p), at: p))
    #expect(menus.isEmpty)
    // Klik w „+”: wcięcie rozwinięte z polem; cel domyślny „Superagent” (bez pola wyboru i bez narzędzia), foldery
    // tylko z canSpawn.
    c.makeActions().plus()
    #expect(c.plus.state.open && c.plus.state.phase == .compose)
    #expect(c.machine.presentation == .expanded)
    #expect(c.store.plus?.open == true)
    #expect(c.plus.state.toSuperagent && c.plus.state.primary == .send && c.plus.state.showsProvider)
    #expect(c.plus.state.folders.map(\.id) == ["p_89abcdef", "p_0123abcd"])
    #expect(!c.plus.state.codexAllowed)
    // Menu celu: pierwsza pozycja „Superagent” (zaznaczona), potem foldery i na końcu „Choose folder…”; menu narzędzia
    // bez Codexa ma samo Claude Code.
    let folderMenu = c.plusMenu(folders: true)
    #expect(folderMenu.items.map { $0.isSeparatorItem ? "—" : $0.title }
      == [WidgetPlusCopy.superagent, "—"] + c.plus.state.folders.map(\.label) + ["—", WidgetPlusCopy.chooseFolder])
    #expect(folderMenu.items.filter { $0.state == .on }.map(\.title) == [WidgetPlusCopy.superagent])
    // Menu silnika przy Superagencie (decyzja 5): Claude Code zaznaczony, Codex wyszarzony „Soon”, nawet bez Codexa.
    #expect(c.plusMenu(folders: false).items.map(\.title) == ["Claude Code", "Codex  Soon"])
    // Drugi klik w „+” zamyka bez żadnego żądania.
    c.makeActions().plus()
    #expect(!c.plus.state.open && c.store.plus == nil)
    // Zwinięcie wcięcia z kodu (skok do terminala) też zamyka pole bez żadnego żądania.
    c.makeActions().plus()
    c.makeActions().plusType("Write the changelog")
    c.collapse()
    #expect(!c.plus.state.open && c.machine.presentation == .resting)
    #expect(svc.calls.isEmpty)
  }

  /// Decyzja 5 (2.13.0): menu silnika przy Superagencie — „Claude Code” zaznaczony bez akcji, „Codex” wyszarzony
  /// z dopiskiem „Soon”; klik w Codex nic nie zmienia; przy folderze menu jak w 2.12.0. Pigułka „Claude Code” ma
  /// zarezerwowane miejsce, a wysokość pola liczy model przed rysowaniem (jeden rząd, gdy się mieści; inaczej dwa).
  @Test func superagentMenuSilnikowCodexSoon() throws {
    for codex in [false, true] {
      let (c, _, g) = try controller()
      c.plus.codexOn = { codex }
      var s = snapshot(projects: true)
      s.spawnProviders = codex ? ["claude", "codex"] : ["claude"]
      c.received(s)
      c.makeActions().plus()
      #expect(c.plus.state.toSuperagent && c.plus.state.showsProvider && c.plus.state.shownProvider == .claude)
      let menu = c.plusMenu(folders: false)
      #expect(menu.items.map(\.title) == ["Claude Code", "Codex  Soon"])
      #expect(menu.items.map(\.state) == [.on, .off])
      #expect(menu.items.map(\.isEnabled) == [true, false])
      #expect(menu.items[1].attributedTitle?.string == "Codex  Soon")
      // Wybór z menu (gdyby doszedł) nic nie zmienia: silnik Superagenta zostaje Claude Code.
      for item in menu.items { (item.target as? WidgetMenuTarget)?.fire() }
      #expect(c.plus.state.shownProvider == .claude && c.plus.state.toSuperagent)
      // Próg zależy od metryk kroju dostępnego na Macu. Sprawdzamy oba jego brzegi z pełnymi napisami
      // i logo, także dla najszerszego stanu przycisków w trakcie wysyłki.
      let p = c.plus.state
      let tool = PlusAgentLayout.pillWidth("Claude Code", mono: false) + PlusAgentLayout.pillLogo
      #expect(PlusAgentLayout.toolWidth(p) == tool)
      let target = PlusAgentLayout.pillWidth(WidgetPlusCopy.superagent, mono: false)
      let fixed = try #require(PlusAgentLayout.buttonSets.map {
        WidgetPlusRow.fixed(tool: tool, buttons: $0.map(PlusAgentLayout.buttonWidth))
      }.max())
      let minimum = 2 * PlusAgentLayout.edge + target + fixed
      #expect(PlusAgentLayout.composeRow(p, width: minimum) == WidgetPlusRow(twoRows: false, folderWidth: target))
      #expect(PlusAgentLayout.composeRow(p, width: minimum - 1).twoRows)
      for width in [WidgetR3Context().listWidth + 2 * WidgetLineLayout.rowEdge, g.expandedWidth] {
        let row = PlusAgentLayout.composeRow(p, width: width)
        #expect(PlusAgentLayout.height(p, width: width)
          == PlusAgentLayout.height(p, width: 800) + (row.twoRows ? WidgetPlusRow.rowGap + PlusAgentLayout.row : 0))
      }
      // Folder: menu jak dotąd (dostępne silniki, bez „Soon”, wybór działa).
      c.plus.pickFolderId("p_89abcdef")
      let folderMenu = c.plusMenu(folders: false)
      #expect(folderMenu.items.map(\.title) == (codex ? ["Claude Code", "Codex"] : ["Claude Code"]))
      #expect(folderMenu.items.allSatisfy(\.isEnabled) && folderMenu.items.allSatisfy { $0.attributedTitle == nil })
      c.makeActions().plusCancel()
    }
  }

  @Test func superagentDomyslnyEnterISendTylkoDoSesjiDnia() throws {
    let (c, svc, _) = try controller()
    svc.reply = { path, _ in path == "/api/superagent/session" ? Self.sent : nil }
    let a = c.makeActions()
    a.plus()
    #expect(c.plus.state.toSuperagent && c.plus.state.primary == .send && c.plus.state.showsProvider)
    // Pusty tekst: Send i Enter nic nie robią.
    a.plusSend()
    a.plusSubmit()
    #expect(svc.calls.isEmpty)
    a.plusType("What is left before the release?")
    // Klik w „Start” przy Superagencie: nic.
    a.plusStart()
    #expect(svc.calls.isEmpty)
    // Enter: wiadomość do sesji dnia jak sowa, bez projektu; nigdy `POST /api/spawn`.
    a.plusSubmit()
    #expect(svc.asks.count == 1)
    #expect(svc.asks[0] as NSDictionary == ["from": "plus", "text": "What is left before the release?"] as NSDictionary)
    #expect(svc.spawns.isEmpty && !svc.calls.contains { $0.path == "/api/commander/plan" })
    #expect(!c.plus.state.open && c.store.plus == nil, "przyjęte: pole się zamyka")
    // Następne otwarcie znowu z „Superagent”, nawet po wyborze folderu wcześniej; „Send” (klik) = Enter.
    a.plus()
    try pick(c, id: "p_89abcdef")
    #expect(!c.plus.state.toSuperagent)
    a.plusCancel()
    a.plus()
    #expect(c.plus.state.toSuperagent)
    a.plusType("Summarise my day")
    a.plusSend()
    a.plusSend()
    #expect(svc.asks.map { $0["text"] as? String } == ["What is left before the release?", "Summarise my day"])
    #expect(svc.spawns.isEmpty)
  }

  @Test func odmowaSuperagentaZostawiaTekstWPolu() throws {
    let (c, svc, _) = try controller()
    let a = c.makeActions()
    for (code, failure) in [("busy", SuperagentSessionFailure.busy), ("needs-you", .needsYou),
                            ("unsafe-mode", .unsafeMode), ("no-claude", .noClaude)] {
      svc.reply = { path, _ in path == "/api/superagent/session" ? Self.json(409, #"{"ok":false,"error":"\#(code)"}"#) : nil }
      a.plus()
      a.plusType("Check the release")
      a.plusSubmit()
      #expect(c.plus.state.open && c.plus.state.phase == .compose, "\(code)")
      #expect(c.plus.state.notice == SuperagentSessionClient.sentence(failure) && c.plus.state.draft == "Check the release")
      a.plusCancel()
    }
    // 2.11.1: `needs-you` z powodem — tekst w polu sesji albo nieczytelny ekran Terminala; każdy ma swoje zdanie.
    for (reason, failure) in [("draft", SuperagentSessionFailure.draftWaiting), ("screen-unknown", .screenUnknown)] {
      svc.reply = { path, _ in
        path == "/api/superagent/session" ? Self.json(409, #"{"ok":false,"error":"needs-you","reason":"\#(reason)"}"#) : nil
      }
      a.plus()
      a.plusType("Check the release")
      a.plusSubmit()
      #expect(c.plus.state.open && c.plus.state.phase == .compose, "\(reason)")
      #expect(c.plus.state.notice == SuperagentSessionClient.sentence(failure) && c.plus.state.draft == "Check the release")
      a.plusCancel()
    }
    // Wysyłka w toku (odpowiedź wisi): Cancel nic nie robi, drugi Enter nic nie wysyła.
    svc.reply = { _, _ in nil }
    a.plus()
    a.plusType("Check the release")
    a.plusSubmit()
    let count = svc.asks.count
    a.plusSubmit()
    a.plusCancel()
    #expect(svc.asks.count == count && c.plus.state.phase == .starting)
    svc.held.removeFirst()(Self.sent)
    #expect(!c.plus.state.open && svc.spawns.isEmpty)
  }

  @Test func folderStartTylkoKliknieciemZFromPlusIRaz() throws {
    let (c, svc, _) = try controller()
    let a = c.makeActions()
    a.plus()
    a.plusType("Fix the flaky login test\nkeep the API as is")
    try pick(c, id: "p_89abcdef")
    #expect(c.plus.state.folder?.id == "p_89abcdef" && c.plus.state.primary == .start && c.plus.state.showsProvider)
    // Enter przy folderze: nic (ani start, ani wiadomość do Superagenta); „Send” też nic.
    a.plusSubmit()
    a.plusSend()
    #expect(svc.calls.isEmpty, "bez kliknięcia Start nic nie rusza")
    // Start (podwójny klik): jedno żądanie z dosłownym tekstem, w wybranym folderze, z `from:"plus"`.
    a.plusStart()
    a.plusStart()
    a.plusSubmit()
    #expect(svc.spawns.count == 1 && svc.asks.isEmpty)
    let body = svc.spawns[0]
    #expect(body["confirm"] as? Bool == true && body["project"] as? String == "p_89abcdef")
    #expect(body["prompt"] as? String == "Fix the flaky login test keep the API as is" && body["provider"] as? String == "claude")
    #expect(body["from"] as? String == "plus" && body["target"] as? String == "auto")
    #expect(body["permissionMode"] == nil && body["mode"] == nil, "tryb wybiera usługa")
    #expect(c.plus.state.phase == .starting && c.store.plus?.phase == .starting)
    let done = try #require(svc.held.first)
    done(Self.spawned)
    #expect(!c.plus.state.open && c.store.plus == nil && svc.spawns.count == 1)
  }

  /// Ustawienie „What should + do?” (WP-NOTCH-DOPASOWANIE §7): „project” otwiera pole od razu z folderem — ostatnio
  /// użytym, a bez niego pierwszym z listy — i przyciskiem Start (nic nie rusza bez kliknięcia); „off” chowa „+”
  /// i zamyka otwarte pole bez żadnego żądania; powrót do „superagent” przywraca dzisiejsze zachowanie.
  @Test func plusZUstawieniaProjektIOff() throws {
    let (c, svc, g) = try controller()
    let a = c.makeActions()
    c.layoutStore.update { $0.plus = .project }
    a.plus()
    #expect(c.plus.state.open && !c.plus.state.toSuperagent && c.plus.state.folder?.id == "p_89abcdef")
    #expect(c.plus.state.primary == .start && c.plus.state.provider == .claude)
    try pick(c, id: "p_0123abcd")
    a.plusCancel()
    a.plus()
    #expect(c.plus.state.folder?.id == "p_0123abcd" && !c.plus.state.toSuperagent, "ostatnio użyty folder")
    // „off”: „+” znika z pasa, otwarte pole się zamyka.
    c.toggleKeepOpen()
    c.layoutStore.update { $0.plus = .off }
    #expect(!c.plusShown && !c.plus.state.open && !c.viewState.plusVisible)
    #expect(plusPoint(c, g) == nil)
    // Z powrotem „superagent”: pole z celem Superagent.
    c.layoutStore.update { $0.plus = .superagent }
    #expect(c.plusShown && c.viewState.plusVisible)
    a.plus()
    #expect(c.plus.state.open && c.plus.state.toSuperagent)
    a.plusCancel()
    #expect(svc.calls.isEmpty)
  }

  @Test func bladStartuJednymZdaniemWPolu() throws {
    let (c, svc, _) = try controller()
    let a = c.makeActions()
    a.plus()
    a.plusType("Write the docs")
    try pick(c, id: "p_0123abcd")
    a.plusStart()
    svc.held.removeFirst()(Self.json(429, #"{"ok":false,"error":"rate-limit","retryAfterMs":20000}"#))
    #expect(c.plus.state.phase == .compose && c.plus.state.notice == "Too many new agents. Try again in 20 s.")
    #expect(c.plus.state.draft == "Write the docs" && svc.spawns.count == 1)
    a.plusCancel()
    #expect(!c.plus.state.open && svc.spawns.count == 1)
  }

  /// „Start” w polu „+” wyłącznie kliknięciem: przycisk nie bierze fokusu i nie ma skrótu klawiszowego; Enter w polu
  /// idzie do `plusSubmit` (który przy folderze nic nie robi). Pada po dodaniu skrótu albo zdjęciu `.focusable(false)`.
  @Test func startBezFokusuIBezSkrotu() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let text = try String(contentsOf: root.appendingPathComponent("Sources/moduleONE/Widget/PlusAgentView.swift"), encoding: .utf8)
    let code = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
    #expect(!code.contains { $0.contains(".keyboardShortcut(") }, "pole „+” bez skrótów klawiszowych")
    let start = try #require(code.firstIndex { $0.contains("actions.plusStart()") })
    let tail = code[start..<min(code.count, start + 4)].joined(separator: "\n")
    #expect(tail.contains(".focusable(false)"), "„Start” nie bierze fokusu")
    let send = try #require(code.firstIndex { $0.contains("actions.plusSend()") })
    #expect(code[send..<min(code.count, send + 3)].joined(separator: "\n").contains(".focusable(false)"), "„Send” nie bierze fokusu")
    #expect(code.contains { $0.contains(".onSubmit { actions.plusSubmit() }") })
    #expect(!code.contains { $0.contains("onSubmit") && $0.contains("plusStart") })
    #expect(!code.contains { $0.contains("PlusAssistCheck") || $0.contains("Add context") }, "bez pola wyboru")
  }

  @Test func pustaListaFolderowZChooseFolder() throws {
    let (c, svc, _) = try controller(projects: false)
    let a = c.makeActions()
    a.plus()
    a.plusType("Start here")
    // Pusta lista: menu ma „Superagent” i „Choose folder…”.
    let menu = c.plusMenu(folders: true)
    #expect(menu.items.map { $0.isSeparatorItem ? "—" : $0.title } == [WidgetPlusCopy.superagent, "—", WidgetPlusCopy.chooseFolder])
    // „Choose folder…”: systemowy wybór (podmieniony) i projects/add; folder wybrany od razu jako cel.
    c.plus.pickFolder = { done in done("/Users/test/site") }
    svc.reply = { path, body in
      path == "/api/projects/add" && body["cwd"] as? String == "/Users/test/site"
        ? Self.json(200, #"{"ok":true,"existed":false,"project":{"id":"p_0123abcd","name":null,"label":"site","cwd":"/Users/test/site"}}"#) : nil
    }
    try pick(c, WidgetPlusCopy.chooseFolder)
    #expect(c.plus.state.folder?.id == "p_0123abcd" && !c.plus.state.toSuperagent)
    #expect(svc.spawns.isEmpty && svc.asks.isEmpty, "dodanie folderu niczego nie uruchamia")
  }

  /// „Show me” z okna „Get started” (ścieżka bez Claude Code): sam sterownik „+” (bez kontrolera wcięcia) otwiera pole
  /// z przykładowym zdaniem i domyślnym folderem; nic nie idzie do usługi, dopóki człowiek nie kliknie „Start”.
  @Test func showMeOtwieraPoleZPrzyklademBezUruchamiania() throws {
    let d = PlusAgentDriver()
    let svc = Service()
    d.poster = { svc }
    d.deliver = { $0() }
    d.codexOn = { false }
    d.pickFolder = { _ in Issue.record("systemowy wybór folderu bez prośby") }
    d.snapshot(snapshot(projects: true))
    d.openExample(HubCopy.firstAgentExample)
    #expect(d.state.open && d.state.example && d.state.draft == HubCopy.firstAgentExample && !d.state.toSuperagent)
    d.submit()
    #expect(svc.calls.isEmpty && d.spawnCalls == 0 && d.sendCalls == 0, "bez gestu Start nic nie rusza")
    d.start()
    #expect(svc.spawns.count == 1 && svc.spawns[0]["prompt"] as? String == HubCopy.firstAgentExample)
    #expect(svc.spawns[0]["from"] as? String == "plus")
  }

  /// Droga z „Show me” na Macu bez Claude: prawdziwe menu i zserializowane żądanie, także po wyborze folderu.
  @Test func showMeZSamymCodexem() throws {
    for existing in [false, true] {
      let (c, svc, _) = try controller(projects: existing)
      c.plus.codexOn = { true }
      var s = snapshot(projects: existing)
      s.spawnProviders = ["codex"]
      c.received(s)
      c.plus.openExample(HubCopy.firstAgentExample)
      #expect(c.plus.state.provider == .codex && !c.plus.state.showsProviderMenu)
      #expect(c.plusMenu(folders: false).items.map(\.title) == ["Codex"])
      c.plus.pickProvider(.claude)
      if !existing {
        c.plus.pickFolder = { done in done("/Users/test/site") }
        svc.reply = { path, _ in
          path == "/api/projects/add" ? Self.json(200, #"{"project":{"id":"p_0123abcd","label":"site"}}"#) : nil
        }
        c.plus.chooseFolder()
      }
      c.plus.submit()
      #expect(svc.spawns.isEmpty && svc.asks.isEmpty)
      c.plus.start()
      c.plus.start()
      #expect(svc.spawns.count == 1)
      let body = try #require(svc.spawns.first)
      #expect(body["provider"] as? String == "codex" && body["project"] as? String == "p_0123abcd")
      #expect(body["prompt"] as? String == HubCopy.firstAgentExample && body["confirm"] as? Bool == true)
    }
  }

  @Test func listaNarzedziRespektujeFlageBrakIStaraUsluge() throws {
    let (c, svc, _) = try controller()
    var s = snapshot(projects: true)
    s.spawnProviders = ["codex"]
    c.received(s)
    #expect(!c.plusShown && c.plus.state.providers.isEmpty, "dodatek wyłączony")
    c.plus.codexOn = { true }
    s.spawnProviders = []
    c.received(s)
    c.plus.openExample(HubCopy.firstAgentExample)
    c.plus.start()
    #expect(!c.plusShown && svc.spawns.isEmpty)
    c.plus.cancel()
    s.spawnProviders = ["codex", "claude"]
    c.received(s)
    #expect(c.plus.state.providers == [.claude, .codex] && c.plus.state.provider == .claude)
    c.plus.codexOn = { false }
    s.spawnProviders = nil
    c.received(s)
    #expect(c.plusShown && c.plus.state.providers == [.claude])
  }

  // MARK: wiersz przycisków pola w szerokości wcięcia

  /// Stan pola: cel (Superagent albo folder `label`), Codex albo nie, w trakcie wysyłki/uruchamiania albo nie.
  private enum Kind: CaseIterable { case send, sending, start, starting }
  private func field(_ label: String, codex: Bool, _ k: Kind) throws -> WidgetPlus {
    let f = WidgetPlusFolder(id: "p_x", label: label)
    var p = WidgetPlus()
    p.update(folders: [f], defaultId: f.id, codex: codex, opensTerminal: false)
    _ = p.toggle()
    if k == .start || k == .starting { p.pickFolder(f.id) }
    p.type("Write the changelog entry for the new pricing")
    // Sam automat: efekty `.spawn` i `.askSuperagent` nie są wykonywane.
    if k == .starting { _ = p.start() }
    if k == .sending { _ = p.send() }
    #expect((k == .starting || k == .sending) == (p.phase == .starting))
    return p
  }

  @Test func wierszPolaMiesciSieWKazdejSzerokosciWciecia() throws {
    // Szerokości z kodu: najwęższa rozwinięta skorupa (ekran z wcięciem i pas zastępczy bez wcięcia mają tę samą
    // dolną granicę), typowa (domyślna lista + krawędzie) i rozwinięcie tego ekranu z kropkami; dalej co 12 pt.
    let g = try #require(NotchGeometry(screen: Self.screen))
    let virtual = try #require(NotchGeometry.virtual(screen: NotchScreenInfo(isBuiltin: false, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                                                safeAreaTop: 0, auxiliaryTopLeft: nil, auxiliaryTopRight: nil,
                                                                menuBarHeight: 25)))
    let typical = WidgetR3Context().listWidth + 2 * WidgetLineLayout.rowEdge
    let widths = [g.expandedWidth, virtual.expandedWidth, NotchMetrics().expandedWidth, typical]
      + Array(stride(from: CGFloat(360), through: 520, by: 12))
    #expect(widths.min() == 360)
    let labels = ["~/a", "~/site", "modular-context", String(repeating: "client-portal-", count: 5).prefix(60).description]
      + (3...60).filter { $0 % 7 == 0 }.map { String(repeating: "w", count: $0) }
    for width in widths {
      for label in labels {
        for codex in [true, false] {
          for k in Kind.allCases {
            let p = try field(label, codex: codex, k)
            let row = PlusAgentLayout.composeRow(p, width: width)
            let buttons = PlusAgentLayout.composeButtons(p)
            let bw = buttons.map(PlusAgentLayout.buttonWidth)
            let inner = PlusAgentLayout.inner(width)
            for w in row.rowWidths(tool: PlusAgentLayout.toolWidth(p), buttons: bw) {
              #expect(w <= inner, "\(Int(width)) pt, \(label), codex=\(codex), \(k): wiersz \(w) > \(inner)")
            }
            // Przyciski w pełnym napisie: Cancel i główny.
            let titles = buttons.map(\.title)
            switch k {
            case .send: #expect(titles == ["Cancel", "Send"])
            case .sending: #expect(titles == ["Cancel", WidgetPlusCopy.sending])
            case .start: #expect(titles == ["Cancel", "Start"])
            case .starting: #expect(titles == ["Cancel", WidgetPlusCopy.starting])
            }
            // Pigułka silnika zawsze, także przy Superagencie (decyzja 5): miejsce zarezerwowane.
            #expect(PlusAgentLayout.toolWidth(p) > 0)
            // Pigułka celu nie schodzi poniżej skrótu do 10 znaków, chyba że w drugim wierszu brakuje miejsca.
            let f = PlusAgentLayout.folderText(p)
            let natural = PlusAgentLayout.pillWidth(f.text, mono: f.mono)
            #expect(row.folderWidth <= natural)
            if !row.twoRows {
              #expect(row.folderWidth >= PlusAgentLayout.pillWidth(PlusAgentLayout.middle(f.text, chars: WidgetPlusRow.folderMinChars), mono: f.mono) - 0.5)
            }
            // Wysokość pola rośnie o drugi wiersz dokładnie wtedy, gdy model wybiera dwa wiersze (bez wiersza pola
            // wyboru, którego już nie ma).
            let one = PlusAgentLayout.top + PlusAgentLayout.fieldHeight(p, width: width) + PlusAgentLayout.gap
              + PlusAgentLayout.row + PlusAgentLayout.bottom
            #expect(PlusAgentLayout.height(p, width: width)
              == one + (row.twoRows ? WidgetPlusRow.rowGap + PlusAgentLayout.row : 0))
          }
        }
      }
    }
  }

  @Test func ukladPolaStalyPrzyZmianieStanu() throws {
    // „Sending…” i „Starting…” nie zmieniają liczby wierszy ani skrótu pigułki celu względem „Send” i „Start”: dla każdej
    // szerokości z kodu, każdej długości nazwy 3–60 znaków i z Codexem albo bez.
    let g = try #require(NotchGeometry(screen: Self.screen))
    let typical = WidgetR3Context().listWidth + 2 * WidgetLineLayout.rowEdge
    let widths = [g.expandedWidth, NotchMetrics().expandedWidth, typical] + Array(stride(from: CGFloat(360), through: 520, by: 8))
    let words = "customer-onboarding-portal-redesign-annual-billing-and-pricing-v2"
    for width in widths {
      for n in 3...60 {
        let label = String(words.prefix(n))
        for codex in [true, false] {
          for pair in [[Kind.send, .sending], [.start, .starting]] {
            var seen: (WidgetPlusRow, String)?
            for k in pair {
              let p = try field(label, codex: codex, k)
              let row = PlusAgentLayout.composeRow(p, width: width)
              let shown = PlusAgentLayout.folderShown(p, width: row.folderWidth)
              #expect(PlusAgentLayout.pillWidth(shown, mono: false) <= row.folderWidth + 0.5)
              if let (r0, s0) = seen {
                #expect(r0 == row && s0 == shown, "\(Int(width)) pt, \(n) znaków, codex=\(codex), \(k): układ inny")
              } else {
                seen = (row, shown)
              }
            }
          }
        }
      }
    }
  }

  @Test func przypadekZeZrzutuNaNajwezszymWcieciu() throws {
    // „modular-context”, pigułka „Claude Code”, Cancel i Start w najwęższym wcięciu: w jednym wierszu się nie
    // mieszczą, więc przyciski schodzą do drugiego wiersza w pełnym napisie, a wysokość pola rośnie o ten wiersz.
    let p = try field("modular-context", codex: true, .start)
    let row = PlusAgentLayout.composeRow(p, width: 360)
    #expect(row.twoRows)
    #expect(!PlusAgentLayout.composeRow(p, width: 800).twoRows)
    #expect(PlusAgentLayout.height(p, width: 360) == PlusAgentLayout.height(p, width: 800) + WidgetPlusRow.rowGap + PlusAgentLayout.row)
    // Cel „Superagent” z pigułką „Claude Code” (decyzja 5): w najwęższym wcięciu dwa rzędy, w szerokim jeden.
    let sa = try field("modular-context", codex: true, .send)
    #expect(PlusAgentLayout.composeRow(sa, width: 360).twoRows && !PlusAgentLayout.composeRow(sa, width: 800).twoRows)
  }
}
