// Pole „+” przewodnika przez prawdziwy `PlusAgentDriver` i `GuideLaunch` (katalog domowy tymczasowy, usługa
// podmieniona na nagrywający transport, bez Terminala i bez claude), WP-SUPERAGENT-CC §2.2:
//   · otwarcie pola i Enter przy nietkniętym tekście nie zakładają folderu ani plików i nie wołają usługi;
//   · „Start” zakłada folder i skill (bez `.claude/settings.json`: profil sesji podaje usługa), potem jedno
//     `POST /api/superagent/session {from:"start", prompt}` — nigdy `projects/add`, `/api/spawn` ani `planSpawn`;
//   · tekst spoza zamkniętej listy promptów nie idzie do trasy (sesja otwiera się bez promptu);
//   · odmowa trasy = zdanie pod polem; ponowny „Start” niczego nie dubluje;
//   · wariant z notatkami tylko po zgodzie; cudze ustawienia folderu zostają nietknięte i niczego nie blokują;
//   · folder przewodnika nie jest domyślnym folderem zwykłego pola.
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite(.serialized) struct GuideLaunchTests {
  private final class Service: DaemonPoster, @unchecked Sendable {
    var calls: [(path: String, body: [String: Any])] = []
    var sessionFails = 0
    func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
      let b = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
      calls.append((path, b))
      switch path {
      case SuperagentSessionClient.path:
        if sessionFails > 0 {
          sessionFails -= 1
          return completion(.response(status: 502, body: Data("{\"ok\":false,\"error\":\"host-error\"}".utf8)))
        }
        completion(.response(status: 200, body: Data("{\"ok\":true,\"result\":\"started\",\"sid\":\"s\",\"day\":\"2026-12-14\"}".utf8)))
      default:
        completion(.response(status: 404, body: Data()))
      }
    }
    func paths() -> [String] { calls.map(\.path) }
    var sessionBodies: [[String: Any]] { calls.filter { $0.path == SuperagentSessionClient.path }.map(\.body) }
  }

  static let skills = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/Skills").path

  private func tmp() -> String {
    let d = (NSTemporaryDirectory() as NSString).appendingPathComponent("mo-guide-launch-\(UUID().uuidString.prefix(8))")
    try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    return (d as NSString).resolvingSymlinksInPath
  }
  private func tree(_ d: String) -> [String] { ((FileManager.default.enumerator(atPath: d)?.allObjects as? [String]) ?? []).sorted() }

  /// Sterownik z zapamiętanym „Add context…” = true (nie może zmienić drogi), usługą atrapą i synchronicznym przygotowaniem.
  private func driver(_ svc: Service) -> PlusAgentDriver {
    let d = PlusAgentDriver()
    d.poster = { svc }
    d.deliver = { $0() }
    d.codexOn = { false }
    d.pickFolder = { _ in Issue.record("systemowy wybór folderu w polu przewodnika") }
    d.openSuperagent = { req, prompt, poster, done in GuideLaunch.run(req, prompt: prompt, poster: poster, done: done) }
    return d
  }

  private func withSkills(_ body: () throws -> Void) rethrows {
    let g = GuideLaunch.skillSource, n = NotesTerminal.skillSource, node = NotesTerminal.node
    GuideLaunch.skillSource = { Self.skills + "/modularos-guide" }
    NotesTerminal.skillSource = { Self.skills + "/modularos-notes" }
    NotesTerminal.node = { nil }
    defer { GuideLaunch.skillSource = g; NotesTerminal.skillSource = n; NotesTerminal.node = node }
    try body()
  }

  @Test func bezStartuNicNiePowstajeStartOtwieraSesjeDnia() throws {
    try withSkills {
      let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
      let svc = Service()
      let d = driver(svc)
      d.openGuide(GuideLaunchRequest(home: home, notes: nil))
      #expect(d.state.open && d.state.guide?.folderLabel == AgentGuideCopy.folderNew && d.state.guide?.note == AgentGuideCopy.noteNew)
      #expect(d.state.draft == AgentGuideSkill.prompt && d.state.primary == .start)
      // Enter przy nietkniętym tekście i „Send” (wiadomość do Superagenta nie należy do pola przewodnika): nic.
      d.submit()
      d.send()
      #expect(tree(home).isEmpty, "folder albo pliki przed kliknięciem Start")
      #expect(svc.calls.isEmpty && d.spawnCalls == 0 && d.sendCalls == 0 && d.guideLaunches == 0)
      #expect(d.lastGuideLaunchAt == nil)
      let clicked = Date(timeIntervalSince1970: 3_000_000)
      d.now = { clicked }
      d.start()
      #expect(d.lastGuideLaunchAt == clicked)
      // Jedna trasa sesji: bez projects/add i bez /api/spawn.
      #expect(svc.paths() == [SuperagentSessionClient.path])
      let s = svc.calls[0].body
      #expect(s["from"] as? String == "start" && s["prompt"] as? String == AgentGuideSkill.prompt)
      #expect(!s.keys.contains { $0.lowercased().contains("mode") || $0 == "cwd" || $0 == "name" }, "aplikacja nie wysyła trybu ani folderu")
      #expect(d.sendCalls == 0 && d.spawnCalls == 0 && d.guideLaunches == 1)
      let folder = AgentGuideSkill.folder(home: home)
      #expect(FileManager.default.fileExists(atPath: folder + "/.claude/skills/modularos-guide/SKILL.md"))
      #expect(FileManager.default.fileExists(atPath: folder + "/CLAUDE.md"))
      #expect(!FileManager.default.fileExists(atPath: folder + "/.claude/skills/modularos-notes"), "bez zgody bez skilla notatek")
      #expect(!FileManager.default.fileExists(atPath: folder + "/.claude/settings.json"), "profil sesji daje usługa (--settings)")
      #expect(!d.state.open, "sukces zamyka pole")
      // Ponowne otwarcie: folder już jest, nic nie powstaje ani nie startuje.
      let before = tree(home)
      d.openGuide(GuideLaunchRequest(home: home, notes: nil))
      #expect(d.state.guide?.folderLabel == AgentGuideCopy.folderExisting && d.state.guide?.note == AgentGuideCopy.noteExisting)
      #expect(tree(home) == before && svc.calls.count == 1)
    }
  }

  /// Tekst spoza zamkniętej listy nie idzie do trasy (§10.1): sesja się otwiera, człowiek pisze w niej sam.
  @Test func zmienionyTekstNieIdzieDoTrasy() throws {
    try withSkills {
      let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
      let svc = Service()
      let d = driver(svc)
      d.openGuide(GuideLaunchRequest(home: home, notes: nil))
      d.type(AgentGuideSkill.prompt + " I mostly write docs.")
      d.submit()
      #expect(svc.sessionBodies.count == 1 && svc.sessionBodies[0]["prompt"] == nil && svc.sessionBodies[0]["from"] as? String == "start")
      #expect(d.sendCalls == 0 && d.spawnCalls == 0)
    }
  }

  @Test func odmowaTrasyToZdanieAPonownyStartNiczegoNieDubluje() throws {
    try withSkills {
      let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
      let svc = Service()
      svc.sessionFails = 1
      let d = driver(svc)
      d.openGuide(GuideLaunchRequest(home: home, notes: nil))
      d.start()
      #expect(d.state.notice == SuperagentSessionCopy.hostError && d.state.phase == .compose)
      #expect(d.state.draft == AgentGuideSkill.prompt)
      let after = tree(home)
      d.start()
      #expect(svc.paths() == [SuperagentSessionClient.path, SuperagentSessionClient.path] && d.spawnCalls == 0 && !d.state.open)
      #expect(tree(home) == after, "ponowny Start nie dubluje plików")
      #expect(!after.contains { $0.hasSuffix(".tmp") })
    }
  }

  @Test func brakSkillaWPaczceToZdanieBezTrasyIBezPlikow() throws {
    let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
    let g = GuideLaunch.skillSource
    GuideLaunch.skillSource = { nil }
    defer { GuideLaunch.skillSource = g }
    let svc = Service()
    let d = driver(svc)
    d.openGuide(GuideLaunchRequest(home: home, notes: nil))
    d.start()
    #expect(d.state.notice == AgentGuideCopy.noSkill && svc.calls.isEmpty && d.spawnCalls == 0 && tree(home).isEmpty)
  }

  @Test func notatkiTylkoPoZgodzie() throws {
    try withSkills {
      let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
      let paths = NotesPaths(vault: home + "/autopilot/vault", prompts: home + "/autopilot/prompts")
      let svc = Service()
      let d = driver(svc)
      d.openGuide(GuideLaunchRequest(home: home, notes: paths))
      #expect(d.state.guide?.warning == nil)
      d.start()
      let folder = AgentGuideSkill.folder(home: home)
      #expect(FileManager.default.fileExists(atPath: folder + "/.claude/skills/modularos-notes/paths.json"))
      #expect(!FileManager.default.fileExists(atPath: folder + "/.claude/settings.json"))
      #expect(!FileManager.default.fileExists(atPath: home + "/autopilot"), "katalog notatek nie powstaje")
    }
  }

  /// Folder z cudzymi ustawieniami Claude Code: plik zostaje nietknięty, pole bez ostrzeżenia, „Start” otwiera sesję
  /// (tryb i reguły sesji Superagenta podaje usługa: `--permission-mode manual --settings`).
  @Test func cudzeUstawieniaZostajaNietkniete() throws {
    try withSkills {
      for consent in [false, true] {
        let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
        let paths = consent ? NotesPaths(vault: home + "/autopilot/vault", prompts: home + "/autopilot/prompts") : nil
        let f = AgentGuideSkill.folder(home: home)
        let settings = f + "/.claude/settings.json"
        try FileManager.default.createDirectory(atPath: f + "/.claude", withIntermediateDirectories: true)
        try Data("{\"permissions\":{}}".utf8).write(to: URL(fileURLWithPath: settings))
        let svc = Service()
        let d = driver(svc)
        d.openGuide(GuideLaunchRequest(home: home, notes: paths))
        #expect(d.state.guide?.warning == nil, "zgoda=\(consent)")
        d.start()
        #expect(svc.paths() == [SuperagentSessionClient.path] && d.spawnCalls == 0, "zgoda=\(consent)")
        #expect(try String(contentsOfFile: settings, encoding: .utf8) == "{\"permissions\":{}}")
      }
    }
  }

  /// Migawka z projektami ~/site i folderem przewodnika; przewodnik może być najświeższym agentem.
  private func snapshot(home: String, guideFreshest: Bool) -> AgentsSnapshot {
    func agent(_ id: String, last: Double, project: String) -> WidgetAgent {
      var a = WidgetAgent(id: id, name: id, group: "working", lastActive: 1_000_000 - last)
      a.project = WidgetProjectRef(id: project, label: project)
      return a
    }
    let site = agent("p:1", last: guideFreshest ? 5_000 : 10, project: "p_89abcdef")
    let guide = agent("p:2", last: guideFreshest ? 10 : 5_000, project: "p_0123abcd")
    var s = AgentsSnapshot(now: 1_000_000, agents: [site, guide])
    s.mine = WidgetMine(visible: ["p:1", "p:2"], others: [])
    s.spawnAvailable = true
    s.spawnProviders = ["claude"]
    s.projects = [
      WidgetProjectRow(id: "p_0123abcd", label: "modularOS-guide", kind: "folder", cwd: AgentGuideSkill.folder(home: home)),
      WidgetProjectRow(id: "p_89abcdef", label: "site", kind: "folder", cwd: home + "/site"),
    ]
    return s
  }

  /// Po udanym starcie przewodnika zwykłe „+” wraca do folderu sprzed przewodnika, a nie proponuje folderu przewodnika.
  @Test func poPrzewodnikuZwyklePoleBezFolderuPrzewodnika() throws {
    try withSkills {
      let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
      let svc = Service()
      let d = driver(svc)
      d.home = { home }
      d.snapshot(snapshot(home: home, guideFreshest: false))
      #expect(d.state.folder?.id == "p_89abcdef")
      d.openGuide(GuideLaunchRequest(home: home, notes: nil))
      d.start()
      #expect(d.spawnCalls == 0 && !d.state.open)
      // Przewodnik jest teraz najświeższym agentem.
      d.snapshot(snapshot(home: home, guideFreshest: true))
      d.toggle()
      #expect(d.state.open && d.state.guide == nil && d.state.toSuperagent)
      #expect(d.state.folder?.id == "p_89abcdef", "zwykłe pole proponuje folder przewodnika")
      // 2.11.0: folderu przewodnika nie ma na liście (zastępuje go „Superagent”), więc nie da się go wybrać.
      #expect(d.state.folders.map(\.id) == ["p_89abcdef"])
      d.pickFolderId("p_0123abcd")
      d.snapshot(snapshot(home: home, guideFreshest: true))
      #expect(d.state.folder?.id == "p_89abcdef" && d.state.toSuperagent)
    }
  }

  /// Po restarcie aplikacji (nowy sterownik): przewodnik jako najświeższy agent nie ustawia domyślnego folderu.
  @Test func przewodnikNajswiezszymAgentemNieJestDomyslnymFolderem() throws {
    let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
    let d = driver(Service())
    d.home = { home }
    d.snapshot(snapshot(home: home, guideFreshest: true))
    d.toggle()
    #expect(d.state.folder?.id == "p_89abcdef")
    // Pole przewodnika nadal otwiera się w swoim folderze.
    d.cancel()
    d.openGuide(GuideLaunchRequest(home: home, notes: nil))
    #expect(d.state.guide?.folderLabel == AgentGuideCopy.folderNew)
  }

  @Test func otwarciePrzewodnikaNieKasujeSzkicu() throws {
    let home = tmp(); defer { try? FileManager.default.removeItem(atPath: home) }
    let svc = Service()
    let d = driver(svc)
    d.toggle()
    d.type("Fix the login page")
    d.openGuide(GuideLaunchRequest(home: home, notes: nil))
    #expect(d.state.draft == "Fix the login page" && d.state.guide == nil && d.state.notice == WidgetPlusCopy.guideKeptDraft)
    #expect(tree(home).isEmpty && svc.calls.isEmpty)
  }
}
