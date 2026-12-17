// Menu, wybór powierzchni i narzędzia bez uruchamiania widgetu, agenta, usługi ani okna na ekranie.
import AppKit
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor @Suite struct PeopleWithoutNotchTests {
  @Test func ikonaBezBudowaniaPodmenuDajeTaSamaPodpowiedzILicznik() {
    let saved = GitUpdater.sources.enabled
    defer { GitUpdater.sources.enabled = saved }
    var checks = 0
    GitUpdater.sources.enabled = { checks += 1; return false }
    let menu = StatusMenu.shared
    var icon = menu.iconInput()
    #expect(checks == 0)
    var full = menu.input()
    #expect(icon.notchLayout == .default && icon.update == nil && icon.secretsActive == nil)
    #expect(full.notchLayout == NotchLayoutStore.shared.value)
    #expect(icon.waitingCount == full.waitingCount && icon.keepMenuBarClear == full.keepMenuBarClear)
    #expect(icon.agents == full.agents && icon.hooks == full.hooks && icon.daemon == full.daemon)
    #expect(icon.routinesDue == full.routinesDue)
    for clear in [true, false] {
      for count in [0, 1, 15] {
        icon.keepMenuBarClear = clear
        full.keepMenuBarClear = clear
        icon.waitingCount = count
        full.waitingCount = count
        #expect(StatusMenuLayout.badge(icon) == StatusMenuLayout.badge(full))
        #expect(StatusMenuLayout.iconLine(icon) == StatusMenuLayout.iconLine(full))
      }
    }
  }

  @Test func prosbaNieRozszerzaIkonyAWPodmenuDzialajaTeSameAkcje() throws {
    let icon = StatusMenu.loadIcon()
    let compact = StatusMenu.withWaitingDot(icon)
    #expect(compact.size == icon.size && compact.isTemplate)
    #expect(compact.tiffRepresentation != nil)
    let item = StatusMenuItems.make(.help(items: [.showGuide, .separator, .checkUpdates]), target: StatusMenu.shared)
    let menu = try #require(item.submenu)
    #expect(menu.autoenablesItems)
    #expect(menu.items.first?.action == #selector(StatusMenu.showGuide(_:)))
    #expect(menu.items.last?.action == #selector(StatusMenu.checkUpdates(_:)))
  }

  @Test func wejscieDoPeopleTakzeBezParIPytan() {
    var i = StatusMenuInput()
    i.widgetShown = false
    #expect(!StatusMenuLayout.entries(i).contains(.openPeople))
    i.multiplayer = true
    #expect(StatusMenuLayout.entries(i).contains(.openPeople))
    let item = StatusMenuItems.make(.openPeople, target: StatusMenu.shared)
    #expect(item.action == #selector(StatusMenu.openPeople(_:)))
    #expect(item.title == "Open People…" && item.target === StatusMenu.shared)
    i.waitingCount = 1
    #expect(StatusMenuLayout.entries(i).contains(.peopleWaiting(1)))
    let waiting = StatusMenuItems.make(.peopleWaiting(1), target: StatusMenu.shared)
    #expect(waiting.action == #selector(StatusMenu.openWaiting(_:)))
    #expect(StatusMenuLayout.badge(i) == " 1")
    i.widgetShown = true
    #expect(StatusMenuLayout.entries(i).contains(.openPeople))
  }

  @Test func sesjeZMenuPoWylaczeniuWidgetu() throws {
    let desktop = "c:00000000-0000-4000-8000-000000000001"
    var a = WidgetAgent(id: desktop, name: "Pricing", group: "needs")
    a.provider = "codex"
    a.client = "codex-app"
    a.pendingCodexAction = 42
    var b = WidgetAgent(id: "c:2", name: "Support", group: "working")
    b.provider = "codex"
    b.client = "terminal"
    var noLink = a
    noLink.id = "c:unknown"
    noLink.group = "working"
    let snapshot = AgentsSnapshot(agents: [a, b, noLink, WidgetAgent(id: "c:3", group: "done", closed: true)])
    var i = StatusMenuInput(agents: MenuAgents.from(snapshot))
    let sessions = i.agents.sessions
    #expect(sessions.map(\.id) == [desktop, "c:2"])
    #expect(i.agents.waiting.first?.ask == .codex)
    #expect(!StatusMenuLayout.entries(i).contains(.sessions(sessions)))
    i.widgetShown = false
    #expect(StatusMenuLayout.entries(i).contains(.sessions(sessions)))
    let top = StatusMenuItems.make(.sessions(sessions), target: StatusMenu.shared)
    let items = try #require(top.submenu?.items)
    #expect(items.map(\.title) == ["Codex · Pricing", "Codex · Support"])
    #expect(items.compactMap { $0.representedObject as? String } == [desktop, "c:2"])
    #expect(items.allSatisfy { $0.action == #selector(StatusMenu.jumpToAgent(_:)) && $0.target === StatusMenu.shared })
    var posts: [Data] = []
    var reply = #"{"result":"elsewhere","reason":"codex-app"}"#
    let client = AgentFocusClient { path, body, done in
      #expect(path == "/api/focus")
      posts.append(body)
      done(200, Data(reply.utf8))
    }
    let item = try #require(items.first)
    StatusMenu.focus(item, via: client) { i.focusNotice = AgentFocus.notice($0) }
    #expect(StatusMenuLayout.entries(i).contains(.hint(AgentFocus.codexAppText)))
    reply = #"{"result":"opened","reason":"codex-thread","app":"codex"}"#
    StatusMenu.focus(item, via: client) { i.focusNotice = AgentFocus.notice($0) }
    #expect(posts == [AgentFocus.body(agentId: desktop), AgentFocus.body(agentId: desktop)])
    #expect(!StatusMenuLayout.entries(i).contains(.hint(AgentFocus.codexAppText)))
    i.daemon = .failed
    #expect(!StatusMenuLayout.entries(i).contains(.sessions(sessions)))
    i.daemon = .running
    i.agents = MenuAgents.from(snapshot.withPlugins(codex: false))
    #expect(i.agents.sessions.isEmpty && i.agents.waiting.isEmpty)
    #expect(!StatusMenuLayout.entries(i).contains(.sessions([])))
    var background = WidgetAgent(id: "c:bg", group: "working")
    background.client = "background"
    var noConversation = WidgetAgent(id: "c:app", group: "working")
    noConversation.client = "claude-app"
    #expect(MenuAgents.from(AgentsSnapshot(agents: [background, noConversation])).sessions.isEmpty)
  }

  @Test func bezSkorupyTylkoPeopleIKartaNaWidocznymEkranie() throws {
    let screen = CGRect(x: -1440, y: 170, width: 1360, height: 800)
    func rect(_ shown: RightShown, on: Bool = true, visible: CGRect? = nil) -> CGRect? {
      RightSurfacePlacement.standaloneWindow(for: shown, height: { _ in 700 }, multiplayer: on, visibleFrame: visible ?? screen)?.rect
    }
    let people = try #require(rect(.people))
    let card = try #require(rect(.other(.question)))
    #expect(people.width == SurfaceTokens.peopleWidth && people.height == SurfaceTokens.peopleMaxHeight)
    #expect(card.width == SurfaceTokens.width && card.height == SurfaceTokens.maxHeight)
    #expect(screen.contains(people) && screen.contains(card) && card.maxY == people.maxY)
    #expect(rect(.people, on: false) == nil && rect(.other(.question), on: false) == nil)
    #expect(RightSurfacePlacement.standaloneWindow(for: .people, height: { _ in 700 }, multiplayer: true, visibleFrame: nil) == nil)
    #expect(rect(.people, visible: .zero) == nil)
    for other in [RightContent.none, .control, .draft, .live, .list] {
      #expect(rect(.other(other)) == nil)
    }
  }

  @Test func wyborCodexaZKataloguAlboZeSciezkiBezPrawdziwegoHOME() {
    func only(_ dir: Bool, _ files: Set<String>, claude: Bool = false) -> Bool {
      AskCommandInstall.codexOnly(codexDirectory: dir, claudeOnDisk: claude, path: "/test/bin:/custom/bin",
                                  executable: { files.contains($0) })
    }
    #expect(only(true, []))
    #expect(only(false, ["/custom/bin/codex"]))
    #expect(!only(true, ["/test/bin/claude"]))
    #expect(!only(true, [], claude: true))
    #expect(!only(false, []))
  }

  @Test func wiedzaAgentaDostepnaBezPrzewodnika() {
    var actions: [String] = []
    func open(_ guide: Bool, ready: Bool, file: SuperagentFileOpener.Outcome) -> String? {
      MultiplayerAgentAnswerBox.openNotes(guide: guide, openGuide: { actions.append("guide"); return ready },
                                           openFile: { actions.append("file"); return file })
    }
    #expect(open(false, ready: true, file: .opened) == nil && actions == ["file"])
    actions = []
    #expect(open(true, ready: false, file: .revealed) == nil && actions == ["guide", "file"])
    actions = []
    #expect(open(false, ready: false, file: .failed) != nil && actions == ["file"])
    actions = []
    #expect(open(true, ready: true, file: .failed) == nil && actions == ["guide"])
  }

  @Test func instalacjaWUstawieniachWymagaAktualnegoPotwierdzenia() {
    var review = MultiplayerAgentAnswerSection.InstallReview()
    var writes = 0
    let run = { writes += 1 }
    review.begin(.offer)
    #expect(review.pending == .offer && writes == 0)
    review.cancel()
    review.confirm(.offer, run: run)
    #expect(writes == 0)
    review.begin(.offer)
    review.confirm(.installed, run: run)
    #expect(writes == 0 && review.pending == nil)
    review.begin(.working)
    review.confirm(.working, run: run)
    #expect(writes == 0)
    let off = AskCommandModel.Phase.filesOnly("Agent questions are off.")
    let extra = review.extra(off, start: { review.begin(off) })
    #expect(extra?.0 == "Turn on /ask")
    extra?.1()
    #expect(review.pending == off && writes == 0)
    review.confirm(off, run: run)
    review.confirm(off, run: run)
    #expect(review.pending == nil && writes == 1)
  }
}
