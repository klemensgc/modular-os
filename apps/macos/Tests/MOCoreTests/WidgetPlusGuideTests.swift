// Pole „+” przewodnika (`WidgetPlus.openGuide`): otwarcie niczego nie uruchamia ani nie zakłada; nigdy wiadomość do
// Superagenta przez `.askSuperagent`; Enter przy nietkniętym, podstawionym tekście nie startuje (startuje wyłącznie „Start”);
// szkic człowieka zostaje; „Start” daje `.openSuperagent` (folder, potem trasa sesji dnia) i nigdy `.spawn`
// (WP-SUPERAGENT-CC §2.2); porażka = zdanie pod polem i ponowny „Start”; odmowa Automatyzacji (`502 tcc`) = zdanie
// o Terminalu, inne odmowy trasy = ich zdania; pole zajęte (`guideBlocked`); po polu przewodnika wraca folder
// zwykłego pola, a projekt przewodnika nie jest domyślnym folderem.
import Foundation
import Testing
@testable import MOCore

@Suite struct WidgetPlusGuideTests {
  /// Zdanie pola: co zrobi „Start” i ekran zaufania do folderu, który Claude Code może pokazać przed odpowiedzią.
  @Test func zdaniePola() {
    #expect(guide.note == AgentGuideCopy.noteNew && AgentGuideCopy.noteNew == AgentGuideCopy.noteExisting)
  }

  let guide = WidgetPlusGuide(prompt: AgentGuideSkill.prompt, folderLabel: "modularOS-guide (new folder)",
                              note: "Opens Claude in a new Terminal window. If it asks to trust the folder, press Enter.")
  let folder = WidgetPlusFolder(id: "p_0123abcd", label: "modularOS-guide")

  func spawns(_ e: [WidgetPlusEffect]) -> [CommanderSpawn] {
    e.compactMap { if case let .spawn(_, s) = $0 { return s } else { return nil } }
  }
  func launches(_ e: [WidgetPlusEffect]) -> [(Int, String)] {
    e.compactMap { if case let .openSuperagent(t, p) = $0 { return (t, p) } else { return nil } }
  }
  let reply = SuperagentSessionReply(result: .started, sid: "s", day: "2026-12-14")
  func prepares(_ e: [WidgetPlusEffect]) -> Int { e.filter { if case .askSuperagent = $0 { return true } else { return false } }.count }

  @Test func otwarcieNiczegoNieUruchamiaINieZaklada() {
    var p = WidgetPlus()
    let fx = p.openGuide(guide)
    #expect(fx == [.log("plus.open"), .log("plus.guide")] || fx == [.log("plus.guide")])
    #expect(p.open && p.phase == .compose && p.draft == AgentGuideSkill.prompt && p.guide == guide)
    #expect(!p.example, "prompt przewodnika nie jest zaznaczony")
    #expect(p.untouched)
    // Główny przycisk to „Start” (nie „Send”), narzędzie widoczne; „Send” nic nie robi.
    #expect(p.primary == .start && p.showsProvider && !p.showsProviderMenu)
    #expect(p.send().isEmpty)
    // Folder i narzędzie przewodnika są stałe.
    p.update(folders: [WidgetPlusFolder(id: "p_89abcdef", label: "~/site")], defaultId: "p_89abcdef", codex: true, opensTerminal: true)
    p.pickFolder("p_89abcdef")
    p.pickProvider(.codex)
    #expect(p.folder == nil && p.provider == .claude && p.chooseFolder().isEmpty)
  }

  @Test func enterPrzyNietknietymTekscieNieStartuje() {
    var p = WidgetPlus()
    _ = p.openGuide(guide)
    #expect(p.submit().isEmpty, "Enter wysłałby zdanie, którego człowiek nie napisał")
    #expect(p.phase == .compose)
    // To samo dla przykładu z „Show me” (Codex bez Claude Code).
    var e = WidgetPlus()
    e.update(folders: [folder], defaultId: folder.id, claude: false, codex: true, opensTerminal: true)
    _ = e.openExample(HubCopy.firstAgentExample)
    #expect(e.submit().isEmpty && e.phase == .compose)
    #expect(!e.toSuperagent && e.folder == folder, "przykład (bez Claude Code) otwiera pole z domyślnym folderem")
    #expect(spawns(e.start()).map(\.provider) == ["codex"])
    // Po zmianie tekstu pole zachowuje się jak zwykle: Enter = „Start” (u przewodnika: przygotowanie folderu).
    p.type(AgentGuideSkill.prompt + " I mostly write docs.")
    #expect(!p.untouched)
    let fx = p.submit()
    #expect(launches(fx).count == 1 && spawns(fx).isEmpty && prepares(fx) == 0)
  }

  /// WP-SUPERAGENT-CC §2.2: pole przewodnika nigdy nie daje `.spawn`; Claude Code sprawdza usługa (`409 no-claude`
  /// wraca jako zdanie pod polem).
  @Test func startNigdyNieDajeSpawn() throws {
    var p = WidgetPlus()
    _ = p.openGuide(guide)
    let launch = try #require(launches(p.start()).first)
    let fx = p.guideReady(token: launch.0, .failure(.init(SuperagentSessionClient.sentence(.noClaude))))
    #expect(spawns(fx).isEmpty && p.phase == .compose && p.notice == SuperagentSessionCopy.noClaude)
    let again = try #require(launches(p.start()).first)
    #expect(spawns(p.guideReady(token: again.0, .success(reply))).isEmpty && !p.open)
  }

  @Test func startOtwieraSesjeSuperagenta() throws {
    var p = WidgetPlus()
    _ = p.openGuide(guide)
    let fx = p.start()
    let l = try #require(launches(fx).first)
    #expect(l.1 == AgentGuideSkill.prompt, "Start bez zmian tekstu wysyła stały prompt przewodnika")
    #expect(spawns(fx).isEmpty && prepares(fx) == 0 && p.phase == .starting)
    // Drugi klik w trakcie: nic.
    #expect(p.start().isEmpty)
    // Stary token nic nie robi.
    #expect(p.guideReady(token: l.0 - 1, .success(reply)).isEmpty)
    #expect(p.guideReady(token: l.0, .success(reply)) == [.log("plus.guide started")])
    #expect(!p.open && p.guide == nil)
  }

  @Test func porazkaPrzedSpawnemToZdanieIPonownyStart() throws {
    var p = WidgetPlus()
    _ = p.openGuide(guide)
    let l = try #require(launches(p.start()).first)
    let fx = p.guideReady(token: l.0, .failure(.init(AgentGuideCopy.addFailed)))
    #expect(spawns(fx).isEmpty)
    #expect(p.phase == .compose && p.notice == AgentGuideCopy.addFailed && p.draft == AgentGuideSkill.prompt && p.guide != nil)
    // Ponowny „Start” idzie tą samą drogą (nowy token).
    let again = try #require(launches(p.start()).first)
    #expect(again.0 != l.0)
  }

  @Test func odmowaTerminalaToZdanieOTerminaluNieOGlauce() throws {
    var p = WidgetPlus()
    _ = p.openGuide(guide)
    let l = try #require(launches(p.start()).first)
    _ = p.guideReady(token: l.0, .failure(.init(SuperagentSessionClient.sentence(.tcc))))
    let n = try #require(p.notice)
    #expect(n == WidgetPlusCopy.guideTerminal)
    #expect(n.contains("Terminal") && n.contains("Automation") && !n.contains("Glauka"))
    #expect(p.phase == .compose && p.guide != nil)
  }

  /// Inny błąd trasy: zwykłe zdanie, bez zdania o Automation.
  @Test func innyBladStartuToZwykleZdanie() throws {
    for e in [SuperagentSessionFailure.hostError, .offline, .busy, .unsafeMode, .rateLimit(retryAfterMs: 3000)] {
      var p = WidgetPlus()
      _ = p.openGuide(guide)
      let l = try #require(launches(p.start()).first)
      _ = p.guideReady(token: l.0, .failure(.init(SuperagentSessionClient.sentence(e))))
      #expect(p.notice == SuperagentSessionClient.sentence(e) && p.notice != WidgetPlusCopy.guideTerminal, "\(e)")
    }
  }

  /// Pole zajęte: przewodnik by go nie zastąpił (okno „Get started” zostaje i mówi, co zrobić).
  @Test func poleZajeteDlaPrzewodnika() throws {
    var p = WidgetPlus()
    #expect(!p.guideBlocked, "zamknięte pole")
    _ = p.toggle()
    #expect(!p.guideBlocked, "puste pole")
    p.type("Fix the login page")
    #expect(p.guideBlocked, "tekst człowieka")
    _ = p.cancel()
    _ = p.openGuide(guide)
    #expect(!p.guideBlocked, "nietknięty prompt przewodnika")
    _ = p.start()
    #expect(p.guideBlocked, "Starting…")
    // „Sending…” (wiadomość do Superagenta w drodze).
    var c = WidgetPlus()
    c.update(folders: [folder], defaultId: folder.id, codex: false, opensTerminal: true)
    _ = c.toggle()
    c.type("Fix the login page")
    _ = c.send()
    #expect(c.phase == .starting && c.guideBlocked)
  }

  /// Po polu przewodnika (sukces albo Cancel) zwykłe pole ma folder sprzed niego; projekt przewodnika z udanego
  /// startu nie zostaje domyślnym folderem, choćby migawka go wskazała jako najświeższy.
  @Test func poPrzewodnikuWracaFolderZwyklegoPola() throws {
    let site = WidgetPlusFolder(id: "p_89abcdef", label: "~/site")
    var p = WidgetPlus()
    p.update(folders: [site, folder], defaultId: site.id, codex: false, opensTerminal: true)
    #expect(p.folder == site)
    _ = p.openGuide(guide)
    let l = try #require(launches(p.start()).first)
    _ = p.guideReady(token: l.0, .success(reply))
    // Folder przewodnika rozpoznaje sterownik z migawki (`guideFolders` w `update`), nie wynik „Start”.
    #expect(!p.open && p.folder == site)
    p.update(folders: [site, folder], defaultId: folder.id, codex: false, opensTerminal: true, guideFolders: [folder.id])
    _ = p.toggle()
    #expect(p.folder == site, "zwykłe pole z folderem przewodnika")
    // Bez folderu sprzed przewodnika: domyślny z migawki, bez projektu przewodnika.
    var q = WidgetPlus()
    _ = q.openGuide(guide)
    let m = try #require(launches(q.start()).first)
    _ = q.guideReady(token: m.0, .success(reply))
    q.update(folders: [folder, site], defaultId: folder.id, codex: false, opensTerminal: true, guideFolders: [folder.id])
    _ = q.toggle()
    #expect(q.folder == site)
    // 2.11.0: folderu przewodnika nie ma na liście (zastępuje go pozycja „Superagent”), więc nie da się go wybrać.
    #expect(q.folders == [site])
    q.pickFolder(folder.id)
    #expect(q.toSuperagent && q.folder == site)
  }

  @Test func domyslnyFolderPomijaFolderPrzewodnika() {
    let site = WidgetPlusFolder(id: "p_89abcdef", label: "~/site")
    var g = WidgetAgent(id: "p:2", group: "working", lastActive: 900)
    g.project = WidgetProjectRef(id: folder.id, label: "modularOS-guide")
    var a = WidgetAgent(id: "p:1", group: "idle", lastActive: 100)
    a.project = WidgetProjectRef(id: site.id, label: "site")
    #expect(WidgetPlus.defaultFolder(agents: [g, a], mine: ["p:1", "p:2"], folders: [folder, site]) == folder.id)
    #expect(WidgetPlus.defaultFolder(agents: [g, a], mine: ["p:1", "p:2"], folders: [folder, site], avoid: [folder.id]) == site.id)
    #expect(WidgetPlus.defaultFolder(agents: [g], mine: ["p:2"], folders: [folder, site], avoid: [folder.id]) == site.id)
    #expect(WidgetPlus.defaultFolder(agents: [g], mine: ["p:2"], folders: [folder], avoid: [folder.id]) == nil)
  }

  @Test func szkicCzlowiekaZostaje() {
    var p = WidgetPlus()
    _ = p.toggle()
    p.type("Fix the login page")
    let fx = p.openGuide(guide)
    #expect(fx == [.log("plus.guide kept-draft")])
    #expect(p.draft == "Fix the login page" && p.guide == nil && p.notice == WidgetPlusCopy.guideKeptDraft)
    // Pole z przykładem (podstawionym, nie napisanym) przewodnik może zastąpić.
    var e = WidgetPlus()
    _ = e.openExample(HubCopy.firstAgentExample)
    _ = e.openGuide(guide)
    #expect(e.draft == AgentGuideSkill.prompt && e.guide == guide && !e.example)
  }

  @Test func zlyTekstNieStartuje() {
    var p = WidgetPlus()
    _ = p.openGuide(guide)
    p.type("-rm everything")
    #expect(p.start().isEmpty && p.notice == WidgetPlusCopy.badText)
  }
}
