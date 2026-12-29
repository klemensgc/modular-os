// Kontroler widgetu (WP-DESKTOP DT-4…DT-7, DT-13): spina obserwatora ekranów (`WidgetScreenWatcher`), maszynę stanów
// (`WidgetStateMachine`, MOCore), panel (`NotchPanel`) z widokiem SwiftUI (`WidgetView`), odczyt demona
// (`AgentsPoller` → `WidgetModel`), kolejkę alarmów (`AlarmFlow` + `AlarmController`, ack) i pamięć długości tury.
// Jeden zegar na terminy maszyny (najechanie, łaska, linia samoczynna). Wszystko na wątku głównym.
//
// Wpięcie (robi integrator, K0-29: jeden pisarz `AppDelegate`): `WidgetController.shared.start(port:)` po
// `startModule()` i przed `AppUpdater.shared.start()`; `WidgetController.shared.stop()` w `stopModule()` przed
// zatrzymaniem koordynatora. Klik w agenta prowadzi do jego terminala (UX1 P1: `POST /api/focus` z `open:false` przez
// `AgentFocusClient`; terminal w Obsidianie → Obsidian na wierzch, brak terminala → notka na 4 s, widget zostaje).
//
// Kierunek A „Jedna linia” (WP-MINIMAL-A; demon z polem `mine`):
// - treść = linie 26 pt (`WidgetLines`, MOCore): najechanie → do 3 linii wg pilności + „More · N”; „More” podmienia
//   treść (filtry, pełna lista, Recent, Clear finished); klik w linię z pytaniem albo zgodą rozkłada TYLKO ją (łaska
//   400 ms po zjechaniu); reszta linii = terminal agenta. Pod kursorem jedyna kontrolka: pinezka Follow;
// - sam z siebie widget pokazuje najwyżej jedną linię na 4 s (`WidgetAutoLines`): alarm, koniec ważnego workflowu,
//   powrót, notki. Kursor wstrzymuje. Bez OK: powrót potwierdza się sam po linii widzianej
//   (`POST /api/away/ack`), koniec workflowu zostaje znakiem w pasie do wejścia w terminal (sukces sam po 10 min);
// - narzędzia w prawym kliku (`WidgetMenus.swift`): linia (Follow · Stop turn · Close), kropka i wiersz śledzonych (Follow · Keep open · Customize…), pas (Talk to Glauka ·
//   Keep open · Customize…), chip (Follow projektu);
// - rozmowa z Glauką otwarta → najechanie nie rozwija linii (sowa i linie nigdy razem).
// Demon sprzed R2 (bez `mine`): treść `ExpandedView` jak dawniej, alarm rozwija na `WidgetTiming.alarmMs`.
//
// R3 (W1, kontrakt R3 §9; S1–S6): skupienie (przeciąganie kropki taba, „Focus” / „Unfocus” w menu),
// lewe skrzydło (`WidgetLeftWing.compose`), „Stop turn” (`POST /api/interrupt`, teraz w menu), lease widza tylko przy
// rozłożonej linii z pytaniem/zgodą (`POST /api/viewer` co 8 s). FOLLOW (WP-FOLLOW-CUSTOMIZE §2–§5):
// pinezka = Follow, przeciąganie kropek, strony pasa z `widget-settings.json`, filtr projektu (teraz za „More”).
//
// Tryb dopasowania (WP-NOTCH-DOPASOWANIE §8, decyzja 6a; `CustomizeNotchMode`): wcięcie rozwinięte bez względu na
// maszynę, treść = sesje przykładowe (`CustomizeNotchDemo.viewState`) z podpisem „Sample sessions”, akcje widoku
// bezczynne (`CustomizeNotchActions`), prawy klik i gesty pasa połknięte, linie samoczynne czekają w kolejce, klawiatura
// panelu zabrana. Prawdziwe sesje dalej płyną z usługi (model, kolejki, alarmy) — po „Done” wcięcie liczy je od nowa.
//
// Dziennik (K0-32): tylko klasy, bez nazw agentów, identyfikatorów, tekstów i nazw ekranów: `widget.show|hide`,
// `widget.daemon up|down`, `widget.alarm expand|line|quiet|no-bell`, `widget.focus ok app=<klasa>|<klasa>`,
// `widget.line show <rodzaj>|end`, `widget.wfend line|quiet|seen <via> <klasa>`, `widget.away line|ack <klasa>`,
// `widget.pin|answer|permission|focus-tab|interrupt|dismiss|tidy <klasa>`, `widget.lease ready=0|1`,
// `widget.focusmode …`, `widget.follow …`, `widget.filter set|clear|expired`, `widget.menu <rodzaj>`.
import AppKit
import Combine
import MOCore
import SwiftUI

final class WidgetController {
  static let shared = WidgetController()

  /// Bieżący model (pusty, gdy demon nie działa).
  /// Każda zmiana modelu ustawia opóźnienie najechania trybu (TEMPO 16.11: w obu trybach 0).
  private(set) var model: WidgetModel = .empty {
    didSet { machine.setHoverDelay(WidgetTiming.hoverDelayMs(mine: model.isMine)) }
  }
  private(set) var link: AgentsLink = .connecting
  private(set) var geometry: NotchGeometry?
  private(set) var machine = WidgetStateMachine()
  private(set) var flow = AlarmFlow()
  private(set) var turns = WidgetTurnMemory()
  /// Licznik akcji obserwowanego (iskra linii postępu, ANIM).
  private(set) var pulse = WidgetWingPulse()
  /// Stan widoku (to, co rysuje SwiftUI).
  private(set) var viewState = WidgetViewState.empty
  /// Zmiana modelu, łączności albo prezentacji (diagnostyka, testy palcem).
  var onUpdate: (() -> Void)?
  /// „Open board” (tylko tryb z tablicą testową, UX1 P2, treść sprzed R2).
  var onOpenBoard: ((_ agentId: String?) -> Void)?
  /// Migawka dla menu paska (WP-ONBOARDING2 §3.5): każda odebrana, nil przy zerwaniu łącza i przy `stop()`.
  var onSnapshotForMenu: ((AgentsSnapshot?) -> Void)?
  /// Wiersze agentów dla śladów sterowania z innego Twojego Maca (pusta lista przy zerwaniu łącza i przy `stop()`).
  var onAgents: (([WidgetAgent]) -> Void)?
  /// Wiersze pochodzenia po id agenta (Mac docelowy); bez Multiplayera puste, więc lista rysuje się jak dotąd.
  var trailOrigins: () -> [String: WidgetLineOrigin] = { [:] }
  /// Okno tablicy wolno otworzyć (tryb `testBoard`). Ustawia integrator.
  var boardAvailable = false { didSet { if boardAvailable != oldValue { refresh() } } }
  /// Klient fokusu terminala agenta (UX1 P1); podmiana tylko w testach ręcznych.
  var focusClient: AgentFocusClient?
  /// Ostatnie żądanie fokusu (identyfikator agenta) — diagnostyka i testy palcem.
  private(set) var lastFocusRequest: String?
  /// Ludzie ze stanu silnika (wiersze nad agentami i głowa przy wcięciu); testy podstawiają własne łącze.
  lazy var engine: EngineLink = .shared
  /// Karty osób (WP-KARTA-PYTANIA): propozycje superagenta do kliknięcia.
  private(set) lazy var personCards: PersonCards = {
    let c = PersonCards()
    c.engine = { [weak self] in self?.engine ?? .shared }
    c.agents = { [weak self] in self?.link == .up ? self?.everyAgent : nil }
    c.onChange = { [weak self] in
      self?.syncPersonCards()
      self?.refresh()
    }
    c.onSay = { [weak self] text, session in self?.showNote(text, agentId: session.flatMap { self?.agent(session: $0)?.id }) }
    return c
  }()
  /// Wszystkie sesje z nazwami człowieka, także Codexa przy wyłączonym dodatku: polecenie może iść i tam.
  private var everyAgent: [WidgetAgent]?
  /// Wiersze ludzi z chwili rozwinięcia: lista nie rusza się pod kursorem.
  private var heldPeople: Set<String>?
  /// Kolejność sów z tego rozwinięcia: sowa nie ucieka spod kursora.
  private var heldOwls: [String] = []
  /// Sesja superagenta zdjęta z bieżącej listy.
  private var dotSession: String?
  /// Notka po kliknięciu (§4.10; treść sprzed R2: w wierszu Glauki), znika po 4 s.
  private var note: WidgetNote?
  private var noteClear: DispatchWorkItem?
  /// Klik w mikrofon komendanta (treść sprzed R2, DT-8; K0-82: tylko klik).
  /// Docelowa skorupa (układ ekranu) po każdej zmianie ramki, poszerzona do zasięgu rozwinięcia
  /// (`NotchGeometry.figureShell`); nil = widget schowany (dymek głosu, DT-22).
  var onShellFrame: ((CGRect?) -> Void)?
  /// Miejsce prawej powierzchni: ekran, dół pasa i prawa krawędź skorupy rozłożonej; nil = widget schowany.
  var onSurfaceAnchor: ((RightSurfaceAnchor?) -> Void)?
  /// Widget schowany (stop, ekran bez wcięcia): tor głosu anuluje nagranie i chowa dymek (DT-22).
  var onHidden: (() -> Void)?
  /// Przypięcie na czas dyktowania założył kod, nie człowiek (zdejmujemy je po dyktowaniu).
  private var autoPinned = false

  let store = WidgetStore()
  private let watcher = WidgetScreenWatcher()
  private var visibilityObserver: UUID?
  private var panel: NotchPanel?
  private var poller: AgentsPoller?
  private var acker: AlarmController?
  private var deadline: DispatchWorkItem?
  private var shrink: DispatchWorkItem?
  private var started = false
  /// Pierwsza migawka po starcie nie rozwija widgetu dla starych alarmów (`WidgetModel.newAlarms`).
  private var lastSnapshotModel: WidgetModel?

  // MARK: treść kierunku A
  /// Stan interakcji (linia pod kursorem, tryb treści, wysyłki, nadpisania pinezek).
  private(set) var interaction = WidgetInteraction()
  /// „+” przy kropkach: tekst do superagenta albo nowy agent w folderze (`PlusAgentDriver`).
  lazy var plus: PlusAgentDriver = {
    let d = PlusAgentDriver()
    d.onChange = { [weak self] in self?.plusChanged() }
    d.engine = { [weak self] in self?.engine ?? .shared }
    d.openSuperagent = { [weak self] done in self?.openSuperagent(from: .plus, done: done) }
    d.onSay = { [weak self] in self?.showNote($0) }
    return d
  }()
  /// Ostatnia migawka (przeliczenie modelu po nadpisaniu pinezki bez czekania na demona).
  private var lastSnapshot: AgentsSnapshot?
  /// Model z migawki bez nadpisań (do porównań i alarmów).
  private var rawModel: WidgetModel = .empty
  /// Akcje linii (pin, answer, permission, focus-tab, …); podmiana tylko w testach ręcznych.
  var commands: WidgetCommandClient?
  private var workflows = WidgetWorkflowMemory()
  private var hoverIntent = WidgetHoverIntent()
  /// Ramki linii (układ hosta panelu, y w dół): najechanie (pinezka) i prawy klik.
  private var rowFrames: [String: CGRect] = [:]
  /// Ramki całych kart pytania albo zgody (osobny klucz widoku; tylko prawy klik w tło karty).
  private var cardFrames: [String: CGRect] = [:]
  private var overrideClear: [String: DispatchWorkItem] = [:]
  private var sendClear: [String: DispatchWorkItem] = [:]
  private var blinkClear: DispatchWorkItem?
  /// Linia samoczynna: kolejka i priorytety (MOCore), linia na ekranie.
  private(set) var autoLines = WidgetAutoLines()
  /// PYTANIE-OD-RAZU: agent, którego linia samoczynna stoi od razu rozłożona (nil = brak), klucz jego pytania,
  /// licznik zignorowań i odłożone pokazanie następnej linii (odstęp `autoOpenGapMs`).
  private var autoOpenId: String?
  private var autoOpenKey = ""
  private var autoOpenMemory = WidgetAutoOpenMemory()
  /// Chwila pokazania rozłożonej linii samoczynnej (uzbrojenie akcji po `autoOpenArmMs`).
  private var autoOpenShownAt = 0
  /// Użytkownik pokazał, że patrzy na rozłożoną linię samoczynną (kursor w skorupie); do tej chwili bez lease widza.
  private var autoOpenSeen = false
  private var autoGap: DispatchWorkItem?
  /// Pytanie aplikacji przy wcięciu (`AppAskPresenting`): kolejka kart z zegarem ciągłym (`askClockMs`, biegnie także
  /// w czasie uśpienia Maca, jak termin usługi). Karta stoi tylko przy włączonym widgecie z ekranem (wcięcie albo pas
  /// zastępczy); inaczej `noNotch` od razu.
  lazy var appAsks: AppAskDesk = {
    let d = AppAskDesk(now: { WidgetController.askClockMs() }, canShow: { [weak self] in
      guard let self else { return false }
      return AppAskPlace.canShow(widgetRunning: self.started,
                                 screen: self.geometry == nil ? .none : (self.geometry?.isVirtual == true ? .virtualBand : .notch))
    })
    d.onChange = { [weak self] in self?.appAskChanged() }
    d.onTrail = { [weak self] t in self?.showNote(t) }
    return d
  }()
  private var appAskTick: DispatchWorkItem?
  /// Planuje następne odliczanie kart (co 250 ms); testy podmieniają, żeby jedyną drogą do terminu było wybudzenie.
  var appAskSchedule: (DispatchWorkItem) -> Void = { item in
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: item)
  }
  /// Obserwator wybudzenia Maca (karty po terminie dostają `timeout` od razu po wybudzeniu).
  private var appAskWake: (center: NotificationCenter, token: NSObjectProtocol)?
  /// Wiersze zdania i treści karty zmierzone krojem (id prośby → wiersze).
  private var appAskLines: [String: (sentence: Int, card: Int)] = [:]
  /// Propozycja dźwięku i banerów po okresie używania (`UsageOffer`): licznik lokalny (UserDefaults; w testach pamięć),
  /// zegar i kalendarz, odczyt sygnałów, „Turn on” i odłożone sprawdzenie (testy podmieniają).
  lazy var usageOffer = UsageOfferStore(storage: TestRun.isActive ? MemoryFlagStorage() : UserDefaults.standard)
  var usageNow: () -> Double = { Date().timeIntervalSince1970 }
  var usageCalendar = Calendar.current
  /// Dźwięk (ustawienie aplikacji) i banery (reguły usługi, `GET /api/settings`); nil = odczyt banerów nieudany.
  var usageSignals: (@escaping (_ sound: Bool, _ banners: Bool?) -> Void) -> Void = { done in
    let sound = WidgetSettingsStore.app.value.soundsOn
    guard !TestRun.isActive else { return done(sound, nil) }
    LocalHTTP.shared.get(port: AppConfig.paths.port, path: "/api/settings", headers: ["X-MC-Dock": "1"], timeoutMs: 2_000) { r in
      var banners: Bool?
      if case let .response(200, body) = r { banners = NotificationRules.decode(body)?.banners }
      DispatchQueue.main.async { done(sound, banners) }
    }
  }
  /// „Turn on”: włącza to, co wyłączone, tymi samymi drogami co Settings › Notch; `done(true)` dopiero po
  /// potwierdzonym zapisie (dźwięk: ustawienie aplikacji po zapisie; banery: reguły z odpowiedzi usługi).
  var usageTurnOn: (_ sound: Bool, _ banners: Bool, _ done: @escaping (Bool) -> Void) -> Void = { sound, banners, done in
    if sound { SettingsApply.shared.setSounds(true) }
    let soundOk = !sound || WidgetSettingsStore.app.value.soundsOn
    guard banners else { return done(soundOk) }
    SettingsApply.shared.setBanners(true) { rules, _ in
      DispatchQueue.main.async { done(soundOk && rules?.banners == true) }
    }
  }
  var usageSchedule: (TimeInterval, DispatchWorkItem) -> Void = { s, item in
    DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: item)
  }
  private var usageCheck: DispatchWorkItem?
  /// Dyktowanie odpowiedzi do agenta z wiersza głosu: `WidgetVoice` przejmuje mikrofon, wynik idzie do `answerText`.
  var onAnswerMic: ((_ agentId: String, _ requestId: String?) -> Void)?
  /// Jak długo nadpisanie pinezki czeka na potwierdzenie demona.
  static let pinOverrideMs = 4_000

  // MARK: FOLLOW — stan
  private var followOverrides = WidgetFollowOverrides()
  private var followTimer: DispatchWorkItem?
  private var filterMemory = WidgetFilterMemory()
  /// Ustawienia aplikacji (strony pasa, filtr). nil przed startem = `WidgetSettingsStore.app`; uprząż podaje własny plik.
  var settingsStore: WidgetSettingsStore?
  private var settingsObserver: UUID?
  private(set) var sides: WidgetSides = .default
  private(set) var filterProject: String?
  /// Ramki chipów (układ hosta panelu, y w dół): prawy klik w chip → Follow projektu.
  private var chipFrames: [String: CGRect] = [:]
  /// „Customize…” z menu; domyślnie Settings › Customize.
  var onCustomize: (() -> Void)?

  // MARK: tryb dopasowania — stan
  /// Tryb dopasowania: wcięcie pokazuje sesje przykładowe tego modelu (nil = zwykłe wcięcie).
  private(set) var customize: CustomizeNotchModel?
  /// Skorupa w trybie dopasowania (ramka ekranu) i widoczny obszar jej ekranu (bez paska menu i Docka): panel z
  /// pytaniami staje obok.
  var onCustomizeShell: ((_ shell: CGRect, _ visible: CGRect) -> Void)?
  /// Wcięcie zniknęło w trybie dopasowania (brak ekranu, zatrzymanie widgetu): tryb się kończy.
  var onCustomizeLost: (() -> Void)?
  /// Widget wystartował (`start`), a nie zatrzymał się.
  var isStarted: Bool { started }

  // MARK: pełny widok (ROZSTRZYGNIECIA 46) — stan
  /// Strona w skorupie: powstaje przy pierwszym otwarciu i żyje dalej, także schowana.
  private(set) var fullPage: FullViewPage?
  var makeFullPage: () -> FullViewPage = { FullViewPage() }
  /// „Reduce motion” systemu: skorupa i strona zmieniają się wtedy bez ruchu.
  var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  private(set) var pageKeyboard = PageKeyboard()
  private var pageKeyboardTick: DispatchWorkItem?
  /// Odsłonięcie strony po rozrośnięciu skorupy albo zwężenie skorupy po zgaśnięciu strony.
  private var fullStep: DispatchWorkItem?
  private var fullCloses = false
  private let escapeKeys = GlaukaHotkeyRegistrar(id: GlaukaHotkey.fullViewEscapeId)
  private(set) var takesEscape = false
  private var outsideClick = OutsideClick()
  private var outsideMonitors: [Any] = []
  private var fileCarry = FileCarry()
  private var fileStands: DispatchWorkItem?
  /// Karta oprowadzenia stoi pod wcięciem (testy podmieniają).
  var tourUp: () -> Bool = { TourController.shared.card != nil }
  private var outsideApp: NSObjectProtocol?
  /// Poprzednia ramka była pełnym widokiem (ruch z niego też szanuje „Reduce motion”).
  private var framedFull = false

  // MARK: oprowadzenie (K0-130)
  /// Po każdym przeliczeniu: panel oprowadzenia ustępuje rozwiniętemu wcięciu i wraca, gdy ono spoczywa.
  var onRest: (() -> Void)?
  /// Zwinięte (albo wyłączone) i bez trybu dopasowania.
  var atRest: Bool { machine.presentation == .resting && customize == nil }
  /// Pas w spoczynku na ekranie; nil = wcięcia nie widać. Karta oprowadzenia jest co najmniej tak szeroka.
  var restingShell: CGRect? {
    geometry.map { $0.restingShell(left: $0.wingWidth(viewState.leftWing), right: $0.wingWidth(viewState.rightWing)) }
  }
  /// Linia samoczynna stoi albo czeka w kolejce.
  var hasAutoLine: Bool { machine.lineActive || autoLines.current != nil || !autoLines.pending.isEmpty }

  // MARK: R3 — stan
  private var focusOverrides = WidgetFocusOverrides()
  private var focusTimer: DispatchWorkItem?
  private var drag: WidgetTabDrag?
  private var endTracker = WidgetWorkflowEndTracker()
  /// Okna agentów czekające na człowieka (`asks`): każde nowe pokazuje się od razu, niezależnie od śledzenia i tury.
  private var askTracker = WidgetAskTracker()
  /// Końce obejrzane lokalnie, zanim demon to potwierdzi, i końce potwierdzone automatycznie (10 min).
  private var endSeenLocal: Set<String> = []
  private var autoSeenSent: Set<String> = []
  /// Znaki workflowów zdjęte z pasa (dwuklik, „Dismiss”): stan lokalny, biegnący przebieg wraca jako znak końca.
  private(set) var hiddenWorkflows = WidgetHiddenWorkflows()
  /// Agenci i grupy zbyci „Hide” (stan lokalny, plik obok ustawień widgetu; w testach tylko w pamięci).
  lazy var hiddenAgents: WidgetHiddenAgentsStore = WidgetHiddenAgentsStore(
    path: TestRun.isActive ? nil : WidgetHiddenAgentsStore.path(inDockDir: AppConfig.paths.dir), nowMs: Double(WidgetController.nowMs()))
  /// Ustawienia wcięcia („Customize your notch”, menu sygnetu): silniki, kolejność, ciche, „+”, części wiersza. W testach
  /// tylko w pamięci (bez `UserDefaults`). Zmiana przelicza wcięcie od razu (zamrożona lista od nowa).
  lazy var layoutStore: NotchLayoutStore = {
    let s = TestRun.isActive ? NotchLayoutStore(storage: nil) : NotchLayoutStore.shared
    self.appliedLayout = s.value
    s.observe { [weak self] in self?.layoutChanged() }
    return s
  }()
  /// Układ, z którym wcięcie ostatnio przeliczyło listę: zapis bez zmiany układu nie rusza zamrożonej listy pod kursorem.
  private var appliedLayout: NotchLayout?
  /// Własne nazwy sesji (ołówek przy wierszu, 2.14.1): stan lokalny, plik obok ustawień widgetu (w testach tylko
  /// w pamięci). Jedno źródło nazw dla wcięcia i menu sygnetu (`AgentsSnapshot.withNames`).
  lazy var sessionNames: WidgetSessionNamesStore = WidgetSessionNamesStore(
    path: TestRun.isActive ? nil : WidgetSessionNamesStore.path(inDockDir: AppConfig.paths.dir), nowMs: WidgetController.wallMs())
  /// Zegar ścienny w ms (ostatnie zobaczenie własnej nazwy przeżywa restart, więc nie zegar monotoniczny).
  static func wallMs() -> Double { Date().timeIntervalSince1970 * 1000 }
  /// Ostatnia migawka przed własnymi nazwami (przeliczenie po zmianie nazwy bez czekania na usługę).
  private var namelessSnapshot: AgentsSnapshot?
  /// Ostatnia migawka przed ukryciem (przeliczenie po „Hide” / „Show” bez czekania na usługę).
  private var unhiddenSnapshot: AgentsSnapshot?
  /// Wiersze ukryte w ostatniej migawce.
  private(set) var hiddenRows: Set<String> = []
  /// Sesje zamknięte przez człowieka gestem listy („Close”, „clear finished”), do nowej aktywności (`session.place`).
  private(set) var closedSessions: Set<String> = []
  /// Sesje, których wyciszenie (dźwięk i baner) poszło do usługi; po utracie łącza wysyłane od nowa.
  private(set) var mutesSent: Set<String> = []
  /// Menu prawego kliku: domyślnie pod kursorem; testy podmieniają, żeby przechwycić menu bez pętli menu.
  var presentMenu: ((NSMenu, NSEvent) -> Void)?
  /// Nieobecności, dla których już była linia powrotu.
  private var awayShown: Set<String> = []
  private var awayMonitors: [Any] = []
  private var lease = WidgetLeaseSchedule()
  private var leaseTimer: DispatchWorkItem?
  /// Stały identyfikator widza na uruchomienie aplikacji (lease widgetu, S6).
  let viewerId = WidgetLease.viewerId(random: UInt64.random(in: UInt64.min...UInt64.max))
  private var wasExpanded = false
  private var wasLine = false
  private let bridge = WidgetR3Bridge.shared
  private var bridgeSubs: [AnyCancellable] = []
  /// STYK (runda 3): Look z kliknięcia jest na ekranie (pierwszeństwo przed linią samoczynną, `WidgetGlaukaYield`).
  private var glaukaCardUp = false
  /// WIDGET-R4: Glauka słucha (przycisk Glauki): transkrypcja na żywo; nil = nie słucha.
  private var glaukaHeard: String?

  /// Zegar monotoniczny w ms (jak `Touch.now()`).
  private static func nowMs() -> Int { Int(ProcessInfo.processInfo.systemUptime * 1000) }

  /// Zegar kart pytania aplikacji w ms: ciągły, biegnie także w czasie uśpienia Maca (`systemUptime` wtedy stoi, a
  /// usługa liczy swój termin dalej).
  static func askClockMs() -> Int { Int(clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000) }

  /// Start (idempotentny). `port` czytany przy każdym odczycie (np. `AppConfig.paths.port`).
  func start(port: @escaping () -> Int) {
    guard !started else { return }
    started = true
    usageOffer.update { UsageOffer.launched(&$0, now: usageNow()) }
    observeWake(NSWorkspace.shared.notificationCenter)
    // WIDGET-R4: wysokość linii (26 / 44 pt) z pomiaru krojem linii, nie z szacunku znakami.
    WidgetLineFit.measure = WidgetController.measureLineText
    let p = AgentsPoller.live(port: port)
    p.onSnapshot = { [weak self] snapshot in
      WidgetR3Bridge.shared.onSnapshot?(snapshot)
      self?.received(snapshot.agents)
    }
    p.onLinkChange = { [weak self] l in self?.linkChanged(l) }
    poller = p
    acker = AlarmController.live(port: port)
    if focusClient == nil { focusClient = AgentFocusClient.live(port: port) }
    if commands == nil { commands = WidgetCommandClient.live(port: port) }
    commands?.viewerId = viewerId
    plus.port = port
    attachSettings()
    // „Fit to notch” zmienia geometrię. Zmiana widoczności odświeża samą zawartość.
    visibilityObserver = NotchVisibilityStore.shared.observe { [weak self] in
      guard let self else { return }
      let before = self.watcher.current
      self.watcher.refresh()
      if before == self.watcher.current { self.refresh() }
    }
    // „Customize your notch” i przełączniki w menu sygnetu: obserwator zakłada `layoutStore` przy pierwszym użyciu.
    _ = layoutStore
    p.filter = filterProject
    subscribeBridge()
    watcher.onChange = { [weak self] g in self?.screenChanged(g) }
    watcher.start()
    if geometry == nil { log("widget.hide reason=\(watcher.lastAbsence?.rawValue ?? "no-screen")") }
    if geometry?.isVirtual == true { log("widget.virtual reason=\(watcher.lastAbsence?.rawValue ?? "no-notch")") }
    p.start()
  }

  /// Stop (idempotentny): chowa panel, zatrzymuje odczyty i zegary.
  func stop() {
    guard started else { return }
    started = false
    personCards.engine().noCards()
    if customize != nil { onCustomizeLost?() }
    exitCustomize()
    usageCheck?.cancel()
    usageCheck = nil
    appAsks.drop(.noNotch)
    poller?.stop()
    poller = nil
    acker = nil
    if let id = visibilityObserver { NotchVisibilityStore.shared.removeObserver(id) }
    visibilityObserver = nil
    watcher.stop()
    deadline?.cancel()
    deadline = nil
    shrink?.cancel()
    shrink = nil
    noteClear?.cancel()
    noteClear = nil
    note = nil
    plus.linkLost()
    panel?.acceptsKeys = false
    machine.handle(.collapse, now: WidgetController.nowMs())
    panel?.hide()
    if geometry != nil { log("widget.hide reason=stopped") }
    geometry = nil
    model = .empty
    flow.reset()
    turns = WidgetTurnMemory()
    pulse = WidgetWingPulse()
    lastSnapshotModel = nil
    autoPinned = false
    resetInteraction()
    lastSnapshot = nil
    namelessSnapshot = nil
    unhiddenSnapshot = nil
    onSnapshotForMenu?(nil)
    onAgents?([])
    rawModel = .empty
    workflows = WidgetWorkflowMemory()
    if lease.lastReady == true { commands?.viewer(id: viewerId, ready: false) }
    resetR3()
    bridgeSubs = []
    if let id = settingsObserver { settingsStore?.removeObserver(id) }
    settingsObserver = nil
    refresh()
    onShellFrame?(nil)
    onSurfaceAnchor?(nil)
    onHidden?()
  }

  // MARK: FOLLOW — ustawienia aplikacji (strony, filtr)

  private func attachSettings() {
    let st = settingsStore ?? WidgetSettingsStore.app
    settingsStore = st
    applySettings(st.value)
    if settingsObserver == nil {
      settingsObserver = st.observe { [weak self] v in DispatchQueue.main.async { self?.applySettings(v) } }
    }
  }

  private func applySettings(_ v: WidgetSettings) {
    var changed = false
    if v.sides != sides { sides = v.sides; changed = true }
    if v.filterProject != filterProject {
      filterProject = v.filterProject
      filterMemory.reset()
      poller?.filter = v.filterProject
      changed = true
    }
    if changed { refresh() }
  }

  /// Wybór chipa: nil = „All”. Zapis na tym Macu (`filterProject`), odczyt od razu z `&filter=`.
  func setFilter(_ id: String?) {
    let next = (id?.isEmpty ?? true) ? nil : id
    log("widget.filter \(next == nil ? "clear" : "set")")
    filterProject = next
    filterMemory.reset()
    poller?.filter = next
    settingsStore?.update { $0.filterProject = next }
    interaction.hoverRow = nil
    // Wybór filtra to nowa intencja: linie i „More” układają się od nowa (zamrożenie z poprzednim filtrem znika).
    interaction.freeze = WidgetLineFreeze()
    refresh()
  }

  /// Zwinięcie z kodu (np. „Open board”, skok do terminala).
  func collapse() {
    autoPinned = false
    send(.collapse)
  }

  /// Podgląd z onboardingu („Show me in the notch”): demon z `mine` — lista linii na 4 s; stary demon — jak alarm.
  func previewExpand() {
    guard model.isMine, geometry != nil else { send(.alarm); return }
    interaction.mode = .lines
    send(.line(untilMs: WidgetController.nowMs() + WidgetLineTiming.autoMs))
  }

  /// Otwarcie z menu jest jawne. Tylko podgląd w przewodniku ma zniknąć po kilku sekundach.
  func showAgentsFromMenu() {
    // „Show agents” ma pokazać prawdziwe sesje nawet przy otwartym podglądzie dopasowania.
    customize?.close()
    guard geometry != nil else { return }
    if machine.full { panel?.show(raise: true); return }
    autoPinned = false
    if !machine.isPinned { toggleKeepOpen() }
    panel?.show(raise: true)
  }

  func restoreAfterSpaceChange() {
    guard started else { return }
    watcher.refresh()
    guard geometry != nil, let panel else { return }
    panel.show(raise: !panel.occlusionState.contains(.visible))
  }

  /// Wiersz głosu rozłożonego pytania (MINIMAL-A §4.5 pkt 4): częściowa transkrypcja albo notka mikrofonu; nil = zdanie
  /// domyślne („Say your answer” / „Listening… click to send”). Bez dodatkowej wysokości. Dyktowanie trzyma widget
  /// otwarty (przypięcie z kodu jak dawniej).
  func setVoiceLine(_ text: String?, busy: Bool) {
    if store.voiceLine != text { store.voiceLine = text }
    if busy, !autoPinned, geometry != nil, !machine.isPinned {
      autoPinned = true
      send(.click)
    } else if !busy, autoPinned {
      if machine.isPinned { send(.click) }
      autoPinned = false
    }
  }

  // MARK: ekran

  /// Testy gestów i układu. Opcjonalny panel dostaje rzeczywiste ramki bez pokazywania okna.
  func useGeometryForTests(_ g: NotchGeometry, panel: NotchPanel? = nil) {
    geometry = g
    self.panel = panel
    if let panel { wirePage(panel) }
    refresh(animated: false)
  }

  private func screenChanged(_ g: NotchGeometry?) {
    let had = geometry != nil
    let blackBefore = geometry?.showsBlackNotch == true
    geometry = g
    if had, let g, g.showsBlackNotch != blackBefore { log("widget.black-notch \(g.showsBlackNotch ? 1 : 0)") }
    guard g != nil else {
      if customize != nil { onCustomizeLost?() }
      exitCustomize()
      appAsks.drop(.noNotch)
      machine.handle(.collapse, now: WidgetController.nowMs())
      shrink?.cancel()
      panel?.hide()
      if had { log("widget.hide reason=\(watcher.lastAbsence?.rawValue ?? "no-notch")") }
      refresh()
      onShellFrame?(nil)
      onSurfaceAnchor?(nil)
      if had { onHidden?() }
      return
    }
    let p = panel ?? makePanel()
    // ROZWIJANIE: host SwiftUI o stałej wysokości ekranu, więc rozwinięcie i zwinięcie nie zmieniają jego rozmiaru —
    // pas stoi, skorupa rośnie w dół (`NotchShellView`).
    p.shell.contentHeight = g?.screen.frame.height
    refresh(animated: false)
    p.show()
    if !had { log("widget.show screen=builtin notch=1") }
    onUpdate?()
  }

  private func makePanel() -> NotchPanel {
    let p = NotchPanel()
    p.onEvent = { [weak self] e in
      guard let self else { return }
      // Kierunek A: klik w skorupę nie przypina („Keep open” jest w menu prawego kliku).
      if e == .click, self.model.isMine || self.customize != nil { return }
      self.send(e)
    }
    p.onPointerMove = { [weak self] pt in self?.pointerMoved(pt) }
    p.onGesture = { [weak self] e, pt in self?.gesture(e, at: pt) ?? false }
    p.shell.hoverExclusion = { [weak self] pt in self?.excludesHover(pt) ?? false }
    let acts = makeActions()
    // Klawisz rozłożonej karty idzie tą samą trasą co klik w jej linię klawiszy (i przez te same akcje z uzbrojeniem).
    p.onKey = { [weak self] e in
      guard let self else { return false }
      return OpenLineKeys.handle(e, open: self.shownCard, field: self.interaction.answerField,
                                 actions: acts)
    }
    // Pole własnej odpowiedzi w karcie: klik obok pola i utrata klawiatury kończą pisanie (tekst zostaje w szkicu).
    p.onFieldPointer = { [weak self] down, inText in self?.fieldPointer(down: down, inText: inText) }
    wirePage(p)
    p.onResignKey = { [weak self] in
      self?.endAnswerField("resign")
      self?.endRename("resign", save: true)
    }
    let host = WidgetHostingView(rootView: WidgetHostRoot(store: store, actions: acts))
    p.shell.install(content: host)
    panel = p
    return p
  }

  // MARK: uzbrojenie rozłożonej karty

  /// Karta na ekranie i chwila, w której pojawiła się albo zmieniła treść pod kursorem (`WidgetOpenCardArm`).
  private var cardArm = WidgetOpenCardArm()
  /// Karta, którą widać: rozmowa z osobą stoi na miejscu listy, więc zasłonięta karta nie przyjmuje klawiszy ani Allow,
  /// a po zamknięciu rozmowy uzbraja się od nowa.
  var shownCard: WidgetOpenLine? {
    WidgetOpenCard.armedCard(viewState.body?.lines, expanded: machine.presentation == .expanded && store.thread == nil)
  }
  /// Wiersz rozłożony kliknięciem w tej chwili (jego karta przy najbliższym przeliczeniu jest uzbrojona od razu).
  private var cardOpenedByClick: String?

  /// Po każdym przeliczeniu widoku: karta widoczna tylko przy rozwiniętej skorupie. Inna karta, inny agent albo nowa
  /// prośba pod kursorem zeruje zegar uzbrojenia — odpowiedź (klik, klawisz) czeka `autoOpenArmMs`.
  private func syncCardArm() {
    syncAnswerField()
    syncRename()
    let open = shownCard
    let byClick = open != nil && open?.row.id == cardOpenedByClick
    cardOpenedByClick = nil
    if cardArm.observe(WidgetOpenCard.identity(open), nowMs: WidgetController.nowMs(), byClick: byClick) {
      log("widget.card changed\(byClick ? " by click" : "")")
    }
  }

  func makeActions() -> WidgetActions {
    var a = WidgetActions()
    a.shellTap = { [weak self] in
      guard let self, !self.model.isMine else { return }
      self.send(.click)
    }
    a.ackAlarm = { [weak self] key in self?.ack(key) }
    a.answer = { [weak self] id, key in self?.focusAgent(id, ackKey: key) }
    a.showLog = { [weak self] id, key in self?.focusAgent(id, ackKey: key) }
    a.openBoard = { [weak self] in self?.openBoard() }
    a.nextAlarm = { [weak self] in
      self?.flow.next()
      self?.refresh()
    }
    a.bandTap = { [weak self] in self?.bandTapped() }
    a.toggleKeepOpen = { [weak self] in self?.toggleKeepOpen() }
    a.leftWing = { [weak self] in self?.leftWingTapped() }
    a.focusTab = { [weak self] id in self?.dotTapped(id) }
    a.leftTarget = { [weak self] t in self?.leftTarget(t) }
    a.dismissWorkflow = { [weak self] s in self?.dismissWorkflow(s) }
    a.endMarkClick = { [weak self] id, n in self?.endMarkClick(id, clickCount: n) }
    a.personAsk = { [weak self] id in self?.personTapped(id) }
    a.talk = { [weak self] slug in self?.talk(slug) }
    a.threadAction = { [weak self] t in self?.threadAction(t) }
    a.showFile = { [weak self] path in
      if !WidgetController.reveal(path) { self?.showNote(EngineLink.fileGone) }
    }
    a.personRow = { [weak self] r in
      if let slug = r.slug { self?.talk(slug) } else { self?.openPerson(item: r.item, from: .card) }
    }
    a.personCard = { [weak self] f, action in self?.personCardTapped(f, action) }
    a.setup = { [weak self] s in self?.openSetup(s) }
    a.setupClose = { [weak self] s in self?.closeSetup(s) }
    a.sendAgain = { [weak self] r in self?.engine.resend(r.resend) { self?.showNote($0) } }
    a.hidePerson = { [weak self] r in self?.engine.hide(r.keys) }
    a.macSign = { c in RightSurfaceController.shared.openSign(c) }
    a.macMore = { p in RightSurfaceController.shared.showList(peerId: p, focus: true) }
    a.trail = { id in RightSurfaceController.shared.showControl(taskId: id) }
    // Kierunek A.
    a.lineTap = { [weak self] l in self?.lineTapped(l) }
    a.showMore = { [weak self] id in
      guard let self else { return }
      self.showMoreIds.insert(id)
      self.refresh()
    }
    a.focus = { [weak self] id in
      guard let self, self.armed(id, action: "focus") else { return }
      self.enterTerminal(id)
    }
    a.openHeader = { [weak self] in
      // Nagłówek linii rozłożonej samoczynnie: blokowany przez pierwsze `autoOpenArmMs`; inna linia — zawsze.
      guard let self else { return }
      if let id = self.autoOpenId, !self.armed(id, action: "header") { return }
      self.setMode(.lines)
    }
    a.pin = { [weak self] id in self?.togglePin(id) }
    a.more = { [weak self] in self?.othersTapped() }
    a.window = { [weak self] in self?.toggleFullView() }
    a.showAsk = { [weak self] in self?.closeFullView(toList: true) }
    a.back = { [weak self] in self?.setMode(.lines) }
    a.answerOption = { [weak self] id, opts, rid in
      guard let self, self.armed(id, action: "option") else { return }
      // Ostatnia czynność wygrywa: kafel czyści tekst pola tej części (decyzja 3: wysyła od razu).
      self.dropFieldText(id)
      self.answer(id, options: opts, requestId: rid)
    }
    a.answerVoice = { [weak self] id, rid in
      guard let self, self.armed(id, action: "voice") else { return }
      self.adoptAutoOpen(id)
      // Pytanie wieloczęściowe: tekst z dyktowania należy do części, która stała na karcie przy starcie nagrania.
      if let q = self.model.rows[id]?.question, q.multiPart {
        self.voicePart[id] = WidgetLines.shownQuestion(q, draft: self.interaction.drafts[id]).step
      } else {
        self.voicePart[id] = nil
      }
      self.onAnswerMic?(id, rid)
    }
    a.answerBack = { [weak self] id, rid in
      guard let self, self.armed(id, action: "back") else { return }
      self.endAnswerField("back")
      self.answerBack(id, requestId: rid)
    }
    a.answerPart = { [weak self] id, opts, rid, step in
      guard let self, self.armed(id, action: "option"), let q = self.multiPartQuestion(id) else { return }
      self.dropFieldText(id)
      self.answerPart(id, q, requestId: rid, at: step, send: true) { WidgetAnswerValue.choice(opts, part: $0) }
    }
    a.answerSend = { [weak self] id, rid, step in
      guard let self, self.armed(id, action: "send"), let q = self.multiPartQuestion(id) else { return }
      self.endAnswerField("send")
      self.applyPart(id, q, WidgetQuestionDraft.submit(q, draft: self.interaction.drafts[id], requestId: rid, at: step))
    }
    // Pole własnej odpowiedzi (decyzja 1): klik w pole jak kafel (uzbrojenie karty), wysyłka wyłącznie klikiem.
    a.answerFieldBegin = { [weak self] id, rid, step in
      guard let self, self.armed(id, action: "field") else { return }
      self.answerFieldBegin(id, requestId: rid, step: step)
    }
    a.answerFieldText = { [weak self] id, t in self?.answerFieldText(id, t) }
    a.answerFieldEnd = { [weak self] id in
      guard let self, self.interaction.answerField.editing?.agentId == id else { return }
      self.endAnswerField("esc")
    }
    // Własna nazwa wiersza (2.14.1): pole otwiera wyłącznie klik ołówka; Enter i klik obok zapisują, Esc anuluje.
    a.renameBegin = { [weak self] id in self?.renameBegin(id) }
    a.renameText = { [weak self] id, t in self?.renameText(id, t) }
    a.renameCommit = { [weak self] id in
      guard let self, self.interaction.rename.isEditing(id) else { return }
      self.endRename("enter", save: true)
    }
    a.renameCancel = { [weak self] id in
      guard let self, self.interaction.rename.isEditing(id) else { return }
      self.endRename("esc", save: false)
    }
    a.answerTextSend = { [weak self] id, rid, step in
      guard let self, self.armed(id, action: "send") else { return }
      self.answerTextSend(id, requestId: rid, step: step)
    }
    a.permission = { [weak self] id, allow, rid in
      guard let self, self.armed(id, action: allow ? "allow" : "deny") else { return }
      self.permission(id, allow: allow, requestId: rid)
    }
    a.rowFrames = { [weak self] f in self?.rowFrames = f }
    a.cardFrames = { [weak self] f in self?.cardFrames = f }
    a.tidy = { [weak self] in self?.tidyFinished() }
    a.selectChip = { [weak self] id in self?.chipTapped(id) }
    a.moreChips = { [weak self] in self?.showMoreChips() }
    a.chipFrames = { [weak self] f in self?.chipFrames = f }
    a.glauka = { [weak self] in self?.glaukaTapped() }
    // „+”: wszystko przez sterownik; uruchamia wyłącznie `plusStart` (kliknięcie „Start”).
    a.plus = { [weak self] in
      guard let self else { return }
      let l = self.layoutStore.value
      self.plus.toggle(l.plus, engine: l.plusEngine)
    }
    a.plusOpen = { [weak self] in self.map { $0.plus.state.open && $0.plus.state.person == nil } ?? false }
    a.plusType = { [weak self] t in self?.plus.type(t) }
    a.plusMenu = { [weak self] folders in self?.showPlusMenu(folders: folders) }
    a.plusSend = { [weak self] in self?.plus.send() }
    a.plusSubmit = { [weak self] in self?.plus.submit() }
    a.plusDraft = { [weak self] in self?.plus.askDraft() }
    a.plusCancel = { [weak self] in self?.plus.cancel() }
    a.plusStart = { [weak self] in self?.plus.start() }
    return a
  }

  /// „Open board” — tylko w trybie z tablicą testową (przycisk jest tylko w treści sprzed R2).
  private func openBoard() {
    guard boardAvailable else { return }
    collapse()
    onOpenBoard?(nil)
  }

  /// Terminal TEGO agenta (UX1 P1): ack alarmu, skok; terminal na wierzchu → zwinięcie; brak terminala albo demona →
  /// widget zostaje z notką na 4 s.
  /// `done` (rozmowa z Glauką, GLAUKA-ROZMOWA §5.3): wynik skoku do terminala — linia „Opened X.” dopiero po nim.
  /// `otherwise`: co zrobić zamiast notki, gdy skok się nie udał (aplikacja Claude na wierzchu to już udany skok).
  /// `say`: dokąd idzie zdanie o skoku zamiast do notki przy wcięciu.
  func focusAgent(_ agentId: String, ackKey: String?, otherwise: (() -> Void)? = nil, say: ((String?) -> Void)? = nil,
                  done: ((Bool) -> Void)? = nil) {
    if let ackKey { ack(ackKey) }
    lastFocusRequest = agentId
    guard let client = focusClient else {
      if let otherwise { return otherwise() }
      showNote(AgentFocus.unreachableText, agentId: agentId)
      done?(false)
      return
    }
    client.focus(agentId: agentId) { [weak self] o in
      guard let self else { done?(false); return }
      switch o {
      case let .focused(app):
        log("widget.focus ok app=\(WidgetController.appClass(app))")
        if let b = AgentFocus.bundleToActivate(o) { WidgetController.activate(bundleId: b) }
        done?(true)
        self.collapseAfterJump()
      case .noTerminal, .declined:
        log("widget.focus \(AgentFocus.logClass(o))")
        if let otherwise, o != .declined(reason: "claude-app") { return otherwise() }
        if let say { return say(AgentFocus.notice(o)) }
        self.showRefusal(AgentFocus.notice(o), agentId: agentId)
        done?(false)
      case .unreachable:
        log("widget.focus unreachable")
        if let otherwise { return otherwise() }
        self.showRefusal(AgentFocus.notice(o), agentId: agentId)
        done?(false)
      }
    }
  }

  private static func appClass(_ app: String?) -> String {
    switch app {
    case "obsidian", "terminal", "other", "app", "claude", "codex": return app!
    default: return "-"
    }
  }

  /// Klik w osobę (K0-140): rozmowa z nią w polu „+” na miejscu listy.
  func talk(_ slug: String) {
    guard let p = engine.person(slug) else { return }
    log("widget.person talk")
    guard machine.full, let page = fullPage else { return plus.toggle(p) }
    // Nad pełnym widokiem rozmowa otwiera się w nim; strona, która jej nie zna, oddaje ją liście.
    pageKeyboard.press(now: WidgetController.nowMs())
    page.ask("person", slug) { [weak self] ok in if !ok, let self, self.plus.state.person?.slug != slug { self.plus.toggle(p) } }
  }

  // MARK: karta osoby

  /// Po każdej zmianie u silnika i na liście sesji: droga poleceń, karta, której już nie ma, i nowa, która sama się rozkłada.
  private func syncPersonCards() {
    personCards.update(canShow: geometry != nil)
    if case let .open(id) = interaction.mode, id.hasPrefix(PersonCardFace.rowPrefix), !personCards.alive(id) {
      if autoOpenId == id {
        finishAutoOpen(ignored: false, now: WidgetController.nowMs())
      } else {
        interaction.mode = .lines
        machine.handle(.open(false), now: WidgetController.nowMs())
      }
      afterMachine(changed: true)
    }
    offerPersonCard()
  }

  /// Karta rozkłada się tylko ze spoczynku: nic, co stoi przy wcięciu, nie jest podmieniane, a ona poczeka na swoją kolej.
  private func offerPersonCard() {
    guard let id = personCards.fresh, geometry != nil, model.isMine, link == .up, customize == nil, !glaukaCardUp, autoGap == nil,
          machine.presentation == .resting, autoLines.current == nil, autoLines.pending.isEmpty, model.away?.state != .away else { return }
    offerLine(.person(rowId: id))
  }

  /// Karta osoby na tej liście; `alone` = stoi sama pod pasem. Pod otwartym polem „+” i w rozmowie jej nie ma.
  private func personCard(r3: WidgetR3Context, holds: Bool) -> (line: WidgetOpenLine, alone: Bool)? {
    guard model.isMine, machine.presentation == .expanded, !machine.full else {
      personCards.slot.reset()
      return nil
    }
    var id: String?, alone = false
    switch interaction.mode {
    case let .open(i):
      alone = i.hasPrefix(PersonCardFace.rowPrefix)
      id = alone ? i : nil
      personCards.slot.alone(id)
    case .lines where !plus.state.open && glaukaHeard == nil:
      let agent = WidgetLines.urgentCard(model: model, interaction: interaction, follow: viewState.follow ?? r3.follow, r3: r3) != nil
      let all = personCards.all, rows = all.map { PersonCardFace.rowId($0.id) }
      // Polecenie po „Allow” czeka tylko na wolną sesję, więc nie zasłania agenta, który czeka na człowieka.
      let first = agent ? all.first { $0.state == .ready }.map { PersonCardFace.rowId($0.id) } : rows.first
      id = personCards.slot.pick(first: first, alive: Set(rows), agentCard: agent, holds: holds)
    default: return nil
    }
    guard let id, let f = personCards.face(id, listWidth: r3.listWidth) else { return nil }
    if !appAskUp { personCards.showed(id) }
    return (WidgetLines.personCard(f, r3: r3, alone: alone), alone)
  }

  func personCardTapped(_ f: PersonCardFace, _ action: PersonCardAction) {
    guard armed(f.rowId, action: "person") else { return }
    adoptAutoOpen(f.rowId)
    switch action {
    case .allow: personCards.click(f, allow: true)
    case .later: personCards.click(f, allow: false)
    case .edit, .answer:
      engine.about = f.id
      talk(f.slug)
    case .open: openPerson(item: f.id, from: .card)
    }
  }

  /// Rozmowa z osobą na ekranie; karta pytania aplikacji ma pierwszeństwo.
  private var talking: Bool { plus.state.person != nil && !appAskUp }

  /// „Open” i „Send again” pod dymkiem.
  private func threadAction(_ t: ThreadAction) {
    let done: (String?) -> Void = { [weak self] note in
      if let note { self?.showNote(note) }
    }
    switch t {
    case let .resend(id): engine.resend([id], done: done)
    case let .superagent(id?): openPerson(item: id, from: .notch, done: done)
    case .superagent(nil): openSuperagent(from: .notch, done: done)
    case let .session(sid):
      guard let a = agent(session: sid) else { return done(AgentFocus.unreachableText) }
      focusAgent(a.id, ackKey: nil)
    }
  }

  /// Wiersz rozmowy o tej sesji, także superagenta, którego nie ma na liście.
  private func agent(session sid: String) -> WidgetAgent? {
    namelessSnapshot?.agents.first { $0.runs(sid) }
  }

  /// Gdzie stoi rozmowa, którą da się stąd otworzyć; nil = nie da się, więc nic o niej nie mówimy. O superagencie i
  /// rozmowie w tle też nie: odpowiedź jest już tutaj, a do niego prowadzi jego kropka.
  private func place(session sid: String) -> String? {
    guard let a = agent(session: sid), !a.isHelperRun, engine.session.map(a.runs) != true else { return nil }
    switch a.client {
    case "claude-app": return "In your Claude app"
    case "codex-app": return "In your Codex app"
    case "obsidian": return "In Obsidian"
    case "terminal": return "In Terminal"
    default: return nil
    }
  }

  /// Plik w Finderze; false = już go tam nie ma (testy podmieniają).
  static var reveal: (String) -> Bool = { path in
    guard FileManager.default.fileExists(atPath: path) else { return false }
    if !TestRun.isActive { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    return true
  }

  /// Klik w głowę przy wcięciu starszego silnika (K0-133): jedna czekająca rzecz otwiera superagenta, kilka rozwija listę.
  private func personTapped(_ id: String) {
    let waiting = engine.reader.state?.waiting ?? []
    guard waiting.count > 1, waiting.contains(where: { $0.id == id }) else { return openPerson(item: id, from: .notch) }
    if machine.full { closeFullView(toList: true) } else if atRest || machine.lineActive { showAgentsFromMenu() } else if interaction.mode != .lines { setMode(.lines) }
  }

  /// Klik w osobę przy wcięciu: pytanie, które wzięła działająca rozmowa superagenta, prowadzi do niej jak do każdego
  /// agenta; wszystko inne (także gdy nie widać karty tej sesji) otwiera rozmowę poleceniem silnika.
  /// `done` dostaje zdanie dla człowieka albo nil; bez niego zdanie stoi przy wcięciu.
  func openPerson(item id: String, from: EngineOpenFrom, done: ((String?) -> Void)? = nil) {
    let open = { [weak self] in
      guard let self else { return }
      self.engine.open(id, from: from) { [weak self] note in
        log("widget.person open \(note == nil ? "ok" : "failed")")
        if note == nil { self?.collapseAfterJump() }
        if let done { done(note) } else if let note { self?.showNote(note) }
      }
    }
    guard engine.reader.state?.waiting.contains(where: { $0.id == id }) == true else { return open() }
    jumpToSuperagent(done: done ?? { _ in }, otherwise: open)
  }

  /// Wiersz czekających rzeczy w menu paska: pierwsza z nich, a gdy już nic nie czeka, sama rozmowa superagenta.
  func openWaiting(done: @escaping (String?) -> Void) {
    guard let i = engine.reader.state?.waiting.first else { return openSuperagent(from: .menu, done: done) }
    guard engine.talks, geometry != nil else { return openPerson(item: i.id, from: .menu, done: done) }
    if plus.state.person?.slug != i.person.slug { talk(i.person.slug) }
    done(nil)
  }

  /// Rozmowa superagenta (menu paska, „+”, sowa, Settings): skok do działającej, inaczej nowa poleceniem silnika.
  /// `done` dostaje zdanie dla człowieka albo nil.
  func openSuperagent(from: EngineOpenFrom, done: @escaping (String?) -> Void) {
    jumpToSuperagent(done: done) { [weak self] in
      guard let self else { return }
      self.engine.open(nil, from: from, done: done)
    }
  }

  /// Agenci z usługi, gdy widżet jest wyłączony i nie ma własnej migawki; nil = usługa nie odpowiedziała (testy podmieniają).
  var readAgents: (_ done: @escaping ([WidgetAgent]?) -> Void) -> Void = { done in
    guard !TestRun.isActive else { return done(nil) }
    StatusMenu.readSnapshot(port: AppConfig.paths.port) { done($0?.agents) }
  }

  /// `done` dostaje nil po skoku; zdanie o nim tylko wtedy, gdy nie ma go gdzie pokazać przy wcięciu.
  private func jumpToSuperagent(done: @escaping (String?) -> Void, otherwise: @escaping () -> Void) {
    guard let sid = engine.session else { return otherwise() }
    let jump = { [weak self] (agents: [WidgetAgent]?) in
      guard let self, let a = agents?.first(where: { $0.runs(sid) }) else { return otherwise() }
      if self.focusClient == nil, !TestRun.isActive { self.focusClient = .live(port: { AppConfig.paths.port }) }
      self.focusAgent(a.id, ackKey: nil, otherwise: otherwise, say: self.geometry == nil ? done : nil, done: { _ in done(nil) })
    }
    if let s = namelessSnapshot { jump(s.agents) } else { readAgents(jump) }
  }

  /// Klik w wiersz „co jeszcze ustawić”: właściwa strona Settings, okno aktualizacji albo rozmowa instalacji silnika.
  private func openSetup(_ s: NotchSetup) {
    log("widget.setup \(s.rawValue)")
    setupReadMs = 0
    switch s {
    case .useThisApp: SettingsWindow.show(section: .general)
    case .connect: SettingsWindow.show(section: .claude)
    case .reports: SettingsWindow.show(section: .about)
    case .restart: GitUpdater.shared.showRestartPrompt()
    case .plugin: GitUpdater.shared.showPluginOffer()
    case .askTeam: if let note = plus.installEngine() { return showNote(note) }
    case .base: TourController.shared.openBase()
    }
    collapseAfterJump()
  }

  /// Krzyżyk w wierszu: nie pokazuj więcej.
  private func closeSetup(_ s: NotchSetup) {
    switch s {
    case .askTeam: NotchSetup.closeAskTeam(setupFlags)
    case .base: engine.closeBaseRow()
    default: return
    }
    setupReadMs = 0
    refresh()
  }

  /// Gdzie stoi „nie pokazuj więcej” (testy podmieniają).
  var setupFlags: FlagStorage = UserDefaults.standard

  /// Co jeszcze ustawić (testy podmieniają); odczyt najwyżej co 2 s, bo stan raportów stoi w pliku i w pęku.
  var setupNow: () -> NotchSetup? = {
    guard !TestRun.isActive else { return nil }
    return NotchSetup.pick(chooseFirst: ReadyAppWiring.shared.showsChoice, hooks: HooksMonitor.shared.snapshot.verdict?.state,
                           restart: GitUpdater.shared.readyToRestart, plugin: GitUpdater.shared.pluginWaiting,
                           askTeam: EngineLink.shared.absent && NotchSetup.askTeamPending(UserDefaults.standard),
                           base: EngineLink.shared.baseNeedsYou,
                           reports: TelemetryWiring.shared.noticeNeeded)
  }
  private var setupReadMs: Double = 0
  private var setupRow: NotchSetup?
  private func readSetupRow() -> NotchSetup? {
    let now = Date().timeIntervalSince1970 * 1000
    if now - setupReadMs >= 2_000 { setupReadMs = now; setupRow = setupNow() }
    return setupRow
  }

  /// Aplikacja hosta na pierwszy plan (Obsidian): tylko gdy już działa (LaunchServices aktywuje ją także z panelu
  /// nieaktywującego; zwykłe `activate()` z aplikacji w tle bywa ignorowane od macOS 14).
  static func activate(bundleId: String) {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty,
          let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return }
    let c = NSWorkspace.OpenConfiguration()
    c.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: c) { _, _ in }
  }

  /// Notka po kliknięciu (§4.10): w spoczynku linia samoczynna priorytetu 5; w rozwiniętej skorupie podmienia zdanie
  /// linii agenta (albo szara linia bez agenta) na 4 s. Treść sprzed R2: w wierszu Glauki.
  /// Klik nic nie otworzył: powód widać zawsze, także gdy stoi karta pytania albo inna linia samoczynna (notki tam nie
  /// ma gdzie pokazać; 23.12.2026: dziewięć kliknięć w kropkę bez słowa). Pisanie w karcie nie jest przerywane.
  private func showRefusal(_ text: String?, agentId: String? = nil) {
    if customize == nil, !machine.full, model.isMine, !listMode, interaction.answerField.editing == nil,
       machine.presentation == .expanded {
      setMode(.lines)
      afterMachine(changed: true)
    }
    showNote(text, agentId: agentId)
  }

  private func showNote(_ text: String?, agentId: String? = nil) {
    // Rozmowa z osobą stoi na miejscu listy, więc zdanie idzie pod jej pole.
    if talking, let text { return plus.note(text) }
    noteClear?.cancel()
    noteClear = nil
    // Linia samoczynna już nie stoi (np. klik w nią i nieudany skok): skorupa pokazuje zwykłą listę.
    if interaction.mode == .auto, !machine.lineActive { interaction.mode = .lines }
    guard let text, !text.isEmpty else {
      note = nil
      refresh()
      return
    }
    if model.isMine, machine.presentation == .resting {
      note = nil
      offerLine(.note(text: text, agentId: agentId))
      return
    }
    note = WidgetNote(text: text, agentId: agentId)
    refresh()
    let item = DispatchWorkItem { [weak self] in
      self?.noteClear = nil
      self?.note = nil
      self?.refresh()
    }
    noteClear = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(WidgetLineTiming.autoMs), execute: item)
  }

  // MARK: widok i ramka

  /// Zmiana stanu silnika (ludzie przy wcięciu).
  func peopleChanged() {
    readPerson()
    syncPersonCards()
    // Sesja superagenta ma własną kropkę, więc jego wiersz znika razem ze słowem silnika, nie dopiero z migawką usługi.
    if dotSession != engine.dotSession { reapplyNames() }
    refresh()
  }

  /// Pole pod rozmową bierze świeży stan osoby także po wysyłce: w jej trakcie go pomija.
  private func readPerson() {
    if let slug = plus.state.person?.slug, let p = engine.person(slug) { plus.update(person: p) }
  }

  /// Zmiana śladów sterowania (wiersz pochodzenia w liście, zegar tury).
  func trailsChanged() { refresh() }

  /// Znaki Twoich Maków w prawym skrzydle (puste bez dodatku Other Macs); podaje je prawa powierzchnia.
  private var macCells: [MacSignCell] = []
  func setMacCells(_ c: [MacSignCell]) {
    guard c != macCells else { return }
    macCells = c
    refresh()
  }

  /// Przelicza stan widoku z modelu, maszyny i kolejki; przestawia ramkę panelu.
  private func refresh(animated: Bool = true) {
    settleFullView()
    if let c = customize {
      refreshCustomize(c, animated: animated)
      return
    }
    // Wcięcie zwinięte z kodu (skok do terminala, zmiana ekranu): pole i karta „+” zamykają się bez uruchamiania.
    if plus.state.open, machine.presentation == .resting, plus.state.phase != .starting {
      plus.cancel()
      return
    }
    var r3 = r3Context()
    // Lista nie skacze pod kursorem: przy rozwiniętej skorupie linie budują się z zamrożonego układu,
    // a po zwinięciu (albo przy „Keep open” bez kursora) ranking liczy się od nowa.
    let holds = model.isMine && WidgetLineFreeze.holds(expanded: machine.presentation == .expanded, keepOpen: keepOpen,
                                                       cursorOver: machine.cursorOver)
    if !holds, !interaction.freeze.isEmpty { interaction.freeze = WidgetLineFreeze() }
    let expanded = machine.presentation == .expanded
    let owls = engine.owls(expanded: expanded, quietMs: layoutStore.value.quietAfter.ms, held: heldOwls)
    heldOwls = expanded ? (owls ?? []).map(\.peerId) : []
    let superagent: WidgetHue? = !engine.superagentRuns ? nil : namelessSnapshot?.superagentWaits(engine.dotSession) == true ? .amber : .blue
    heldPeople = holds ? (heldPeople ?? Set(r3.people.map(\.id))) : nil
    r3.people = EngineRows.steady(r3.people, held: heldPeople)
    // Prawy koniec prawego skrzydła: znaki Twoich aktywnych Maków (dodatek Other Macs włączony; inaczej
    // sterownik daje pustą listę) i na końcu głowa osoby ze
    // stanu silnika, jedną grupą w budżecie szerokości. Reszta pasa bez zmian.
    let budget = SurfaceTokens.macWingBudget(screenWidth: geometry?.screen.frame.width ?? 0)
    // Pełny widok nad listą „Keep open”: pas zostaje, jaki był.
    let reason = machine.full && machine.isPinned ? .pinned : machine.reason
    // Karta osoby stoi nad listą, która dostaje resztę miejsca; karta agenta czeka wtedy jako zwykły wiersz.
    let person = personCard(r3: r3, holds: holds)
    if let person, !person.alone {
      r3.ceiling -= person.line.height
      r3.inlineCards = false
    }
    var s = WidgetViewState.make(model: model, reason: reason, flow: flow, link: link, turns: turns,
                                 pulse: pulse, boardAvailable: boardAvailable,
                                 notice: model.isMine ? nil : note?.text, interaction: interaction, r3: r3)
      .withSuperagent(model.isMine ? superagent : nil, hovered: interaction.tabHover == SuperagentDot.id)
      .withPeers(macCells, people: owls ?? engine.mark.map { [$0] } ?? [], budget: budget, visibility: NotchVisibilityStore.shared.value)
      .withPlus(plusShown, visible: !machine.full && WidgetPlus.visible(expanded: expanded, open: plus.state.open))
    let plusState: WidgetPlus? = plus.state.open && !machine.full ? plus.state : nil
    if store.plus != plusState { store.plus = plusState }
    var thread = talking ? engine.thread(place: place(session:)) : nil
    thread?.answering(plus.state.answers)
    if store.thread != thread { store.thread = thread }
    // Karta (w liście albo rozłożona) z pytaniem, którego jeszcze nie zmierzono krojem: pomiar i przeliczenie raz.
    if let o = s.body?.lines?.open, measureCard(o.row.id) {
      refresh(animated: animated)
      return
    }
    s = s.withPersonCard(person?.line, alone: person?.alone == true, keepOpen: keepOpen)
    if holds { interaction.freeze.hold(s.body?.lines) }
    s = s.withAppAsk(appAskBody(r3: r3))
    // W pełnym widoku listy nie ma: żadna karta nie przyjmuje klawiszy i nie trzyma pytania dla wcięcia.
    if machine.full { s.body = nil }
    if store.fullNote != fullNote { store.fullNote = fullNote }
    if s != viewState {
      viewState = s
      store.state = s
    }
    applyFrame(animated: animated)
    updateLease()
    syncCardArm()
  }

  /// Rozwinięcie: panel od razu w docelowym rozmiarze, skorupa rośnie w SwiftUI. Zwinięcie: najpierw skorupa maleje,
  /// panel zmniejsza się po `WidgetView.settleMs`. Okno ma stałą szerokość wyśrodkowaną na wcięciu
  /// (`NotchGeometry.panelFrame`); pole kliknięcia (`shellFrame` panelu) od razu bierze nową skorupę. Wysokość treści
  /// liczy MOCore (linie: co do punktu), skorupa nie wyższa niż sufit listy (520 pt, najwyżej 80 % ekranu; `expandedShell`).
  private func applyFrame(animated: Bool) {
    onRest?()
    guard let g = geometry else { return }
    // Tryb dopasowania: skorupa rozwinięta (sesje przykładowe i podpis), panel z pytaniami dostaje jej ramkę.
    if customize != nil {
      let (lw, rw) = (g.wingWidth(viewState.leftWing), g.wingWidth(viewState.rightWing))
      let shell = g.shellFrames(expanded: true, bodyHeight: customizeBody, left: lw, right: rw).shell
      onCustomizeShell?(shell, Self.visibleFrame(g))
    }
    guard let p = panel else { return }
    let expanded = machine.presentation == .expanded || customize != nil
    let full = machine.full && customize == nil
    let animated = animated && !((full || framedFull) && reduceMotion())
    framedFull = full
    let glauka = customize == nil && glaukaButtonShown && store.thread == nil
    let variant = glaukaVariant
    let (lw, rw) = (g.wingWidth(viewState.leftWing), g.wingWidth(viewState.rightWing))
    // Rozmowa z osobą stoi na miejscu listy: tyle, ile ma dymków, najwyżej do sufitu nad polem.
    if expanded, let t = store.thread {
      let w = g.shellFrames(expanded: true, bodyHeight: 0, left: lw, right: rw).shell.width
      let room = WidgetLineLayout.ceiling(screenHeight: g.screen.frame.height) - g.bandHeight - plusHeight(g, left: lw, right: rw)
      let h = min(PersonThreadLayout.height(t, width: w), room)
      if store.threadHeight != h { store.threadHeight = h }
    }
    let rest = customize != nil ? customizeBody
      : expanded && store.thread != nil ? store.threadHeight
      : viewState.bodyHeight
      + (glauka ? WidgetGlaukaButton.extraBody(variant, more: viewState.body?.lines?.more != nil) : 0)
    // „+”: pole nad listą (szerokość skorupy nie zależy od wysokości treści); lista jest już o nie niższa (`r3Context`).
    let plusHeight = expanded ? plusHeight(g, left: lw, right: rw) : 0
    let body = rest + plusHeight
    // Skorupa ma szerokość pasa, najmniej 360 pt, w każdym trybie: krawędzie nie ruszają się przy rozkładaniu.
    let frames = g.shellFrames(expanded: expanded, full: full, bodyHeight: body, left: lw, right: rw)
    let shell = frames.shell
    // Postać dostaje skorupę z zasięgiem rozwinięcia: jej dom nie zależy od tego, czy lista jest rozwinięta.
    onShellFrame?(frames.figure)
    onSurfaceAnchor?(full ? RightSurfaceAnchor(screen: g.screen.frame, bandBottom: shell.maxY - g.bandHeight, shellRight: shell.maxX,
                                               shellFloor: shell.minY)
      : RightSurfaceAnchor(geometry: g, leftWing: lw, rightWing: rw))
    let below = glauka ? WidgetGlaukaButton.below(variant) : 0
    let radius = expanded ? g.metrics.expandedRadius : g.metrics.restingRadius
    var target = g.panelFrame(forShell: shell)
    // R2 (D4): nazwa grupy pod kropką w spoczynku wystaje pod skorupę — okno rośnie w dół o etykietę.
    if viewState.tabHover != nil, !expanded, !g.fitsNotch {
      let extra = WidgetListLayout.tabLabelGap + WidgetListLayout.tabLabel + 2
      target = CGRect(x: target.minX, y: target.minY - extra, width: target.width, height: target.height + extra)
    }
    // WIDGET-R4: garb Glauki wystaje pod skorupę — okno rośnie w dół o połowę przycisku, pole myszy też.
    if below > 0 {
      target = CGRect(x: target.minX, y: target.minY - below, width: target.width, height: target.height + below)
    }
    p.shell.bumpBelow = below
    let gState = glauka ? WidgetGlaukaButtonState(variant: variant, listening: glaukaHeard != nil) : nil
    if store.glauka != gState { store.glauka = gState }
    let anchors = g.wingAnchors(left: lw, right: rw)
    let ear = g.fitsNotch ? 0 : g.metrics.ear
    let keepBig = animated && p.isVisible && p.frame != target && p.frame.contains(target)
    let host = keepBig ? p.frame : target
    let motion: WidgetCanvas.Motion = store.canvas.shellHeight == shell.height && !expanded ? .wing : .shell
    func canvas(in panelFrame: CGRect) -> WidgetCanvas {
      WidgetCanvas(shellWidth: shell.width, shellHeight: shell.height, bandHeight: g.bandHeight, radius: radius,
                   ear: ear, leftWing: lw, rightWing: rw, bandPadding: g.metrics.bandPadding,
                   shellX: shell.minX - panelFrame.minX, motion: motion,
                   leftWingX: anchors.left.minX - panelFrame.minX, rightWingX: anchors.right.minX - panelFrame.minX,
                   camera: frames.camera.map { $0.offsetBy(dx: -panelFrame.minX, dy: -$0.minY) })
    }
    setCanvas(canvas(in: host), animated: animated)
    p.shellExpanded = expanded
    p.bandHeight = g.bandHeight
    shrink?.cancel()
    shrink = nil
    func placePage(in panelFrame: CGRect) {
      if full { p.shell.placePage(g.fullPage(inShell: shell).offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY)) }
    }
    p.apply(panelFrame: host, shellFrame: shell, cornerRadius: radius, ear: ear, camera: frames.camera)
    placePage(in: host)
    if keepBig {
      let item = DispatchWorkItem { [weak self, weak p] in
        guard let self, let p else { return }
        self.shrink = nil
        p.apply(panelFrame: target, shellFrame: shell, cornerRadius: radius, ear: ear, camera: frames.camera)
        placePage(in: target)
        self.setCanvas(canvas(in: target), animated: false)
      }
      shrink = item
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(WidgetView.settleMs), execute: item)
    }
    // Mostek W1 → W2: strona śledzonych w punktach ekranu i dół skorupy (sowa z kapsułą staje pod linią samoczynną).
    let followRight = !viewState.sides.followOnLeft      // sowa idzie za stroną śledzonych
    let info = WidgetLeftWingInfo(frame: followRight ? anchors.right : anchors.left,
                                  occupant: WidgetLeftOccupant(rawValue: viewState.leftKind.rawValue) ?? .empty,
                                  focusActive: viewState.focus?.isActive ?? false,
                                  onRight: followRight, shellBottom: expanded ? shell.minY : nil)
    if bridge.leftWing != info { bridge.leftWing = info }
  }

  private func setCanvas(_ c: WidgetCanvas, animated: Bool) {
    guard store.canvas != c else { return }
    if animated {
      store.canvas = c
    } else {
      var t = Transaction()
      t.disablesAnimations = true
      withTransaction(t) { store.canvas = c }
    }
  }

  // MARK: maszyna

  private func send(_ e: WidgetEvent) {
    let now = WidgetController.nowMs()
    switch e {
    case .mouseEntered:
      autoLines.cursor(true)
      if autoOpenStanding, !autoOpenSeen {
        autoOpenSeen = true
        log("widget.line open seen")
        updateLease()
      }
    case .mouseExited: autoLines.cursor(false)
    default: break
    }
    let changed = machine.handle(e, now: now)
    afterMachine(changed: changed)
    syncCardArm()
  }

  private func afterMachine(changed: Bool) {
    let now = WidgetController.nowMs()
    // Linia samoczynna zgasła (termin, zjechanie po terminie): następna z kolejki albo koniec.
    if wasLine, !machine.lineActive, autoOpenStanding {
      // Rozłożona linia samoczynna schowała się sama (6 s, kursor wstrzymywał): zignorowana; następna po odstępie.
      finishAutoOpen(ignored: true, now: now)
    } else if wasLine, !machine.lineActive, interaction.mode == .auto {
      let r = autoLines.ended(now: now)
      perform(r.effects)
      if let next = r.next {
        present(next, now: now)
      } else {
        log("widget.line end")
      }
    }
    wasLine = machine.lineActive
    let expanded = machine.presentation == .expanded
    if expanded, !wasExpanded {
      let style = WidgetRevealStyle(defaultsValue: UserDefaults.standard.string(forKey: WidgetRevealStyle.defaultsKey))
      if store.reveal != style { store.reveal = style }
      // Najechanie w spoczynku zaczyna od linii; wejście kursora, gdy stoi linia samoczynna, niczego nie podmienia.
      if model.isMine, !machine.lineActive, interaction.mode == .auto { interaction.mode = .lines }
    } else if !expanded, wasExpanded {
      hoverIntent.reset()
      interaction.hoverRow = nil
      // Następne najechanie zaczyna od linii (przy „Keep open” widok „More” zostaje do „‹”) i od świeżego rankingu.
      interaction.mode = .lines
      interaction.freeze = WidgetLineFreeze()
      interaction.othersOpen = false
      showMoreIds = []
      cardMeasures = [:]
      if machine.openActive { machine.handle(.open(false), now: now) }
      // Zwinięcie to nie lista na ekranie: odłożone w kolejce (powrót, alarmy) pokażą się teraz jako linia samoczynna,
      // zamiast przepaść albo potwierdzić powrót bez obejrzenia (§6.1).
      if model.isMine, geometry != nil, customize == nil, !machine.lineActive, autoGap == nil,
         let next = resumeLine(now: now) {
        present(next, now: now)
        wasExpanded = false
        afterMachine(changed: true)
        return
      }
    }
    // Lista na ekranie (najechanie, „Keep open”, „More”) jest podsumowaniem: bieżąca linia i kolejka znikają, powroty
    // potwierdzone. Rozłożona linia listy nie pokazuje — kolejka czeka do zwinięcia. W trybie dopasowania wcięcie
    // pokazuje sesje przykładowe, więc nic nie jest obejrzane: kolejka czeka do „Done”.
    if expanded, listMode, customize == nil, !machine.full, autoLines.current != nil || !autoLines.pending.isEmpty {
      perform(autoLines.expandedElsewhere(now: now))
    }
    wasExpanded = expanded
    if changed {
      refresh()
      poller?.expanded = expanded
      onUpdate?()
    }
    bridgeExpanded()
    armDeadline()
  }

  private func armDeadline() {
    deadline?.cancel()
    deadline = nil
    guard let at = machine.nextDeadline else { return }
    let wait = max(0, at - WidgetController.nowMs())
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.deadline = nil
      let changed = self.machine.tick(now: WidgetController.nowMs())
      self.afterMachine(changed: changed)
    }
    deadline = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(wait), execute: item)
  }

  /// Widok wszystkich agentów z filtrami (tryb `.more`) osiągalny z wcięcia. Wyłączony: „Others” rozwija szufladę
  /// w miejscu; kod widoku i jego model zostają.
  static let moreViewEnabled = false

  /// Klik w „Others”: szuflada pod listą (drugi klik ją zwija); widok „More” tylko przy `moreViewEnabled`.
  func othersTapped() {
    if Self.moreViewEnabled { setMode(.more); return }
    interaction.othersOpen.toggle()
    interaction.hoverRow = nil
    refresh()
  }

  /// Tryb treści (klik w „More”, „‹”, nagłówek rozłożonej linii).
  func setMode(_ m: WidgetLinesBody.Mode) {
    if m == .more, !Self.moreViewEnabled { return }
    let now = WidgetController.nowMs()
    if machine.lineActive { machine.handle(.endLine, now: now) }
    wasLine = false
    interaction.mode = m
    interaction.hoverRow = nil
    if case .open = m {} else if machine.openActive { machine.handle(.open(false), now: now) }
    // Użytkownik sam zajął się rozłożoną linią samoczynną (nagłówek, „‹”): to nie zignorowanie.
    if let id = autoOpenId {
      autoOpenId = nil
      autoOpenMemory.engaged(id)
      perform(autoLines.clicked(now: now))
    }
    if listMode { perform(autoLines.expandedElsewhere(now: now)) }
    refresh()
    armDeadline()
  }

  /// Treść pokazuje listę (linie albo „More”), nie linię samoczynną, rozłożoną linię ani rozmowę z osobą.
  private var listMode: Bool { !talking && (interaction.mode == .lines || interaction.mode == .more) }

  // MARK: linia samoczynna

  /// Następna z kolejki; bez agentów, którym człowiek odpowiedział, zanim przyszła na nich pora.
  private func resumeLine(now: Int) -> WidgetAutoKind? {
    autoLines.drop { id in
      id.hasPrefix(PersonCardFace.rowPrefix) ? !personCards.alive(id) : !["needs", "done"].contains(model.rows[id]?.group ?? "")
    }
    return autoLines.resume(now: now)
  }

  /// Zdarzenie, które może pokazać linię samoczynną (§3.4). Przy rozwiniętej skorupie linii nie ma i nic się nie
  /// przestawia: widoczna linia agenta raz miga w swoim miejscu, niewidoczny daje bursztyn przy „More · N”
  /// i kropkę w pasie; powrót potwierdza się od razu.
  private func offerLine(_ k: WidgetAutoKind) {
    guard geometry != nil, model.isMine else { return }
    // Tryb dopasowania: nic nie otwiera się samo — linia czeka w kolejce (jak pod kartą Glauki), panel mówi, ile sesji
    // czeka na człowieka. Pełny widok też zostaje na ekranie: pytanie widać w nim samym, linia czeka na zamknięcie.
    if customize != nil || machine.full {
      perform(autoLines.offer(k, now: WidgetController.nowMs(), expanded: true, listShown: false).effects)
      log("widget.line queued under \(machine.full ? "full view" : "customize")")
      return
    }
    // „Which agents?”: karta pytania sesji ukrytego silnika nie otwiera się sama (pytanie zostaje w menu sygnetu
    // i w powiadomieniach).
    if case let .alarm(id) = k, !layoutStore.value.shows(model.rows[id]) {
      log("widget.line skip engine")
      return
    }
    let now = WidgetController.nowMs()
    // STYK (runda 3): Look z kliknięcia na ekranie — otworzył go sam użytkownik, więc ma
    // pierwszeństwo. Rozłożona linia czeka w kolejce (pokaże się `resumeAfterCardMs` po zamknięciu karty, czekanie to
    // nie zignorowanie); jednoliniowa zachowuje się jak przy rozwiniętej liście.
    switch WidgetGlaukaYield.offer(autoForm(k), cardUp: glaukaCardUp) {
    case .queue:
      perform(autoLines.offer(k, now: now, expanded: true, listShown: false).effects)
      log("widget.line queued under glauka card")
      return
    case .asList:
      perform(autoLines.offer(k, now: now, expanded: true, listShown: true).effects)
      if case let .alarm(id) = k { blink(id) }
      return
    case .normal:
      break
    }
    // Rozwinięta „z innego powodu” = rozwinięta, a linia samoczynna nie stoi. Tryb `.auto` bez stojącej linii (klik
    // w linię samoczynną, skok do terminala jeszcze trwa albo się nie udał) to zwykła lista — bez tego następny alarm
    // pokazałby linię samoczynną zamiast listy pod kursorem (§3.4).
    let elsewhere = !WidgetAutoOpen.mayTakeOver(expanded: machine.presentation == .expanded,
                                                singleAutoLineStanding: interaction.mode == .auto && machine.lineActive)
    if elsewhere, interaction.mode == .auto { interaction.mode = .lines }
    // Dwa razy z rzędu zignorowane to samo pytanie: bez linii samoczynnej (kropka w pasie, wiersz na liście).
    if !elsewhere, autoForm(k) == .none {
      log("widget.line skip ignored")
      return
    }
    let r = autoLines.offer(k, now: now, expanded: elsewhere, listShown: listMode)
    perform(r.effects)
    if elsewhere {
      if listMode, case let .alarm(id) = k { blink(id) }
      return
    }
    guard let show = r.show else { return }
    // Nowa linia wyższego priorytetu zastąpiła rozłożoną samoczynną: ta zniknęła bez odpowiedzi (nie liczę zignorowania).
    autoOpenId = nil
    present(show, now: now)
    afterMachine(changed: true)
  }

  /// AKTUALIZACJA-W-TLE (17.11): jedna linia po udanej aktualizacji („modularOS updated · 12 changes”) — zwykła szara
  /// notka (`.note`, 4 s) przez `offerLine`. Przyjmuje tylko w spoczynku: rozwinięta lista albo rozłożone pytanie
  /// agenta = false (wołający ponawia), żeby linia nie przejmowała widoku ani nie przepadła na liście.
  @discardableResult
  func offerUpdateLine(_ text: String) -> Bool {
    guard geometry != nil, model.isMine,
          UpdatedLine.allowed(resting: machine.presentation == .resting, lineActive: machine.lineActive,
                              glaukaCard: glaukaCardUp)
    else { return false }
    offerLine(.note(text: text, agentId: nil))
    return true
  }

  /// Rozłożona linia samoczynna stoi (tryb `.open` tego agenta, termin linii w maszynie).
  private var autoOpenStanding: Bool {
    guard let id = autoOpenId, case .open(id) = interaction.mode else { return false }
    return true
  }

  private var anySending: Bool {
    interaction.sends.values.contains { if case .sending = $0 { return true }; return false }
  }

  private func autoForm(_ k: WidgetAutoKind) -> WidgetAutoForm {
    var agent: WidgetAgent?
    if case let .alarm(id) = k { agent = model.rows[id] }
    return WidgetAutoOpen.form(k, agent: agent, mine: model.isMine, linkUp: link == .up, sending: anySending,
                               memory: autoOpenMemory)
  }

  /// Pokazuje linię samoczynną `k` (już bieżącą w `autoLines`): agent czekający na odpowiedź do dania w widgecie —
  /// od razu rozłożony na `autoOpenMs`, reszta — jedna linia (§3.4). Termin w maszynie (`line`), kursor wstrzymuje.
  private func present(_ k: WidgetAutoKind, now: Int) {
    interaction.hoverRow = nil
    wasLine = true
    switch autoForm(k) {
    case let .open(id):
      log("widget.line show open")
      autoOpenId = id
      autoOpenKey = model.rows[id].map(WidgetAutoOpen.questionKey) ?? ""
      autoOpenMemory.shown(id, key: autoOpenKey)
      autoOpenShownAt = now
      // Kursor już w skorupie (np. stoi po zwinięciu, nad zastępowaną linią albo wszedł w odstępie między liniami):
      // `.mouseEntered` nie przyjdzie — zauważona od razu, lease idzie z `afterMachine` → `refresh` → `updateLease`.
      autoOpenSeen = WidgetAutoOpen.seenAtShow(cursorInside: autoLines.cursorInside)
      if autoOpenSeen { log("widget.line open seen at show") }
      interaction.mode = .open(id)
      measureOpen(id)
      machine.handle(.line(untilMs: now + WidgetLineTiming.autoOpenMs), now: now)
    case .line, .none:
      log("widget.line show \(WidgetController.lineClass(k))")
      autoOpenId = nil
      interaction.mode = .auto
      machine.handle(.line(untilMs: k.deadline(shownAt: now)), now: now)
    }
  }

  /// Koniec rozłożonej linii samoczynnej bez odpowiedzi w niej: termin (`ignored`) albo agent przestał czekać.
  /// Skorupa wraca do spoczynku (bursztyn w pasie zostaje), następna z kolejki po `autoOpenGapMs`.
  private func finishAutoOpen(ignored: Bool, now: Int) {
    guard let id = autoOpenId else { return }
    autoOpenId = nil
    if WidgetAutoOpen.countsAsIgnored(timedOut: ignored, linkUp: link == .up) {
      autoOpenMemory.ignored(id, key: autoOpenKey)
    } else if !ignored {
      autoOpenMemory.engaged(id)
    }
    perform(autoLines.dismiss(now: now))
    if machine.lineActive { machine.handle(.endLine, now: now) }
    wasLine = false
    interaction.mode = .lines
    log("widget.line end open")
    scheduleAutoResume(after: WidgetAutoOpen.gapAfter(.open(agentId: id)))
  }

  private func scheduleAutoResume(after ms: Int) {
    autoGap?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.autoGap = nil
      let now = WidgetController.nowMs()
      // Tylko ze spoczynku: lista pod kursorem albo ręcznie rozłożona linia nie są przestawiane (kolejka czeka na
      // zwinięcie albo znika z listą na ekranie).
      guard self.model.isMine, self.geometry != nil, self.customize == nil, !self.machine.lineActive, !self.glaukaCardUp,
            self.machine.presentation == .resting, let next = self.resumeLine(now: now) else { return }
      self.present(next, now: now)
      self.afterMachine(changed: true)
    }
    autoGap = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: item)
  }

  /// Użytkownik zaczął odpowiadać w rozłożonej linii samoczynnej (opcja, Allow/Deny, głos): od teraz to zwykła
  /// rozłożona linia (łaska po zjechaniu, odpowiedź jak po kliknięciu) — termin 6 s nie zamknie jej w trakcie wysyłki.
  /// Akcja odpowiedzi dla `id` może iść: linia rozłożona kliknięciem zawsze, samoczynna po `autoOpenArmMs`.
  private func armed(_ id: String, action: String) -> Bool {
    let now = WidgetController.nowMs()
    let shown: Int? = (autoOpenId == id && autoOpenStanding) ? autoOpenShownAt : nil
    if WidgetAutoOpen.armed(shownAtMs: shown, now: now), cardArm.armed(rowId: id, nowMs: now) { return true }
    log("widget.line open unarmed \(action)")
    return false
  }

  private func adoptAutoOpen(_ id: String) {
    guard autoOpenId == id, autoOpenStanding else { return }
    let now = WidgetController.nowMs()
    autoOpenId = nil
    autoOpenMemory.engaged(id)
    perform(autoLines.clicked(now: now))
    if machine.lineActive { machine.handle(.endLine, now: now) }
    wasLine = false
    machine.handle(.open(true), now: now)
    afterMachine(changed: true)
  }

  private static func lineClass(_ k: WidgetAutoKind) -> String {
    switch k {
    case .alarm: return "alarm"
    case .person: return "person"
    case .end: return "end"
    case .back: return "back"
    case .note: return "note"
    }
  }

  private func perform(_ effects: [WidgetAutoEffect]) {
    for e in effects {
      switch e {
      case let .awayAck(id):
        commands?.awayAck(id: id) { o in log("widget.away ack \(WidgetController.outcomeClass(o))") }
      }
    }
  }

  /// Linia agenta mignie raz w swoim miejscu (alarm przy rozwiniętej skorupie; linie są zamrożone, nie skaczą).
  private func blink(_ id: String) {
    interaction.blink.insert(id)
    refresh()
    blinkClear?.cancel()
    let item = DispatchWorkItem { [weak self] in
      self?.interaction.blink = []
      self?.refresh()
    }
    blinkClear = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: item)
  }

  /// Klik w linię (§4.3): terminal, rozłożenie albo zwykła lista. Linia samoczynna działa tak samo, a klik w nią
  /// liczy się jako „widziana”.
  func lineTapped(_ l: WidgetLine) {
    // Klik w wiersz w trakcie zmiany nazwy tylko ją zapisuje (żadnego skoku do terminala ani karty).
    if interaction.rename.editing != nil {
      endRename("click", save: true)
      return
    }
    let now = WidgetController.nowMs()
    if interaction.mode == .auto {
      perform(autoLines.clicked(now: now))
      if machine.lineActive { machine.handle(.endLine, now: now) }
      wasLine = false
    }
    switch l.action {
    case let .terminal(id):
      if l.kind == .end, let endId = l.id.split(separator: ":", maxSplits: 1).last.map(String.init) {
        markSeen(endId, via: .open)
      }
      enterTerminal(id)
    case let .open(id):
      // Kolejka (np. powrót) czeka do zwinięcia — rozłożona linia nie jest listą (§6.1).
      cardOpenedByClick = id
      interaction.mode = .open(id)
      interaction.hoverRow = nil
      measureOpen(id)
      machine.handle(.open(true), now: now)
      refresh()
    case .lines:
      setMode(.lines)
    case .none:
      break
    }
    afterMachine(changed: true)
  }

  /// Wejście w terminal agenta: alarm „skończył” gaśnie, nieobejrzany koniec workflowu → `seen via open`.
  private func enterTerminal(_ id: String) {
    // Skok do terminala z rozłożonej linii samoczynnej to zajęcie się nią, nie zignorowanie.
    if autoOpenId == id { finishAutoOpen(ignored: false, now: WidgetController.nowMs()) }
    if let a = model.rows[id], a.group == "done" { interaction.enteredDone.insert(WidgetInteraction.doneKey(a)) }
    if let e = model.workflowEnds?.first(where: { $0.rowId == id && !$0.seen }) { markSeen(e.id, via: .open) }
    focusAgent(id, ackKey: doneAlarmKey(id))
  }

  /// Liczba linii pytania rozłożonej karty zmierzona krojem (`NSString.boundingRect`), żeby wysokość z MOCore zgadzała
  /// się z tym, co narysuje SwiftUI. Wiersze polecenia zgody liczy MOCore w kolumnach kroju mono.
  private var openQuestionLines: Int?
  /// Karty R2: wiersze pytania (w całości) i kafli zmierzone krojem karty, po `WidgetCardMeasure.key`.
  private var cardMeasures: [String: WidgetCardMeasure] = [:]
  /// Pytania rozwinięte przyciskiem „Show more” (do zwinięcia skorupy).
  private var showMoreIds: Set<String> = []

  /// Wiersze tekstu `s` krojem `f` w szerokości `w`.
  private static func lines(_ s: String, font f: NSFont, width w: CGFloat, max m: Int) -> Int {
    let r = (s as NSString).boundingRect(with: CGSize(width: max(1, w), height: 10_000),
                                         options: [.usesLineFragmentOrigin], attributes: [.font: f])
    let natural = NSLayoutManager().defaultLineHeight(for: f)
    return min(m, max(1, Int((r.height / natural).rounded())))
  }

  private static func sansFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    if WidgetUI.hasInterTight, let f = NSFont(name: "Inter Tight", size: size) {
      return NSFontManager.shared.convert(f, toHaveTrait: weight == .regular ? [] : .boldFontMask)
    }
    return .systemFont(ofSize: size, weight: weight)
  }

  /// Karta R2: pytanie krojem zwykłym 15 pt, tytuły kafli 14 pt, opisy 13 pt, w szerokościach z `R2CardLayout`.
  @discardableResult
  private func measureCard(_ id: String) -> Bool {
    guard let a = model.rows[id], let g = geometry, let raw = a.question else { return false }
    // Pytanie wieloczęściowe: mierzy się część, która stoi na karcie.
    let q = WidgetLines.shownQuestion(raw, draft: interaction.drafts[id])
    let key = WidgetCardMeasure.key(agentId: id, question: q)
    guard cardMeasures[key] == nil else { return false }
    let w = g.expandedWidth(left: g.wingWidth(viewState.leftWing), right: g.wingWidth(viewState.rightWing))
    let inner = R2CardLayout.innerWidth(listWidth: max(200, w - 2 * WidgetLineLayout.rowEdge))
    let tw = R2CardLayout.optionTextWidth(inner: inner)
    let label = Self.sansFont(14), desc = Self.sansFont(13)
    cardMeasures[key] = WidgetCardMeasure(
      questionLines: Self.lines(q.text, font: Self.sansFont(15, .medium), width: inner, max: R2CardLayout.questionFullMax),
      options: q.options.map { o in
        WidgetOptionLines(label: Self.lines(o.label, font: label, width: tw, max: R2CardLayout.optionLines),
                          desc: o.description.isEmpty ? 0
                            : Self.lines(o.description, font: desc, width: tw, max: R2CardLayout.optionLines))
      })
    return true
  }

  private func measureOpen(_ id: String) {
    openQuestionLines = nil
    measureCard(id)
    guard let a = model.rows[id], let g = geometry, let q = a.question else { return }
    let w = g.expandedWidth(left: g.wingWidth(viewState.leftWing), right: g.wingWidth(viewState.rightWing))
    // Karta: krój mono 12, interlinia 17, tekst za kolumną znaku, krawędzie 14 pt.
    let f = NSFont(name: "JetBrains Mono", size: SurfaceTokens.bodySize)
      ?? .monospacedSystemFont(ofSize: SurfaceTokens.bodySize, weight: .regular)
    let r = (q.text as NSString).boundingRect(
      with: CGSize(width: w - 2 * SurfaceTokens.rowEdge - SurfaceTokens.signColumn, height: 10_000),
      options: [.usesLineFragmentOrigin], attributes: [.font: f])
    let natural = NSLayoutManager().defaultLineHeight(for: f)
    openQuestionLines = min(WidgetLineLayout.maxQuestionLines, max(1, Int((r.height / natural).rounded())))
  }

  // MARK: alarmy (treść sprzed R2: kropki alarmów i ack)

  private func ack(_ key: String) {
    guard let acker, let agentId = flow.requestAck(key: key) else { return }
    refresh()
    acker.ack(agentId: agentId) { [weak self] status in
      guard let self, self.started else { return }
      self.flow.ackFinished(key: key, status: status)
      if status == 200 {
        log("widget.alarm ack ok")
      } else {
        log("widget.alarm ack failed reason=\(status.map { "http-\($0)" } ?? "unreachable")")
      }
      self.refresh()
      self.onUpdate?()
    }
  }

  // MARK: dane

  func received(_ s: AgentsSnapshot) {
    // Wyłączony dodatek Codex: jego wiersze nie wchodzą do wcięcia, listy ani menu paska (to samo `s` idzie dalej).
    let plain = s.withPlugins(codex: Plugins.codexOn())
    // Własne nazwy sesji wchodzą przed modelem: wiersz, karta, kropki, Follow i menu sygnetu widzą tę samą nazwę.
    namelessSnapshot = plain
    sessionNames.observe(plain, nowMs: WidgetController.wallMs())
    let s0 = named(plain)
    // „Hide”: ukryci schodzą do „Others” zanim powstanie model (bez kropki, karty na górze, alarmu i linii).
    hiddenAgents.observe(s0, nowMs: Double(WidgetController.nowMs()))
    if !closedSessions.isEmpty {
      // Zamknięty wraca sam przy nowej aktywności: sesja znów w zbiorze „moich” = już nie zamknięta.
      let listed = Set((s0.mine?.visible ?? []) + (s0.mine?.others ?? []))
      closedSessions.subtract(s0.agents.filter { listed.contains($0.id) }.compactMap(\.sessionId))
    }
    unhiddenSnapshot = s0
    everyAgent = Plugins.codexOn() ? s0.agents : named(s).agents
    hiddenRows = hiddenAgents.value.rowIds(in: s0)
    syncMutes()
    let s = s0.withHidden(hiddenRows)
    let raw = WidgetModel(snapshot: s)
    let fresh = raw.newAlarms(since: lastSnapshotModel)
    let m = raw
    let loudAll = m.newLoudAlarms(since: lastSnapshotModel)
    workflows.observe(raw, nowMs: WidgetController.nowMs())
    // R2 (D6) / FOLLOW: przerywa tylko śledzony (wprost albo przez grupę) albo workflow; stary demon: każdy głośny.
    var loud = WidgetInterrupt.filter(loudAll, model: raw, workflows: workflows, pins: interaction.pinOverrides,
                                      follow: followOverrides.apply(to: raw.follow, daemonNow: raw.daemonNow))
    // R3 S6: w czasie nieobecności alarmy nie rozwijają widgetu (kropki zmieniają kolor; po powrocie linia zbiorcza).
    if WidgetAway.suppressesExpand(raw.away) { loud = [] }
    // Nowe pytanie albo prośba o zgodę: linia od razu, także agenta nieśledzonego i po krótkiej turze (dźwięk bez zmian).
    let asked = WidgetAskOffers.take(&askTracker, model: raw, loud: loud.map(\.agentId),
                                     away: WidgetAway.suppressesExpand(raw.away), canShow: geometry != nil && raw.isMine)
      .filter { !hiddenRows.contains($0) }
    // Nowy koniec ważnego workflowu → linia samoczynna (jego alarm „done” nie daje drugiej linii).
    let freshEnds = endTracker.fresh(raw.workflowEnds)
    var lineEnd: WidgetWorkflowEnd?
    if let e = freshEnds.first, !hiddenRows.contains(e.rowId) {
      if WidgetWorkflowEnds.interrupts(e, alarms: raw.alarms), !WidgetAway.suppressesExpand(raw.away) {
        lineEnd = e
        loud.removeAll { $0.agentId == e.rowId && $0.kind == "done" }
      } else {
        log("widget.wfend quiet")
      }
    }
    lastSnapshotModel = raw
    lastSnapshot = s
    plus.snapshot(s)
    rawModel = raw
    onSnapshotForMenu?(s)
    onAgents?(s.agents)
    settleInteraction(raw)
    focusOverrides.settle(with: raw.focusMode)
    followOverrides.settle(with: raw.follow)
    if filterMemory.observe(active: filterProject, model: raw, nowMs: WidgetController.nowMs()) {
      log("widget.filter expired")
      setFilter(nil)
    }
    if let ends = raw.workflowEnds {
      let unseen = Set(ends.filter { !$0.seen }.map(\.id))
      endSeenLocal = endSeenLocal.intersection(unseen)
      autoSeenSent = autoSeenSent.intersection(Set(ends.map(\.id)))
    }
    hiddenWorkflows.prune(raw)
    let shown = applySeen(raw.applying(pins: interaction.pinOverrides, snapshot: s))
    let changed = shown != model
    model = shown
    // Karta propozycji ustępuje agentowi, który właśnie zaczął czekać na człowieka.
    usageYield()
    turns.observe(shown)
    pulse.observe(shown)
    flow.update(alarms: raw.alarms, fresh: loud)
    if !loud.isEmpty || !asked.isEmpty, geometry != nil {
      if raw.isMine {
        if !loud.isEmpty { log("widget.alarm line") }
        for a in loud { offerLine(.alarm(agentId: a.agentId)) }
        if !asked.isEmpty { log("widget.ask line") }
        for id in asked { offerLine(.alarm(agentId: id)) }
      } else {
        log("widget.alarm expand")
        send(.alarm)
      }
    } else if !fresh.isEmpty {
      log(loudAll.isEmpty ? "widget.alarm quiet" : "widget.alarm no-bell")
    }
    if let e = lineEnd, geometry != nil {
      log("widget.wfend line")
      offerLine(.end(endId: e.id, rowId: e.rowId))
    }
    autoConfirmEnds(raw)
    observeAway(raw.away)
    syncPersonCards()
    refresh()
    if changed { onUpdate?() }
  }

  /// §6.2: ukończony, nieobejrzany koniec po 10 min od końca → `seen via ok` raz (tylko przy łączu `up`).
  private func autoConfirmEnds(_ m: WidgetModel) {
    guard link == .up else { return }
    for id in WidgetWorkflowEnds.autoSeen(m.workflowEnds, daemonNow: m.daemonNow, sent: autoSeenSent) {
      autoSeenSent.insert(id)
      commands?.workflowSeen(id: id, via: .ok) { o in log("widget.wfend seen ok-auto \(WidgetController.outcomeClass(o))") }
    }
  }

  func linkChanged(_ l: AgentsLink) {
    link = l
    switch l {
    case .up:
      log("widget.daemon up")
    case .down(let n):
      log("widget.daemon down failures=\(n) reason=\(poller?.lastFailure?.logName ?? "unknown")")
      plus.linkLost()
      // Usługa mogła ruszyć od nowa (wyciszenie żyje w jej pamięci): po powrocie łącza wyciszenia idą jeszcze raz.
      mutesSent = []
      model = .empty
      flow.reset()
      pulse = WidgetWingPulse()
      lastSnapshotModel = nil
      lastSnapshot = nil
      // Bez usługi nie ma z czego przeliczać: zmiana ustawień wcięcia nie może przywrócić dawnej listy.
      namelessSnapshot = nil
      unhiddenSnapshot = nil
      everyAgent = nil
      rawModel = .empty
      resetInteraction()
      resetR3()
      onSnapshotForMenu?(nil)
      onAgents?([])
    case .connecting:
      break
    }
    refresh()
    onUpdate?()
  }

  // MARK: linie, pinezka, odpowiedzi

  /// Po skoku do terminala: zwinięcie, chyba że skorupę trzyma „Keep open”.
  private func collapseAfterJump() {
    if machine.full { return closeFullView(toList: false) }
    if model.isMine, machine.isPinned, !autoPinned { return }
    collapse()
  }

  private func resetInteraction() {
    for w in overrideClear.values { w.cancel() }
    overrideClear = [:]
    for w in sendClear.values { w.cancel() }
    sendClear = [:]
    blinkClear?.cancel()
    blinkClear = nil
    interaction = WidgetInteraction()
    hoverIntent.reset()
    rowFrames = [:]
    cardFrames = [:]
    store.voiceTarget = nil
    autoLines.reset()
    autoOpenId = nil
    autoGap?.cancel()
    autoGap = nil
    if machine.lineActive { machine.handle(.endLine, now: WidgetController.nowMs()) }
    wasLine = false
  }

  /// Po migawce: zdejmuje nadpisania pinezek, które demon już potwierdził, i nieaktualne „obejrzane skończył”.
  private func settleInteraction(_ m: WidgetModel) {
    guard let mn = m.mine else { return }
    for (id, p) in interaction.pinOverrides where mn.pin(id) == p {
      interaction.pinOverrides[id] = nil
      overrideClear[id]?.cancel()
      overrideClear[id] = nil
    }
    let done = Set(m.rows.values.filter { $0.group == "done" }.map(WidgetInteraction.doneKey))
    interaction.enteredDone = interaction.enteredDone.intersection(done)
    autoOpenMemory.prune(keep: Set(m.rows.keys))
    // Sprzątanie: schowanie potwierdzone (wiersza nie ma już w `mine`) — wróci sam przy nowej aktywności.
    let listed = Set(mn.visible + mn.others)
    interaction.dismissed = interaction.dismissed.intersection(listed)
    if let h = interaction.hoverRow, m.rows[h] == nil {
      interaction.hoverRow = nil
    }
    // Rozłożona linia, której agent przestał czekać, wraca do listy.
    // ta sama karta co akcja linii — pytanie sędziego bez opcji też trzyma linię otwartą.
    // Kartę osoby zdejmuje `syncPersonCards`.
    if case let .open(id) = interaction.mode, !id.hasPrefix(PersonCardFace.rowPrefix), !WidgetList.opensLine(m.rows[id]),
       interaction.sends[id] == nil {
      if autoOpenId == id {
        // Rozłożona samoczynnie, a agent dostał odpowiedź gdzie indziej: chowa się jej własną drogą.
        finishAutoOpen(ignored: false, now: WidgetController.nowMs())
        afterMachine(changed: true)
        return
      }
      interaction.mode = .lines
      machine.handle(.open(false), now: WidgetController.nowMs())
    }
  }

  /// „Hide” na wierszu agenta (lista, karta pytania albo zgody, „Others”) i na kropce-agencie. Przypięty wprost
  /// zostaje też odpięty (ukryty nie stoi po stronie przypiętych). Nic nie idzie do agenta: pytanie i prośba o zgodę
  /// czekają dalej, odpowiedź z „Others” zwykłą drogą.
  func hideAgent(_ id: String) {
    guard let s = unhiddenSnapshot, hiddenAgents.hide(rowId: id, in: s, nowMs: Double(WidgetController.nowMs())) else { return }
    log("widget.hide agent")
    if let f = viewState.follow ?? r3Context().follow, f.items.contains(where: { $0.kind == .agent && $0.id == id }) {
      togglePin(id)
    } else if viewState.follow == nil, (interaction.pinOverrides[id] ?? rawModel.mine?.pin(id))?.pinned == true {
      togglePin(id)
    }
    reapplyHidden(closing: [id])
  }

  /// „Hide” na kropce grupy (tab, projekt): agenci tej grupy z chwili kliknięcia schodzą do „Others”, kropka znika.
  /// Agent, który dołączy do grupy później, jest widoczny normalnie.
  func hideGroup(_ id: String) {
    guard let s = unhiddenSnapshot, hiddenAgents.hide(group: id, in: s, nowMs: Double(WidgetController.nowMs())) else { return }
    log("widget.hide group")
    reapplyHidden(closing: hiddenAgents.value.rowIds(in: s))
  }

  /// „Show” w „Others”: ukryty wraca na swoje miejsce (ukryty razem z kropką-grupą — cały zbiór z tamtego kliknięcia).
  func showAgent(_ id: String) {
    guard let s = unhiddenSnapshot, hiddenAgents.show(rowId: id, in: s) else { return }
    log("widget.hide show")
    reapplyHidden(closing: [])
  }

  /// Przeliczenie modelu z ostatniej migawki po zmianie ukrytych. Linie układają się od nowa (zamrożenie znika), karta
  /// ukrytego się zamyka. Alarmy odsłoniętego nie liczą się jako nowe (bez linii samoczynnej po „Show”).
  private func reapplyHidden(closing: Set<String>) {
    guard let s0 = unhiddenSnapshot else { refresh(); return }
    hiddenRows = hiddenAgents.value.rowIds(in: s0)
    syncMutes()
    let s = s0.withHidden(hiddenRows)
    let raw = WidgetModel(snapshot: s)
    lastSnapshotModel = raw
    lastSnapshot = s
    rawModel = raw
    flow.update(alarms: raw.alarms, fresh: [])
    model = applySeen(raw.applying(pins: interaction.pinOverrides, snapshot: s))
    interaction.freeze = WidgetLineFreeze()
    if case let .open(id) = interaction.mode, closing.contains(id) { interaction.mode = .lines }
    if case let .alarm(agentId: a)? = autoLines.current, closing.contains(a), interaction.mode == .auto { interaction.mode = .lines }
    refresh()
    onUpdate?()
  }

  /// Dźwięk alarmu i baner gra usługa: ukryte sesje dostają tam wyciszenie, odsłonięte i zakończone — odciszenie.
  /// Tylko dźwięk i baner: prośba o zgodę zostaje czekająca, nic nie idzie do agenta. Odmowa usługi zostaje w dzienniku
  /// (bez ponawiania do utraty łącza); ukrycie w aplikacji działa wtedy jak dotąd.
  private func syncMutes() {
    guard link == .up, let c = commands else { return }
    let want = hiddenAgents.sessionIds
    for sid in want.subtracting(mutesSent).sorted() {
      mutesSent.insert(sid)
      c.mute(sessionId: sid, on: true) { o in log("widget.hide mute on \(WidgetController.outcomeClass(o))") }
    }
    for sid in mutesSent.subtracting(want).sorted() {
      mutesSent.remove(sid)
      c.mute(sessionId: sid, on: false) { o in log("widget.hide mute off \(WidgetController.outcomeClass(o))") }
    }
  }

  /// Model z nadpisaniami pinezek z ostatniej migawki (klik działa od razu).
  private func rebuildModel() {
    guard let s = lastSnapshot else { return }
    model = rawModel.applying(pins: interaction.pinOverrides, snapshot: s)
    // Szkic pytania wieloczęściowego żyje tylko z decyzją, do której należy.
    interaction.drafts = interaction.drafts.filter { id, d in model.rows[id]?.question.map(d.matches) ?? false }
    // Tekst pola też: nigdy nie przechodzi na inne pytanie. Pisanie w toku przy decyzji, której już nie ma: nic nie idzie.
    let writing = interaction.answerField.editing
    if interaction.answerField.prune(keeping: Set(model.rows.values.compactMap { $0.question?.requestId })),
       let w = writing {
      log("widget.answer field changed")
      updateListenHold()
      applyKeyboardNeed()
      setSend(w.agentId, .failed(WidgetCommands.staleText))
    }
    refresh()
    onUpdate?()
  }

  /// Kropka grupy pod punktem ekranu (pole trafienia = kropka + odstęp, cała wysokość pasa).
  private func tabAt(_ p: CGPoint) -> String? {
    guard let g = geometry else { return nil }
    let (lw, rw) = (g.wingWidth(viewState.leftWing), g.wingWidth(viewState.rightWing))
    let dotsLeft = !viewState.sides.followOnLeft
    let anchors = g.wingAnchors(left: lw, right: rw)
    let zone = dotsLeft ? anchors.left : anchors.right
    let items = dotsLeft ? viewState.left : viewState.right
    let frames = WidgetBandLayout.frames(items, in: zone, leading: dotsLeft)
    for (i, item) in items.enumerated() where i < frames.count {
      guard case let .tab(id, _, _, _) = item else { continue }
      let f = frames[i]
      let hit = CGRect(x: f.midX - (WidgetLayout.dot + WidgetLayout.dotGap) / 2, y: zone.minY,
                       width: WidgetLayout.dot + WidgetLayout.dotGap, height: zone.height)
      if hit.contains(p) { return id }
    }
    return nil
  }

  /// D4: kropki w spoczynku nie rozwijają widgetu (najechanie = sama nazwa grupy). Strona śledzonych
  /// (linia postępu, kropki) też nie — najechanie daje etykietę „co się dzieje” pod pasem.
  private func excludesHover(_ p: CGPoint) -> Bool {
    model.isMine && machine.presentation == .resting && geometry?.fitsNotch != true
      && (tabAt(p) != nil || wingItemAt(p) != nil)
  }

  /// Linia pod punktem ekranu (ramki zgłasza widok w układzie hosta).
  private func rowAt(_ p: CGPoint) -> String? {
    guard let panel else { return nil }
    let local = CGPoint(x: p.x - panel.frame.minX, y: panel.frame.maxY - p.y)
    return WidgetHoverIntent.hit(point: local, headers: rowFrames, preferred: interaction.hoverRow)
  }

  /// Karta pytania albo zgody pod punktem ekranu (cała karta, nie tylko nagłówek): id jej wiersza. Tylko prawy klik.
  func cardAt(_ p: CGPoint) -> String? {
    guard let panel, machine.presentation == .expanded else { return nil }
    let local = CGPoint(x: p.x - panel.frame.minX, y: panel.frame.maxY - p.y)
    return cardFrames.first { $0.value.contains(local) }?.key
  }

  /// Ruch kursora nad panelem (układ ekranu; nil = poza skorupą): kropka grupy i linia pod kursorem (pinezka od razu,
  /// bez opóźnienia; ruch bez ruchu myszy odsiewa `WidgetHoverIntent`).
  private func pointerMoved(_ p: CGPoint?) {
    // Tryb dopasowania: najechanie liczą znaczniki SwiftUI (pytanie ↔ część wiersza); wyjście ze skorupy zdejmuje
    // wskazania od strony wcięcia.
    if let c = customize {
      if p == nil { c.leave(.notch) }
      return
    }
    guard model.isMine, panel != nil else { return }
    let moved = hoverIntent.moved(to: p)
    let tab = p.flatMap(tabAt)
    // Strona śledzonych tylko w spoczynku: po rozwinięciu to samo mówią linie.
    let wing = machine.presentation == .resting ? p.flatMap(wingItemAt) : nil
    if tab != interaction.tabHover || wing != interaction.wingHover {
      interaction.tabHover = tab
      interaction.wingHover = wing
      refresh()
    }
    HoverSpot.pointer = machine.presentation == .expanded && !machine.full ? p : nil
    guard machine.presentation == .expanded, !machine.full, let p else {
      if interaction.hoverRow != nil, p == nil {
        interaction.hoverRow = nil
        refresh()
      }
      return
    }
    guard moved else { return }
    let id = rowAt(p)
    let row = id
    guard row != interaction.hoverRow else { return }
    interaction.hoverRow = row
    refresh()
  }

  /// Alarm „skończył” agenta do potwierdzenia przy wejściu w jego terminal (D5: gaśnie po wejściu).
  private func doneAlarmKey(_ id: String) -> String? {
    flow.queue.first { $0.agentId == id && $0.kind == "done" }?.key
  }

  /// D3: klik w pas = terminal najpilniejszego. Stary demon: przypnij / odepnij jak przed R2.
  private func bandTapped() {
    guard model.isMine else {
      send(.click)
      return
    }
    guard let id = model.urgentId else { return }
    enterTerminal(id)
  }

  /// D5: klik w lewe skrzydło = terminal przypiętego (najstarszy czekający, inaczej agent z motywu). R3: gdy skrzydło
  /// niesie biegnący workflow — jego agent.
  private func leftWingTapped() {
    if viewState.leftKind == .workflow, let row = WidgetLeftWing.runningWorkflowRow(model) {
      enterTerminal(row.id)
      return
    }
    guard let id = model.leftWingTarget else { return }
    enterTerminal(id)
  }

  /// D4: klik w kropkę tabu = ten tab w Obsidianie na najpilniejszym agencie.
  private func focusTab(_ tabId: String) {
    guard let c = commands else {
      showNote(AgentFocus.unreachableText)
      return
    }
    c.focusTab(tabId: tabId) { [weak self] o in
      guard let self else { return }
      log("widget.focus-tab \(WidgetController.outcomeClass(o))")
      if o == .ok {
        WidgetController.activate(bundleId: "md.obsidian")
        self.collapseAfterJump()
      } else {
        self.showRefusal(WidgetCommands.text(o))
      }
    }
  }

  static func outcomeClass(_ o: WidgetCommandOutcome) -> String {
    switch o {
    case .ok: return "ok"
    case .refused: return "refused"
    case .unsupported: return "unsupported"
    case .unreachable: return "unreachable"
    }
  }

  /// Pinezka (D5) i „Follow” / „Unfollow” w menu: demon z `follow` → `POST /api/follow`; demon R2/R3 → przypięcie
  /// (`POST /api/pin`, słownik jak po FOLLOW). Od razu w widoku (nadpisanie), potwierdza demon.
  func togglePin(_ id: String) {
    guard model.isMine else { return }
    if let f = viewState.follow ?? r3Context().follow {
      let row = model.rows[id]
      setFollow(id, on: !f.contains(id), kind: .agent, name: row?.name ?? "",
                state: row.map(WidgetChips.state) ?? .idle)
      return
    }
    var p = interaction.pinOverrides[id] ?? rawModel.mine?.pin(id) ?? WidgetPin()
    p.pinned.toggle()
    if p.pinned, model.pinnedIds.count >= 5 {
      showNote(WidgetCommands.pinLimitText)
      return
    }
    interaction.pinOverrides[id] = p
    overrideClear[id]?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.overrideClear[id] = nil
      self.interaction.pinOverrides[id] = nil
      self.rebuildModel()
    }
    overrideClear[id] = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(WidgetController.pinOverrideMs), execute: item)
    rebuildModel()
    guard let c = commands else { return }
    c.pin(agentId: id, pinned: p.pinned, bell: nil) { [weak self] o in
      guard let self else { return }
      log("widget.pin \(WidgetController.outcomeClass(o))")
      guard o != .ok else { return }
      self.overrideClear[id]?.cancel()
      self.overrideClear[id] = nil
      self.interaction.pinOverrides[id] = nil
      self.rebuildModel()
      self.showNote(WidgetCommands.text(o), agentId: id)
    }
  }

  private func setSend(_ id: String, _ st: WidgetSendState?) {
    if let st, case .sending = st { adoptAutoOpen(id) }
    interaction.sends[id] = st
    sendClear[id]?.cancel()
    sendClear[id] = nil
    if let st, case .sending = st {} else if st != nil {
      let item = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.sendClear[id] = nil
        self.interaction.sends[id] = nil
        self.refresh()
      }
      sendClear[id] = item
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(WidgetLineTiming.autoMs), execute: item)
    }
    refresh()
  }

  /// Po udanej odpowiedzi rozłożona linia składa się do jednej: „Docs · ✓ Answer sent” na 4 s (§4.5 pkt 7).
  private func answered(_ id: String, text: String) {
    let now = WidgetController.nowMs()
    if case .open(id) = interaction.mode {
      interaction.mode = .lines
      machine.handle(.open(false), now: now)
      // Kolejka odłożona przy rozłożonej linii zostaje: pokaże się po „Answer sent”.
      let r = autoLines.offer(.note(text: text, agentId: id), now: now, expanded: false)
      perform(r.effects)
      if let k = r.show {
        interaction.mode = .auto
        machine.handle(.line(untilMs: k.deadline(shownAt: now)), now: now)
        wasLine = true
      }
      afterMachine(changed: true)
    } else {
      showNote(text, agentId: id)
    }
  }

  /// Pytanie wieloczęściowe: część, która stała na karcie przy starcie dyktowania (po id wiersza).
  private var voicePart: [String: Int] = [:]

  /// Pytanie wieloczęściowe tego wiersza, na które karta odpowiada sama (usługa trzyma decyzję, są wszystkie części).
  private func multiPartQuestion(_ id: String) -> WidgetAgentQuestion? {
    guard let q = model.rows[id]?.question, q.multiPart else { return nil }
    return q
  }

  /// Odpowiedź na część pytania wieloczęściowego (`at` = część na karcie w chwili kliknięcia albo startu dyktowania):
  /// zapis w szkicu i następna część. Komplet idzie jedną decyzją tylko z kliknięcia (`send`); dyktowanie w ostatniej
  /// części zapisuje tekst i karta czeka na „Send”. Decyzja: `WidgetQuestionDraft.step` (MOCore, testowana).
  private func answerPart(_ id: String, _ q: WidgetAgentQuestion, requestId rid: String?, at: Int, send: Bool,
                          _ value: (WidgetQuestionPart) -> WidgetAnswerValue?) {
    applyPart(id, q, WidgetQuestionDraft.step(q, draft: interaction.drafts[id], requestId: rid, at: at, send: send,
                                              value: value), voice: !send)
  }

  /// Wykonanie decyzji o części: szkic, przejście, wysyłka kompletu albo krótka linia na karcie.
  private func applyPart(_ id: String, _ q: WidgetAgentQuestion, _ d: WidgetQuestionDraft.Step, voice: Bool = false) {
    switch interaction.sends[id] {
    case .sending?, .sent?: return
    default: break
    }
    switch d {
    case .stale:
      setSend(id, .failed(WidgetCommands.staleText))
    case .moved:
      log("widget.answer part moved")
      // Kliknięcie z poprzedniej części (podwójny klik) nie zostawia śladu; dyktowanie po „Back” mówi, że przepadło.
      if voice { setSend(id, .failed(WidgetQuestionDraft.otherPartText)) }
    case .invalid:
      log("widget.answer part invalid")
    case let .keep(next):
      interaction.drafts[id] = next
      log("widget.answer part \(next.step)/\(q.steps)")
      showMoreIds.remove(id)
      refresh()
    case let .send(next, all):
      interaction.drafts[id] = next
      guard let rid = q.requestId else { return }
      if q.multiPart {
        sendAnswers(id, all, requestId: rid)
      } else if case let .text(t)? = all.first {
        // Pytanie jednoczęściowe z tekstem z pola: `POST /api/answer {id, requestId, text}`.
        sendWords(id, t, requestId: rid, kind: "field")
      }
    }
  }

  /// „Back” w pytaniu wieloczęściowym: poprzednia część tej samej decyzji (jej odpowiedź zostaje zaznaczona).
  private func answerBack(_ id: String, requestId rid: String?) {
    if case .sending = interaction.sends[id] { return }
    guard let q = multiPartQuestion(id), rid == q.requestId, var d = interaction.drafts[id], d.matches(q), d.back() else { return }
    interaction.drafts[id] = d
    showMoreIds.remove(id)
    refresh()
  }

  /// Komplet odpowiedzi pytania wieloczęściowego (`POST /api/answer {id, requestId, answers}`). Po porażce szkic zostaje
  /// (karta na ostatniej części); nieaktualną decyzję usługa odrzuca bez wpisu.
  private func sendAnswers(_ id: String, _ all: [WidgetAnswerValue], requestId rid: String) {
    guard let c = commands else {
      showNote(AgentFocus.unreachableText, agentId: id)
      return
    }
    setSend(id, .sending(option: nil))
    c.answer(agentId: id, answers: all, requestId: rid) { [weak self] o in
      guard let self else { return }
      log("widget.answer parts \(WidgetController.outcomeClass(o))")
      if o == .ok {
        // Szkic zostaje do następnej migawki (karta stoi na ostatniej części do zamknięcia, bez błysku części 1);
        // `rebuildModel` zdejmuje go, gdy decyzji już nie ma.
        self.setSend(id, .sent(option: nil))
        self.answered(id, text: "✓ Answer sent")
      } else {
        self.setSend(id, .failed(WidgetCommands.text(o, codex: self.model.rows[id]?.provider == "codex") ?? WidgetCommands.failedText))
      }
    }
  }

  /// D2: wybór opcji (`POST /api/answer {id, option}`).
  private func answer(_ id: String, options: [Int], requestId: String?) {
    guard let c = commands, !options.isEmpty else { return }
    // Pytanie wieloczęściowe idzie wyłącznie przez `answerPart` z numerem części z kliknięcia (karta tu nie trafia).
    if multiPartQuestion(id) != nil { return }
    if case .sending = interaction.sends[id] { return }
    let one = options.count == 1 ? options[0] : nil
    setSend(id, .sending(option: one))
    c.answer(agentId: id, options: options, requestId: requestId) { [weak self] o in
      guard let self else { return }
      log("widget.answer \(WidgetController.outcomeClass(o))")
      if o == .ok {
        self.setSend(id, .sent(option: one))
        self.answered(id, text: "✓ Answer sent")
      } else {
        self.setSend(id, .failed(WidgetCommands.text(o, codex: self.model.rows[id]?.provider == "codex") ?? WidgetCommands.failedText))
      }
    }
  }

  /// D9: „Allow” / „Deny” (`POST /api/permission {id, allow}`); w stanie wysyłki 1 = allow, 0 = deny.
  private func permission(_ id: String, allow: Bool, requestId: String?) {
    guard let c = commands else { return }
    if case .sending = interaction.sends[id] { return }
    setSend(id, .sending(option: allow ? 1 : 0))
    c.permission(agentId: id, allow: allow, requestId: requestId) { [weak self] o in
      guard let self else { return }
      log("widget.permission \(WidgetController.outcomeClass(o))")
      if o == .ok {
        self.setSend(id, .sent(option: allow ? 1 : 0))
        self.answered(id, text: allow ? "✓ Allowed" : "Denied")
      } else {
        self.setSend(id, .failed(WidgetCommands.text(o, codex: self.model.rows[id]?.provider == "codex") ?? WidgetCommands.failedText))
      }
    }
  }

  /// Wiersz głosu nagrywa dla agenta (`WidgetVoice`), nil = koniec.
  func setVoiceTarget(_ id: String?) {
    guard store.voiceTarget != id else { return }
    store.voiceTarget = id
  }

  /// D2: tekst z dyktowania do agenta (`POST /api/answer {id, text}`). `rid` = pytanie widoczne przy starcie nagrania;
  /// gdy w międzyczasie przyszło inne pytanie, usługa odpowiada „changed” zamiast przypisać tekst nowemu.
  func answerText(_ id: String, requestId rid: String?, _ text: String) {
    setVoiceTarget(nil)
    let part = voicePart.removeValue(forKey: id)
    guard commands != nil else {
      showNote(AgentFocus.unreachableText, agentId: id)
      return
    }
    // Pytanie wieloczęściowe: własne słowa są odpowiedzią na część z chwili startu nagrania (inna część = nic).
    if let q = multiPartQuestion(id) {
      guard let part else {
        setSend(id, .failed(WidgetQuestionDraft.otherPartText))
        return
      }
      answerPart(id, q, requestId: rid, at: part, send: false) { _ in WidgetAnswerValue.words(text) }
      return
    }
    sendWords(id, text, requestId: rid, kind: "voice")
  }

  /// Własne słowa jako odpowiedź na pytanie jednoczęściowe (`POST /api/answer {id, text, requestId}`): dyktowanie
  /// (od razu) albo tekst z pola karty (klik „Send”).
  private func sendWords(_ id: String, _ text: String, requestId rid: String?, kind: String) {
    guard let c = commands else {
      showNote(AgentFocus.unreachableText, agentId: id)
      return
    }
    setSend(id, .sending(option: nil))
    c.answer(agentId: id, text: text, requestId: rid) { [weak self] o in
      guard let self else { return }
      log("widget.answer \(kind) \(WidgetController.outcomeClass(o))")
      if o == .ok {
        self.setSend(id, .sent(option: nil))
        self.answered(id, text: "✓ Answer sent")
      } else {
        self.setSend(id, .failed(WidgetCommands.text(o, codex: self.model.rows[id]?.provider == "codex") ?? WidgetCommands.failedText))
      }
    }
  }

  // MARK: R3 — skupienie, koniec workflowu, powrót, lease, mostek

  /// Legendy klawiszy we wcięciu: ustawienie „Show keyboard hints” (domyślnie wyłączone). Tu jedyne miejsce odczytu.
  static var keyHintsOn: Bool { WidgetSettingsStore.app.value.keyHints }
  /// Dodatek dyktowania (domyślnie wyłączony): mikrofon i dyktowanie odpowiedzi w karcie. Tu jedyne miejsce odczytu.
  static var dictationOn: Bool { Plugins(storage: UserDefaults.standard).isOn(.dictation) }

  /// Stan rund 3 i kierunku A do widoku.
  private func r3Context() -> WidgetR3Context {
    let focus = focusOverrides.apply(to: model.focusMode, tabs: model.tabs, daemonNow: model.daemonNow)
    var c = WidgetR3Context(focus: focus, petActive: bridge.petActive)
    c.glaukaCharacter = WidgetSettingsStore.app.value.glaukaCharacter
    c.follow = followOverrides.apply(to: model.follow, daemonNow: model.daemonNow)
    c.sides = sides
    c.filterProject = filterProject
    c.setup = readSetupRow()
    c.window = true
    c.people = engine.rows
    c.autoLine = interaction.mode == .auto ? autoLines.current : nil
    c.note = note
    c.listening = glaukaHeard
    c.trails = trailOrigins()
    if case .open = interaction.mode {
      c.openQuestionLines = openQuestionLines
    }
    c.cardMeasures = cardMeasures
    c.showMore = showMoreIds
    c.hidden = hiddenWorkflows
    c.hiddenAgents = hiddenRows
    c.layout = layoutStore.value
    c.keyHints = WidgetController.keyHintsOn
    // Ten Mac i Maki, które sterują agentem z listy (sparowane Maki bez agentów w liście się nie liczą).
    c.macCount = WidgetListTitle.macCount(trails: c.trails, agents: Set(model.rows.keys))
    c.dictation = WidgetController.dictationOn
    if let g = geometry {
      c.bandHeight = g.bandHeight
      let (lw, rw) = (g.wingWidth(viewState.leftWing), g.wingWidth(viewState.rightWing))
      // Otwarte pole „+” zabiera swoją wysokość liście i karcie, więc samo jest zawsze widoczne w całości.
      c.ceiling = WidgetPlusStack.listCeiling(WidgetLineLayout.ceiling(screenHeight: g.screen.frame.height),
                                              plus: plusHeight(g, left: lw, right: rw))
      let w = g.expandedWidth(left: lw, right: rw)
      c.listWidth = max(200, w - 2 * WidgetLineLayout.rowEdge)
      c.cellWidth = SurfaceUI.cellWidth
    }
    if let g = geometry, g.bandHeight > 0 {
      c.listFocus = machine.cursorOver
    }
    return c
  }

  /// Lease widza: tylko rozłożona linia z pytaniem albo zgodą (S6, MINIMAL-A §4.5 pkt 9).
  private func updateLease() {
    guard let c = commands else { return }
    let want = WidgetLease.wants(viewState, autoOpenUnseen: autoOpenStanding && !autoOpenSeen)
    let now = WidgetController.nowMs()
    if lease.shouldSend(ready: want, nowMs: now) {
      log("widget.lease ready=\(want ? 1 : 0)")
      c.viewer(id: viewerId, ready: want)
    }
    leaseTimer?.cancel()
    leaseTimer = nil
    guard want else { return }
    let item = DispatchWorkItem { [weak self] in
      self?.leaseTimer = nil
      self?.updateLease()
    }
    leaseTimer = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(WidgetLease.renewMs), execute: item)
  }

  /// Look z kliknięcia wszedł na ekran albo z niego zszedł (`bridge.glaukaLookUp`).
  func glaukaCardChanged() { glaukaYieldChanged(bridge.glaukaLookUp) }

  /// STYK (runda 3): karta Glauki weszła na ekran albo z niego zeszła. Stojąca linia samoczynna nie gaśnie pod kartą
  /// (termin wstrzymany w maszynie); po zamknięciu wraca do swojego terminu, a kolejka rusza po `resumeAfterCardMs`.
  private func glaukaYieldChanged(_ up: Bool) {
    guard up != glaukaCardUp else { return }
    glaukaCardUp = up
    log(up ? "widget.line yield to glauka card" : "widget.line glauka card gone")
    let changed = machine.holdLine(up, now: WidgetController.nowMs())
    if !up { scheduleAutoResume(after: WidgetGlaukaYield.resumeAfterCardMs) }
    if changed { afterMachine(changed: true) } else { armDeadline() }
  }

  /// Mostek W2 → W1: pet, rozmowa, Look.
  private func subscribeBridge() {
    bridgeSubs = [
      bridge.$petActive.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
        DispatchQueue.main.async { self?.refresh() }
      },
      bridge.$conversationOpen.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] open in
        DispatchQueue.main.async { self?.conversationChanged(open) }
      },
      bridge.$glaukaListening.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] heard in
        DispatchQueue.main.async { self?.listeningChanged(heard) }
      },
      // Look z kliknięcia na ekranie: linia samoczynna ustępuje jak przed kartą.
      bridge.$glaukaLookUp.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
        DispatchQueue.main.async { self?.glaukaCardChanged() }
      },
    ]
  }

  /// Skorupa rozwinięta z jakiegokolwiek powodu (lista, linia samoczynna, rozłożona linia) — sowa się chowa (§8.3:
  /// zerknięcie tylko w spoczynku; §8.4). Otwarta rozmowa i tak wygrywa w `GlaukaPetModel.resolve` (sowa z kapsułą
  /// stoi wtedy pod dołem skorupy).
  private func bridgeExpanded() {
    // Tryb dopasowania trzyma skorupę rozwiniętą bez stanu maszyny: sowa chowa się tak samo.
    if customize != nil { GlaukaPetController.shared.shellExpanded(true); return }
    GlaukaPetController.shared.shellExpanded(machine.presentation == .expanded)
  }

  /// WIDGET-R4: Glauka zaczęła albo skończyła słuchać (przycisk Glauki). Powód `listening` trzyma skorupę rozwiniętą,
  /// choć otwarta rozmowa wyłącza najechanie; koniec słuchania oddaje skorupę zwykłym regułom (sowa z kapsułą prowadzi
  /// dalej rozmowę, jak przy „Talk to Glauka”).
  private func listeningChanged(_ heard: String?) {
    let was = glaukaHeard != nil
    glaukaHeard = heard
    if was != (heard != nil) {
      log("widget.glauka \(heard != nil ? "listening" : "listening-end")")
      let changed = machine.handle(.listen(listenHold), now: WidgetController.nowMs())
      afterMachine(changed: changed)
    }
    refresh()
  }

  /// WIDGET-R4: klik w przycisk Glauki — ta sama rozmowa co „Talk to Glauka”, tryb głosu (start / stop nagrania).
  func glaukaTapped() {
    guard glaukaOn else { return }
    if machine.isPinned, glaukaHeard == nil { send(.click) }
    bridge.talkVoice?()
  }

  /// Szerokość tekstu linii krojem linii (Inter Tight 13 pt; nazwa półgruba), jak rysuje `LineRowView`.
  static let measureLineText: WidgetLineFit.Measure = { text, bold in
    let f = bold ? lineFonts.bold : lineFonts.regular
    return (text as NSString).size(withAttributes: [.font: f]).width
  }
  /// Krój wiersza listy: JetBrains Mono 12 pt (nazwa 600), jak `SurfaceUI.body`.
  static let lineFonts: (regular: NSFont, bold: NSFont) = {
    let fm = NSFontManager.shared
    let r = fm.font(withFamily: "JetBrains Mono", traits: [], weight: 5, size: 12)
      ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
    let b = fm.font(withFamily: "JetBrains Mono", traits: [], weight: 8, size: 12)
      ?? .monospacedSystemFont(ofSize: 12, weight: .semibold)
    return (r, b)
  }()

  /// Wariant przycisku Glauki: `WidgetGlaukaButton.selected`, a w uprzęży zrzutów nadpisanie z `widget.glauka.variant`.
  var glaukaVariant: WidgetGlaukaButtonVariant {
    UserDefaults.standard.string(forKey: "widget.glauka.variant").flatMap(WidgetGlaukaButtonVariant.init(rawValue:))
      ?? WidgetGlaukaButton.selected
  }

  /// Przycisk Glauki na ekranie (rozwinięta skorupa z treścią kierunku A, Glauka włączona albo właśnie słucha).
  var glaukaButtonShown: Bool {
    WidgetGlaukaButton.shows(expanded: machine.presentation == .expanded, glaukaOn: glaukaOn,
                             body: viewState.body?.lines, listening: glaukaHeard != nil)
  }

  /// Rozmowa z Glauką otwarta: najechanie nie rozwija linii, skorupa z najechania się zwija (§8.4).
  private func conversationChanged(_ open: Bool) {
    let changed = machine.blockHover(open, now: WidgetController.nowMs())
    afterMachine(changed: changed)
  }

  /// Końce obejrzane lokalnie (klik w linię końca, znak w pasie, linię agenta), zanim demon potwierdzi.
  private func applySeen(_ m: WidgetModel) -> WidgetModel {
    guard !endSeenLocal.isEmpty, var ends = m.workflowEnds else { return m }
    for i in ends.indices where endSeenLocal.contains(ends[i].id) && ends[i].seenAt == nil {
      ends[i].seenAt = m.daemonNow ?? 0
    }
    var out = m
    out.workflowEnds = ends
    return out
  }

  private func markSeen(_ id: String, via: WidgetWorkflowEndVia, failed: (() -> Void)? = nil) {
    guard !endSeenLocal.contains(id) else { return }
    endSeenLocal.insert(id)
    model = applySeen(model)
    commands?.workflowSeen(id: id, via: via) { [weak self] o in
      log("widget.wfend seen \(via.rawValue) \(WidgetController.outcomeClass(o))")
      guard let self, o != .ok, o != .unsupported else { return }
      self.endSeenLocal.remove(id)
      failed?()
      self.rebuildModel()
    }
  }

  /// Zdjęcie znaku workflowu z pasa (dwuklik, „Dismiss”). Koniec: ta sama droga potwierdzenia co „ok”
  /// (`POST /api/workflow-ends/seen`, `via: "ok"`); odmowa usługi przywraca znak. Biegnący przebieg: tylko lokalnie, do
  /// jego końca — żadnego żądania, workflow i agent pracują dalej.
  func dismissWorkflow(_ sign: WidgetWorkflowSign) {
    hiddenWorkflows.hide(sign)
    let ends: [String]
    switch sign {
    case let .end(id): ends = [id]
    case let .running(_, _, e): ends = e
    }
    log("widget.wfend dismiss \(ends.isEmpty ? "run" : "end")")
    for id in ends where model.workflowEnds?.first(where: { $0.id == id })?.seen == false {
      markSeen(id, via: .ok) { [weak self] in self?.hiddenWorkflows.ends.remove(id) }
    }
    refresh()
  }

  /// Klik w znak końca workflowu: pierwszy klik od razu terminal agenta workflowu (jak przed dwuklikiem), drugi klik
  /// dwukliku zdejmuje znak.
  func endMarkClick(_ id: String, clickCount: Int) {
    if clickCount >= 2 { dismissWorkflow(.end(id)) } else { leftTarget(.workflowEnd(id)) }
  }

  /// Klik w wiersz śledzonych (zwolnienie bez przeciągnięcia), bez czekania: pierwszy klik od razu robi to samo co
  /// dotąd (terminal albo grupa), drugi klik dwukliku (`clickCount` 2 z systemu) zdejmuje znak workflowu z wiersza.
  func followRowClick(_ id: String, clickCount: Int) {
    if clickCount >= 2 {
      if let sign = viewState.followLine(id)?.sign { dismissWorkflow(sign) }
      return
    }
    if let l = viewState.follow?.item(id) {
      leftTarget(l.kind == .agent ? .agent(l.id) : .group(l.id))
    } else if viewState.followLine(id)?.live == true {
      // Nieśledzona rozmowa z biegnącą pracą na wolnej stronie: klik prowadzi do jej terminala.
      leftTarget(.agent(id))
    }
  }

  /// Klik w element lewego skrzydła (S2): znak końca → terminal agenta workflowu (+ obejrzane), tab → jego terminal,
  /// agent → jego terminal, grupa → `/api/focus-group`.
  func leftTarget(_ t: WidgetLeftTarget) {
    switch t {
    case let .workflowEnd(id):
      guard let e = model.workflowEnds?.first(where: { $0.id == id }) else { return }
      markSeen(id, via: .open)
      enterTerminal(e.rowId)
    case let .tab(id): focusTab(id)
    case let .agent(id): enterTerminal(id)
    case let .group(id): focusGroup(id)
    }
  }

  /// „Stop turn” (S6, menu): Esc do terminala hosta; odmowa = notka na linii.
  func stopTurn(_ id: String) {
    guard let c = commands else { return }
    c.interrupt(agentId: id) { [weak self] o in
      log("widget.interrupt \(WidgetController.outcomeClass(o))")
      if o != .ok { self?.showNote(WidgetCommands.text(o), agentId: id) }
    }
  }

  // MARK: Sprzątanie — „Close” (menu) i „Clear finished”

  /// „Close”: linia od razu wyszarzona w swoim miejscu (znika po zwinięciu — lista nie skacze), demon chowa agenta
  /// do nowej aktywności; odmowa = linia wraca z notką.
  func dismissRow(_ id: String) {
    guard model.mine?.tidy == true, let c = commands else { return }
    interaction.dismissed.insert(id)
    if interaction.hoverRow == id { interaction.hoverRow = nil }
    refresh()
    c.dismiss(agentId: id) { [weak self] o in
      guard let self else { return }
      log("widget.dismiss \(WidgetController.outcomeClass(o))")
      guard o != .ok else { return self.noteClosed([id]) }
      self.interaction.dismissed.remove(id)
      self.refresh()
      self.showNote(WidgetCommands.text(o), agentId: id)
    }
  }

  /// „Clear finished”: demon chowa skończonych i bezczynnych; schowane znikają od razu.
  func tidyFinished() {
    guard model.mine?.tidy == true, let c = commands else { return }
    let filter = model.filter.flatMap { $0.projectId == filterProject ? $0 : nil }
    let shown = filter.map { $0.visible + $0.others } ?? model.mine.map { $0.visible + $0.others } ?? []
    c.tidy(projectId: filter?.projectId, shown: shown) { [weak self] o, ids in
      guard let self else { return }
      log("widget.tidy \(WidgetController.outcomeClass(o)) n=\(ids.count)")
      guard o == .ok else { self.showNote(WidgetCommands.text(o)); return }
      self.noteClosed(ids)
      self.interaction.dismissed.formUnion(ids)
      // „Clear finished” to prośba o nowy układ: schowani znikają od razu, reszta układa się od nowa.
      self.interaction.freeze = WidgetLineFreeze()
      self.refresh()
    }
  }

  // MARK: R3 — powrót po nieobecności (S6), kierunek A: linia samoczynna

  private func observeAway(_ a: WidgetAwayState?) {
    autoLines.prune(awayId: a?.id)
    guard let a else { removeAwayMonitors(); return }
    switch a.state {
    case .away:
      installAwayMonitors()
    case .returned:
      removeAwayMonitors()
      if WidgetAway.shouldShow(a, moved: false, shownIds: awayShown) { showReturn(a) }
    case .present:
      removeAwayMonitors()
    }
  }

  /// Pierwszy ruch myszy po nieobecności (globalny monitor aplikacji; bez zgody Dostępności).
  private func installAwayMonitors() {
    guard awayMonitors.isEmpty else { return }
    let handler: () -> Void = { [weak self] in
      guard let self, let a = self.model.away else { return }
      self.removeAwayMonitors()
      if WidgetAway.shouldShow(a, moved: true, shownIds: self.awayShown) { self.showReturn(a) }
    }
    if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: { _ in handler() }) {
      awayMonitors.append(g)
    }
    if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { e in handler(); return e }) {
      awayMonitors.append(l)
    }
  }

  private func removeAwayMonitors() {
    for m in awayMonitors { NSEvent.removeMonitor(m) }
    awayMonitors.removeAll()
  }

  /// Linia powrotu (4 s, raz na nieobecność); potwierdzenie do demona wysyła kolejka (`WidgetAutoLines`).
  private func showReturn(_ a: WidgetAwayState) {
    awayShown.insert(a.id)
    guard !a.isEmpty, geometry != nil else { return }
    log("widget.away line")
    offerLine(.back(awayId: a.id))
    usageReturned(finished: a.finished.count, waiting: a.waiting.count)
  }

  // MARK: R3 — gest skupienia (S1)

  /// Skupienie dostępne: demon podaje `focusMode` (inaczej przeciąganie bez reakcji, prawy klik bez menu).
  private var focusAvailable: Bool { model.isMine && viewState.focus != nil && link == .up }

  /// Linia skupienia pod punktem ekranu.
  private func focusLineAt(_ p: CGPoint) -> String? {
    guard let z = followZones() else { return nil }
    let zone = z.follow
    let frames = WidgetBandLayout.frames(z.followItems, in: zone, leading: !viewState.sides.followOnLeft)
    for (i, item) in z.followItems.enumerated() where i < frames.count {
      guard case let .focusLines(lines) = item, !lines.isEmpty else { continue }
      let f = frames[i]
      guard p.x >= f.minX - 4, p.x <= f.maxX + 4, p.y >= zone.minY, p.y <= zone.maxY else { continue }
      let n = lines.count
      let h: CGFloat = n <= 1 ? 14 : 9
      let block = CGFloat(n) * h + CGFloat(n - 1) * WidgetFocusLayout.rowGap
      let top = zone.midY + block / 2                      // y ekranu rośnie w górę
      let row = Int(((top - p.y) / (h + WidgetFocusLayout.rowGap)).rounded(.down))
      return lines[min(n - 1, max(0, row))].tabId
    }
    return nil
  }

  func gesture(_ e: NSEvent, at p: CGPoint) -> Bool {
    // Tryb dopasowania: bez menu prawego kliku i bez przeciągania kropek (lewy klik idzie do bezczynnych akcji widoku).
    if customize != nil { return e.type == .rightMouseDown }
    // Pełny widok: pas działa jak zawsze, a pod stroną jest tylko ikona zwijania.
    if machine.full, drag == nil, let s = panel?.shellOnScreen, let g = geometry, s.contains(p), p.y < s.maxY - g.bandHeight {
      return e.type == .rightMouseDown
    }
    // Ukryte skrzydła nie przechwytują kliknięć w kamerę, nawet na granicy rozszerzonego pola „+”.
    if let g = geometry, g.fitsNotch, g.notch.contains(p) {
      if e.type == .rightMouseDown { return bandMenu(e) }
      if e.type == .leftMouseDown { return false }
    }
    // „+” nie ma menu prawego kliku (ani „Hide”); lewy klik obsługuje sam znak.
    if e.type == .rightMouseDown, plusAt(p) { return true }
    // Znak Twojego Maca albo sowa People: prawy klik daje „Hide from the notch” (lewy klik obsługuje sam znak).
    if e.type == .rightMouseDown, let c = macWingCellAt(p) { return notchHideMenu(c, event: e) }
    if e.type == .rightMouseDown, model.isMine, link == .up, contentMenu(e, at: p) { return true }
    if viewState.follow != nil, model.isMine, link == .up { return followGesture(e, at: p) }
    switch e.type {
    case .rightMouseDown:
      if model.isMine, let id = workflowEndAt(p) { return bandMenu(e, dismiss: .end(id)) }
      guard focusAvailable else { return model.isMine && bandMenu(e) }
      if let id = tabAt(p) ?? focusLineAt(p) {
        showFocusMenu(tabId: id, event: e)
        return true
      }
      return bandMenu(e)
    case .leftMouseDown:
      guard focusAvailable else { return false }
      if let id = tabAt(p) {
        drag = WidgetTabDrag(tabId: id, source: .right, start: p)
      } else if let id = focusLineAt(p) {
        drag = WidgetTabDrag(tabId: id, source: .left, start: p)
      } else {
        return false
      }
      panel?.gestureActive = true
      return true
    case .leftMouseDragged:
      guard var d = drag else { return false }
      d.move(to: p)
      drag = d
      if d.active, let panel {
        if d.source == .right, interaction.draggingTab != d.tabId {
          interaction.draggingTab = d.tabId
          refresh()
        }
        let hue = model.tabs?.first { $0.id == d.tabId }?.state.hue ?? .dim
        store.ghost = WidgetGhost(x: p.x - panel.frame.minX, hue: hue)
      }
      return true
    case .leftMouseUp:
      guard var d = drag, let g = geometry else { return false }
      let outcome = d.release(at: p, notch: g.notch, followSide: viewState.sides.followZone)
      drag = nil
      store.ghost = nil
      interaction.draggingTab = nil
      panel?.gestureActive = false
      switch outcome {
      case let .click(id): focusTab(id)
      case let .focus(id): setFocus(id, on: true)
      case let .unfocus(id): setFocus(id, on: false)
      case .cancel: refresh()
      }
      return true
    default:
      return false
    }
  }

  /// Skupienie / zdjęcie: od razu w widoku (nadpisanie), potwierdza demon w ≤ 4 s, inaczej cofnięcie z notką.
  func setFocus(_ tabId: String, on: Bool) {
    guard let c = commands else { return }
    let t = model.tabs?.first { $0.id == tabId }
    focusOverrides.set(tabId, WidgetFocusOverride(on: on, atMs: WidgetController.nowMs(), name: t?.name ?? "",
                                                  state: t?.state ?? .idle))
    armFocusTimer()
    refresh()
    c.focusMode(tabId: tabId, on: on) { [weak self] o in
      guard let self else { return }
      log("widget.focusmode \(on ? "on" : "off") \(WidgetController.outcomeClass(o))")
      guard o != .ok else { return }
      self.focusOverrides.remove(tabId)
      self.refresh()
      self.showNote(o == .unsupported ? WidgetFocusOverrides.failedText : WidgetCommands.text(o))
    }
  }

  private func armFocusTimer() {
    focusTimer?.cancel()
    focusTimer = nil
    guard let at = focusOverrides.nextDeadline else { return }
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.focusTimer = nil
      let gone = self.focusOverrides.expired(nowMs: WidgetController.nowMs())
      for id in gone { self.focusOverrides.remove(id) }
      if !gone.isEmpty {
        log("widget.focusmode expired")
        self.showNote(WidgetFocusOverrides.failedText)
      }
      self.armFocusTimer()
      self.refresh()
    }
    focusTimer = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(0, at - WidgetController.nowMs())), execute: item)
  }

  private func resetR3() {
    followOverrides = WidgetFollowOverrides()
    followTimer?.cancel()
    followTimer = nil
    chipFrames = [:]
    focusOverrides = WidgetFocusOverrides()
    focusTimer?.cancel()
    focusTimer = nil
    drag = nil
    panel?.gestureActive = false
    store.ghost = nil
    endTracker = WidgetWorkflowEndTracker()
    endSeenLocal = []
    autoSeenSent = []
    removeAwayMonitors()
    leaseTimer?.cancel()
    leaseTimer = nil
    lease.reset()
  }

  // MARK: dostęp z rozszerzeń (FOLLOW, menu)

  func showNoteText(_ text: String?, agentId: String? = nil) { showNote(text, agentId: agentId) }
  func focusTabPublic(_ id: String) { focusTab(id) }
  func enterTerminalPublic(_ id: String) { enterTerminal(id) }
  func collapseAfterJumpPublic() { collapseAfterJump() }

  // MARK: tryb dopasowania (Customize notch, decyzja 6a)

  /// Wejście w tryb dopasowania: wcięcie rozwija się z sesjami przykładowymi `c` (bez względu na kursor), „+” i pole
  /// karty zamykają się bez wysyłki (klawiatura panelu oddana), prawdziwe sesje czekają. false = brak wcięcia.
  @discardableResult
  func enterCustomize(_ c: CustomizeNotchModel) -> Bool {
    guard geometry != nil else { return false }
    if customize === c { return true }
    if machine.full { send(.full(false)) }
    if plus.state.open, plus.state.phase != .starting { plus.cancel() }
    endAnswerField("customize")
    endRename("customize", save: true)
    suspendAutoLine()
    customize = c
    c.changed = { [weak self, weak c] in
      guard let self, let c, self.customize === c else { return }
      self.refresh()
    }
    store.customizeActions = CustomizeNotchActions.make(c)
    interaction.hoverRow = nil
    applyKeyboardNeed()
    log("notch.customize enter")
    refresh()
    bridgeExpanded()
    return true
  }

  /// Koniec trybu dopasowania: wcięcie wraca do prawdziwych sesji i zwykłego zachowania maszyny (bez kursora — zwija
  /// się), lista liczy się od nowa.
  func exitCustomize() {
    guard let c = customize else { return }
    c.changed = {}
    customize = nil
    store.customize = nil
    interaction.freeze = WidgetLineFreeze()
    interaction.hoverRow = nil
    log("notch.customize exit")
    refresh()
    bridgeExpanded()
    // Linie odłożone na czas trybu (bieżąca w chwili wejścia i nowe) pokazują się teraz, jak po zwinięciu.
    let now = WidgetController.nowMs()
    if model.isMine, geometry != nil, !machine.lineActive, autoGap == nil, machine.presentation == .resting,
       let next = resumeLine(now: now) {
      present(next, now: now)
      afterMachine(changed: true)
    }
  }

  /// Wejście w tryb dopasowania: linia samoczynna na ekranie (także rozłożona) schodzi niewidziana i wraca na początek
  /// kolejki (jej termin nie biegnie pod sesjami przykładowymi, powrót nie jest potwierdzany), odstęp przed następną
  /// odwołany. Pokaże się po „Done”.
  private func suspendAutoLine() {
    autoGap?.cancel()
    autoGap = nil
    let standing = autoLines.current != nil || autoOpenId != nil
    guard standing else { return }
    let now = WidgetController.nowMs()
    let openId = autoOpenId
    autoOpenId = nil
    autoLines.suspend()
    if machine.lineActive { machine.handle(.endLine, now: now) }
    wasLine = false
    switch interaction.mode {
    case .auto: interaction.mode = .lines
    case let .open(id) where id == openId: interaction.mode = .lines
    default: break
    }
    log("widget.line suspended under customize")
    armDeadline()
  }

  /// Wysokość treści w trybie dopasowania: sesje przykładowe i podpis „Sample sessions”.
  private var customizeBody: CGFloat { viewState.bodyHeight + CustomizeNotchLayout.sampleCaption }

  /// Sesje przykładowe w wcięciu: ten sam stan widoku co z usługi (`CustomizeNotchDemo.viewState`) przy ustawieniach
  /// z podglądem na próbę, miary ekranu jak zwykle (szerokość listy z pasa sesji przykładowych), znaczniki
  /// podświetleń w środowisku widoku. Panel dostaje liczbę prawdziwych sesji czekających na człowieka.
  private func refreshCustomize(_ c: CustomizeNotchModel, animated: Bool) {
    let plusState: WidgetPlus? = plus.state.open ? plus.state : nil
    if store.plus != plusState { store.plus = plusState }
    var fit = WidgetR3Context()
    fit.sides = sides
    var s = CustomizeNotchDemo.viewState(c.shown, drawerOpen: c.state.drawerOpen, fit: fit)
    if let g = geometry {
      let fitToNotch = !g.isVirtual ? g.fitsNotch : nil
      if c.fitToNotch != fitToNotch { c.fitToNotch = fitToNotch }
      // Ekran bez wcięcia: w miejscu „Fit to notch” stoi „Black notch” (stan z geometrii, jak dopasowanie).
      let blackNotch = g.isVirtual ? g.metrics.blackNotch : nil
      if c.blackNotch != blackNotch { c.blackNotch = blackNotch }
      fit.bandHeight = g.bandHeight
      fit.ceiling = WidgetLineLayout.ceiling(screenHeight: g.screen.frame.height)
      let w = g.expandedWidth(left: g.wingWidth(s.leftWing), right: g.wingWidth(s.rightWing))
      fit.listWidth = max(200, w - 2 * WidgetLineLayout.rowEdge)
      fit.cellWidth = SurfaceUI.cellWidth
      s = CustomizeNotchDemo.viewState(c.shown, drawerOpen: c.state.drawerOpen, fit: fit)
    }
    if s != viewState {
      viewState = s
      store.state = s
    }
    var m = CustomizeMarkContext()
    m.active = true
    m.highlight = c.mark
    let lines = s.body?.lines
    m.firstRowId = lines?.lines.first?.id
    m.quietIds = lines.map { CustomizeNotchDemo.quietIds($0, after: c.shown.quietAfter) } ?? []
    m.hover = { [weak c] key, link, depth, inside in c?.hover(key, link, depth: depth, inside) }
    store.customize = m
    // Karta pytania aplikacji nie stoi pod sesjami przykładowymi: po „Done” przycisk uzbraja się od nowa (klik w panel
    // nie trafi w zgodę), a karta liczy się do linii „N need you”.
    appAsks.observe(contentKey: nil)
    let waiting = Self.waitingCount(model, appAsks: appAsks.queue.all.count)
    if c.waiting != waiting { c.waiting = waiting }
    applyFrame(animated: animated)
    updateLease()
  }

  /// Prawdziwe sesje czekające na człowieka (pytanie, zgoda, błąd: grupa „needs”) i karty pytań aplikacji w kolejce
  /// (`appAsks`) — linia panelu „N need you”.
  static func waitingCount(_ m: WidgetModel, appAsks: Int = 0) -> Int {
    m.rows.values.filter { $0.group == "needs" }.count + appAsks
  }

  /// Widoczny obszar ekranu wcięcia (bez paska menu i Docka); bez ekranu AppKit — ramka ekranu bez paska menu.
  static func visibleFrame(_ g: NotchGeometry) -> CGRect {
    let screen = NSScreen.screens.first {
      ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == g.screen.displayID
    }
    if let v = screen?.visibleFrame, screen?.frame == g.screen.frame { return v }
    let f = g.screen.frame
    let bar = max(g.screen.menuBarHeight, g.bandHeight)
    return CGRect(x: f.minX, y: f.minY, width: f.width, height: max(0, f.height - bar))
  }

  // MARK: pełny widok (ROZSTRZYGNIECIA 46)

  /// Ikona dwóch strzałek: do pełnego widoku i z powrotem do listy. Druga droga to niesiony plik (`fileMoved`).
  private func toggleFullView() { machine.full ? closeFullView(toList: true) : openFullView() }

  /// Skorupa rośnie z listy, a strona wchodzi w nią, gdy ruch już stoi. Klawiatura zostaje tam, gdzie była.
  private func openFullView() {
    guard geometry != nil, customize == nil, !machine.full else { return }
    if plus.state.open, plus.state.phase != .starting { plus.cancel() }
    endAnswerField("full")
    endRename("full", save: true)
    suspendAutoLine()
    interaction.mode = .lines
    interaction.hoverRow = nil
    (rowFrames, cardFrames, chipFrames) = ([:], [:], [:])
    let page = fullPage ?? makeFullPage()
    fullPage = page
    page.onMessage = { [weak self] m in self?.pageSaid(m) }
    page.onReload = { [weak self] died in self?.pageReloads(died: died) }
    page.onPicked = { [weak self] in self?.pageKeyboard.press(now: WidgetController.nowMs()) }
    page.onAsks = { [weak self] in self?.syncEscape() }
    if let shell = panel?.shell, page.view.superview !== shell { shell.install(page: page.view) }
    log("widget.full open")
    send(.full(true))
    watchOutside()
    page.view.wake()
    page.shown()
    let still = reduceMotion()
    fullLater(still ? 0 : WidgetView.settleMs) { [weak page] in page?.view.reveal(still: still) }
  }

  /// Najpierw gaśnie strona, potem zwęża się skorupa: strona nigdy nie wystaje poza kształt. `toList`: została ikona, więc
  /// człowiek wraca do listy; inaczej zostaje tylko to, co i tak stoi („Keep open”, czekająca karta).
  func closeFullView(toList: Bool) {
    guard machine.full, !fullCloses else { return }
    fullCloses = true
    dropPageKeyboard()
    syncEscape()
    let still = reduceMotion()
    fullPage?.view.fade(still: still)
    fullLater(still ? 0 : Int(FullViewHost.fadeOut * 1000)) { [weak self] in
      guard let self else { return }
      self.send(toList ? .backToList : .full(false))
      // Kursor już nad listą (mała różnica rozmiarów): obszar śledzenia nie zgłosi wejścia drugi raz.
      if toList, let p = self.panel, p.isVisible, p.mouseArea(contains: NSEvent.mouseLocation) { self.send(.mouseEntered) }
    }
  }

  private func fullLater(_ ms: Int, _ step: @escaping () -> Void) {
    fullStep?.cancel()
    fullStep = nil
    guard ms > 0 else { return step() }
    let item = DispatchWorkItem { [weak self] in
      self?.fullStep = nil
      step()
    }
    fullStep = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: item)
  }

  /// Każde przeliczenie: pełny widok zamknięty jakąkolwiek drogą (skok, zmiana ekranu, wyłączone wcięcie) chowa stronę,
  /// oddaje klawiaturę i przestaje patrzeć na kliknięcia poza panelem.
  private func settleFullView() {
    if store.full != machine.full { store.full = machine.full }
    syncEscape()
    guard !machine.full, let page = fullPage, !page.view.isHidden else { return }
    log("widget.full close")
    fullStep?.cancel()
    fullStep = nil
    fullCloses = false
    page.view.sleep()
    page.hidden()
    pageKeyboard.drop()
    syncPageKeyboard()
    for m in outsideMonitors { NSEvent.removeMonitor(m) }
    outsideMonitors = []
    if let o = outsideApp { NSWorkspace.shared.notificationCenter.removeObserver(o) }
    outsideApp = nil
  }

  /// Co panel mówi o stronie: wciśnięcie na niej (zgoda na klawiaturę) i utrata okna kluczowego.
  private func wirePage(_ p: NotchPanel) {
    p.onPagePress = { [weak self] in self?.pageKeyboard.press(now: WidgetController.nowMs()) }
    p.onPageResign = { [weak self] in self?.dropPageKeyboard() }
    p.shell.files.onFile = { [weak self] e in self?.fileMoved(e) }
  }

  // MARK: plik niesiony na wcięcie (ROZSTRZYGNIECIA 49)

  private func fileMoved(_ e: FileDropView.Event) {
    switch e {
    case let .over(p): if fileCarry.over(p, now: WidgetController.nowMs()) { openForFile() }
    case .left: fileCarry.left()
    // Upuszczenie jest zgodą na klawiaturę tak samo jak wybór w „File…”: strona może wejść w pole pod plikiem.
    case .dropped: pageKeyboard.press(now: WidgetController.nowMs())
    case let .ended(stays): return fileEnded(stays: stays)
    }
    syncEscape()
    armFileStands()
  }

  private func armFileStands() {
    fileStands?.cancel()
    fileStands = nil
    guard let at = fileCarry.standsAt else { return }
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      if self.fileCarry.stood(now: WidgetController.nowMs()) { self.openForFile() } else { self.armFileStands() }
    }
    fileStands = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(1, at - WidgetController.nowMs())), execute: item)
  }

  /// Bez usługi strona nie ma komu oddać pliku, a rzeczy zaczętej przez człowieka (pisanie, rozłożona karta, gest,
  /// dopasowanie, oprowadzenie) plik nie zamyka. Karta czekająca w samej liście nie przeszkadza: wraca po zamknięciu.
  private var opensForFile: Bool {
    if case .open = interaction.mode { return false }
    return model.isMine && link == .up && !appAskUp && !plus.state.open && interaction.answerField.editing == nil
      && interaction.rename.editing == nil && drag == nil && panel?.gestureActive != true && glaukaHeard == nil && !tourUp()
  }

  private func openForFile() {
    guard !machine.full, opensForFile else { return }
    openFullView()
    if machine.full { fileCarry.openedView() }
  }

  /// Koniec mówi AppKit (`draggingEnded`), a przy otwartym widoku także puszczony przycisk; liczy się pierwszy.
  private func fileEnded(stays: Bool) {
    if fileCarry.ended(stays: stays) { closeFullView(toList: false) }
    syncEscape()
    armFileStands()
  }

  private func pageSaid(_ m: FullViewPage.Message) {
    guard machine.full, !fullCloses else { return }
    switch m {
    case let .field(on):
      pageKeyboard.field(on, now: WidgetController.nowMs())
      syncPageKeyboard()
    case .close: closeFullView(toList: false)
    }
  }

  private func pageReloads(died: Bool) {
    if died { pageKeyboard.drop() } else { pageKeyboard.reloading(now: WidgetController.nowMs()) }
    if machine.full { syncPageKeyboard() }
  }

  /// Escape z całego systemu, dopóki pełny widok stoi, a klawisze idą gdzie indziej. Gdy człowiek pisze na stronie albo
  /// wybiera plik, klawisz należy do nich; przy niesionym pliku przerywa przeciąganie.
  private func syncEscape() {
    let takes = machine.full && !fullCloses && !pageKeyboard.holds && fullPage?.asks != true && !fileCarry.active
    guard takes != takesEscape else { return }
    takesEscape = takes
    guard !TestRun.isActive else { return }
    guard takes else { return escapeKeys.unregister() }
    escapeKeys.onPressed = { [weak self] in self?.escapePressed() }
    if case let .failed(code) = escapeKeys.register(.escape) { log("widget.full escape failed \(code)") }
  }

  /// Strona cofa to, co ma otwarte, a bez tego zamyka panel; gdy milczy, zamyka go aplikacja.
  func escapePressed() {
    guard takesEscape, let page = fullPage else { return }
    page.ask("escape") { [weak self] ok in if !ok { self?.closeFullView(toList: false) } }
  }

  /// Zdanie w wierszu pod stroną: notka po kliknięciu, a po niej karta, która czeka nad listą.
  private var fullNote: FullViewNote? {
    guard machine.full else { return nil }
    if let note { return FullViewNote(text: note.text) }
    guard let e = appAsks.queue.current else { return personCards.headline.map { FullViewNote(text: $0, asks: true) } }
    return FullViewNote(text: AppAskFace.make(e, row: nil, nowMs: appAsks.now(), armed: false).sentence, asks: true)
  }

  private func dropPageKeyboard() {
    guard pageKeyboard != PageKeyboard() else { return }
    pageKeyboard.drop()
    syncPageKeyboard()
  }

  private func syncPageKeyboard() {
    applyKeyboardNeed()
    pageKeyboardTick?.cancel()
    pageKeyboardTick = nil
    guard let at = pageKeyboard.releaseAt else { return }
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.pageKeyboard.tick(now: WidgetController.nowMs())
      self.syncPageKeyboard()
    }
    pageKeyboardTick = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(1, at - WidgetController.nowMs())), execute: item)
  }

  /// Klik w inną aplikację, na pulpit albo w inne okno modularOS zamyka pełny widok; okno wyboru pliku nie.
  private func watchOutside() {
    guard outsideMonitors.isEmpty, !TestRun.isActive else { return }
    let global: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown]
    if let m = NSEvent.addGlobalMonitorForEvents(matching: global, handler: { [weak self] e in
      self?.pressedOutside(e.type, at: NSEvent.mouseLocation)
    }) { outsideMonitors.append(m) }
    if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
      if let self, let w = e.window, w !== self.panel, self.fullPage?.asks != true { self.closeFullView(toList: false) }
      return e
    }) { outsideMonitors.append(m) }
    outsideApp = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                                   queue: .main) { [weak self] _ in
      if let self, self.panel?.isKeyWindow != true { self.dropPageKeyboard() }
    }
  }

  /// Zdarzenie myszy poza oknami modularOS (testy podają je wprost).
  func pressedOutside(_ type: NSEvent.EventType, at p: CGPoint) {
    guard machine.full, fullPage?.asks != true else { outsideClick = OutsideClick(); return }
    let inShell = panel?.mouseArea(contains: p) == true
    switch type {
    case .leftMouseDown:
      outsideClick.down(p, inShell: inShell)
      if !inShell { dropPageKeyboard() }
    case .leftMouseUp:
      let click = outsideClick.up(p)
      if fileCarry.active { fileEnded(stays: inShell) } else if click { closeFullView(toList: false) }
    case .rightMouseDown: if !inShell { closeFullView(toList: false) }
    default: break
    }
  }

  // MARK: „+” — nowy agent

  /// Wysokość otwartego pola „+” w skorupie o tych skrzydłach (0 = zamknięte).
  private func plusHeight(_ g: NotchGeometry, left: CGFloat, right: CGFloat) -> CGFloat {
    guard plus.state.open, !machine.full else { return 0 }
    let w = g.shellFrames(expanded: true, bodyHeight: 0, left: left, right: right).shell.width
    return PlusAgentLayout.height(plus.state, width: w)
  }

  /// „+” w pasie: usługa odpowiada, demon z `mine`, uruchamianie dostępne, jest ekran.
  var plusShown: Bool {
    geometry != nil && layoutStore.value.plus != .off && !plus.state.providers.isEmpty
      && WidgetPlus.available(linkUp: link == .up, mine: model.isMine, spawnAvailable: lastSnapshot?.spawnAvailable)
  }

  /// Zmiana ustawień wcięcia: lista liczy się od nowa (także pod kursorem — to świadoma zmiana człowieka); „+” wyłączony
  /// w ustawieniu zamyka otwarte pole bez wysyłki.
  private func layoutChanged() {
    guard layoutStore.value != appliedLayout else { return }
    let before = appliedLayout
    appliedLayout = layoutStore.value
    interaction.freeze = WidgetLineFreeze()
    // Pytanie o ciche sesje i „Quiet after” (K0-135): agenci pominięci przez usługę wracają od razu, bez czekania na
    // następną migawkę.
    if layoutStore.value.quietAfter != before?.quietAfter || layoutStore.value.quiet != before?.quiet { reapplyNames() }
    if layoutStore.value.plus == .off, plus.state.open, plus.state.person == nil, plus.state.phase == .compose { plus.cancel() }
    log("notch.layout.changed")
    refresh()
  }

  /// Zmiana pola albo karty: otwarte trzyma skorupę rozwiniętą (powód `listening`), pole przyjmuje klawiaturę.
  private func plusChanged() {
    let open = plus.state.open
    // „+” albo osoba kliknięta w pasie nad pełnym widokiem: pole stoi nad listą, więc wraca lista.
    if open, !plusWasOpen, machine.full { send(.backToList) }
    if open, interaction.mode == .auto { interaction.mode = .lines }
    // Otwarcie „+” kończy pisanie w karcie (tekst zostaje w szkicu): klawiatura przechodzi do pola „+”.
    if open, !plusWasOpen {
      perform(autoLines.clicked(now: WidgetController.nowMs()))
      endAnswerField("plus", apply: false)
      endRename("plus", save: true, apply: false)
    }
    let moved = open != plusWasOpen
    plusWasOpen = open
    engine.talk(plus.state.person?.slug)
    updateListenHold()
    applyKeyboardNeed()
    // Karta pytania aplikacji też się przesuwa: jej przycisk zgody uzbraja się od nowa.
    if moved { appAsks.observe(contentKey: nil) }
    // Rozłożona karta wraca do listy: lista pod polem się przewija, sama karta by się nie zmieściła i ucięła przyciski.
    // Po `updateListenHold`, żeby skorupa nie zwinęła się w trakcie zmiany trybu.
    if open, moved, case .open = interaction.mode { setMode(.lines) } else { refresh() }
    // Pole stoi nad kartą, więc jego otwarcie i zamknięcie ją przesuwa.
    if moved { cardArm.moved(nowMs: WidgetController.nowMs()) }
    readPerson()
  }

  /// „+” był otwarty przy poprzedniej zmianie (otwarcie = przejście z zamkniętego).
  private var plusWasOpen = false

  /// Skorupa zostaje rozwinięta (powód `listening`): Glauka słucha, „+”, pytanie aplikacji albo pisanie w karcie.
  private var listenHold: Bool {
    plus.state.open || glaukaHeard != nil || appAskUp || interaction.answerField.editing != nil
      || interaction.rename.editing != nil
  }

  private func updateListenHold() {
    let hold = listenHold
    guard machine.listening != hold else { return }
    let changed = machine.handle(.listen(hold), now: WidgetController.nowMs())
    afterMachine(changed: changed)
  }

  /// Klawiatura panelu liczona w jednym miejscu (`WidgetKeyboardNeed`): pole „+” albo pole karty. Nigdy przypisanie
  /// wprost — zamknięcie jednego nie zabiera klawiatury drugiemu.
  private func applyKeyboardNeed() {
    syncEscape()
    if machine.full {
      panel?.swallowsReturn = false
      panel?.swallowsKeys = false
      let takes = WidgetKeyboardNeed.acceptsInFullView(pageField: pageKeyboard.holds)
      if takes, let panel, let web = fullPage?.web, !panel.acceptsKeys { panel.makeFirstResponder(web) }
      panel?.acceptsKeys = takes
      if !takes { panel?.leavePage() }
      return
    }
    panel?.leavePage()
    let field = interaction.answerField.editing != nil
    let renaming = interaction.rename.editing != nil
    panel?.swallowsReturn = WidgetKeyboardNeed.swallowsReturn(answerFieldEditing: field, renaming: renaming)
    let sending = plus.state.phase == .starting
    panel?.swallowsKeys = sending && plus.state.person != nil
    panel?.acceptsKeys = WidgetKeyboardNeed.accepts(plusCompose: plus.state.open && (!sending || plus.state.person != nil),
                                                    answerFieldEditing: field, renaming: renaming)
  }

  // MARK: pole własnej odpowiedzi w karcie (decyzja 1)

  /// Klik w pole części `step` (jedyny początek pisania): panel bierze klawiaturę, pole fokus (bez aktywacji aplikacji).
  private func answerFieldBegin(_ id: String, requestId rid: String?, step: Int) {
    switch interaction.sends[id] {
    case .sending?, .sent?: return
    default: break
    }
    guard let raw = model.rows[id]?.question, let rid else { return }
    let q = WidgetLines.shownQuestion(raw, draft: interaction.drafts[id])
    guard q.fieldShown, q.requestId == rid, q.step == step else { return }
    if interaction.answerField.isEditing(agentId: id, requestId: rid, step: step) { return }
    if interaction.answerField.editing != nil { endAnswerField("other", apply: false) }
    endRename("other", save: true, apply: false)
    interaction.answerField.begin(agentId: id, requestId: rid, step: step)
    adoptAutoOpen(id)
    log("widget.answer field begin")
    updateListenHold()
    applyKeyboardNeed()
    refresh()
  }

  /// Tekst pola w trakcie pisania (bufor części). Pusty tekst bez pisania = kafel wyboru wielokrotnego czyści tekst.
  private func answerFieldText(_ id: String, _ text: String) {
    if interaction.answerField.editing?.agentId == id {
      interaction.answerField.type(text, agentId: id)
    } else if text.isEmpty {
      dropFieldText(id, end: false)
    } else {
      return
    }
    refresh()
  }

  /// Koniec pisania (Esc, klik obok, utrata klawiatury, zmiana karty, „+”, „Back”): tekst zapisany w szkicu części
  /// BEZ przejścia dalej; pusty usuwa tekstową wartość części. `apply` = klawiatura, trzymanie skorupy, przeliczenie.
  @discardableResult
  private func endAnswerField(_ why: String, hold: Bool = true, apply: Bool = true) -> Bool {
    guard let (e, text) = interaction.answerField.end() else { return false }
    log("widget.answer field end \(why)")
    if hold, let q = model.rows[e.agentId]?.question {
      switch WidgetQuestionDraft.hold(q, draft: interaction.drafts[e.agentId], requestId: e.requestId, at: e.step, text: text) {
      case let .keep(d): interaction.drafts[e.agentId] = d
      case .stale where WidgetAnswerValue.words(text) != nil:
        setSend(e.agentId, .failed(WidgetCommands.staleText))
      default: break
      }
    }
    if apply {
      updateListenHold()
      applyKeyboardNeed()
      refresh()
    }
    return true
  }

  /// Kafel (albo wysyłka) w karcie wiersza `id`: tekst pola bieżącej części znika z bufora i ze szkicu.
  private func dropFieldText(_ id: String, end: Bool = true) {
    if end, interaction.answerField.editing?.agentId == id {
      _ = interaction.answerField.end()
      updateListenHold()
      applyKeyboardNeed()
    }
    guard let raw = model.rows[id]?.question else { return }
    let q = WidgetLines.shownQuestion(raw, draft: interaction.drafts[id])
    guard let rid = q.requestId else { return }
    interaction.answerField.clear(requestId: rid, step: q.step)
    if case let .keep(d) = WidgetQuestionDraft.hold(raw, draft: interaction.drafts[id], requestId: rid, at: q.step, text: "") {
      interaction.drafts[id] = d
    }
  }

  /// „Next”/„Send” przy tekście w polu (wyłącznie klik): tekst w części i dalej (część nieostatnia) albo wysyłka
  /// (ostatnia część: komplet `answers`; pytanie jednoczęściowe: `text`).
  private func answerTextSend(_ id: String, requestId rid: String?, step: Int) {
    switch interaction.sends[id] {
    case .sending?, .sent?: return
    default: break
    }
    guard let raw = model.rows[id]?.question else { return }
    let shown = WidgetLines.cardQuestion(raw, id: id, interaction: interaction)
    guard let words = shown.fieldWords else { return }
    if let e = interaction.answerField.editing, e.agentId == id {
      _ = interaction.answerField.end()
    } else {
      endAnswerField("other", apply: false)
    }
    if let r = shown.requestId { interaction.answerField.clear(requestId: r, step: shown.step) }
    updateListenHold()
    applyKeyboardNeed()
    applyPart(id, raw, WidgetQuestionDraft.step(raw, draft: interaction.drafts[id], requestId: rid, at: step, send: true) { _ in
      WidgetAnswerValue.words(words)
    })
    refresh()
  }

  /// Mysz w panelu przy pisaniu w karcie: klik obok pola (puszczenie po akcji przycisku) kończy pisanie.
  private func fieldPointer(down: Bool, inText: Bool) {
    if down {
      interaction.answerField.pointerDown(inText: inText)
      interaction.rename.pointerDown(inText: inText)
    } else {
      if interaction.answerField.pointerUpEnds() { endAnswerField("click") }
      if interaction.rename.pointerUpEnds() { endRename("click", save: true) }
    }
  }

  /// Po każdym przeliczeniu: pisanie trwa tylko przy karcie tej części na rozwiniętej skorupie. Inna część, inna
  /// decyzja, zamknięta karta albo zwinięta skorupa kończą pisanie z zapisem w szkicu.
  private func syncAnswerField() {
    guard let e = interaction.answerField.editing else { return }
    var shown = false
    if let o = shownCard, o.row.id == e.agentId, case let .question(q) = o.content {
      shown = q.fieldShown && q.requestId == e.requestId && q.step == e.step
    }
    if !shown { endAnswerField("card") }
  }

  // MARK: własna nazwa wiersza (ołówek, 2.14.1)

  /// Klik ołówka (jedyny początek pisania): pole w miejscu nazwy z bieżącą nazwą, panel bierze klawiaturę na czas
  /// pisania (bez aktywacji aplikacji). W trybie dopasowania (sesje przykładowe) nic: ołówka tam nie ma.
  private func renameBegin(_ id: String) {
    guard customize == nil, let a = model.rows[id], !a.closed else { return }
    if interaction.rename.isEditing(id) { return }
    if interaction.rename.editing != nil { endRename("other", save: true, apply: false) }
    endAnswerField("rename", apply: false)
    let face = viewState.body?.lines.flatMap { b in
      (b.lines + b.drawer + (b.moreView?.rows ?? []) + (b.moreView?.recent ?? [])).first { $0.id == id }?.face
    }
    let shown = [face?.project, face?.task].compactMap { $0 }.joined(separator: " · ")
    interaction.rename.begin(rowId: id, current: shown.isEmpty ? WidgetLineText.flatten(a.name) : shown)
    log("widget.rename begin")
    updateListenHold()
    applyKeyboardNeed()
    refresh()
  }

  private func renameText(_ id: String, _ text: String) {
    guard interaction.rename.isEditing(id) else { return }
    interaction.rename.type(text, rowId: id)
    refresh()
  }

  /// Koniec pisania nazwy: `save` (Enter, klik obok, utrata klawiatury, inne pole) zapisuje — pusta nazwa wraca do
  /// automatycznej; bez `save` (Esc, zniknięcie wiersza) nic się nie zmienia. Dziennik dostaje tylko klasę, nigdy nazwę.
  private func endRename(_ why: String, save: Bool, apply: Bool = true) {
    var changed = false
    if save, let (id, name, edited, shown) = interaction.rename.commit() {
      // Bez zmiany tekstu nic się nie zapisuje: pole startuje od pokazywanej etykiety (projekt · zadanie, samo
      // zadanie, sam projekt), więc zapisanie jej zamroziłoby nazwę i wyłączyło pytanie 6 dla tego wiersza.
      // Etykieta idzie do zapisu: „projekt · zadanie” skrócone do samego zadania zostaje nazwą, nie znika.
      if edited, let plain = namelessSnapshot,
         sessionNames.set(rowId: id, in: plain, name: name, shown: shown, nowMs: WidgetController.wallMs()) {
        changed = true
        log("widget.rename \(WidgetSessionNames.logClass(name)) \(why)")
      } else {
        log("widget.rename same \(why)")
      }
    } else if interaction.rename.cancel() != nil {
      log("widget.rename cancel \(why)")
    } else {
      return
    }
    if changed { reapplyNames() }
    if apply {
      updateListenHold()
      applyKeyboardNeed()
      refresh()
    }
  }

  /// Po każdym przeliczeniu: pole nazwy żyje tylko przy rozwiniętej skorupie, gdy jego wiersz jest na liście. Inaczej
  /// (zwinięcie, karta, wiersz zniknął) pisanie kończy się zapisem, a przy zniknięciu wiersza z usługi — bez zapisu.
  private func syncRename() {
    guard let id = interaction.rename.editing else { return }
    guard model.rows[id].map({ !$0.closed }) == true else { endRename("gone", save: false); return }
    var shown = false
    if machine.presentation == .expanded, let b = viewState.body?.lines {
      let all = b.lines + b.drawer + (b.moreView?.rows ?? []) + (b.moreView?.recent ?? [])
      // Pole stoi tylko w wierszu z twarzą (lista, szuflada, widok wszystkich): bez niego pisanie się kończy.
      shown = all.contains { $0.id == id && $0.rename != nil && $0.face != nil && $0.listRow && !$0.tall }
    }
    if !shown { endRename("hidden", save: true) }
  }

  /// Migawka usługi z nazwami człowieka, bez wiersza superagenta z kropką.
  private func named(_ s: AgentsSnapshot) -> AgentsSnapshot {
    dotSession = engine.dotSession
    return s.withOlder(layoutStore.value).withNames(sessionNames.value).withSuperagent(dotSession)
  }

  /// Przeliczenie po zmianie nazwy albo progu ciszy z ostatniej migawki (bez czekania na usługę): wcięcie i menu sygnetu od razu.
  private func reapplyNames() {
    guard let plain = namelessSnapshot else { return }
    unhiddenSnapshot = named(plain)
    reapplyHidden(closing: [])
    onSnapshotForMenu?(lastSnapshot)
  }

  // MARK: pytanie aplikacji

  /// Po wybudzeniu Maca karty po terminie od razu dostają `timeout` (bez czekania na zegar odliczania).
  func observeWake(_ center: NotificationCenter) {
    if let w = appAskWake { w.center.removeObserver(w.token) }
    let token = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      self?.appAskWoke()
    }
    appAskWake = (center, token)
  }

  /// Wybudzenie: termin kart liczony od nowa zegarem ciągłym.
  func appAskWoke() {
    guard !appAsks.queue.isEmpty else { return }
    log("widget.appask wake")
    appAsks.tick()
  }

  /// Karta pytania aplikacji stoi (skorupa zostaje rozwinięta, jak przy słuchaniu Glauki i polu „+”).
  private var appAskUp: Bool { appAsks.queue.current != nil }

  /// Kolejka kart się zmieniła: trzymanie skorupy, zegar odliczania i terminu, przerysowanie.
  private func appAskChanged() {
    updateListenHold()
    let live = Set(appAsks.queue.all.map(\.ask.id))
    appAskLines = appAskLines.filter { live.contains($0.key) }
    appAskTick?.cancel()
    appAskTick = nil
    if !appAsks.queue.isEmpty {
      let item = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.appAskTick = nil
        self.appAsks.tick()
        // Odliczanie i uzbrojenie przycisku: przerysowanie co sekundę (tick bez zmian kolejki nie woła `onChange`).
        self.appAskChanged()
      }
      appAskTick = item
      appAskSchedule(item)
    }
    refresh()
  }

  /// Kliknięcie w kartę (jedyna droga odpowiedzi; przed przerwą i na innej karcie nic nie robi).
  func appAskTap(_ id: String, _ c: AppAskChoice) {
    if appAsks.tap(id, c) { log("widget.appask \(c == .button ? "button" : "not-now")") }
  }

  // MARK: propozycja dźwięku i banerów

  /// Linia powrotu pokazała skończonych i czekających: licznik dnia, potem sprawdzenie po zniknięciu linii.
  func usageReturned(finished: Int, waiting: Int) {
    let now = usageNow(), cal = usageCalendar
    usageOffer.update { UsageOffer.counted(&$0, finished: finished, waiting: waiting, now: now, calendar: cal) }
    usageLater(attempt: 0)
  }

  /// Sprawdzenie po czasie linii powrotu; dopóki coś stoi przy wcięciu, co `usageRetrySeconds`, najwyżej
  /// `usageRetries` razy.
  static let usageFirstSeconds: TimeInterval = Double(WidgetLineTiming.autoMs) / 1000 + 1
  static let usageRetrySeconds: TimeInterval = 15
  static let usageRetries = 8

  private func usageLater(attempt: Int) {
    usageCheck?.cancel()
    let item = DispatchWorkItem { [weak self] in
      self?.usageCheck = nil
      self?.usageTry(attempt: attempt)
    }
    usageCheck = item
    usageSchedule(attempt == 0 ? Self.usageFirstSeconds : Self.usageRetrySeconds, item)
  }

  /// Stan przy wcięciu dla reguły: linia powrotu (stoi albo czeka) i wszystko inne, co zajmuje wcięcie.
  func usageInputs(sound: Bool, banners: Bool) -> UsageOfferInputs {
    let back = autoLines.current?.awayId != nil || autoLines.pending.contains { $0.awayId != nil }
    let busy = !appAsks.queue.isEmpty || customize != nil || plus.state.open || glaukaHeard != nil || glaukaCardUp
      || machine.lineActive
      || machine.presentation != .resting || autoLines.current != nil || !autoLines.pending.isEmpty
      || UsageOffer.agentWaits(Array(model.rows.values)) || personCards.asks
    return UsageOfferInputs(sound: sound, banners: banners, present: model.away?.state != .away, busy: busy,
                            returnLineUp: back)
  }

  func usageTry(attempt: Int) {
    guard started || TestRun.isActive else { return }
    usageSignals { [weak self] sound, banners in
      guard let self, let banners else { return }
      self.usageOffer.update { UsageOffer.settle(&$0, sound: sound, banners: banners) }
      let i = self.usageInputs(sound: sound, banners: banners)
      switch UsageOffer.decide(self.usageOffer.load(), now: self.usageNow(), calendar: self.usageCalendar, i) {
      case .none: return
      case .wait:
        if attempt < Self.usageRetries { self.usageLater(attempt: attempt + 1) }
      case let .offer(count):
        self.usageShow(UsageOfferCard(count: count, soundOff: !sound, bannersOff: !banners, pinned: self.usagePinned))
      }
    }
  }

  /// Karta propozycji stoi, a agent zaczął czekać na człowieka (karta Allow, pytanie, błąd): karta schodzi od razu,
  /// bez kliknięcia; sprawdzenie wraca przy następnej linii powrotu.
  func usageYield() {
    guard appAsks.queue.current?.ask.id == UsageOffer.askId, UsageOffer.agentWaits(Array(model.rows.values)) || personCards.asks else { return }
    log("widget.usage yield")
    appAsks.withdraw(UsageOffer.askId)
  }

  /// Jakiś agent przypięty (dźwięk i banery działają tylko dla przypiętych).
  private var usagePinned: Bool {
    if let f = r3Context().follow { return !f.items.isEmpty }
    return !model.pinnedIds.isEmpty
  }

  /// Karta propozycji i jej odpowiedź.
  func usageShow(_ card: UsageOfferCard) {
    let now = usageNow(), cal = usageCalendar
    appAsks.offer(AppAsk(offer: card)) { [weak self] r in
      guard let self else { return }
      let at = self.usageNow()
      switch r.choice {
      case .button?:
        log("widget.usage turn-on")
        self.usageTurnOn(card.soundOff, card.bannersOff) { [weak self] ok in
          guard let self else { return }
          log("widget.usage turn-on \(ok ? "saved" : "failed")")
          self.usageOffer.update { UsageOffer.answered(&$0, ok ? .turnOn : .failed, now: at) }
          if !ok { self.showNote(AgentCopy.usageOfferTurnOnFailed) }
        }
      case .notNow?:
        log("widget.usage not-now")
        self.usageOffer.update { UsageOffer.answered(&$0, .notNow, now: at) }
      case nil:
        log("widget.usage \(r.answer.rawValue)")
        if r.answer == .timeout { self.usageOffer.update { UsageOffer.answered(&$0, .timeout, now: at) } }
        // Ustąpiła agentowi (albo nie stanęła): dzień się nie liczy, karta wraca przy następnej okazji.
        if r.answer == .busy {
          let cal = self.usageCalendar
          self.usageOffer.update { UsageOffer.withdrawn(&$0, now: at, calendar: cal) }
        }
      }
    }
    if appAsks.queue.current?.ask.id == UsageOffer.askId {
      log("widget.usage shown")
      usageOffer.update { UsageOffer.shown(&$0, now: now, calendar: cal) }
    }
  }

  /// Treść karty na ekranie: w wierszu agenta wołającego (sesja z `sid8`), inaczej samodzielnie „modularOS”.
  private func appAskBody(r3: WidgetR3Context) -> WidgetLinesBody? {
    guard let e = appAsks.queue.current, machine.presentation == .expanded, !machine.full else {
      appAsks.observe(contentKey: nil)
      return nil
    }
    let now = appAsks.now()
    let agent = AppAskFace.row(sid8: e.ask.sid8, agents: Array(model.rows.values))
    let row = agent.map { a in
      (agentId: a.id, name: WidgetLineText.name(a.name), hue: WidgetList.state(a).hue)
    }
    var face = AppAskFace.make(e, row: row, nowMs: now, armed: appAsks.queue.armed(nowMs: now))
    appAsks.observe(contentKey: face.contentKey)
    face.armed = appAsks.queue.armed(nowMs: now)
    // Karta zasłania listę: liczba agentów z kartą Allow albo pytaniem (bez nazw, bez kolejki pytań aplikacji).
    face.waiting = AgentCopy.agentsWaiting(AppAskFace.waitingAgents(Array(model.rows.values), except: face.agentId))
    if let m = measureAppAsk(face, r3: r3) {
      face.sentenceLines = m.sentence
      face.cardLines = m.card
    }
    return WidgetLines.appAskBody(e.ask, face: face, r3: r3, keepOpen: keepOpen)
  }

  private func measureAppAsk(_ f: AppAskFace, r3: WidgetR3Context) -> (sentence: Int, card: Int)? {
    if let m = appAskLines[f.id] { return m }
    guard geometry != nil else { return nil }
    let m = Self.appAskMeasure(f, listWidth: r3.listWidth)
    appAskLines[f.id] = m
    return m
  }

  /// Wiersze zdania i treści karty pytania aplikacji krojem karty (wiersze ułożone przez `NSLayoutManager`, z zapasem
  /// 12 pt szerokości: tekst SwiftUI łamie odrobinę wcześniej, a karta nie może ucinać).
  static func appAskMeasure(_ f: AppAskFace, listWidth: CGFloat) -> (sentence: Int, card: Int) {
    let w = R2CardLayout.innerWidth(listWidth: listWidth) - 12
    return (sentence: min(3, appAskLineCount(f.sentence, font: sansFont(15, .medium), width: w)),
            card: min(16, appAskLineCount(f.card, font: sansFont(13), width: w)))
  }

  static func appAskLineCount(_ s: String, font: NSFont, width: CGFloat) -> Int {
    let storage = NSTextStorage(string: s, attributes: [.font: font])
    let lm = NSLayoutManager()
    let tc = NSTextContainer(size: CGSize(width: max(1, width), height: .greatestFiniteMagnitude))
    tc.lineFragmentPadding = 0
    lm.addTextContainer(tc)
    storage.addLayoutManager(lm)
    lm.ensureLayout(for: tc)
    var n = 0, i = 0
    while i < lm.numberOfGlyphs {
      var r = NSRange()
      lm.lineFragmentRect(forGlyphAt: i, effectiveRange: &r)
      i = max(i + 1, NSMaxRange(r))
      n += 1
    }
    return max(1, n)
  }

  /// Menu wyboru „+”: najpierw „Superagent”, potem foldery z `canSpawn` i na
  /// końcu „Choose folder…” (systemowy wybór i `projects/add`) albo Claude Code / Codex (Codex tylko z włączonym
  /// i wykrytym dodatkiem). Wybór niczego nie wysyła ani nie uruchamia.
  func plusMenu(folders: Bool) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    let st = plus.state
    if folders {
      add(menu, WidgetPlusCopy.superagent) { [weak self] in self?.plus.pickSuperagent() }.state = st.toSuperagent ? .on : .off
      menu.addItem(.separator())
      for f in st.folders {
        add(menu, f.label) { [weak self] in self?.plus.pickFolderId(f.id) }.state = !st.toSuperagent && f.id == st.folder?.id ? .on : .off
      }
      if !st.folders.isEmpty { menu.addItem(.separator()) }
      add(menu, WidgetPlusCopy.chooseFolder) { [weak self] in self?.plus.chooseFolder() }
    } else {
      for p in st.providers {
        let item = add(menu, p.title) { [weak self] in self?.plus.pickProvider(p) }
        item.image = EngineLogo.menuImage(p == .codex ? .codex : .claude)
        item.state = p == st.provider ? .on : .off
      }
    }
    return menu
  }

  private func showPlusMenu(folders: Bool) {
    let menu = plusMenu(folders: folders)
    if let e = NSApp.currentEvent, let presentMenu { presentMenu(menu, e); return }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }

  /// Punkt ekranu nad WIDOCZNYM „+” w pasie (pole kliknięcia 22 × 22 pt na wysokości pasa). Ramki dosunięte do prawej
  /// krawędzi strefy (`leading: false`) w obu skrzydłach, tak jak rysuje je `WidgetView` (skrzydła wyrównane do
  /// `.trailing`). Niewidoczny znak (spoczynek) niczego nie przyjmuje: puste miejsce zachowuje się jak reszta pasa.
  func plusAt(_ p: CGPoint) -> Bool {
    guard let g = geometry, viewState.plusVisible else { return false }
    let (lw, rw) = (g.wingWidth(viewState.leftWing), g.wingWidth(viewState.rightWing))
    let a = g.wingAnchors(left: lw, right: rw)
    for (items, zone) in [(viewState.left, a.left), (viewState.right, a.right)] {
      let frames = WidgetBandLayout.frames(items, in: zone, leading: false)
      for (i, item) in items.enumerated() where i < frames.count {
        guard case .plus = item else { continue }
        if frames[i].insetBy(dx: -2, dy: -4).contains(p) { return true }
      }
    }
    return false
  }

  /// Komórka prawego skrzydła (znak Maca) pod punktem ekranu. Komórki stoją w ramce elementu od lewej, co
  /// `macCellGap`, jak w `MacWingView`; `+N` i głowa osoby nie mają menu.
  func macWingCellAt(_ p: CGPoint) -> MacWingCell? {
    guard let g = geometry else { return nil }
    let a = g.wingAnchors(left: g.wingWidth(viewState.leftWing), right: g.wingWidth(viewState.rightWing))
    let frames = WidgetBandLayout.frames(viewState.right, in: a.right, leading: false)
    for (i, item) in viewState.right.enumerated() where i < frames.count {
      guard case let .macs(wing) = item else { continue }
      let f = frames[i]
      guard p.y >= a.right.minY, p.y <= a.right.maxY, p.x >= f.minX, p.x <= f.maxX else { continue }
      let step = SurfaceTokens.macCell.width + SurfaceTokens.macCellGap
      let k = Int(((p.x - f.minX) / step).rounded(.down))
      guard wing.cells.indices.contains(k), p.x - f.minX - CGFloat(k) * step <= SurfaceTokens.macCell.width else { return nil }
      switch wing.cells[k] {
      case .mac: return wing.cells[k]
      case .person: return nil
      }
    }
    return nil
  }

  /// Menu prawego kliku na znaku Maca: jedna pozycja „Hide from the notch”. Tylko widok: para zostaje,
  /// prompty działają dalej; przywraca podmenu „Visible in the notch” w menu tej ikony.
  private func notchHideMenu(_ c: MacWingCell, event: NSEvent) -> Bool {
    let menu = NSMenu()
    switch c {
    case let .mac(m):
      add(menu, NotchVisibilityCopy.hide) { NotchVisibilityStore.shared.setMac(m.peerId, hidden: true) }
    case .person:
      return false
    }
    if let presentMenu { presentMenu(menu, event); return true }
    guard let v = panel?.contentView else { return true }
    NSMenu.popUpContextMenu(menu, with: event, for: v)
    return true
  }

  // MARK: menu — dostęp z `WidgetMenus.swift`

  /// Skorupa przypięta „Keep open” (przełącznik maszyny). Z „Keep open” skorupa stoi w trybie linii albo „More”.
  func toggleKeepOpen() {
    autoPinned = false
    if machine.full { send(.backToList) }
    if interaction.mode == .auto || { if case .open = interaction.mode { return true }; return false }() {
      interaction.mode = .lines
    }
    send(.click)
  }

  var keepOpen: Bool { machine.isPinned && !autoPinned }

  /// „Talk to Glauka”: wyłącza „Keep open”, sowa się wysuwa i od razu otwiera kapsułę.
  func talkToGlauka() {
    if machine.isPinned { send(.click) }
    bridge.talk?()
  }

  /// Linia pod punktem ekranu (id linii).
  func lineAt(_ p: CGPoint) -> String? {
    guard machine.presentation == .expanded else { return nil }
    return rowAt(p) ?? cardAt(p)
  }

  /// Glauka włączona w Ustawieniach (pozycja „Talk to Glauka”).
  /// Autopilot etap 1 (projekt §4 w. 9): przycisk Glauki zależy od lokalnego ustawienia „Glauka” (cała postać), nie od
  /// komentarzy po zdarzeniach (`model.glauka` z usługi).
  var glaukaOn: Bool { WidgetSettingsStore.app.value.glaukaCharacter && bridge.talk != nil }
}

extension WidgetController {
  // MARK: FOLLOW — gesty, menu, kliki (§2.2, §3.4, §4)

  /// Strona śledzonych i strona kropek w punktach ekranu.
  private func followZones() -> (follow: CGRect, followItems: [WidgetBandItem], dots: CGRect)? {
    guard let g = geometry else { return nil }
    let (lw, rw) = (g.wingWidth(viewState.leftWing), g.wingWidth(viewState.rightWing))
    let a = g.wingAnchors(left: lw, right: rw)
    return viewState.sides.followOnLeft ? (a.left, viewState.left, a.right) : (a.right, viewState.right, a.left)
  }

  /// Wiersz śledzonych pod punktem ekranu: (id, rodzaj).
  func followRowAt(_ p: CGPoint) -> WidgetFollowLine? {
    guard let z = followZones() else { return nil }
    let left = viewState.sides.followOnLeft
    let frames = WidgetBandLayout.frames(z.followItems, in: z.follow, leading: !left)
    for (i, item) in z.followItems.enumerated() where i < frames.count {
      guard case let .followRows(lines, _) = item, !lines.isEmpty else { continue }
      let f = frames[i]
      guard p.x >= f.minX - 4, p.x <= f.maxX + 4, p.y >= z.follow.minY, p.y <= z.follow.maxY else { continue }
      let n = lines.count
      let top = z.follow.midY + WidgetFollowLayout.blockHeight(rows: n) / 2      // y ekranu rośnie w górę
      return lines[WidgetFollowLayout.row(atOffset: top - p.y, rows: n)]
    }
    return nil
  }

  /// Element strony śledzonych pod punktem ekranu (wiersz, mała kropka, znak końca) ze środkiem w układzie okna panelu.
  func wingItemAt(_ p: CGPoint) -> WidgetWingHover? {
    guard viewState.follow != nil, let z = followZones(), let panel else { return nil }
    guard p.y >= z.follow.minY, p.y <= z.follow.maxY else { return nil }
    let left = viewState.sides.followOnLeft
    let frames = WidgetBandLayout.frames(z.followItems, in: z.follow, leading: !left)
    for (i, item) in z.followItems.enumerated() where i < frames.count {
      let f = frames[i]
      guard p.x >= f.minX - 4, p.x <= f.maxX + 4 else { continue }
      var row = 0
      if case let .followRows(lines, _) = item, !lines.isEmpty {
        let top = z.follow.midY + WidgetFollowLayout.blockHeight(rows: lines.count) / 2
        row = WidgetFollowLayout.row(atOffset: top - p.y, rows: lines.count)
      }
      guard let t = WidgetWingHover.target(item, row: row) else { return nil }
      return WidgetWingHover(target: t, x: f.midX - panel.frame.minX,
                             maxChars: WidgetWingLabel.maxChars(width: panel.frame.width))
    }
    return nil
  }

  /// Chip pod punktem ekranu (ramki zgłasza widok w układzie hosta).
  private func chipAt(_ p: CGPoint) -> String? {
    guard let panel, machine.presentation == .expanded else { return nil }
    let local = CGPoint(x: p.x - panel.frame.minX, y: panel.frame.maxY - p.y)
    return chipFrames.first { $0.value.contains(local) }?.key
  }

  func followGesture(_ e: NSEvent, at p: CGPoint) -> Bool {
    let groups = model.groups
    switch e.type {
    case .rightMouseDown:
      if let id = tabAt(p) {
        guard let fid = WidgetDotTarget.followId(dotId: id, groups: groups) else { return true }   // „reszta”, superagent: bez menu
        let grp = groups?.group(id)
        showFollowMenu(id: fid, kind: fid.hasPrefix("agent:") ? .agent : .group, name: grp?.name ?? "",
                       state: grp?.state ?? .idle, event: e, customize: true, hide: hideDot(id))
        return true
      }
      if let l = followRowAt(p) {
        showFollowMenu(id: l.id, kind: l.kind, name: l.name, state: .idle, event: e, customize: true, sign: l.sign)
        return true
      }
      if let id = workflowEndAt(p) { return bandMenu(e, dismiss: .end(id)) }
      if let chip = chipAt(p), !chip.isEmpty, chip != "more" {
        let name = viewState.body?.lines?.moreView?.chips?.chips.first { $0.id == chip }?.name ?? ""
        showFollowMenu(id: "proj:\(chip)", kind: .group, name: name, state: .idle, event: e, customize: false)
        return true
      }
      return bandMenu(e)
    case .leftMouseDown:
      if let id = tabAt(p) {
        drag = WidgetTabDrag(tabId: id, source: .dots, start: p)
      } else if let l = followRowAt(p) {
        drag = WidgetTabDrag(tabId: l.id, source: .follow, start: p)
      } else {
        return false
      }
      panel?.gestureActive = true
      return true
    case .leftMouseDragged:
      guard var d = drag else { return false }
      d.move(to: p)
      drag = d
      if d.active, let panel {
        // „Reszta” i „Other” nie dają się śledzić: przeciąganie bez ducha (klik nadal działa).
        if d.source == .dots, WidgetDotTarget.followId(dotId: d.tabId, groups: groups) == nil { return true }
        if d.source == .dots, interaction.draggingTab != d.tabId {
          interaction.draggingTab = d.tabId
          refresh()
        }
        let hue = groups?.group(d.tabId)?.state.hue ?? model.tabs?.first { $0.id == d.tabId }?.state.hue
          ?? viewState.follow?.item(d.tabId).map { $0.present ? $0.state.hue : .dim } ?? .dim
        store.ghost = WidgetGhost(x: p.x - panel.frame.minX, hue: hue)
      }
      return true
    case .leftMouseUp:
      guard var d = drag, let g = geometry else { return false }
      let outcome = d.release(at: p, notch: g.notch, followSide: viewState.sides.followZone)
      drag = nil
      store.ghost = nil
      interaction.draggingTab = nil
      panel?.gestureActive = false
      switch outcome {
      case let .click(id):
        if d.source == .dots { dotTapped(id) } else { followRowClick(id, clickCount: e.clickCount) }
      case let .focus(id):
        guard let fid = WidgetDotTarget.followId(dotId: id, groups: groups) else { refresh(); break }
        let grp = groups?.group(id)
        setFollow(fid, on: true, kind: fid.hasPrefix("agent:") ? .agent : .group, name: grp?.name ?? "",
                  state: grp?.state ?? .idle)
      case let .unfocus(id):
        // Nieśledzonej rozmowy (biegnąca praca na wolnej stronie) nie ma co odpinać.
        guard viewState.followLine(id)?.live != true else { refresh(); break }
        let it = viewState.follow?.item(id)
        setFollow(id, on: false, kind: it?.kind ?? .agent, name: it?.name ?? "", state: it?.state ?? .idle)
      case .cancel:
        refresh()
      }
      return true
    default:
      return false
    }
  }

  private func showFollowMenu(id: String, kind: WidgetFollowKind, name: String, state: WidgetTabState,
                              event: NSEvent, customize: Bool, sign: WidgetWorkflowSign? = nil, hide: (() -> Void)? = nil) {
    let menu = followMenu(id: id, kind: kind, name: name, state: state, customize: customize, sign: sign, hide: hide)
    if let presentMenu { presentMenu(menu, event); return }
    guard let v = panel?.contentView else { return }
    NSMenu.popUpContextMenu(menu, with: event, for: v)
  }

  /// „Hide” kropki w pasie: kropka-agent ukrywa agenta, kropka grupy (tab, projekt) — grupę.
  func hideDot(_ dotId: String) -> (() -> Void)? {
    guard let grp = model.groups?.group(dotId), grp.followable else { return nil }
    if grp.kind == .agent {
      let ids = grp.agents
      guard !ids.isEmpty else { return nil }
      return { [weak self] in for a in ids { self?.hideAgent(a) } }
    }
    return { [weak self] in self?.hideGroup(grp.id) }
  }

  /// Menu wiersza śledzonych: przy znaku workflowu pierwsza pozycja „Dismiss” (to samo co dwuklik), dalej bez zmian.
  /// Kropka w pasie: pierwsza pozycja „Hide” (`hide`); wiersz przypiętych jej nie ma (tam „Unpin”).
  func followMenu(id: String, kind: WidgetFollowKind, name: String, state: WidgetTabState, customize: Bool,
                  sign: WidgetWorkflowSign?, hide: (() -> Void)? = nil) -> NSMenu {
    let title = WidgetFollowLines.menuTitle(id: id, follow: viewState.follow)
    let on = title == WidgetFollowCopy.follow
    let menu = NSMenu()
    if let hide {
      add(menu, WidgetHideCopy.hide, hide)
      menu.addItem(.separator())
    }
    if let sign { addDismiss(menu, sign) }
    let t = WidgetMenuTarget { [weak self] in self?.setFollow(id, on: on, kind: kind, name: name, state: state) }
    let item = NSMenuItem(title: title, action: #selector(WidgetMenuTarget.fire), keyEquivalent: "")
    item.target = t
    item.representedObject = t
    menu.addItem(item)
    if customize {
      // MINIMAL-A §7: kropka grupy i wiersz śledzonych — Follow / Unfollow · — · Keep open · Customize….
      menu.addItem(.separator())
      appendKeepOpen(menu)
    }
    return menu
  }

  /// Znak końca workflowu pod punktem ekranu (duży znak albo mała kropka końca po stronie śledzonych).
  func workflowEndAt(_ p: CGPoint) -> String? {
    guard let z = followZones() else { return nil }
    guard p.y >= z.follow.minY, p.y <= z.follow.maxY else { return nil }
    let frames = WidgetBandLayout.frames(z.followItems, in: z.follow, leading: !viewState.sides.followOnLeft)
    for (i, item) in z.followItems.enumerated() where i < frames.count {
      guard p.x >= frames[i].minX - 4, p.x <= frames[i].maxX + 4 else { continue }
      if case let .endMark(id, _, _, _) = item { return id }
      if case let .loser(_, .workflowEnd(id)) = item { return id }
    }
    return nil
  }

  /// Follow / Unfollow: od razu w widoku, potwierdza demon w ≤ 4 s, inaczej cofnięcie z notką. `target` = id
  /// w prośbie do usługi, gdy inny niż id w widoku (polecenie przypina sesję kluczem `agent:<sesja>`); `done` = wynik
  /// usługi (false także przy pełnym limicie).
  func setFollow(_ id: String, on: Bool, kind: WidgetFollowKind, name: String = "", state: WidgetTabState = .idle,
                 target: String? = nil, done: ((Bool) -> Void)? = nil) {
    guard let c = commands else { done?(false); return }
    let visible = followOverrides.apply(to: model.follow, daemonNow: model.daemonNow)
    if on, let f = visible, !f.contains(id), f.items.filter(\.present).count >= f.max {
      showNoteText(WidgetFollowCopy.limitText, agentId: kind == .agent ? id : nil)
      done?(false)
      return
    }
    followOverrides.set(id, WidgetFollowOverride(on: on, atMs: WidgetController.nowMs(), kind: kind, name: name,
                                                 state: state))
    armFollowTimer()
    refresh()
    c.follow(id: target ?? id, on: on) { [weak self] o in
      done?(o == .ok)
      guard let self else { return }
      log("widget.follow \(on ? "on" : "off") \(WidgetController.outcomeClassFollow(o))")
      guard o != .ok else { return }
      self.followOverrides.remove(id)
      self.refresh()
      self.showNoteText(o == .unsupported ? WidgetFollowCopy.failedText : WidgetCommands.text(o),
                        agentId: kind == .agent ? id : nil)
    }
  }

  /// „Unfollow All” (menu paska, Settings › Customize).
  func unfollowAll(done: ((Bool) -> Void)? = nil) {
    guard let c = commands else { done?(false); return }
    c.followClear { [weak self] o in
      log("widget.follow clear \(WidgetController.outcomeClassFollow(o))")
      self?.poller?.pollNow()
      done?(o == .ok)
    }
  }

  static func outcomeClassFollow(_ o: WidgetCommandOutcome) -> String {
    switch o {
    case .ok: return "ok"
    case .refused: return "refused"
    case .unsupported: return "unsupported"
    case .unreachable: return "unreachable"
    }
  }

  private func armFollowTimer() {
    followTimer?.cancel()
    followTimer = nil
    guard let at = followOverrides.nextDeadline else { return }
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.followTimer = nil
      let gone = self.followOverrides.expired(nowMs: WidgetController.nowMs())
      for id in gone { self.followOverrides.remove(id) }
      if !gone.isEmpty {
        log("widget.follow expired")
        self.showNoteText(WidgetFollowCopy.failedText)
      }
      self.armFollowTimer()
      self.refresh()
    }
    followTimer = item
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(0, at - WidgetController.nowMs())), execute: item)
  }

  /// Klik w kropkę (§3.4): tab → `/api/focus-tab`, projekt / agent → `/api/focus-group`, „reszta” → najpilniejszy.
  func dotTapped(_ id: String) {
    if id == SuperagentDot.id { return openSuperagent(from: .notch) { [weak self] note in self?.superagentOpened(note) } }
    guard viewState.follow != nil else { focusTabPublic(id); return }
    switch WidgetDotTarget.resolve(dotId: id, groups: model.groups) {
    case let .tab(t): focusTabPublic(t)
    case let .group(g): focusGroup(g)
    case let .agent(a): enterTerminalPublic(a)
    case .none: break
    }
  }

  private func superagentOpened(_ note: String?) {
    if note == nil { collapseAfterJump() } else { showRefusal(note) }
  }

  /// Skok do grupy (`POST /api/focus-group`); stary demon bez trasy → najpilniejszy agent grupy przez `/api/focus`.
  func focusGroup(_ id: String) {
    guard let c = commands else {
      showNoteText(AgentFocus.unreachableText)
      return
    }
    c.focusGroup(id: id) { [weak self] o in
      guard let self else { return }
      log("widget.focus-group \(WidgetController.outcomeClassFollow(o))")
      switch o {
      case .ok:
        self.collapseAfterJumpPublic()
      case .unsupported:
        let urgent = self.model.groups?.group(id)?.urgentId ?? self.viewState.follow?.item(id)?.urgentId
        if let u = urgent { self.enterTerminalPublic(u) } else { self.showRefusal(WidgetCommands.text(o)) }
      default:
        self.showRefusal(WidgetCommands.text(o))
      }
    }
  }

  /// Klik w chip: aktywny albo „All” = bez filtra.
  func chipTapped(_ id: String?) {
    guard let id, !id.isEmpty, id != filterProject else { setFilter(nil); return }
    setFilter(id)
  }

  /// „+N”: menu z resztą projektów.
  func showMoreChips() {
    guard let row = viewState.body?.lines?.moreView?.chips, !row.more.isEmpty else { return }
    let menu = NSMenu()
    for chip in row.more {
      let t = WidgetMenuTarget { [weak self] in self?.chipTapped(chip.id) }
      let i = NSMenuItem(title: chip.name, action: #selector(WidgetMenuTarget.fire), keyEquivalent: "")
      i.target = t
      i.representedObject = t
      i.state = chip.id == row.active ? .on : .off
      menu.addItem(i)
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }

  /// „Customize…”: Settings › Customize (integrator może podmienić).
  func openCustomize() {
    if let f = onCustomize { f(); return }
    SettingsWindow.show(section: .customize)
  }
}

/// Pytanie aplikacji przy wcięciu i szara linia śladu (wykonawca `app.do` woła z dowolnego wątku; tu wątek główny).
extension WidgetController: AppAskPresenting {
  func ask(_ ask: AppAsk, done: @escaping (AppAskAnswer) -> Void) {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in
        guard let self else { return done(.noNotch) }
        self.ask(ask, done: done)
      }
      return
    }
    appAsks.ask(ask) { [weak self] a in
      log("widget.appask \(a.rawValue)")
      done(a)
    }
  }

  func showTrail(_ line: AppAskTrailLine) {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in self?.showTrail(line) }
      return
    }
    appAsks.showTrail(line)
  }
}

/// Lista przy wcięciu jako wykonawca kluczy `session.*` i `list.*` polecenia `modularos` (wykonawca woła na wątku
/// głównym). Każda metoda działa na sesji z ramki usługi i tymi samymi drogami co gesty: przypięcie = Follow
/// `agent:<sesja>`, „Show” = zbiór ukrytych + wyciszenia w usłudze, „clear finished” = `/api/tidy`.
extension WidgetController: AppOpsListState {
  /// Wiersz sesji, na którym działa przypięcie (pierwszy z „moich” usługi).
  private func sessionRow(_ sid: String) -> String? {
    WidgetSessionPlaces.rows(of: sid, in: model).first { id in
      (model.mine?.visible ?? []).contains(id) || (model.mine?.others ?? []).contains(id)
    }
  }

  func listSnapshot(session sid: String) -> AppOpsListSnapshot {
    let r3 = r3Context()
    let rows = WidgetSessionPlaces.rows(of: sid, in: model)
    let pinned: Bool
    if let f = r3.follow {
      // Klucz sesji z usługi albo nadpisanie widoku na wierszu sesji (klik działa od razu, potwierdza usługa).
      pinned = f.contains("agent:\(sid)") || rows.contains { f.item($0)?.kind == .agent }
    } else {
      pinned = rows.contains { (interaction.pinOverrides[$0] ?? model.mine?.pin($0))?.pinned == true }
    }
    return AppOpsListSnapshot(pinned: pinned, hidden: hiddenAgents.isHidden(session: sid),
                              place: WidgetSessionPlaces.place(of: sid, model: model, interaction: interaction,
                                                               follow: r3.follow, r3: r3, closed: closedSessions))
  }

  func pinFull(session sid: String) -> Bool {
    guard let f = r3Context().follow else { return model.pinnedIds.count >= WidgetFollowState.defaultMax }
    return f.items.filter(\.present).count >= f.max
  }

  func pinSession(_ sid: String, on: Bool, done: @escaping (Bool) -> Void) {
    guard model.isMine, let id = sessionRow(sid) else { return done(false) }
    if r3Context().follow != nil {
      let row = model.rows[id]
      return setFollow(id, on: on, kind: .agent, name: row?.name ?? "", state: row.map(WidgetChips.state) ?? .idle,
                       target: "agent:\(sid)", done: done)
    }
    // Usługa sprzed Follow: przypięcie tą samą drogą co pinezka.
    let now = (interaction.pinOverrides[id] ?? rawModel.mine?.pin(id))?.pinned == true
    guard now != on else { return done(true) }
    togglePin(id)
    done((interaction.pinOverrides[id] ?? rawModel.mine?.pin(id))?.pinned == on)
  }

  func showSession(_ sid: String, done: @escaping (Bool) -> Void) {
    if hiddenAgents.show(session: sid) {
      log("widget.hide show session")
      reapplyHidden(closing: [])
    }
    done(true)
  }

  /// `list.clear-finished` od agenta: każdy wiersz z `AgentTidy.targets` osobno (`POST /api/dismiss`), bez wierszy
  /// z nieobejrzanym wynikiem. Gest człowieka („Clear finished”) idzie dalej przez `POST /api/tidy`.
  func clearFinished(done: @escaping (Bool) -> Void) {
    guard let mine = model.mine, mine.tidy, let c = commands else { return done(false) }
    let followed = Set((r3Context().follow?.items ?? []).flatMap(\.agents))
    let ids = AgentTidy.targets(mine: mine, rows: model.rows, followed: followed)
    guard !ids.isEmpty else {
      log("widget.tidy agent ok n=0")
      return done(true)
    }
    var left = ids.count
    var hidden: [String] = []
    for id in ids {
      c.dismiss(agentId: id) { [weak self] o in
        let step = {
          if o == .ok { hidden.append(id) }
          left -= 1
          guard left == 0 else { return }
          log("widget.tidy agent n=\(hidden.count)/\(ids.count)")
          guard let self, !hidden.isEmpty else { return done(false) }
          self.noteClosed(hidden)
          self.interaction.dismissed.formUnion(hidden)
          self.interaction.freeze = WidgetLineFreeze()
          self.refresh()
          done(hidden.count == ids.count)
        }
        if Thread.isMainThread { step() } else { DispatchQueue.main.async(execute: step) }
      }
    }
  }

  func showAllHidden(done: @escaping (Bool) -> Void) {
    if hiddenAgents.showAll() {
      log("widget.hide show all")
      reapplyHidden(closing: [])
    }
    done(true)
  }

  /// Wiersze zamknięte gestem listy → ich sesje (do `session.place`).
  fileprivate func noteClosed(_ ids: [String]) {
    closedSessions.formUnion(ids.compactMap { model.rows[$0]?.sessionId })
  }
}
