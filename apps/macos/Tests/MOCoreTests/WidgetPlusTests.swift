// „+” przy kropkach (WP-SUPERAGENT-CC §21, 2.11.0), czysty automat `WidgetPlus`: jedno pole z wyborem celu. Domyślny
// cel przy KAŻDYM otwarciu to „Superagent”: „Send” i Enter wysyłają tekst do sesji dnia (`.askSuperagent`), narzędzia
// nie widać i nic nie startuje. Cel = folder: „Start” (tylko kliknięcie, `start()`) uruchamia agenta od razu z dosłownym
// tekstem i `from:"plus"`; Enter przy folderze nic nie robi. Pola wyboru „Add context…”, „Prepare” i karty nie ma.
// „+” w pasie nie przesuwa kropek, przypiętego ani sowy People.
import Foundation
import Testing
@testable import MOCore

@Suite("„+” — Superagent albo nowy agent (automat)")
struct WidgetPlusTests {
  private let site = WidgetPlusFolder(id: "p_0123abcd", label: "~/site")
  private let notes = WidgetPlusFolder(id: "p_89abcdef", label: "~/notes")

  /// Pole otwarte z tekstem; `folder` = wybrany folder (inaczej domyślny cel „Superagent”).
  private func opened(_ text: String = "Write the changelog entry for the new pricing", folder: WidgetPlusFolder? = nil,
                      codex: Bool = false) -> WidgetPlus {
    var p = WidgetPlus()
    p.update(folders: [site, notes], defaultId: site.id, codex: codex, opensTerminal: false)
    _ = p.toggle()
    if let folder { p.pickFolder(folder.id) }
    p.type(text)
    return p
  }

  private func spawns(_ e: [WidgetPlusEffect]) -> [CommanderSpawn] {
    e.compactMap { if case let .spawn(_, s) = $0 { return s }; return nil }
  }

  private func asks(_ e: [WidgetPlusEffect]) -> [(token: Int, text: String)] {
    e.compactMap { if case let .askSuperagent(t, x) = $0 { return (t, x) }; return nil }
  }

  // MARK: cel „Superagent”

  @Test func superagentJestDomyslnymCelemPrzyKazdymOtwarciu() {
    var p = WidgetPlus()
    p.update(folders: [site, notes], defaultId: site.id, codex: true, opensTerminal: true)
    _ = p.toggle()
    #expect(p.toSuperagent && p.primary == .send && p.primary.title == "Send")
    #expect(p.targetLabel == WidgetPlusCopy.superagent && p.placeholder == WidgetPlusCopy.placeholderSuperagent)
    // Decyzja 5 (2.13.0): przy Superagencie pigułka „Claude Code” z menu silników (Codex „Soon”), nawet z Codexem.
    #expect(p.showsProvider && p.showsProviderMenu && p.shownProvider == .claude)
    // Wybór folderu: „Start”, narzędzie widoczne, podpowiedź nowego agenta.
    p.pickFolder(notes.id)
    #expect(!p.toSuperagent && p.primary == .start && p.folder == notes && p.targetLabel == notes.label)
    #expect(p.showsProvider && p.showsProviderMenu && p.placeholder == WidgetPlusCopy.placeholder)
    // Powrót do „Superagent” z menu.
    p.pickSuperagent()
    #expect(p.toSuperagent && p.primary == .send && p.showsProvider && p.shownProvider == .claude)
    // Zamknięcie i ponowne otwarcie: znowu „Superagent”, choć wcześniej wybrano folder.
    p.pickFolder(notes.id)
    _ = p.cancel()
    _ = p.toggle()
    #expect(p.toSuperagent && p.primary == .send)
    // Wyjątek: „Show me” (ścieżka bez Claude Code) otwiera z domyślnym folderem; następne „+” znowu z „Superagent”.
    _ = p.cancel()
    _ = p.openExample("Write a README")
    #expect(p.open && !p.toSuperagent && p.folder == notes && p.example && p.primary == .start, "ostatni folder z listy")
    _ = p.cancel()
    _ = p.toggle()
    #expect(p.toSuperagent)
  }

  // MARK: decyzja 5 (2.13.0) — silnik Superagenta: Claude Code, Codex „Soon”

  @Test func superagentMaPigulkeSilnika() {
    for codex in [false, true] {
      var p = opened(codex: codex)
      #expect(p.toSuperagent && p.showsProvider && p.showsProviderMenu)
      #expect(p.shownProvider == .claude && p.shownProvider.title == "Claude Code")
      // Folder z Codexem wybranym jako silnik, potem powrót do Superagenta: pigułka dalej „Claude Code”.
      if codex {
        p.pickFolder(notes.id)
        p.pickProvider(.codex)
        #expect(p.provider == .codex && p.shownProvider == .codex)
        p.pickSuperagent()
        #expect(p.shownProvider == .claude && p.providerNotice == nil)
      }
    }
  }

  @Test func codexSoonNiewybieralny() throws {
    #expect(WidgetPlusCopy.soon == "Soon")
    #expect(WidgetPlus.superagentEngines == [WidgetPlusEngineItem(.claude, enabled: true), WidgetPlusEngineItem(.codex, enabled: false)])
    // Codex na liście zawsze (zapowiedź), także bez Codexa na Macu; przy folderze lista dostępnych, wszystkie wybieralne.
    for codex in [false, true] {
      var p = opened(codex: codex)
      #expect(p.engineMenu == WidgetPlus.superagentEngines)
      // Wybór Codexa przy Superagencie nic nie zmienia; wysyłka idzie do sesji dnia jak dotąd.
      let before = p.provider
      p.pickProvider(.codex)
      #expect(p.provider == before && p.shownProvider == .claude)
      let a = try #require(asks(p.submit()).first)
      #expect(a.text == "Write the changelog entry for the new pricing")
      var f = opened(folder: notes, codex: codex)
      #expect(f.engineMenu == (codex ? [WidgetPlusEngineItem(.claude, enabled: true), WidgetPlusEngineItem(.codex, enabled: true)]
                                     : [WidgetPlusEngineItem(.claude, enabled: true)]))
      f.pickProvider(.codex)
      #expect(f.provider == (codex ? .codex : .claude))
    }
  }

  @Test func enterISendWysylajaDoSuperagentaINigdyNieUruchamiaja() throws {
    var p = opened("  What is left before the release?  ")
    #expect(spawns(p.start()).isEmpty && p.start().isEmpty, "„Start” przy Superagencie nic nie robi")
    let e = p.submit()
    let a = try #require(asks(e).first)
    #expect(a.text == "What is left before the release?" && spawns(e).isEmpty)
    #expect(p.phase == .starting)
    #expect(p.submit().isEmpty && p.send().isEmpty && p.cancel().isEmpty, "w trakcie wysyłki nic więcej")
    // Spóźniony wynik o innym tokenie: pominięty.
    #expect(p.sent(token: a.token + 7, .success(.init(result: .sent))).isEmpty && p.open)
    let done = p.sent(token: a.token, .success(.init(result: .started, sid: "s", day: "2026-12-16")))
    #expect(spawns(done).isEmpty && !p.open && p.draft.isEmpty)
    // Kliknięcie „Send” = to samo co Enter.
    var q = opened("Summarise my day")
    #expect(asks(q.send()).map(\.text) == ["Summarise my day"])
  }

  @Test func odmowaSuperagentaZostawiaTekstZJednymZdaniem() throws {
    for f in [SuperagentSessionFailure.busy, .needsYou, .draftWaiting, .screenUnknown, .unsafeMode, .modeUnknown, .noClaude,
              .rateLimit(retryAfterMs: 3_000), .hostError, .tcc, .offline, .unavailable, .badRequest(field: "text")] {
      var p = opened()
      let t = try #require(asks(p.submit()).first?.token)
      #expect(spawns(p.sent(token: t, .failure(f))).isEmpty)
      #expect(p.open && p.phase == .compose && p.notice == SuperagentSessionClient.sentence(f), "\(f)")
      #expect(p.draft == "Write the changelog entry for the new pricing", "tekst zostaje")
      // Pisanie gasi zdanie; ponowne „Send” wolno.
      p.type("Write the changelog entry for the new pricing!")
      #expect(p.notice == nil && asks(p.send()).count == 1)
    }
  }

  @Test func pustyNietknietyIZaDlugiTekstNicNieWysylaja() {
    var p = WidgetPlus()
    p.update(folders: [site], defaultId: site.id, codex: false, opensTerminal: false)
    _ = p.toggle()
    #expect(p.submit().isEmpty && p.send().isEmpty, "pusty tekst")
    _ = p.openExample("Write a README for this folder")
    #expect(p.submit().isEmpty, "nietknięty przykład z „Show me”: Enter nic nie robi")
    var long = opened(String(repeating: "a", count: SuperagentSessionClient.maxText + 1))
    #expect(long.send().isEmpty && long.notice == SuperagentSessionCopy.tooLong && long.phase == .compose)
  }

  // MARK: cel = folder

  @Test func folderStartTylkoKliknieciemZDoslownymTekstemIFromPlus() throws {
    var p = opened("Fix the flaky login test\nand keep the API as is", folder: notes)
    // Enter przy folderze: NIC (ani start, ani wysyłka do Superagenta).
    #expect(p.submit().isEmpty && p.phase == .compose && p.open)
    let e = p.start()
    #expect(asks(e).isEmpty)
    #expect(spawns(e) == [CommanderSpawn(project: notes.id, projectLabel: notes.label,
                                         prompt: "Fix the flaky login test and keep the API as is", provider: "claude",
                                         from: "plus")])
    #expect(p.phase == .starting)
    #expect(spawns(p.start()).isEmpty && p.submit().isEmpty, "podwójne kliknięcie albo Enter = jeden agent")
    #expect(p.cancel().isEmpty, "w trakcie uruchamiania Cancel nic nie robi")
    let tok = try #require(e.compactMap { if case let .spawn(t, _) = $0 { return t }; return nil }.first)
    _ = p.started(token: tok, .success(SpawnReply(spawnId: "s_1", provider: "claude")))
    #expect(!p.open)
    #expect(spawns(p.start()).isEmpty)
  }

  /// Linia zaufania: agent rusza wyłącznie z `start()` przy wybranym folderze. Żadna inna droga automatu go nie daje.
  @Test func zadnaInnaDrogaNieDajeSpawn() throws {
    var p = WidgetPlus()
    var all: [WidgetPlusEffect] = []
    p.update(folders: [site, notes], defaultId: site.id, codex: true, opensTerminal: true)
    all += p.toggle()
    p.type("Do the thing")
    all += p.submit()
    let t = try #require(asks(all).first?.token)
    all += p.sent(token: t, .failure(.busy))
    p.pickFolder(site.id)
    all += p.submit()
    p.pickProvider(.codex)
    all += p.chooseFolder()
    p.folderAdded(notes)
    all += p.submit()
    p.pickSuperagent()
    all += p.start()
    all += p.cancel()
    all += p.openExample("Example")
    all += p.submit()
    all += p.linkLost()
    #expect(spawns(all).isEmpty)
  }

  @Test func bladStartuWracaDoPolaJednymZdaniem() throws {
    for (f, text) in [(CommanderFailure.rateLimited(retryAfterMs: 12_000), "Too many new agents. Try again in 12 s."),
                      (.conflict("provider-unavailable"), "That agent isn't installed on this Mac."),
                      (.noPermission("agent-caller"), BubbleModel.spawnText(.noPermission("agent-caller")))] {
      var p = opened("Write the docs", folder: site)
      let tok = try #require(p.start().compactMap { if case let .spawn(t, _) = $0 { return t }; return nil }.first)
      #expect(spawns(p.started(token: tok, .failure(f))).isEmpty)
      #expect(p.phase == .compose && p.notice == text && p.draft == "Write the docs" && !p.toSuperagent)
      #expect(!text.isEmpty && !text.contains("\n"))
    }
    // Tekst od myślnika: jedno zdanie pod polem, nic nie startuje.
    var r = opened("--help me", folder: site)
    #expect(spawns(r.start()).isEmpty && r.notice == WidgetPlusCopy.badText && r.phase == .compose)
  }

  @Test func plusWidacTylkoPoNajechaniuAlboPrzyOtwartymPolu() {
    #expect(!WidgetPlus.visible(expanded: false, open: false))
    #expect(WidgetPlus.visible(expanded: true, open: false))
    #expect(WidgetPlus.visible(expanded: false, open: true))
  }

  @Test func chooseFolderWybieraDodanyFolderJakoCel() {
    var p = WidgetPlus()
    p.update(folders: [], defaultId: nil, codex: false, opensTerminal: false)
    _ = p.toggle()
    p.type("Start here")
    #expect(p.toSuperagent && p.folders.isEmpty)
    #expect(p.chooseFolder() == [.chooseFolder])
    p.folderAdded(nil)
    #expect(p.notice == WidgetPlusCopy.folderFailed && p.toSuperagent)
    p.folderAdded(site)
    #expect(p.folder == site && !p.toSuperagent && p.notice == nil && p.primary == .start)
    // Kolejna migawka bez nowego folderu nie podmienia wyboru człowieka.
    p.update(folders: [notes], defaultId: notes.id, codex: false, opensTerminal: false)
    #expect(p.folder == site)
  }

  @Test func codexTylkoGdyDozwolonyITylkoPrzyFolderze() {
    var p = opened()
    p.pickProvider(.codex)
    #expect(p.provider == .claude, "przy Superagencie wyboru narzędzia nie ma")
    p.update(folders: [site], defaultId: site.id, codex: true, opensTerminal: true)
    p.pickProvider(.codex)
    #expect(p.provider == .claude)
    p.pickFolder(site.id)
    p.pickProvider(.codex)
    #expect(p.provider == .codex && p.opensTerminal)
    let text = p.draft
    p.update(folders: [site], defaultId: site.id, codex: false, opensTerminal: false)
    #expect(p.provider == .codex && !p.providerAvailable && p.showsProviderMenu)
    #expect(p.draft == text && p.providerNotice != nil)
    #expect(p.start().isEmpty && p.submit().isEmpty)
    p.pickProvider(.claude)
    #expect(p.providerNotice == nil && p.providerAvailable)
    #expect(spawns(p.start()).map(\.provider) == ["claude"])
  }

  @Test func folderPrzewodnikaNieStoiNaLiscie() {
    var p = WidgetPlus()
    let guide = WidgetPlusFolder(id: "p_99999999", label: "~/modularOS-guide")
    p.update(folders: [guide, site], defaultId: guide.id, codex: false, opensTerminal: false, guideFolders: [guide.id])
    #expect(p.folders == [site] && p.folder == site)
    _ = p.toggle()
    p.pickFolder(guide.id)
    #expect(p.toSuperagent, "folderu przewodnika nie da się wybrać jako celu")
  }

  @Test func domyslnyFolderToProjektNajswiezszegoWlasnegoAgenta() {
    var a = WidgetAgent(id: "a", name: "A", group: "working", lastActive: 100)
    a.project = WidgetProjectRef(id: "p_89abcdef", label: "notes")
    var b = WidgetAgent(id: "b", name: "B", group: "idle", lastActive: 50)
    b.project = WidgetProjectRef(id: "p_0123abcd", label: "site")
    var other = WidgetAgent(id: "c", name: "C", group: "idle", lastActive: 900)
    other.project = WidgetProjectRef(id: "p_0123abcd", label: "site")
    #expect(WidgetPlus.defaultFolder(agents: [a, b, other], mine: ["a", "b"], folders: [site, notes]) == notes.id)
    #expect(WidgetPlus.defaultFolder(agents: [], mine: [], folders: [site, notes]) == site.id)
    #expect(WidgetPlus.defaultFolder(agents: [], mine: [], folders: []) == nil)
  }

  @Test func folderZeSciezkiZTylda() {
    let p = WidgetProjectRow(id: "p_0123abcd", label: "site", kind: "folder", cwd: "/Users/test/site")
    #expect(WidgetPlusFolder.from(p, home: "/Users/test").label == "~/site")
    let long = WidgetProjectRow(id: "p_0123abcd", label: "site", kind: "folder", cwd: "/Users/test/Projects/clients/very-long/site")
    #expect(WidgetPlusFolder.from(long, home: "/Users/test").label == "site")
  }

  @Test func plusWidocznyTylkoPrzyOdpowiadajacejUsludze() {
    #expect(WidgetPlus.available(linkUp: true, mine: true, spawnAvailable: true))
    #expect(WidgetPlus.available(linkUp: true, mine: true, spawnAvailable: nil))
    #expect(!WidgetPlus.available(linkUp: false, mine: true, spawnAvailable: true))
    #expect(!WidgetPlus.available(linkUp: true, mine: false, spawnAvailable: true))
    #expect(!WidgetPlus.available(linkUp: true, mine: true, spawnAvailable: false))
  }
}

@Suite("„+” — klient i migawka")
struct WidgetPlusClientTests {
  private final class Poster: DaemonPoster, @unchecked Sendable {
    var calls: [(path: String, body: [String: Any])] = []
    var reply: LocalHTTPResult
    init(_ r: LocalHTTPResult) { reply = r }
    func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
      calls.append((path, (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]))
      completion(reply)
    }
  }

  @Test func promptStartuWedlugRegulUslugi() {
    #expect(CommanderClient.spawnPrompt("  a\nb\r\nc ") == "a b c")
    #expect(CommanderClient.spawnPrompt("-rf") == nil)
    #expect(CommanderClient.spawnPrompt("   ") == nil)
    #expect(CommanderClient.spawnPrompt("tab\there") == nil)
    #expect(CommanderClient.spawnPrompt("x\u{202e}y") == nil)
    #expect(CommanderClient.spawnPrompt(String(repeating: "a", count: 2000)) != nil)
    #expect(CommanderClient.spawnPrompt(String(repeating: "a", count: 2001)) == nil)
  }

  @Test func migawkaCzytaCanSpawnIOknoTerminala() throws {
    let raw = #"{"now":1,"agents":[],"projects":[{"id":"p_0123abcd","label":"site","kind":"folder","cwd":"/x/site","canSpawn":true,"lastActive":5},{"id":"p_89abcdef","label":"ro","kind":"folder","cwd":"/x/ro","canSpawn":false},{"id":"p_00000001","label":"old","cwd":"/x/old"}],"spawn":{"available":true,"providers":["claude"],"targets":["terminal"],"hosts":[]}}"#
    let s = try AgentsSnapshot.decode(Data(raw.utf8))
    #expect(s.projects?.map(\.canSpawn) == [true, false, true])
    #expect(s.projects?.first?.lastActive == 5)
    #expect(s.spawnOpensTerminal == true && s.spawnProviders == ["claude"])
    let obs = try AgentsSnapshot.decode(Data(#"{"now":1,"agents":[],"spawn":{"available":true,"providers":["claude","codex"],"targets":["obsidian","terminal"],"hosts":[{"hostId":"h","label":"Obsidian"}]}}"#.utf8))
    #expect(obs.spawnOpensTerminal == false)
    let old = try AgentsSnapshot.decode(Data(#"{"now":1,"agents":[],"spawn":{"available":true}}"#.utf8))
    #expect(old.spawnOpensTerminal == nil)
  }
}

@Suite("„+” — miejsce w pasie")
struct WidgetPlusBandTests {
  private static let screen = NotchScreenInfo(
    displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))

  /// Ramki (układ ekranu) każdego elementu po obu stronach — tak jak rysuje je pas (skrzydło do zewnętrznej krawędzi).
  private func frames(_ s: WidgetViewState, _ g: NotchGeometry) -> (left: [CGRect], right: [CGRect]) {
    let a = g.wingAnchors(left: g.wingWidth(s.leftWing), right: g.wingWidth(s.rightWing))
    return (WidgetBandLayout.frames(s.left, in: a.left, leading: false), WidgetBandLayout.frames(s.right, in: a.right, leading: false))
  }

  @Test func plusNaZewnetrznymKoncuNiczegoNiePrzesuwa() throws {
    let g = try #require(NotchGeometry(screen: Self.screen))
    for followOnLeft in [true, false] {
      var s = WidgetViewState.empty
      s.sides = followOnLeft ? .followingDots : .dotsFollowing
      let dots: [WidgetBandItem] = [.tab(id: "a", name: "A", hue: .amber, dimmed: false), .tab(id: "b", name: "B", hue: .cu, dimmed: false)]
      let pinned: [WidgetBandItem] = [.mini(.cu)]
      s.left = followOnLeft ? pinned : dots
      s.right = followOnLeft ? dots : pinned
      s.leftWing = WidgetBandLayout.width(s.left)
      s.rightWing = WidgetBandLayout.width(s.right)
      let base = s.withOwl(MacWingOwl())
      let plus = base.withPlus(true, visible: true)
      // Spoczynek: miejsce zarezerwowane, znak niewidoczny — ramki wszystkiego identyczne jak po najechaniu.
      let resting = base.withPlus(true, visible: false)
      #expect(!resting.plusVisible && plus.plusVisible)
      #expect(frames(resting, g).left == frames(plus, g).left && frames(resting, g).right == frames(plus, g).right)
      #expect(resting.leftWing == plus.leftWing && resting.rightWing == plus.rightWing)
      let (b, p) = (frames(base, g), frames(plus, g))
      let onRight = followOnLeft
      // Kropki, przypięty i sowa People w tych samych punktach ekranu; „+” na zewnątrz po stronie kropek.
      if onRight {
        #expect(Array(p.right.prefix(b.right.count)) == b.right)
        #expect(p.left == b.left)
        #expect(plus.right.last == .plus)
        #expect((p.right.last?.minX ?? 0) >= (b.right.last?.maxX ?? .infinity))
      } else {
        #expect(Array(p.left.suffix(b.left.count)) == b.left)
        #expect(p.right == b.right)
        #expect(plus.left.first == .plus)
        #expect((p.left.first?.maxX ?? .infinity) <= (b.left.first?.minX ?? 0))
      }
      // Kamera wolna: nic nie wchodzi w wycięcie.
      for f in p.left + p.right { #expect(!f.intersects(g.notch.insetBy(dx: 1, dy: 0))) }
      // Pole kliknięcia co najmniej 22 pt.
      #expect(WidgetBandItem.plus.width >= 22)
      #expect(base.withPlus(false, visible: true) == base)
    }
  }
}

/// Wiersz przycisków pola „+”: czysty model szerokości (`WidgetPlusRow`). Przyciski nigdy nie są skracane, pigułka
/// folderu oddaje miejsce pierwsza, a gdy i tak się nie mieści — dwa wiersze; każdy wiersz mieści się w polu.
@Suite("„+” — wiersz przycisków w szerokości pola (model)")
struct WidgetPlusRowTests {
  private func check(width: CGFloat, folder: CGFloat, folderMin: CGFloat, tool: CGFloat, buttons: [CGFloat]) {
    let r = WidgetPlusRow.layout(width: width, folder: folder, folderMin: folderMin, tool: tool, buttons: buttons)
    for w in r.rowWidths(tool: tool, buttons: buttons) {
      #expect(w <= width + 0.001, "wiersz \(w) > pole \(width) (folder \(folder), narzędzie \(tool), przyciski \(buttons))")
    }
    #expect(r.folderWidth <= folder)
    let lower = min(folder, folderMin)
    let oneRow = lower + WidgetPlusRow.fixed(tool: tool, buttons: buttons) <= width
    #expect(r.twoRows == !oneRow, "dwa wiersze dokładnie wtedy, gdy nie mieści się nawet skrócony folder")
    if !r.twoRows { #expect(r.folderWidth >= lower, "w jednym wierszu folder nie schodzi poniżej minimum") }
  }

  @Test func kazdyWierszMiesciSieWPoluPrzyKazdejSzerokosci() {
    // Szerokości pola od najwęższej skorupy (360 − 2 × 14) wzwyż; folder od 3 do 60 znaków (ok. 7 pt na znak);
    // narzędzie: napis albo pigułka; przyciski: Cancel + Start / Send / Starting… / Sending… (i szerszy zapas).
    let buttonSets: [[CGFloat]] = [[46, 62], [46, 82], [46, 96], [46, 80, 62]]
    for width in stride(from: CGFloat(332), through: 600, by: 4) {
      for chars in [3, 6, 10, 15, 24, 40, 60] {
        let folder = CGFloat(chars) * 7 + 35
        let folderMin = CGFloat(min(chars, WidgetPlusRow.folderMinChars)) * 7 + 35
        for tool in [CGFloat(78), 112] {
          for b in buttonSets { check(width: width, folder: folder, folderMin: folderMin, tool: tool, buttons: b) }
        }
      }
    }
  }

  @Test func folderOddajeMiejscePierwszyAPotemDwaWiersze() {
    // Przypadek ze zrzutu: „modular-context”, pigułka „Claude Code”, Cancel i Prepare w polu 332 pt.
    let tool: CGFloat = 112, buttons: [CGFloat] = [46, 82]
    let fixed = WidgetPlusRow.fixed(tool: tool, buttons: buttons)
    // Mieści się w całości: folder w pełnej szerokości.
    let full = WidgetPlusRow.layout(width: fixed + 140, folder: 130, folderMin: 100, tool: tool, buttons: buttons)
    #expect(!full.twoRows && full.folderWidth == 130)
    // Brakuje 20 pt: folder skraca się w środku, przyciski bez zmian, jeden wiersz.
    let squeezed = WidgetPlusRow.layout(width: fixed + 110, folder: 130, folderMin: 100, tool: tool, buttons: buttons)
    #expect(!squeezed.twoRows && squeezed.folderWidth == 110)
    // Poniżej minimum folderu: dwa wiersze, folder znów w pełnej szerokości, jeśli mieści się obok narzędzia.
    let split = WidgetPlusRow.layout(width: 332, folder: 130, folderMin: 100, tool: tool, buttons: buttons)
    #expect(split.twoRows && split.folderWidth == 130)
    #expect(split.rowWidths(tool: tool, buttons: buttons).allSatisfy { $0 <= 332 })
  }
}
