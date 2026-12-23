// Tryb dopasowania na prawdziwym wcięciu (WP-NOTCH-DOPASOWANIE §8, decyzja 6a): „Customize notch…”
// nie otwiera okna, tylko podmienia treść wcięcia na sesje przykładowe (rozwinięte bez kursora) i stawia panel obok.
// Kontroler bez panelu i bez okien (geometria testowa, usługa podmieniona na nagrywającego klienta): wejście i wyjście
// podmieniają i przywracają dane, odpowiedź przebudowuje sesje przykładowe od razu, kliknięcia w przykładowe wiersze
// nic nie robią (poza szufladą „Others”), prawy klik połknięty, prawdziwe czekające liczą się do linii „N need you”,
// nowe pytanie agenta nie otwiera się samo, panel staje po prawej z górą na górze skorupy, wejścia (menu, „Get
// started”, „What's new”, Settings) włączają tryb, a okna `customize` nie ma. Panel nigdy nie bierze klawiatury.
import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite("Customize · tryb dopasowania na prawdziwym wcięciu", .serialized)
struct CustomizeWWcieciuAppTests {
  private static let now: Double = 60_000_000
  private static let screen = NotchScreenInfo(
    displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 37)

  private final class Posts { var paths: [String] = [] }

  private func agent(_ id: String, _ group: String, ago: Double, question: String? = nil) -> WidgetAgent {
    var a = WidgetAgent(id: id, name: id, group: group, detailKind: question == nil ? "doing" : "asked",
                        detailText: question ?? "Working", lastActive: Self.now - ago, inPlugin: true)
    if let question {
      a.question = WidgetAgentQuestion(text: question, options: [WidgetQuestionOption(label: "Yes"),
                                                                 WidgetQuestionOption(label: "No")])
    }
    return a
  }

  private func snapshot(waiting: Bool) -> AgentsSnapshot {
    var list = [agent("real-1", "working", ago: 1_000)]
    if waiting { list.append(agent("real-2", "needs", ago: 500, question: "Deploy now?")) }
    var s = AgentsSnapshot(now: Self.now, agents: list)
    s.mine = WidgetMine(visible: list.map(\.id))
    s.mine?.unseenKnown = true
    s.glauka = false
    return s
  }

  private func controller() throws -> (WidgetController, Posts) {
    let c = WidgetController()
    c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    let posts = Posts()
    c.commands = WidgetCommandClient { path, _, done in
      posts.paths.append(path)
      done(200, Data("{\"ok\":true}".utf8))
    }
    c.useGeometryForTests(try #require(NotchGeometry(screen: Self.screen)))
    c.linkChanged(.up)
    c.received(snapshot(waiting: false))
    return (c, posts)
  }

  private func ids(_ c: WidgetController) -> [String] {
    (c.viewState.body?.lines?.lines ?? []).filter { $0.kind == .agent }.map(\.id)
  }

  /// „Quiet after” (K0-135) na prawdziwych wierszach: agent pominięty przez usługę wraca od razu po zmianie progu, bez
  /// czekania na następną migawkę, i znika przy krótszym.
  @Test func dluzszyProgCiszyPrzywracaStarszychOdRazu() throws {
    let (c, _) = try controller()
    var s = snapshot(waiting: false)
    s.agents.append(agent("old", "done", ago: 13 * 3_600_000))
    s.mine?.older = ["old"]
    c.received(s)
    c.toggleKeepOpen()
    let m = CustomizeNotchModel(store: c.layoutStore)
    #expect(ids(c) == ["real-1"])
    m.choose(.never)
    #expect(ids(c) == ["real-1", "old"] && c.layoutStore.value.quietAfter == .never)
    m.choose(.hours12)
    #expect(ids(c) == ["real-1"] && c.viewState.body?.lines?.more == nil)
    m.choose(.hour1)
    // „Keep in the list” też od razu oddaje każdego.
    m.choose(.quiet, "keep")
    #expect(ids(c) == ["real-1", "old"])
    m.choose(.quiet, "fold")
    #expect(ids(c) == ["real-1"])
  }

  /// Bez usługi zmiana ustawień nie przywraca dawnej listy ani dawnego menu.
  @Test func zmianaUstawienBezUslugiNieWskrzeszaListy() throws {
    let (c, _) = try controller()
    var menu: [Int?] = []
    c.onSnapshotForMenu = { menu.append($0?.agents.count) }
    c.linkChanged(.down(failures: 3))
    let m = CustomizeNotchModel(store: c.layoutStore)
    m.choose(.hours4)
    #expect(c.model.rows.isEmpty && !menu.contains { $0 != nil })
    m.choose(.hour1)
  }

  /// „Clear finished” mówi usłudze, które wiersze lista pokazuje (starszych poza listą nie chowa).
  @Test func wyczyscSkonczoneWysylaPokazaneWiersze() throws {
    let (c, _) = try controller()
    var bodies: [String] = []
    c.commands = WidgetCommandClient { path, body, done in
      if path == WidgetCommands.tidyPath { bodies.append(String(decoding: body, as: UTF8.self)) }
      done(200, Data(#"{"ok":true,"ids":[]}"#.utf8))
    }
    var s = snapshot(waiting: false)
    s.agents.append(agent("old", "done", ago: 13 * 3_600_000))
    s.mine?.older = ["old"]
    s.mine?.tidy = true
    c.received(s)
    c.tidyFinished()
    let m = CustomizeNotchModel(store: c.layoutStore)
    m.choose(.never)
    c.tidyFinished()
    #expect(bodies.count == 2 && !bodies[0].contains("old") && bodies[0].contains("real-1") && bodies[1].contains("old"))
    m.choose(.hour1)
  }

  @Test func wejscieIWyjsciePodmieniajaDane() throws {
    let (c, _) = try controller()
    #expect(c.viewState.presentation == .resting && c.viewState.body == nil, "przed trybem: zwinięte, prawdziwe")
    let m = CustomizeNotchModel(store: c.layoutStore)
    #expect(c.enterCustomize(m))
    #expect(c.customize === m && c.store.customize?.active == true)
    // Rozwinięte bez kursora, sesje przykładowe tą samą logiką co lista usługi, nic z prawdziwych.
    #expect(c.viewState.presentation == .expanded)
    #expect(ids(c) == ["a", "b", "c", "d", "e", "f"] && c.viewState.body?.lines?.more?.count == 3)
    #expect(!ids(c).contains("real-1"))
    #expect(c.store.customize?.firstRowId == "a")
    // Odpowiedź przebudowuje sesje przykładowe od razu (i zapisuje ustawienia prawdziwego wcięcia).
    m.choose(.agents, "codex")
    #expect(ids(c) == ["a", "c", "f"] && c.layoutStore.value.agents == .codex)
    m.choose(.agents, "both")
    // Podgląd na próbę od strony panelu: „Needs you” przestawia sesje przykładowe, pierścień na kropkach stanu.
    m.hover("o:2:needs", CustomizeLink(.order, part: "needs"), depth: 2, true)
    #expect(ids(c) == ["c", "e", "a", "b", "d", "f"] && c.store.customize?.highlight == .dot)
    m.leave(.pane)
    #expect(ids(c) == ["a", "b", "c", "d", "e", "f"] && c.store.customize?.highlight == nil)
    // Od strony wcięcia: element wskazuje pytanie w panelu, wiersze nie skaczą.
    c.store.customize?.hover("m:a:dot", CustomizeMark.dot.link, 2, true)
    #expect(m.state.on(.order) && m.state.lit(.order, part: "needs"))
    #expect(ids(c) == ["a", "b", "c", "d", "e", "f"])
    // Prawdziwe dane płyną dalej w tle i nie wchodzą do wcięcia.
    c.received(snapshot(waiting: false))
    #expect(ids(c) == ["a", "b", "c", "d", "e", "f"])
    // Wyjście: wcięcie wraca do prawdziwych sesji i zwykłego zachowania (bez kursora — zwinięte).
    c.exitCustomize()
    #expect(c.customize == nil && c.store.customize == nil)
    #expect(c.viewState.presentation == .resting && c.viewState.body == nil)
    c.toggleKeepOpen()
    #expect(ids(c) == ["real-1"])
  }

  @Test func klikWPrzykladoweWierszeNicNieRobi() throws {
    let (c, posts) = try controller()
    let m = CustomizeNotchModel(store: c.layoutStore)
    c.enterCustomize(m)
    let before = posts.paths
    let a = WidgetHostRoot.actions(c.makeActions(), store: c.store)
    let line = try #require(c.viewState.body?.lines?.lines.first { $0.id == "c" })
    a.lineTap(line)
    a.pin("c")
    a.focus("c")
    a.answerOption("c", [0], "req-1")
    a.answerPart("c", [0], "req-1", 0)
    a.answerSend("c", "req-1", 0)
    a.permission("c", true, "req-1")
    a.bandTap()
    a.leftWing()
    a.plus()
    a.plusStart()
    a.endMarkClick("c", 1)
    #expect(posts.paths == before, "nic nie poszło do usługi")
    #expect(c.lastFocusRequest == nil && c.interaction.mode == .lines && c.interaction.pinOverrides.isEmpty && c.interaction.sends.isEmpty)
    #expect(c.customize === m && ids(c).first == "a")
    // Jedyny działający klik: szuflada „Others” sesji przykładowych.
    a.more()
    #expect(m.state.drawerOpen && c.viewState.body?.lines?.drawer.map(\.id) == ["g", "h", "i"])
    #expect(!c.interaction.othersOpen, "prawdziwa szuflada bez zmian")
    // Prawy klik (menu wiersza, pasa) połknięty; lewy idzie do bezczynnych akcji widoku.
    let right = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let left = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    #expect(c.gesture(right, at: CGPoint(x: 756, y: 960)) && !c.gesture(left, at: CGPoint(x: 756, y: 960)))
    // Poza trybem akcje widoku to znów akcje kontrolera.
    c.exitCustomize()
    let real = WidgetHostRoot.actions(c.makeActions(), store: c.store)
    real.more()
    #expect(c.interaction.othersOpen)
  }

  @Test func czekajacyLiczaSieINicNieOtwieraSieSamo() throws {
    let (c, _) = try controller()
    let m = CustomizeNotchModel(store: c.layoutStore)
    c.enterCustomize(m)
    #expect(m.waiting == 0 && CustomizeNotchCopy.waiting(m.waiting) == nil)
    // Prawdziwy agent zaczyna czekać na człowieka w czasie trybu: panel mówi o tym, wcięcie nic samo nie otwiera.
    c.received(snapshot(waiting: true))
    #expect(m.waiting == 1 && CustomizeNotchCopy.waiting(m.waiting) == "1 needs you — Done to see them")
    #expect(!c.machine.lineActive && c.interaction.mode == .lines)
    #expect(ids(c) == ["a", "b", "c", "d", "e", "f"])
    #expect(c.viewState.body?.lines?.open == nil)
    let panelHeight = m.panelSize.height
    #expect(panelHeight == CustomizeNotchLayout.panelSize(visible: 0, waiting: true).height)
    // Po „Done” czekający jest w prawdziwym wcięciu (nic nie zginęło).
    c.exitCustomize()
    c.toggleKeepOpen()
    #expect(Set(ids(c)) == ["real-1", "real-2"])
  }

  /// Karta pytania aplikacji (np. zgoda agenta przez `app.do`) w czasie trybu: nie stoi pod sesjami przykładowymi, ale
  /// liczy się do linii „N need you”, zostaje w kolejce i po „Done” jest znów na wcięciu z przyciskiem uzbrajanym od
  /// nowa (klik w „Done” nie trafia w zgodę). Propozycja po okresie używania nie wchodzi w czasie trybu.
  @Test func kartaAplikacjiWTrybieNieGinie() throws {
    let (c, _) = try controller()
    c.appAskSchedule = { _ in }
    var clock = 50_000
    c.appAsks.now = { clock }
    c.appAsks.canShow = { true }
    var got: [AppAskAnswer] = []
    let ask = AppAsk(id: "a1", from: AppOpsCaller(sid8: "sess0001", agent: .claude, folder: "site"),
                     spec: AgentOperations.spec(.remoteAccess))
    c.ask(ask) { got.append($0) }
    clock += AppAskQueue.armMs + 100
    #expect(c.viewState.body?.lines?.open != nil, "karta na wcięciu")
    #expect(c.appAsks.queue.armed(nowMs: clock), "przed trybem karta stoi uzbrojona")
    let m = CustomizeNotchModel(store: c.layoutStore)
    c.enterCustomize(m)
    #expect(ids(c) == ["a", "b", "c", "d", "e", "f"] && c.viewState.body?.lines?.open == nil)
    #expect(m.waiting == 1 && CustomizeNotchCopy.waiting(m.waiting) != nil, "karta aplikacji liczy się do „need you”")
    #expect(c.usageInputs(sound: false, banners: false).busy, "propozycja po okresie używania czeka do końca trybu")
    clock += 1_000
    c.exitCustomize()
    #expect(got.isEmpty && c.appAsks.queue.current?.ask.id == "a1", "po „Done” karta nadal czeka")
    #expect(!c.appAsks.queue.armed(nowMs: clock), "przycisk uzbraja się od nowa po powrocie karty")
    clock += AppAskQueue.armMs + 100
    #expect(c.appAsks.queue.armed(nowMs: clock))
  }

  /// Linia samoczynna stojąca w chwili wejścia w tryb schodzi niewidziana (jej termin nie biegnie pod sesjami
  /// przykładowymi) i wraca po „Done”; nowa linia w czasie trybu czeka w kolejce, nic nie pokazuje się pod przykładem.
  @Test func liniaSamoczynnaCzekaDoDone() throws {
    let (c, _) = try controller()
    c.showNoteText("Answer sent")
    #expect(c.machine.lineActive && c.autoLines.current != nil, "linia stoi przed trybem")
    let m = CustomizeNotchModel(store: c.layoutStore)
    c.enterCustomize(m)
    #expect(!c.machine.lineActive && c.autoLines.current == nil && c.autoLines.pending.count == 1)
    #expect(c.interaction.mode == .lines && ids(c) == ["a", "b", "c", "d", "e", "f"])
    c.exitCustomize()
    #expect(c.machine.lineActive && c.autoLines.current != nil && c.autoLines.pending.isEmpty, "po „Done” linia wraca")
    #expect(c.interaction.mode == .auto)
  }

  /// Klik, który nic nie otworzył, zawsze mówi dlaczego: w spoczynku, na liście, przy rozłożonym pytaniu i przy stojącej
  /// linii samoczynnej; każdy kolejny klik też.
  @Test func odmowaZawszeZPowodem() throws {
    let why = try #require(AgentFocus.notice(.declined(reason: "background")))
    func widac(_ c: WidgetController) -> Bool {
      guard c.machine.presentation == .expanded, let b = c.viewState.body?.lines else { return false }
      let auto = b.auto.map { [$0.sentence, $0.face?.status] } ?? []
      return b.looseNote == why || auto.contains(why) || b.lines.contains { $0.face?.status == why }
    }
    let stany: [(String, Bool, (WidgetController) -> Void)] = [
      ("spoczynek", false, { _ in }), ("lista", false, { $0.toggleKeepOpen() }),
      ("rozłożone pytanie", true, { $0.setMode(.open("real-2")) }),
      ("pytanie przy trzymanej liście", true, { $0.toggleKeepOpen(); $0.setMode(.open("real-2")) }),
      ("inna linia", false, { $0.showNoteText("Answer sent") }),
    ]
    for (nazwa, pytanie, stan) in stany {
      let (c, _) = try controller()
      c.focusClient = AgentFocusClient { _, _, done in
        done(200, Data(#"{"result":"elsewhere","reason":"background"}"#.utf8))
      }
      c.received(snapshot(waiting: pytanie))
      stan(c)
      for i in 1...3 {
        c.enterTerminalPublic("real-1")
        #expect(widac(c), "\(nazwa), klik \(i): \(c.interaction.mode) \(String(describing: c.viewState.body?.lines?.auto))")
      }
    }
  }

  /// Bez ekranu dla wcięcia (zero ekranów, zamknięta klapa i tylko ekran węższy niż 1024 pt) pozycja „Customize
  /// notch…” w menu sygnetu jest wyszarzona, zamiast nic nie robić po kliknięciu.
  @Test func bezEkranuPozycjaMenuWyszarzona() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let src = try String(contentsOf: root.appendingPathComponent("Sources/moduleONE/App/StatusMenu.swift"), encoding: .utf8)
    #expect(src.contains("case #selector(customizeNotch(_:)): return CustomizeNotchMode.available()"))
    let small = NotchScreenInfo(displayID: 2, isBuiltin: false, frame: CGRect(x: 0, y: 0, width: 800, height: 800),
                                safeAreaTop: 0, auxiliaryTopLeft: nil, auxiliaryTopRight: nil, menuBarHeight: 24)
    #expect(NotchScreenPick.choose([]) == nil && NotchScreenPick.choose([small]) == nil)
    #expect(NotchScreenPick.choose([Self.screen]) != nil)
  }

  @Test func wejsciaWlaczajaTrybBezOkna() throws {
    let (c, _) = try controller()
    let store = c.layoutStore
    CustomizeNotchMode.widget = { c }
    CustomizeNotchMode.store = store
    var started = 0
    CustomizeNotchMode.startWidget = { _ in started += 1 }
    CustomizeNotchMode.widgetWanted = { nil }
    defer {
      CustomizeNotchMode.end()
      CustomizeNotchMode.widget = { .shared }
      CustomizeNotchMode.store = .shared
    }
    #expect(!CustomizeNotchMode.showsPanel, "w testach panel nie powstaje")
    #expect(CustomizeNotchMode.show())
    let mode = try #require(CustomizeNotchMode.current)
    #expect(c.customize === mode.model)
    // Panel obok wcięcia: po prawej, góra na górze skorupy, nie wyżej niż pasek menu (bez Docka: ramka ekranu bez
    // paska menu, ekran testowy nie istnieje w AppKit).
    let placed = try #require(mode.placed)
    let visible = WidgetController.visibleFrame(try #require(NotchGeometry(screen: Self.screen)))
    #expect(placed.side == .right && visible.contains(placed.frame))
    #expect(placed.frame.maxY == visible.maxY && placed.frame.width == CustomizeNotchLayout.panelWidth)
    #expect(placed.frame.minX > 756, "na prawo od środka wcięcia")
    // Menu sygnetu i Settings › Notch: ten sam tryb (bez drugiego wejścia, bez okna).
    #expect(CustomizeNotchMode.show())
    #expect(CustomizeNotchMode.current === mode)
    #expect(started == 1, "widget testowy nie był uruchomiony: start na czas trybu, raz")
    // „Done” kończy tryb: prawdziwe wcięcie, bez panelu.
    mode.model.close()
    #expect(CustomizeNotchMode.current == nil && c.customize == nil && c.store.customize == nil)
    // Wszystkie wejścia wołają tryb, okna „customize” nie ma.
    #expect(!WindowKind.allCases.map(\.rawValue).contains("customize"))
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    for f in ["Sources/moduleONE/App/StatusMenu.swift", "Sources/moduleONE/Settings/SettingsWindow.swift"] {
      let src = try String(contentsOf: root.appendingPathComponent(f), encoding: .utf8)
      #expect(src.contains("CustomizeNotchMode.show("), "\(f)")
      #expect(!src.contains("CustomizeNotchWindow"), "\(f)")
    }
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/moduleONE/Customize/CustomizeNotchWindow.swift").path))
  }

  @Test func zamkniecieIZnikniecieWcieciaKonczaTryb() throws {
    let (c, _) = try controller()
    CustomizeNotchMode.widget = { c }
    CustomizeNotchMode.store = c.layoutStore
    CustomizeNotchMode.startWidget = { _ in }
    CustomizeNotchMode.widgetWanted = { nil }
    defer {
      CustomizeNotchMode.end()
      CustomizeNotchMode.widget = { .shared }
      CustomizeNotchMode.store = .shared
    }
    // „×” (ta sama akcja co „Done” w trybie z menu).
    CustomizeNotchMode.show()
    CustomizeNotchMode.current?.model.close()
    #expect(!CustomizeNotchMode.isOn && c.customize == nil)
    // Bez ekranu dla wcięcia tryb się nie włącza (i nie ma okna zapasowego).
    let bare = WidgetController()
    CustomizeNotchMode.widget = { bare }
    #expect(!CustomizeNotchMode.show() && !CustomizeNotchMode.isOn)
  }

  /// Panel z pytaniami nigdy nie bierze klawiatury ani nie aktywuje aplikacji (nieaktywujący, nie kluczowy, nie
  /// główny); tworzony, ale nie pokazywany.
  @Test func panelBezKlawiatury() {
    let p = CustomizeNotchPanel(model: CustomizeNotchModel(store: NotchLayoutStore(storage: nil)))
    #expect(!p.canBecomeKey && !p.canBecomeMain && p.styleMask.contains(.nonactivatingPanel))
    #expect(p.level == NotchPanel.level && !p.isVisible)
  }
}
