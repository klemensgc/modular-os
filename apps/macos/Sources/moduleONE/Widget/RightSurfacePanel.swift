// Prawa powierzchnia pod wcięciem: jedno okno za prawą krawędzią skorupy z listą agentów wybranego Twojego Maca
// (wybór adresata szkicu po lewej), z podglądem pracy agenta tam (`RightSurfaceLiveView`) albo, na Macu docelowym,
// z kartą sterowania (`RightSurfaceControlCard`), albo z kartą pytania od osoby (`RightSurfaceQuestionCard`, ten sam
// `MultiplayerPanel` co ekran w Ustawieniach), albo z powierzchnią People (`RightSurfacePeopleView`: osoby, pole
// pytania do osoby, „In flight”, karta odpowiedzi, karta prośby do Twojego agenta); jedna rzecz naraz (`RightShown.pick`, `RightContent.pick`). Modele, położenie i odczyty: `RightSurface` i `OwnLive` (MOCore). Tu tylko okno, wiersze,
// klawisze i spięcie z szkicem (`OwnDraftStore`). Wiersza pytania ani linii rozmowy tu nie ma: lewa powierzchnia to
// Ty i Glauka, prawa to rzeczy z innych Maków. Szkic do agenta na innym Macu stoi tu tylko przy wyłączonej postaci
// Glauki (`RightSurfaceDraftView`, jedna rzecz naraz): bez postaci nie byłoby gdzie pisać. Z postacią rysuje go jak
// dotąd lewa powierzchnia i nigdy oba miejsca naraz.
//
// Fokus ma jedna powierzchnia naraz: prawa dostaje go, gdy jej okno staje się kluczowe, i oddaje razem z nim. Bez flagi
// `experimental.multiplayer` i bez włączonego Multiplayera okno nie powstaje i nic nie jest odpytywane.
import AppKit
import Combine
import MOCore
import SwiftUI

// MARK: - stan w aplikacji

/// Prawa powierzchnia na kliencie tras Multiplayera w procesie aplikacji (ten sam klient co panel i szkic). Takt raz
/// na sekundę tylko wtedy, gdy powierzchnia stoi. Wątek główny.
final class RightSurfaceStore: ObservableObject {
  static let shared = RightSurfaceStore()

  @Published private(set) var surface = RightSurface()
  /// Podgląd pracy agenta na innym Macu (po `↵` albo po kliku w linię w rozmowie).
  @Published private(set) var live: OwnLive?
  /// Chwila rysunku (zegar, odliczanie, czas bez kontaktu): odświeżana co sekundę, dopóki coś stoi.
  @Published private(set) var now = Date().timeIntervalSince1970 * 1000
  /// Wołane po każdej zmianie (położenie okna).
  var changed: () -> Void = {}
  let driver: RightSurfaceDriver
  let liveDriver: OwnLiveDriver
  /// Znaki Twoich Maków w pasie: odczyty co 30 s, co 10 s przy otwartej powierzchni.
  let band: OwnBandDriver
  /// Mac docelowy: ślady z `/api/agents` i karta sterowania.
  let control: OwnControlDriver
  @Published private(set) var controlModel = OwnControl()
  /// Karta pytania od osoby: osobny `MultiplayerPanel` (te same trasy, stan i klawisze co ekran w Ustawieniach),
  /// powstaje przy pierwszym otwarciu. Wynik i odpowiedź biorą się wyłącznie z karty usługi.
  private(set) var question: MultiplayerPanel?
  /// Pytanie stoi albo czeka na pierwszy odczyt statusu.
  @Published private(set) var questionOpen = false
  /// Karta otwarta kliknięciem, a Multiplayer na tym Macu nie działa: jedno zdanie i „Open Settings”
  /// (`RightQuestionOff`) zamiast znikania bez słowa.
  @Published private(set) var questionOff = false
  /// Wysokość karty „Multiplayer is off” zmierzona przez widok.
  @Published private(set) var offHeight: CGFloat = SurfaceTokens.rowHeight * 3
  /// Ostatnie pytanie otwarte kliknięciem (wraca na kartę, gdy Multiplayer znów działa).
  private var questionAsked: String?
  /// Fokus klawiatury w karcie pytania (okno prawej powierzchni jest kluczowe).
  @Published private(set) var questionFocused = false
  /// Okno karty pytania jest teraz kluczowe, więc pisanie trafia do pola: kursor w polu (§19). Osobno od
  /// `questionFocused`, który mówi, czy okno ma prosić o klawiaturę (`wantsKey`) — znacznik ustawiony przy otwarciu
  /// karty nie obiecuje kursora, a nieudane `makeKey` nie wyłącza ponownej próby.
  @Published private(set) var questionKeyWindow = false
  /// Zmiana stanu panelu pytania (widok liczy model przy swojej szerokości).
  @Published private(set) var questionRevision = 0
  private var questionTimer: Timer?
  private var questionPoll: Timer?
  private var timer: Timer?
  /// Takt znaków w pasie (co sekundę) przy włączonym dodatku Multiplayer; rusza też po włączeniu dodatku w czasie
  /// działania (`pluginChanged`), bez restartu aplikacji.
  private(set) lazy var bandClock = RightBandClock(isOn: { Plugins.standard.isOn(.multiplayer) },
                                                   tick: { [weak self] in self?.bandTick() })
  private var desk: AnyCancellable?
  /// Powierzchnia People (sowa w pasie): odczyty `peers` i `outbox` (10 s przy otwartej powierzchni, rytm pasa przy
  /// zamkniętej), karta odpowiedzi.
  let people: RightPeopleDriver
  @Published private(set) var peopleModel = RightPeople()
  @Published private(set) var peopleOpen = false
  /// Pole pytania do osoby: osobny `MultiplayerPanel` (te same trasy i strażniki co ekran osoby w Ustawieniach) i gest
  /// „Ask” (`RightPeopleAskFlow`), jedyna droga wysyłki z People.
  private(set) var askFlow: RightPeopleAskFlow?
  @Published private(set) var askOpen = false
  @Published private(set) var askRevision = 0
  /// Trasa sesji dnia Superagenta (`POST /api/superagent/session`, WP-SUPERAGENT-CC §10.1) dla „Ask my agent”, „Open”
  /// i „Continue in Superagent”. Wołają ją wyłącznie kliknięcia; w testach bez sieci.
  let superagentSession = PeopleSuperagentSession(
    poster: TestRun.isActive ? RightSurfaceNoPoster() as DaemonPoster : LocalDaemonPoster(port: AppConfig.paths.port))
  /// „Ask my agent” w polu wątku: jeden gest naraz, zdanie pod polem.
  private(set) lazy var askAgent: PeopleAskMyAgent = {
    let a = PeopleAskMyAgent(session: superagentSession, clock: { Date().timeIntervalSince1970 * 1000 })
    a.changed = { [weak self, weak a] in
      guard let self else { return }
      self.askRevision &+= 1
      // „Sent to your Superagent · Open” znika po 5 s: jeden budzik na zdanie.
      if let until = a?.line?.until {
        let wait = max(0, until - Date().timeIntervalSince1970 * 1000) / 1000 + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.askRevision &+= 1 }
      }
    }
    return a
  }()
  /// §19 (2.10.4): „Ask my agent” na karcie wiadomości od osoby pod wcięciem. Osobny gest od pola wątku w People
  /// (zdanie należy do wiadomości, nie do wątku), ta sama trasa sesji dnia.
  private(set) lazy var messageAgent: PeopleAskMyAgent = {
    let a = PeopleAskMyAgent(session: superagentSession, clock: { Date().timeIntervalSince1970 * 1000 })
    a.changed = { [weak self, weak a] in
      guard let self else { return }
      self.questionRevision &+= 1
      self.sync()
      // „Sent to your Superagent · Open” znika po 5 s (karta mierzy wysokość od nowa).
      if let until = a?.line?.until {
        let wait = max(0, until - Date().timeIntervalSince1970 * 1000) / 1000 + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.questionRevision &+= 1; self?.sync() }
      }
    }
    return a
  }()
  private var askWasSending = false
  private var askTimer: Timer?
  private var askPoll: Timer?
  /// Wysokość powierzchni People zmierzona przez widok (okno idzie za nią).
  @Published private(set) var peopleHeight: CGFloat = SurfaceTokens.peopleMinHeight
  /// Etap 3: wpisy próśb w rozmowie (Allow · Always allow · Decline i reszta gestów wpisu).
  let consent: RightThreadConsent
  @Published private(set) var consentRev = 0
  /// WP-MP6: „Show steps” pod dymkiem roboczym (odczyt `agent-log` tylko dla rozwiniętych, co 2 s).
  let steps: RightThreadSteps
  @Published private(set) var stepsRev = 0
  private var stepsBeat = 0
  /// Etap 3: „Remove” z „Undo” (usunięcie wychodzi po oknie; zapis przeżywa restart).
  let undo: MPRemoveUndoDriver
  /// Etap 3: „+ Invite” jako nakładka w People (Maki tej samej sieci).
  @Published private(set) var inviteOpen = false
  /// Link otwarty w People. Wklejanie w Settings ma własną kartę.
  @Published private(set) var incomingLink = false
  private var waitingForStatus: (after: Int, deadline: TimeInterval)?
  /// Etap 4: stopka „/ask” kolumny osób otwarta („Install /ask”).
  @Published private(set) var moreOpen = false
  /// Etap 3: prowadzony pierwszy start (karta w People); nil = nie stoi.
  @Published private(set) var setup: MultiplayerSetupFlow?
  private var setupProbe: Timer?
  private var setupProbing = false
  /// Po otwarciu People rozmowa staje sama, gdy tylko są pary (pierwszy odczyt może być w drodze).
  private var wantsPick = false
  /// Z menu można otworzyć pustą listę i zaprosić pierwszą osobę, także po pominięciu pierwszego startu.
  private var allowEmptyPeople = false
  /// Karta prośby do Twojego agenta: lista „Choose another” rozwinięta (stan widoku; wybór idzie do panelu) i wysokość
  /// zmierzona przez widok.
  @Published private(set) var requestChoosing = false
  @Published private(set) var requestHeight: CGFloat = SurfaceTokens.rowHeight * 6
  /// Agenci tego Maca z ostatniej migawki wcięcia (zdanie wiersza agenta na karcie prośby; nic więcej o sesji).
  private var agents: [WidgetAgent] = []
  /// Prośba na karcie czekała na decyzję przy ostatniej zmianie (po decyzji licznik sowy czyta skrzynkę od razu).
  private var requestWasOpen = false

  var content: RightContent {
    RightContent.pick(list: surface, live: live, control: controlModel.open != nil, question: questionOpen,
                      draft: draftShown && !peopleOpen)
  }

  /// Szkic do innego Maca stoi po prawej: postać Glauki wyłączona (inaczej rysuje go lewa powierzchnia).
  static var draftHere: Bool { !WidgetSettingsStore.app.value.glaukaCharacter }

  /// Szkic stoi po prawej teraz: jest, jego wysyłka nie jest w drodze (wtedy stoi podgląd) i Multiplayer jest włączony.
  var draftShown: Bool {
    guard Self.draftHere, let d = OwnDraftStore.shared.driver.desk.draft, !d.sending else { return false }
    return OwnDraftStore.multiplayerOn()
  }

  /// Szkic po prawej chce klawiatury (wybór adresata, „Ask for context”, „Send another”); gaśnie, gdy okno odda klawiaturę
  /// przy stojącym szkicu (klik gdzie indziej).
  @Published var draftWantsKey = false
  /// Wysokość szkicu zmierzona przez widok (okno idzie za nią).
  @Published private(set) var draftHeight: CGFloat = SurfaceTokens.rowHeight * 4

  /// Co stoi po prawej, razem z People.
  var shown: RightShown { RightShown.pick(people: peopleOpen, other: content) }

  private init() {
    let client = MultiplayerClient(transport: LocalMultiplayerTransport(port: { AppConfig.paths.port }))
    let clock = { Date().timeIntervalSince1970 * 1000 }
    driver = RightSurfaceDriver(client: client, isOn: { OwnDraftStore.multiplayerOn() }, clock: clock)
    liveDriver = OwnLiveDriver(client: client, own: OwnDraftStore.shared.driver, isOn: { OwnDraftStore.multiplayerOn() },
                               clock: clock, copy: { s in
                                 NSPasteboard.general.clearContents()
                                 NSPasteboard.general.setString(s, forType: .string)
                               })
    // Ponowny odczyt pęku po geście (Enter w polu wątku, okno pęku): znaki Maków i sowa przeczekują zamiast mrugać.
    let holding = { MultiplayerWiring.shared.controller.inboxHolds }
    band = OwnBandDriver(client: client, isOn: { OwnDraftStore.multiplayerOn() }, holding: holding, clock: clock)
    control = OwnControlDriver(client: client, isOn: { OwnDraftStore.multiplayerOn() }, clock: clock)
    people = RightPeopleDriver(client: client, isOn: { OwnDraftStore.multiplayerOn() }, holding: holding, clock: clock, memory: {
      let d = UserDefaults.standard
      return (d.object(forKey: MultiplayerPeopleLook.metalKey) as? [String: String] ?? [:],
              d.object(forKey: MultiplayerPeopleLook.intentKey) as? [String: String] ?? [:])
    })
    consent = RightThreadConsent(client: client, clock: clock)
    steps = RightThreadSteps(client: client)
    undo = MPRemoveUndoDriver(client: client, storage: UserDefaults.standard, clock: clock)
    control.changed = { [weak self] in self?.controlChanged() }
    // `open terminal` przy stopie bez potwierdzenia: terminal agenta tutaj.
    control.terminal = { id in WidgetController.shared.focusAgent(id, ackKey: nil) }
    driver.changed = { [weak self] in self?.sync() }
    liveDriver.changed = { [weak self] in self?.sync() }
    band.changed = { [weak self] in self?.bandSync() }
    people.changed = { [weak self] in self?.peopleSync() }
    people.setRemoving(undo.hidden)
    consent.changed = { [weak self] in self?.consentRev &+= 1; self?.changed() }
    consent.reread = { [weak self] in self?.people.rereadThread() }
    consent.approved = { [weak self] id in self?.people.approved(id) }
    steps.changed = { [weak self] in self?.stepsRev &+= 1; self?.changed() }
    undo.changed = { [weak self] in
      guard let self else { return }
      self.people.setRemoving(self.undo.hidden)
      self.changed()
    }
    // Usunięcie wyszło: ostatni odczyt par jest sprzed niego, więc pary czytają się od razu.
    undo.removed = { [weak self] _ in self?.people.rereadPeers() }
    // `↵ send another`, `↵ send again` i `esc` przy szkicu: klawiatura wraca na szkic (lewa powierzchnia albo, bez
    // postaci Glauki, ta sama prawa).
    liveDriver.left = { RightSurfaceStore.shared.focusDraft() }
    // `↵ pick`, „Ask for context”, `esc back` i klawiatura listy idą do szkicu jedną trasą z MOCore.
    RightSurfaceLink.wire(driver, to: OwnDraftStore.shared.driver, left: { RightSurfaceStore.shared.focusDraft() })
    // Włączenie albo wyłączenie postaci przenosi szkic między stronami.
    _ = WidgetSettingsStore.app.observe { [weak self] _ in DispatchQueue.main.async { self?.changed() } }
  }

  /// Klawiatura na szkic: przy postaci Glauki jej powierzchnia (jak dotąd), bez niej szkic po prawej.
  func focusDraft() {
    guard Self.draftHere else { OwnDraftStore.shared.onFocus(); return }
    // Stan szkicu od razu (bez czekania na publikację magazynu), żeby okno nie znikało między listą a szkicem.
    deskChanged(OwnDraftStore.shared.driver.desk)
    draftWantsKey = true
    changed()
  }

  func draftMeasured(_ h: CGFloat) {
    let v = min(RightPeople.maxHeight, max(SurfaceTokens.rowHeight, h.rounded(.up)))
    guard abs(v - draftHeight) >= 0.5 else { return }
    draftHeight = v
    changed()
  }

  /// Szkic po lewej mówi, czyj wiersz ma pierścień i którego Maca rozwinąć; odpowiedzi do otwarcia dają zielone
  /// kropki. Raz, przy spięciu aplikacji.
  func install() {
    guard desk == nil else { return }
    // Liczba Twoich Maków dla menu pasa (tylko przy włączonym Multiplayerze).
    driver.probe()
    // Znaki w pasie: takt co sekundę, odczyt dopiero po swoim czasie; bez flagi Multiplayera taktu nie ma, a bez
    // włączonego Multiplayera nic nie jest czytane.
    bandClock.sync()
    desk = OwnDraftStore.shared.$desk.sink { [weak self] d in
      DispatchQueue.main.async { self?.deskChanged(d) }
    }
  }

  /// Dodatek Multiplayer włączony albo wyłączony w Settings › Plugins: takt znaków rusza albo staje od razu (sowa
  /// i liczba bez restartu). Przed spięciem aplikacji (`install`) nic nie robi.
  func pluginChanged() {
    guard desk != nil else { return }
    bandClock.sync()
  }

  private func deskChanged(_ d: OwnDesk) {
    // Szkic z wysyłką w drodze nie wybiera już adresata: po prawej stoi wtedy podgląd tej wysyłki.
    let picking = d.draft.flatMap { $0.sending ? nil : $0.addressee }
    driver.draft(OwnDraftStore.multiplayerOn() ? picking : nil)
    driver.setDone(Set(d.lines.filter { $0.final && $0.word.hasPrefix("answer") }.map(\.addressee.sid)))
    liveDriver.desk(d)
    bandSync()
  }

  /// Mac, którego powierzchnia stoi teraz po prawej (obrys jego znaku).
  var openPeer: String? {
    switch content {
    case .list: return surface.current?.peerId
    case .live: return live?.addressee.peerId
    case .control: return controlModel.open.flatMap { controlModel.cards[$0]?.peerId }
    case .draft: return OwnDraftStore.shared.driver.desk.draft?.addressee.peerId
    case .question, .none: return nil
    }
  }

  // MARK: People

  /// Sowa do pasa i położenie okna po każdej zmianie odczytów People.
  private func peopleSync() {
    peopleModel = people.model
    now = Date().timeIntervalSince1970 * 1000
    setupSync()
    if peopleModel.hasPair { allowEmptyPeople = false }
    if incomingLink, let wait = waitingForStatus {
      Self.resumeLink(MultiplayerInviteBox.people.invite, on: OwnDraftStore.multiplayerOn(), status: people.status(after: wait.after),
                      timedOut: Date().timeIntervalSince1970 >= wait.deadline)
    }
    // Wyłączony Multiplayer albo ostatnia para zniknęła: sowy nie ma, powierzchnia się zamyka (nie na starym odczycie,
    // gdy świeży jest w drodze: klik w powiadomienie o prośbie o parę otwiera People przed jej pierwszym odczytem).
    // Ponowny odczyt pęku po geście (Enter w polu wątku) to nie wyłączenie: People zostaje (`multiplayerShown`).
    // Karta pierwszego startu trzyma People bez par i przed włączeniem.
    if peopleOpen, setup == nil,
       !OwnDraftStore.multiplayerShown() || (peopleModel.peers != nil && !peopleModel.hasPair && !people.reading && !incomingLink && !allowEmptyPeople) {
      closePeople()
      return
    }
    // Pierwsza para kończy pierwszy start na stałe.
    if peopleModel.hasPair, !MultiplayerFlags.setupDone(UserDefaults.standard) { MultiplayerFlags.markSetupDone(UserDefaults.standard) }
    // Klik w sowę otwiera ostatnią rozmowę od razu (gdy pary przyszły po kliknięciu — przy pierwszym odczycie).
    if peopleOpen, !incomingLink, wantsPick, peopleModel.peers != nil {
      wantsPick = false
      if peopleModel.threadPeer == nil, let id = pickPeer() { openThread(id, make: Self.makeAsk) }
    }
    // Wpisy próśb stojące teraz w rozmowie czytają swoje karty.
    let rows = peopleOpen ? peopleModel.threadView(now: now, zone: .current)?.rows ?? [] : []
    consent.sync(rows.compactMap { if case let .request(e) = $0.kind { return e } else { return nil } })
    steps.sync(working: Set(rows.compactMap { if case let .working(_, _, _, stop) = $0.kind { return stop } else { return nil } }))
    let owl = setup != nil ? MacWingOwl(open: peopleOpen, pairing: true) : peopleModel.owl(count: 0)
    WidgetController.shared.setPeopleOwl(owl)
    changed()
  }

  static let makeAsk = { MultiplayerWiring.shared.makePanel(port: { AppConfig.paths.port }, serviceTooOld: false) }

  /// Osoba, której rozmowa staje po kliknięciu sowy: czekająca prośba, ostatnia rozmowa, najnowsza wymiana.
  private func pickPeer() -> String? {
    peopleModel.pick(waiting: MultiplayerWiring.shared.bandAsk?.peerId,
                     last: UserDefaults.standard.string(forKey: RightPeople.lastThreadKey))
  }

  /// Otwiera People (klik w sowę) z ostatnią rozmową. Inne rzeczy po prawej zamyka wołający
  /// (`RightSurfaceController.showPeople`).
  func openPeople(fromMenu: Bool = false, pick: Bool = true) {
    guard OwnDraftStore.multiplayerOn() || setupWanted else { return }
    allowEmptyPeople = fromMenu && !peopleModel.hasPair
    peopleOpen = true
    people.show()
    wantsPick = pick
    peopleSync()
  }

  func closePeople() {
    guard peopleOpen else { return }
    if incomingLink { endLink() }
    closeAsk()
    askFlow?.panel.clearAskDrafts()
    people.close()
    consent.clear()
    steps.clear()
    inviteOpen = false
    moreOpen = false
    peopleOpen = false
    wantsPick = false
    allowEmptyPeople = false
    peopleSync()
  }

  func peopleMeasured(_ h: CGFloat) {
    let v = min(RightPeople.maxHeight, max(SurfaceTokens.peopleMinHeight, h.rounded(.up)))
    guard abs(v - peopleHeight) >= 0.5 else { return }
    peopleHeight = v
    changed()
  }

  // MARK: pierwszy start, zaproszenie, Undo

  /// Karta pierwszego startu powinna stać (dodatek włączony, niezakończony, bez par).
  var setupWanted: Bool {
    // Włączony Multiplayer przed pierwszym odczytem par: nie wiadomo jeszcze, czy pary są (karta nie mruga).
    if OwnDraftStore.multiplayerOn(), peopleModel.peers == nil { return false }
    return RightPeopleSetup.shows(plugin: Flags.standard.multiplayer, done: MultiplayerFlags.setupDone(UserDefaults.standard),
                           hasPair: peopleModel.hasPair)
  }

  /// Krok karty z ostatnich odczytów; przy stojącej karcie Tailscale czyta się co `probeMs` (poza wątkiem głównym).
  private func setupSync() {
    guard setupWanted else {
      if setup != nil { setup = nil }
      setupProbe?.invalidate(); setupProbe = nil
      return
    }
    var f = setup ?? MultiplayerSetupFlow()
    let st = MultiplayerWiring.shared.controller.status
    f.handle(.multiplayer(on: st.enabledOnThisMac, listening: peopleModel.status?.listening == true))
    if f.step == .done { setup = nil; MultiplayerFlags.markSetupDone(UserDefaults.standard); return }
    if setup != f { setup = f }
    if setupProbe == nil, !TestRun.isActive {
      let t = Timer(timeInterval: RightPeopleSetup.probeMs / 1000, repeats: true) { [weak self] _ in self?.probeTailscale() }
      RunLoop.main.add(t, forMode: .common)
      setupProbe = t
      probeTailscale()
    }
  }

  private func probeTailscale() {
    guard !setupProbing else { return }
    setupProbing = true
    let path = RemoteWiring.shared.loginPath
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let t = TailscaleProbe(runner: ProcessTailscaleRunner(), pathEnv: path).state()
      DispatchQueue.main.async {
        guard let self else { return }
        self.setupProbing = false
        guard var f = self.setup else { return }
        f.handle(.tailscale(t))
        if f != self.setup { self.setup = f; self.changed() }
      }
    }
  }

  /// Wersja ze strony Tailscale (także instalator w Get started) oraz wersja z Mac App Store.
  static func tailscaleApp(resolve: (String) -> URL?) -> URL? {
    resolve("io.tailscale.ipn.macsys") ?? resolve("io.tailscale.ipn.macos")
  }

  /// Przycisk karty pierwszego startu: strona Tailscale, aplikacja Tailscale, włączenie (ten sam gest co przełącznik
  /// w Ustawieniach) albo „+ Invite”. Nic nie wychodzi do innego Maca.
  func setupGo(_ g: RightPeopleSetup.Go, make: () -> MultiplayerPanel) {
    switch g {
    case .getTailscale:
      if let u = URL(string: RightPeopleSetup.downloadURL) { NSWorkspace.shared.open(u) }
    case .openTailscale:
      if let u = Self.tailscaleApp(resolve: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) {
        NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration())
      } else {
        HubController.sources.openTailscale()
      }
    case .turnOn:
      let panel = ensureFlow(make: make).panel
      let on = Self.turnOnFromCard(panel)
      MultiplayerInviteBox.shared.entrance.switched(true)
      // WP-MP6 (S9): karta zapowiada instalację /ask lub $ask. Polecenie instaluje się wyłącznie po
      // udanym włączeniu (ta sama droga co „Install /ask”). Pęk zablokowany, odczyt pęku w toku, zapis nieudany:
      // Multiplayer wyłączony, nic nie trafia do ~/.claude ani ~/.codex. Błąd instalacji otwiera stopkę „/ask” kolumny
      // („/ask didn’t install” i „Try again”), widoczną od razu po zamknięciu karty pierwszego startu.
      if on, !TestRun.isActive {
        AskCommandInstall.shared.install { [weak self] ok in
          guard let self, !ok, !self.moreOpen else { return }
          self.moreOpen = true
          self.changed()
        }
      }
    case .invite:
      openInvite()
    }
    probeTailscale()
  }

  /// „Turn on” z karty pierwszego startu: true = Multiplayer włączył się tym kliknięciem (`onEnabled` panelu odpala
  /// się wyłącznie przy udanym zapisie; zablokowany pęk, odczyt pęku w toku i nieudany zapis = false).
  static func turnOnFromCard(_ panel: MultiplayerPanel) -> Bool {
    var enabled = false
    let before = panel.onEnabled
    panel.onEnabled = { before(); enabled = true }
    defer { panel.onEnabled = before }
    panel.perform(.turnOn)
    return enabled
  }

  /// „Not now” na karcie pierwszego startu: karta nie wraca.
  func setupDismiss() {
    MultiplayerFlags.markSetupDone(UserDefaults.standard)
    setup = nil
    setupProbe?.invalidate(); setupProbe = nil
    peopleSync()
  }

  /// „+ Invite”: nakładka z Makami tej samej sieci (czyta je od nowa przy każdym otwarciu).
  func openInvite() {
    inviteOpen = true
    MultiplayerNearbyBox.shared.look(paired: Set((peopleModel.peers ?? []).map(\.address)))
    changed()
  }

  func closeInvite() {
    guard inviteOpen else { return }
    inviteOpen = false
    changed()
  }

  /// „/ask” w stopce kolumny osób: „Install /ask” z jednym zdaniem o skutku (drugi klik zamyka).
  func toggleMore() {
    moreOpen.toggle()
    if moreOpen { AskCommandInstall.shared.refresh() }
    changed()
  }

  /// „Invite” przy Macu z listy: ta sama droga co strona Ustawień (z kontem Tailscale przy fladze tożsamości).
  func inviteNearby(_ m: MPNearbyMac, make: () -> MultiplayerPanel) {
    MultiplayerInviteBox.shared.entrance.kick()
    let identity = MultiplayerFlags.identityOn(UserDefaults.standard)
    ensureFlow(make: make).panel.inviteNearby(m, tsLogin: identity ? m.login : nil)
    inviteOpen = false
    people.retry()
  }

  /// „Remove” w menu osoby: osoba znika z kolumny, „Undo” stoi przez `MPRemoveUndo.windowMs`, dopiero potem usunięcie.
  func remove(_ peerId: String) {
    guard let p = peopleModel.peers?.first(where: { $0.peerId == peerId }) else { return }
    undo.remove(p, name: RightPeople.display(p))
    if peopleModel.threadPeer == peerId { closeThread() }
  }

  /// Nakładka „+ Invite” do rysunku (nil = zamknięta); Maki już sparowane tutaj nie stoją.
  func inviteSheet(_ box: MultiplayerNearbyBox) -> RightPeopleInviteSheet? {
    guard inviteOpen else { return nil }
    let paired = Set((peopleModel.peers ?? []).map(\.address))
    let g = MultiplayerNearby.grouped(box.rows.filter { !paired.contains($0.mac.address) })
    return RightPeopleInviteSheet(looking: box.looking, people: g.people, macs: g.macs)
  }

  /// Link ma pierwszeństwo przed nakładką „+ Invite”, pierwszym startem i pustą listą par.
  func openLink() {
    inviteOpen = false
    incomingLink = true
    waitingForStatus = nil
    if !peopleOpen { openPeople() }
  }

  private func endLink() {
    incomingLink = false
    waitingForStatus = nil
    MultiplayerInviteBox.people.invite.forget()
  }

  func cancelLink() {
    let i = MultiplayerInviteBox.people.invite
    guard incomingLink, !i.joining || i.waitingToJoin else { return }
    endLink()
    peopleSync()
  }

  func connectCard(_ box: MultiplayerInviteBox) -> RightPeopleConnectCard? {
    guard incomingLink else { return nil }
    return RightPeopleConnectCard.make(box.invite, setup: setup, on: OwnDraftStore.multiplayerOn())
  }

  /// „Connect” na karcie linku: `peers/join` (przy wyłączonym Multiplayerze najpierw ten sam gest co „Turn on”).
  func connectLink() {
    let box = MultiplayerInviteBox.people
    guard case .link(_, _, _, .connect)? = connectCard(box) else { return }
    box.entrance.kick()
    box.invite.onJoined = { [weak self] in self?.people.retry() }
    Self.connectLink(box.invite, on: OwnDraftStore.multiplayerOn(), status: peopleModel.status) {
      guard Self.turnOnFromCard(self.ensureFlow(make: Self.makeAsk).panel) else { return false }
      box.entrance.switched(true)
      return true
    }
    if box.invite.waitingToJoin {
      // Przed włączeniem show() nie czytało statusu. Otwórz odczyty teraz, bez czekania na rytm tła.
      waitingForStatus = (people.statusRequest, Date().timeIntervalSince1970 + 30)
      people.show()
    }
  }

  static func connectLink(_ invite: MultiplayerInviteModel, on: Bool, status: MultiplayerStatus?, turnOn: () -> Bool) {
    var enabled = on
    invite.connect(on: on, listening: status?.listening == true) { enabled = turnOn() }
    if !enabled { invite.listening(false, stuck: MultiplayerInviteModel.Copy.notOn) }
  }

  /// W People nie działa pageChanged z Settings. Na nasłuch czeka wyłącznie karta kliknięta przez człowieka.
  static func resumeLink(_ invite: MultiplayerInviteModel, on: Bool, status: MultiplayerStatus?, timedOut: Bool = false) {
    guard invite.waitingToJoin else { return }
    if timedOut {
      invite.listening(false, stuck: MultiplayerInviteModel.Copy.noService)
    } else if on, let status {
      let reason: String?
      switch status.gate {
      case "no-address": reason = MultiplayerInviteModel.Copy.noTailscale
      case "port-busy", "no-port": reason = MultiplayerInviteModel.Copy.notOn
      default: reason = nil
      }
      invite.listening(status.listening, stuck: reason)
    }
  }

  /// Panel Multiplayera pola wiadomości (tworzony raz, przy pierwszej potrzebie).
  @discardableResult func ensureFlow(make: () -> MultiplayerPanel) -> RightPeopleAskFlow {
    if let f = askFlow { return f }
    let p = make()
    let f = RightPeopleAskFlow(panel: p)
    p.onChange = { [weak self] in self?.askChanged() }
    f.onSent = { [weak self] taskId, _, original, hidden in self?.people.sent(taskId: taskId, original: original, hidden: hidden) }
    askFlow = f
    return f
  }

  /// Pole pytania do osoby `peerId` w People. Nic nie wysyła; pole staje po pierwszym odczycie statusu w panelu.
  func openAsk(_ peerId: String, make: () -> MultiplayerPanel) {
    guard peopleOpen, OwnDraftStore.multiplayerOn() else { return }
    let f = ensureFlow(make: make)
    f.disarm()
    if askTimer == nil {
      f.panel.opened(refresh: false)
      let t = Timer(timeInterval: 1, repeats: true) { [weak p = f.panel] _ in p?.tick() }
      RunLoop.main.add(t, forMode: .common)
      askTimer = t
      let q = Timer(timeInterval: 2, repeats: true) { [weak p = f.panel] _ in p?.poll() }
      RunLoop.main.add(q, forMode: .common)
      askPoll = q
    }
    // `askOpen` przed `request`: zmiana panelu z wnętrza `openAsk` trafia do `askChanged`, a tam `place()` nie woła
    // `openAsk` ponownie (osoba czeka w `f.pending` do pierwszego odczytu statusu).
    askOpen = true
    f.request(peerId)
    askChanged()
  }

  /// Wątek rozmowy z osobą `peerId` (klik w osobę albo w jej wiersz „In flight”) z polem wiadomości na dole. Nic nie
  /// wysyła; pole staje po pierwszym odczycie statusu w panelu.
  func openThread(_ peerId: String, make: () -> MultiplayerPanel) {
    guard peopleOpen, OwnDraftStore.multiplayerOn() else { return }
    if people.model.threadPeer != peerId { closeAsk() }
    inviteOpen = false
    people.openThread(peerId)
    UserDefaults.standard.set(peerId, forKey: RightPeople.lastThreadKey)
    openAsk(peerId, make: make)
  }

  /// Powrót z wątku do People (`‹` albo `esc`): pole się zamyka, niewysłany tekst zostaje w panelu.
  func closeThread() {
    closeAsk()
    people.closeThread()
  }

  /// Pole zamknięte (`esc`, powrót z wątku, zamknięcie People). Gest „Send” w drodze przepada.
  func closeAsk() {
    guard askOpen || askTimer != nil else { return }
    askAgent.forget()
    askFlow?.disarm()
    askTimer?.invalidate(); askTimer = nil
    askPoll?.invalidate(); askPoll = nil
    askFlow?.panel.closed(keepingAskDrafts: true)
    askFlow?.forget()
    askOpen = false
    askWasSending = false
    askRevision &+= 1
    changed()
  }

  /// Pole pytania do rysunku (nil = jeszcze nie stoi).
  func askModel(width: CGFloat) -> RightPeopleAsk? {
    guard askOpen, let p = askFlow?.panel, let a = p.input.person, let m = p.askModel(notch: width) else { return nil }
    let name = peopleModel.people.first { $0.peerId == a.peerId }?.name ?? "them"
    var out = RightPeopleAsk.make(m, peerId: a.peerId, name: name)
    out?.agentLine = askAgent.line(for: a.peerId, now: Date().timeIntervalSince1970 * 1000)
    out?.agentBusy = askAgent.busy
    return out
  }

  func editMessage(peerId: String, text: String) -> String? {
    guard peopleOpen, askOpen, !inviteOpen, !incomingLink, people.model.threadPeer == peerId,
          let value = askFlow?.replaceText(text, peerId: peerId) else { return nil }
    askAgent.forget()
    return value
  }

  /// „Ask my agent”: tekst pola idzie do sesji dnia Superagenta jako polecenie tej osoby; pole czyści się dopiero, gdy
  /// sesja go przyjęła (przy `busy`/`needs-you` tekst zostaje). Tylko klik (§1.2).
  func askMyAgent() {
    guard askOpen, let p = askFlow?.panel, let a = p.input.person, a.kind == .person else { return }
    let peer = a.peerId
    askFlow?.disarm()
    askAgent.ask(text: a.text, peerId: peer) { [weak p] in p?.clearPersonText(peer) }
  }

  var askPeerId: String? { askOpen ? (askFlow?.panel.input.person?.peerId ?? askFlow?.pending) : nil }

  private func askChanged() {
    guard askOpen, let f = askFlow else { return }
    // Enter w polu najpierw czyta pęk (gest czeka w panelu do wyniku): pole zostaje, zamyka je dopiero wyłączenie.
    if !OwnDraftStore.multiplayerShown() { closeAsk(); return }
    f.place()
    f.changed()
    let a = f.panel.input.person
    let sending = a?.sending == true
    // Wiadomość zapisana w kolejce: w wątku pole zostaje puste, a wątek i „In flight” czytają się od razu.
    if askWasSending, !sending, let a, a.text.isEmpty, a.sentence == nil {
      askWasSending = false
      if people.model.threadPeer == nil {
        closeAsk()
        people.retry()
        return
      }
      people.retry()
    }
    askWasSending = sending
    askRevision &+= 1
    changed()
  }

  private func bandTick() {
    band.tick(open: content != .none)
    control.tick()
    // Pierwsze otwarcie z menu mogło nastąpić przed włączeniem przyjmowania na tym Macu.
    if peopleOpen, !people.model.open, OwnDraftStore.multiplayerOn() { people.show() } else { people.tick() }
    if let wait = waitingForStatus {
      let invite = MultiplayerInviteBox.people.invite
      if Date().timeIntervalSince1970 >= wait.deadline { Self.resumeLink(invite, on: false, status: nil, timedOut: true) }
      if !invite.waitingToJoin { waitingForStatus = nil }
    }
    undo.tick(peers: people.model.peers)
    stepsBeat &+= 1
    if peopleOpen, !steps.open.isEmpty, stepsBeat % 2 == 0 { steps.poll() }
    // Pasek „Undo” idzie co sekundę.
    if peopleOpen, !undo.model.pending.isEmpty {
      now = Date().timeIntervalSince1970 * 1000
      changed()
    }
  }

  /// Komórki znaków do pasa (z kropką przy Macu, który steruje agentem tutaj); widget przelicza się tylko przy zmianie.
  private func bandSync() {
    WidgetController.shared.setMacCells(band.cells(desk: OwnDraftStore.shared.driver.desk, openPeer: openPeer,
                                                   control: controlModel.marks))
  }

  /// Wiersze pochodzenia do listy w skorupie (etykieta i rodzaj znaku z pasa).
  func origins() -> [String: WidgetLineOrigin] {
    controlModel.origins(cells: band.cells(desk: nil, openPeer: nil), now: Date().timeIntervalSince1970 * 1000)
  }

  // MARK: karta prośby do Twojego agenta

  func agentsChanged(_ a: [WidgetAgent]) { agents = a }

  /// Zdanie wiersza agenta o tej nazwie we wcięciu (`RightRequest.doing`: to samo zdanie, które rysuje wiersz).
  func doing(_ name: String) -> String? { RightRequest.doing(name, agents: agents) }

  /// Karta prośby do rysunku (nil = na karcie stoi pytanie od osoby albo nic).
  func requestCard() -> RightRequestCard? {
    guard questionOpen else { return nil }
    return question?.requestCard(doing: { [weak self] in self?.doing($0) })
  }

  func requestToggleChoices() {
    requestChoosing.toggle()
    changed()
  }

  /// Klik w sesję na liście: propozycja zmienia się drogą kliku w wiersz „who answers”, lista się zwija.
  func requestChoose(_ sid: String) {
    question?.focus(.answerer(sid))
    // Po „More” klik sesji ma pozostawić na ekranie zgodę na tę sesję.
    requestChoosing = question?.requestCard()?.canAllowAgent == true
    questionChanged()
  }

  func requestMeasured(_ h: CGFloat) {
    let v = min(RightPeople.maxHeight, max(SurfaceTokens.rowHeight, h.rounded(.up)))
    guard abs(v - requestHeight) >= 0.5 else { return }
    requestHeight = v
    changed()
  }

  // MARK: karta pytania od osoby

  /// Otwiera kartę pytania `id` z fokusem. Pytanie stanie dopiero po świeżym `GET status` z przyjmowaniem włączonym
  /// (`MultiplayerPanel.openQuestion`); przy wyłączonym przyjmowaniu karta się zamyka i nic od osoby nie widać.
  func openQuestion(_ id: String, edit: Bool = false, make: () -> MultiplayerPanel) {
    let p = question ?? make()
    if question == nil {
      p.onChange = { [weak self] in self?.questionChanged() }
      question = p
    }
    if !questionOpen {
      p.opened(refresh: false)
      questionOpen = true
      // Odliczanie co sekundę, odczyt statusu i karty co 2 s (jak w Ustawieniach), tylko dopóki karta stoi.
      let t = Timer(timeInterval: 1, repeats: true) { [weak p] _ in p?.tick() }
      RunLoop.main.add(t, forMode: .common)
      questionTimer = t
      // Po odczycie karta sprawdza się sama (panel nie zgłasza zmiany, gdy przy wyłączonym Multiplayerze tylko
      // porzuca czekające pytanie).
      let q = Timer(timeInterval: 2, repeats: true) { [weak self, weak p] _ in p?.poll(); self?.questionChanged() }
      RunLoop.main.add(q, forMode: .common)
      questionPoll = q
    }
    questionFocused = true
    questionAsked = id
    // WP-MP6: „Edit” przy szkicu w rozmowie — karta staje od razu w edycji szkicu.
    p.editOnOpen = edit ? id : nil
    p.openQuestion(id)
    questionChanged()
  }

  func offMeasured(_ h: CGFloat) {
    let v = max(SurfaceTokens.rowHeight, h.rounded(.up))
    guard abs(v - offHeight) >= 0.5 else { return }
    offHeight = v
    changed()
  }

  /// Karta wiadomości do rysunku i wysokości okna: ten sam model w obu miejscach (kursor z fokusu karty, „Ask my agent”
  /// i jego zdanie dla otwartej wiadomości, §19).
  func messageScreen(width: CGFloat) -> RightMessageScreen? {
    guard let q = question else { return nil }
    let id = q.input.question?.id
    return q.messageScreen(width: width, measure: RightSurfaceMessageCard.measure, focused: questionKeyWindow, askAgent: true,
                           agentLine: id.flatMap { messageAgent.line(message: $0, now: Date().timeIntervalSince1970 * 1000) })
  }

  /// „Ask my agent” na karcie wiadomości (§19, tylko klik): słowa z pola i ta wiadomość idą do sesji dnia jako dane
  /// od tej osoby; pole czyści się dopiero, gdy sesja je przyjęła. Karta zostaje (bez odmowy, bez „Later”).
  func askMessageAgent() {
    guard questionOpen, let p = question, let t = p.messageAgentTarget else { return }
    messageAgent.ask(message: t.inboxId, text: t.text, peerId: t.peerId) { [weak p] in p?.clearMessageAnswer(t.inboxId) }
  }

  /// „Open” przy zdaniu po „Ask my agent”: samo otwarcie sesji dnia.
  func openMessageAgent() { messageAgent.open() }

  /// Zamyka kartę (pytanie zostaje w usłudze, czeka i odlicza). Odczyty stają razem z nią.
  func closeQuestion() {
    guard questionOpen else { return }
    questionOpen = false
    questionOff = false
    questionAsked = nil
    questionFocused = false
    questionKeyWindow = false
    requestChoosing = false
    requestWasOpen = false
    questionTimer?.invalidate(); questionTimer = nil
    questionPoll?.invalidate(); questionPoll = nil
    question?.closed()
    sync()
  }

  /// Okno karty zostało albo przestało być kluczowe (`becomeKey`/`resignKey`).
  func questionFocus(_ on: Bool) {
    guard questionOpen else { return }
    if questionKeyWindow != on { questionKeyWindow = on }
    if questionFocused != on { questionFocused = on }
  }

  /// Stan klawiatury okna odczytany przy układzie (karta otwarta przy oknie już kluczowym nie dostaje `becomeKey`).
  /// Rusza tylko kursor, nie `questionFocused`.
  func questionWindowKey(_ on: Bool) {
    guard questionOpen, questionKeyWindow != on else { return }
    questionKeyWindow = on
  }

  /// Pytanie, które karta pokazuje (powiadomienie o nim nie wychodzi).
  var shownQuestion: String? { questionOpen ? question?.openQuestionId : nil }

  /// Karta znika, gdy panel nie ma już pytania (`esc later`, wyłączone przyjmowanie, wyłączony Multiplayer).
  private func questionChanged() {
    guard questionOpen, let p = question else { return }
    let on = OwnDraftStore.multiplayerShown() && MultiplayerPane.isOn(p.input)
    // Multiplayer znów działa po karcie „off”: to samo pytanie wraca (czeka na świeży status jak po kliknięciu).
    if on, questionOff, let id = questionAsked, !p.questionCardStands { p.openQuestion(id) }
    switch RightQuestionOff.next(on: on, stands: p.questionCardStands) {
    case .close:
      closeQuestion()
      return
    case .off:
      if !questionOff { questionOff = true; requestChoosing = false }
      questionRevision &+= 1
      sync()
      return
    case .stand:
      questionOff = false
    }
    // Prośba przestała czekać (zgoda, odmowa, wygaśnięcie): sowa traci ją z licznika przy najbliższym odczycie skrzynki.
    let phase = p.requestCard()?.phase
    let open = phase == .pending || phase == .reason
    if requestWasOpen, !open { requestChoosing = false; MultiplayerWiring.shared.readInboxNow() }
    requestWasOpen = open
    questionRevision &+= 1
    sync()
  }

  private func controlChanged() {
    controlModel = control.model
    sync()
    WidgetController.shared.trailsChanged()
  }

  private func sync() {
    peopleModel = people.model
    surface = driver.surface
    live = liveDriver.live
    now = Date().timeIntervalSince1970 * 1000
    if questionOpen, !OwnDraftStore.multiplayerShown(), !questionOff { questionChanged(); return }
    let stands = surface.visible || live != nil || controlModel.open != nil
    if stands, timer == nil {
      timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
        self?.driver.tick()
        self?.liveDriver.tick()
      }
    } else if !stands, let t = timer {
      t.invalidate()
      timer = nil
    }
    bandSync()
    changed()
  }
}

/// Takt co sekundę, który stoi wtedy i tylko wtedy, gdy `isOn` (dodatek Multiplayer): `sync` przy starcie i przy
/// każdej zmianie dodatku. Pierwszy takt od razu po starcie; wyłączenie zatrzymuje go bez śladu.
final class RightBandClock {
  private let isOn: () -> Bool
  private let tick: () -> Void
  private var timer: Timer?

  init(isOn: @escaping () -> Bool, tick: @escaping () -> Void) {
    self.isOn = isOn
    self.tick = tick
  }

  var running: Bool { timer != nil }

  func sync() {
    if isOn() {
      guard timer == nil else { return }
      let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
      RunLoop.main.add(t, forMode: .common)
      timer = t
      tick()
    } else {
      timer?.invalidate()
      timer = nil
    }
  }

  deinit { timer?.invalidate() }
}

// MARK: - okno

/// Okno prawej powierzchni: nieaktywujące, kluczowe tylko po to, by strzałki, ↵ i esc trafiały do listy. Ten sam
/// poziom co postać Glauki (pod skorupą widgetu).
final class RightSurfacePanel: NSPanel {
  /// Zapas okna na cień powierzchni (przesunięcie 10 pt + rozmycie 28 pt).
  static let shadowRoom = SurfaceTokens.shadowBlur + SurfaceTokens.shadowY
  /// Klawisz z okna; true = obsłużony.
  var onKey: ((NSEvent) -> Bool)?
  var onKeyStatus: ((Bool) -> Void)?
  /// Kółko myszy albo gładzik: o ile wierszy przesunąć okno listy (`RightSurfaceRoute.wheel`).
  var onWheel: ((Int) -> Void)?
  /// Kółko idzie do widoku (People przewija się w SwiftUI), nie do modelu listy.
  var passWheel: () -> Bool = { false }
  /// Szkic po prawej (postać Glauki wyłączona): klawisz okna (`RightDraft.route`) i fokus szkicu.
  var draftKey: ((NSEvent) -> Bool)?
  var draftFocus: ((Bool) -> Void)?
  private var wheelCarry: CGFloat = 0

  init<Root: View>(root: Root) {
    super.init(contentRect: NSRect(x: 0, y: 0, width: SurfaceTokens.width, height: 100),
               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    hidesOnDeactivate = false
    isMovable = false
    becomesKeyOnlyIfNeeded = false
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    isReleasedWhenClosed = false
    animationBehavior = .none
    contentView = RightSurfaceHostingView(rootView: root)
    level = GlaukaPetPanel.level
    GlaukaShareGuard.shared.register(self, as: .owl)
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

  override func becomeKey() {
    super.becomeKey()
    onKeyStatus?(true)
  }

  override func resignKey() {
    super.resignKey()
    onKeyStatus?(false)
  }

  override func sendEvent(_ e: NSEvent) {
    if e.type == .keyDown, onKey?(e) == true { return }
    if e.type == .scrollWheel, !passWheel() {
      if e.phase == .began { wheelCarry = 0 }
      let w = RightSurfaceRoute.wheel(carry: wheelCarry, delta: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas)
      wheelCarry = w.carry
      if w.rows != 0 { onWheel?(w.rows) }
      return
    }
    super.sendEvent(e)
  }

  /// Okno wokół prostokąta czarnej powierzchni (układ ekranu) z zapasem na cień.
  func place(surface r: CGRect) {
    let m = Self.shadowRoom
    let f = r.insetBy(dx: -m, dy: -m)
    if frame != f { setFrame(f, display: true) }
  }

  /// Klawisze, fokus i kółko okna. Co dostaje klawiaturę, rozstrzyga to, co stoi po prawej (`content`): przy podglądzie
  /// trasa `OwnLive.route` i `OwnLiveDriver`, przy liście `RightSurfaceRoute` i `RightSurfaceDriver`. Jedno spięcie
  /// dla aplikacji i uprzęży (droga zdarzeń okna sprawdzana na prawdziwych `NSEvent`).
  func wire(content: @escaping () -> RightContent, list: RightSurfaceDriver, live: OwnLiveDriver, own: OwnDraftDriver,
            control: OwnControlDriver? = nil, question: RightQuestionRoute? = nil,
            people: RightPeopleKeyTarget? = nil) {
    let peopleShown = { [weak people] in people?.peopleOpen == true }
    // People i karta prośby (stoi w People) przewijają się w SwiftUI ponad sufitem wysokości.
    passWheel = { [weak self] in peopleShown() || content() == .question || (content() == .draft && self?.draftKey != nil) }
    // Jedna powierzchnia z fokusem: sterownik zgłasza klawiaturę listy szkicowi po lewej (`RightSurfaceLink`).
    onKeyStatus = { [weak self] on in
      if content() == .draft, let f = self?.draftFocus {
        // Szkic po prawej: klawiatura okna to fokus szkicu (lista jej wtedy nie ma).
        own.listFocus(false)
        f(on)
      } else if peopleShown() {
        own.listFocus(on)
      } else if content() == .question, let question {
        question.focus(on)
        own.listFocus(on)
      } else if content() == .control, let control {
        control.focus(on)
        own.listFocus(on)
      } else if content() == .live {
        live.focus(on)
        // Fokus jednej powierzchni naraz: szkic po lewej traci go razem z oknem podglądu.
        own.listFocus(on)
      } else {
        list.keyWindow(on)
      }
    }
    // Długa lista przewija się w środku: kółko przesuwa okno wierszy z modelu (tytuł, Maki i klawisze stoją).
    onWheel = { n in list.scroll(n) }
    let keyboard = RightSurfaceKeyboard(list: list.press, live: live.press, control: control?.press,
                                        question: question?.key, people: people,
                                        composing: { [weak self] in
                                          (self?.firstResponder as? NSTextView)?.hasMarkedText() == true
                                        }, editingMessage: { [weak self] in self?.firstResponder is PeopleTextView })
    onKey = { [weak self] e in keyboard.handle(e, content: content(), draft: self?.draftKey) }
  }
}

final class RightSurfaceHostingView<Root: View>: NSHostingView<Root> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct RightSurfaceHost: View {
  @ObservedObject var store: RightSurfaceStore
  @ObservedObject var place: RightSurfaceController.Place
  /// Szkic (tekst, maska) bez czekania na odczyt magazynu prawej powierzchni.
  @ObservedObject var own: OwnDraftStore = .shared
  /// Etap 3: Maki sieci dla nakładki „+ Invite” i karta linku z `modularos://`.
  @ObservedObject var nearby: MultiplayerNearbyBox = .shared
  @ObservedObject var invite: MultiplayerInviteBox = .people
  /// Etap 4: stan „Install /ask” dla stopki „/ask” kolumny osób.
  @ObservedObject var askCommand: AskCommandInstall = .shared
  var body: some View {
    Group {
      if store.content == .draft, let d = own.desk.draft {
        RightSurfaceDraftView(draft: d, width: place.width, actions: RightSurfaceController.shared.draftActions,
                              measured: { store.draftMeasured($0) })
      } else if store.peopleOpen {
        RightSurfacePeopleView(model: store.peopleModel, ask: store.askOpen ? store.askModel(width: place.width) : nil,
                               askPeer: store.askPeerId, askRevision: store.askRevision,
                               edge: store.setup != nil ? .none
                                 : store.peopleModel.edge(tailscale: !MultiplayerWiring.shared.tailscaleKnownMissing),
                               now: store.now, width: place.width, actions: RightSurfaceController.shared.peopleActions,
                               measured: { store.peopleMeasured($0) },
                               consent: { [consentRev = store.consentRev] e in _ = consentRev; return store.consent.view(e) },
                               steps: { [stepsRev = store.stepsRev] id in
                                 _ = stepsRev
                                 return store.steps.isOpen(id) ? store.steps.shown(id) : nil
                               },
                               banner: store.undo.model.banner(now: store.now), inviteSheet: store.inviteSheet(nearby),
                               connect: store.connectCard(invite), setup: store.setup, askPhase: askCommand.phase,
                               askCodex: askCommand.codex, askClaude: askCommand.claude, moreOpen: store.moreOpen,
                               close: place.standalone ? { store.closePeople() } : nil)
          .onAppear { AskCommandInstall.shared.refresh() }
      } else if store.content == .question, store.questionOff {
        RightSurfaceOffCard(width: place.width, open: RightSurfaceController.shared.offOpenSettings,
                            measured: { store.offMeasured($0) })
      } else if store.content == .question, let c = store.requestCard() {
        // Prośba do Twojego agenta stoi wewnątrz People: nagłówek z sową nad kartą, „In flight” pod nią.
        RightSurfacePeopleView(model: store.peopleModel, now: store.now, width: place.width,
                               measured: { store.requestMeasured($0) },
                               request: RightSurfacePeopleRequest(card: c, choosing: store.requestChoosing,
                                                                  actions: RightSurfaceController.shared.requestActions))
          .id(c.id)
      } else if store.content == .question, let m = store.messageScreen(width: place.width) {
        // Pytanie od osoby jako rozmowa (dymki, szkic agenta); klawiatura okna dalej przez `questionKey`.
        RightSurfaceMessageCard(screen: m, width: place.width, actions: RightSurfaceController.shared.messageActions)
      } else if store.content == .control, let sc = store.controlModel.screen(width: place.width, now: store.now) {
        RightSurfaceControlCard(screen: sc, width: place.width, focused: store.controlModel.focused,
                                actions: RightSurfaceController.shared.controlActions)
      } else if store.content == .live, let v = store.live {
        RightSurfaceLiveView(screen: v.screen(width: place.width, now: store.now), width: place.width, focused: v.focused,
                             actions: RightSurfaceController.shared.liveActions)
      } else if store.content == .draft {
        // Szkic zniknął między odczytami: nic (okno schowa się przy następnym położeniu).
        Color.clear.frame(width: place.width, height: SurfaceTokens.rowHeight)
      } else {
        RightSurfaceView(surface: store.surface, width: place.width, actions: RightSurfaceController.shared.actions)
      }
    }
    .padding(RightSurfacePanel.shadowRoom)
    .environment(\.colorScheme, .dark)
  }
}

// MARK: - sterownik okna

/// Położenie okna z ramki skorupy widgetu (`WidgetController.onSurfaceAnchor`) i wysokości listy. Okno powstaje
/// dopiero przy pierwszym pokazaniu.
final class RightSurfaceController {
  static let shared = RightSurfaceController()

  /// Szerokość powierzchni dla widoku (300…360 pt z miejsca na ekranie).
  final class Place: ObservableObject {
    @Published var width: CGFloat = SurfaceTokens.width
    @Published var standalone = false
  }

  let store = RightSurfaceStore.shared
  let place = Place()
  private var panel: RightSurfacePanel?
  private var anchor: RightSurfaceAnchor?
  private var screenObserver: NSObjectProtocol?
  /// Co stało po prawej przy ostatnim położeniu (przejście na szkic przy kluczowym oknie oddaje mu fokus).
  private var lastShown: RightShown?

  private init() {}

  /// Spięcie z widgetem; raz, przy starcie aplikacji.
  func install(widget: WidgetController) {
    screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                           object: nil, queue: .main) { [weak self] _ in
      if self?.anchor == nil { self?.layout() }
    }
    widget.onSurfaceAnchor = { [weak self] a in
      guard let self, self.anchor != a else { return }
      self.anchor = a
      self.layout()
    }
    // Mac docelowy: ślady z migawki agentów, wiersze pochodzenia z powrotem do listy w skorupie.
    widget.onAgents = { [weak self] a in
      self?.store.control.agents(a)
      self?.store.agentsChanged(a)
    }
    widget.trailOrigins = { [weak self] in self?.store.origins() ?? [:] }
    store.changed = { [weak self] in self?.layout() }
    store.install()
  }

  // MARK: People

  private var visibleScreen: CGRect? {
    let current = panel?.isVisible == true ? panel?.screen : nil
    return (current ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
  }

  /// Nie uruchamia widgetu i nie zmienia widoczności sowy. Przy braku miejsca zostaje dotychczasowa droga Ustawień.
  private func hasRoom(_ shown: RightShown) -> Bool {
    anchor != nil || RightSurfacePlacement.standaloneWindow(for: shown, height: { _ in .greatestFiniteMagnitude },
                                                            multiplayer: true, visibleFrame: visibleScreen) != nil
  }

  /// Klik w sowę: People z ostatnią rozmową od razu (czekająca prośba ma pierwszeństwo: jej rozmowa, w niej wpis
  /// prośby). Drugi klik zamyka People. Nic nie wysyła.
  func showPeople() {
    if store.peopleOpen { store.closePeople(); return }
    _ = presentPeople()
  }

  /// Otwarcie z menu jest idempotentne. Przy wskazanej osobie nie otwieramy po drodze ostatniego wątku
  /// (jego odpowiedzi pozostałyby oznaczone jako przeczytane).
  func presentPeople(fromMenu: Bool = false, pick: Bool = true) -> Bool {
    guard hasRoom(.people), OwnDraftStore.multiplayerOn() || store.setupWanted else { return false }
    if store.peopleOpen {
      layout(cause: .openPeople)
      return true
    }
    store.closeQuestion()
    if store.surface.opened { store.driver.close() }
    store.liveDriver.close()
    store.control.close()
    store.openPeople(fromMenu: fromMenu, pick: pick)
    return store.peopleOpen
  }

  /// Rozmowa z osobą `peerId` pod wcięciem (powiadomienie o prośbie, wiersz w menu ikony). false = prawa powierzchnia
  /// nie może stać (wołający otwiera Ustawienia).
  func showThread(_ peerId: String) -> Bool {
    guard !peerId.isEmpty, OwnDraftStore.multiplayerOn(), !store.incomingLink, presentPeople(pick: false) else { return false }
    store.openThread(peerId, make: RightSurfaceStore.makeAsk)
    return store.peopleModel.threadPeer == peerId
  }

  /// Link z `modularos://`: People z kartą „Connect with” (nic nie łączy bez kliknięcia). false = nie może stać.
  func showConnect(_ link: String) -> Bool {
    guard hasRoom(.people), !store.draftShown, OwnDraftStore.multiplayerOn() || store.setupWanted else { return false }
    let invite = MultiplayerInviteBox.people.invite
    // Kolejny link nie dziedziczy zgody ani spóźnionego wyniku poprzedniej karty.
    invite.forget()
    invite.open(link)
    if !store.peopleOpen {
      store.closeQuestion()
      if store.surface.opened { store.driver.close() }
      store.liveDriver.close()
      store.control.close()
    }
    store.openLink()
    return store.peopleOpen && store.connectCard(.people) != nil
  }

  var peopleActions: RightSurfacePeopleActions {
    let s = store
    let make = RightSurfaceStore.makeAsk
    return RightSurfacePeopleActions(
      person: { id in s.openThread(id, make: make) },
      editMessage: { id, text in s.editMessage(peerId: id, text: text) },
      ask: { s.askFlow?.ask() },
      askAgent: { s.askMyAgent() },
      openSuperagent: { s.askAgent.open() },
      copy: { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
      },
      shield: { s.people.toggleIdentity() },
      continueIn: { id in s.people.continueInSuperagent(id, session: s.superagentSession) },
      askSend: { id, confirm in s.people.askSend(id, confirm: confirm) },
      askDecline: { id in s.people.askDecline(id) },
      askInstall: { AskCommandInstall.shared.install() },
      askUndo: { AskCommandInstall.shared.uninstall() },
      more: { s.toggleMore() },
      invite: { s.inviteOpen ? s.closeInvite() : s.openInvite() },
      inviteNearby: { m in s.inviteNearby(m, make: make) },
      edge: { e in
        switch e {
        case .noTailscale: SettingsWindow.show(section: .multiplayer)
        case .unreachable: s.people.retry()
        case .none: break
        }
      },
      // Reconnect i prośba o aktualizację: te same trasy co Settings; własna aktualizacja: droga z menu modularOS.
      fix: { f in
        if case .update = f { StatusMenu.shared.checkUpdates(nil) } else { s.people.fix(f) }
      },
      earlier: { s.people.earlier() },
      reveal: { id in s.people.toggleReveal(id) },
      allow: { id, always in s.consent.allow(id, always: always) },
      decline: { id in s.consent.decline(id) },
      sendHeld: { id, draftID in s.consent.sendHeld(id, reviewed: draftID) },
      retryDraft: { id in s.consent.retryDraft(id) },
      edit: { id in MultiplayerWiring.shared.openQuestionCard(id, edit: true) },
      steps: { id in s.steps.toggle(id) },
      stop: { id in s.consent.stop(id) },
      scope: { id in s.consent.toggleScope(id) },
      // „Reply myself”, „Reply”: pełna karta tej prośby (własna odpowiedź) tą samą drogą co dotąd.
      card: { id in MultiplayerWiring.shared.openQuestionCard(id) },
      personMenu: { id in RightSurfaceController.showPersonMenu(id, store: s) },
      undo: { id in s.undo.undo(id) },
      setupGo: { g in s.setupGo(g, make: make) },
      setupDismiss: { s.setupDismiss() })
  }

  /// Menu „Options” osoby (zwykłe menu macOS pod kursorem): ustawienia agenta dla tej osoby, wyciszenie, „Remove” z „Undo”.
  static func showPersonMenu(_ peerId: String, store s: RightSurfaceStore) {
    guard let p = s.peopleModel.peers?.first(where: { $0.peerId == peerId }) else { return }
    let client = MultiplayerClient(transport: LocalMultiplayerTransport(port: { AppConfig.paths.port }))
    let done: (MultiplayerCallResult) -> Void = { _ in DispatchQueue.main.async { s.people.retry() } }
    let items = RightPeoplePersonMenu.items(p).map { it -> (String, (() -> Void)?) in
      guard let a = it.action else { return (it.title, nil) }
      switch a {
      case .turnOffAlways: return (it.title, { client.setAlwaysAllow(peerId: peerId, on: false, done) })
      case let .hold(on): return (it.title, { client.setHoldAnswers(peerId: peerId, on: on, done) })
      case .mute: return (it.title, { client.pause(peerId: peerId, done) })
      case .unmute: return (it.title, { client.resume(peerId: peerId, done) })
      case .remove: return (it.title, { s.remove(peerId) })
      }
    }
    let menu = RightPeoplePersonMenu.items(p)
    MPMoreMenu.show(lines: items, checked: Set(menu.filter(\.checked).map(\.title)),
                    help: Dictionary(menu.compactMap { i in i.help.map { (i.title, $0) } }, uniquingKeysWith: { a, _ in a }))
  }

  /// Lista Maca `peerId` (albo pierwszego); z fokusem okno bierze klawiaturę.
  func showList(peerId: String?, focus: Bool) {
    store.closePeople()
    store.closeQuestion()
    store.control.close()
    store.driver.show(peerId: peerId, focus: focus)
  }

  /// Karta sterowania zadania `taskId` (klik w znak sterującego Maca albo w wiersz `From <Mac>`), z fokusem. Nic nie
  /// wysyła; jedna rzecz po prawej naraz.
  func showControl(taskId: String) {
    store.closePeople()
    store.closeQuestion()
    if store.surface.opened { store.driver.close() }
    store.liveDriver.close()
    store.control.show(taskId)
  }

  /// Podgląd pracy dla linii z rozmowy (klik w linię `✓ mini › Deploy typed · 14:02`), z fokusem. Odpowiedź albo
  /// odmowa tej linii liczy się jako otwarta (zielona i czerwona przy znaku gasną).
  func showLive(line id: Int) {
    store.closePeople()
    store.closeQuestion()
    if store.surface.opened { store.driver.close() }
    store.control.close()
    if let l = OwnDraftStore.shared.driver.desk.lines.first(where: { $0.id == id }), l.final, let t = l.taskId {
      store.band.opened(t)
    }
    store.liveDriver.show(line: id, focus: true)
  }

  /// Klik w znak Twojego Maca w pasie (`MacSignCell.click`): podgląd promptu, który niesie znak stanu, albo lista tego
  /// Maca. Prompt wysłany inną drogą niż rozmowa po lewej nie ma podglądu: wtedy lista. Nic nie wysyła.
  func openSign(_ c: MacSignCell) {
    // Ten Mac steruje agentem tutaj: karta sterowania (śladu nie wolno zgubić; podgląd własnego promptu do niego
    // zostaje dostępny z linii w rozmowie po lewej).
    if let t = c.control {
      showControl(taskId: t)
      return
    }
    let desk = OwnDraftStore.shared.driver.desk
    let r = c.click(draftToThisMac: desk.draft?.addressee.peerId == c.peerId)
    if r.clears, let t = c.mark?.taskId { store.band.opened(t) }
    if r.opens != .list, let id = c.mark?.line, desk.lines.contains(where: { $0.id == id }) {
      showLive(line: id)
    } else {
      showList(peerId: c.peerId, focus: true)
    }
  }

  /// Karta pytania od osoby (klik w głowę osoby z `?` albo w powiadomienie), z fokusem. false = prawa powierzchnia nie
  /// może teraz stać (widget poza ekranem, Multiplayer wyłączony): pytanie otwiera wtedy okno Ustawień. Nic nie wysyła.
  @discardableResult
  func showQuestion(_ id: String, edit: Bool = false, make: () -> MultiplayerPanel) -> Bool {
    guard OwnDraftStore.multiplayerOn(), !store.incomingLink, hasRoom(.other(.question)) else { return false }
    store.closePeople()
    if store.surface.opened { store.driver.close() }
    store.liveDriver.close()
    store.control.close()
    store.openQuestion(id, edit: edit, make: make)
    return true
  }

  /// Karta pokazuje to pytanie (wtedy bez powiadomienia o nim).
  func isShowing(question id: String) -> Bool { store.shownQuestion == id && panel?.isVisible == true }

  /// People stoi z kartą zgody tej prośby o parę (wtedy bez powiadomienia o niej).
  func isShowing(pair peerId: String) -> Bool {
    store.peopleOpen && store.peopleModel.linkInvite?.peerId == peerId && panel?.isVisible == true
  }

  /// Klik w powiadomienie o prośbie o parę z własnego linku: People z kartą zgody (ta sama powierzchnia co klik
  /// w sowę; karta staje po odczycie par, który People robi od razu). Nie zamyka już otwartego People. false = prawa
  /// powierzchnia nie może teraz stać (widget poza ekranem, Multiplayer wyłączony). Nic nie łączy.
  @discardableResult
  func showPairCard() -> Bool {
    guard OwnDraftStore.multiplayerOn(), !store.incomingLink, presentPeople() else { return false }
    store.closeInvite()
    return true
  }

  var questionActions: RightSurfaceQuestionActions {
    let s = store
    return RightSurfaceQuestionActions(run: { k in
      guard let p = s.question else { return }
      // Klik robi to samo co klawisz obok, tylko przy stojącym pytaniu (`questionRun`); `esc` bez pytania zamyka kartę.
      if p.questionRun(k) == .close { s.closeQuestion() }
    })
  }

  /// Kliknięcia karty wiadomości: `messageRun` (to, co karta rysuje teraz); bez pytania karta się zamyka.
  var messageActions: RightSurfaceMessageActions {
    let s = store
    return .over({ [weak s] in s?.question }, close: { s.closeQuestion() },
                 askAgent: { [weak s] in s?.askMessageAgent() }, openAgent: { [weak s] in s?.openMessageAgent() })
  }

  /// Przyciski karty prośby: akcje ekranu zgody przez `requestRun` (tylko to, co stoi w jego linii klawiszy),
  /// wybór sesji przez `focus`, zamknięcie bez decyzji.
  var requestActions: RightSurfaceRequestActions {
    let s = store
    return RightSurfaceRequestActions.over(
      { [weak s] in s?.question },
      choose: { sid in s.requestChoose(sid) },
      toggleChoices: { s.requestToggleChoices() },
      close: { s.closeQuestion() },
      settings: { id in
        s.closeQuestion()
        MultiplayerWiring.shared.openInSettings(id)
      })
  }

  /// „Open Settings” na karcie „Multiplayer is off on this Mac.”: karta się zamyka, strona Multiplayera w Ustawieniach.
  func offOpenSettings() {
    store.closeQuestion()
    SettingsWindow.show(section: .multiplayer)
  }

  var liveActions: RightSurfaceLiveActions { RightSurfaceLiveActions.wired(store.liveDriver) }

  var controlActions: RightSurfaceControlActions {
    let d = store.control
    return RightSurfaceControlActions(
      stop: { d.press(.stop) },
      toggle: { d.press(d.model.switchOn == false ? .on : .off) },
      run: { k in if let key = OwnControl.click(k) { d.press(key) } })
  }

  var actions: RightSurfaceActions { .wired(store.driver) }

  /// Przyciski szkicu po prawej: ten sam sterownik co szkic po lewej (`RightDraft.press`); „Other agents” i klik w
  /// adresata otwierają listę tamtego Maca.
  var draftActions: RightSurfaceDraftActions {
    let own = OwnDraftStore.shared.driver
    return .over(own, agents: { [weak self] in self?.showList(peerId: own.desk.draft?.addressee.peerId, focus: true) })
  }

  /// Klawisz okna przy szkicu po prawej (`RightDraft.route`); składanie znaków metodą wprowadzania należy do pola.
  private func draftKey(_ e: NSEvent) -> Bool {
    RightSurfaceDraftKeys.handle(e, own: OwnDraftStore.shared.driver,
                                 composing: (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true)
  }

  /// Fokus szkicu po prawej: z klawiaturą okna szkic ma fokus i jest na ekranie (przerwa przed drugą zgodą liczy się
  /// od tej chwili); bez niej druga zgoda nic nie wysyła, a okno nie bierze klawiatury z powrotem samo.
  private func draftFocus(_ on: Bool) {
    let own = OwnDraftStore.shared.driver
    if on { own.screen(true) }
    own.focus(on)
    if !on { store.draftWantsKey = false }
  }

  /// Okno stoi tylko tam, gdzie wskaże `RightSurfacePlacement.window` (widoczna powierzchnia, włączony Multiplayer,
  /// widget na ekranie).
  enum LayoutCause {
    case refresh, spaceChange, openPeople

    func raise(visible: Bool, active: @autoclosure () -> Bool, covered: @autoclosure () -> Bool) -> Bool {
      !visible || self == .openPeople || (self == .spaceChange && (!active() || covered()))
    }

    func takeKeyboard(requested: Bool) -> Bool {
      self == .openPeople || (self == .refresh && requested)
    }
  }

  func restoreAfterSpaceChange() {
    guard panel != nil, lastShown == store.shown else { return }
    layout(cause: .spaceChange)
  }

  private func layout(cause: LayoutCause = .refresh) {
    let s = store.surface
    let height: ((CGFloat) -> CGFloat)?
    var size = RightSurfacePlacement.Size.standard
    switch store.shown {
    case .people:
      let h = store.peopleHeight
      height = { _ in h }
      size = .people
    case .other(.list): height = { s.height(width: $0) }
    case .other(.live):
      // Bez legendy klawiszy przyciski stoją w miejscu linii klawiszy (`plainHeight`).
      let hints = SurfaceUI.keyHints()
      height = store.live.map { v in { let sc = v.screen(width: $0, now: self.store.now); return hints ? sc.height : sc.plainHeight } }
    case .other(.draft):
      let h = store.draftHeight
      height = { _ in h }
    case .other(.control):
      let m = store.controlModel, now = store.now
      height = m.open == nil ? nil : { w in m.screen(width: w, now: now)?.height ?? SurfaceTokens.rowHeight }
    case .other(.question):
      // Okno stoi tylko wtedy, gdy karta ma co pokazać (pytanie albo `…` czekające na status, oba z `esc`) albo mówi,
      // że Multiplayer na tym Macu nie działa.
      let q = store.question, rh = store.requestHeight, oh = store.offHeight, st = store
      height = store.questionOff ? { _ in oh } : q?.questionCardStands == true
        ? (q?.input.agent != nil ? { _ in rh }
           : { w in st.messageScreen(width: w)?.height ?? SurfaceTokens.rowHeight })
        : nil
    case .other(.none): height = nil
    }
    guard let h = height,
          let w = RightSurfacePlacement.window(height: h, multiplayer: OwnDraftStore.multiplayerShown() || store.setup != nil,
                                               anchor: anchor, size: size)
            ?? RightSurfacePlacement.standaloneWindow(for: store.shown, height: h,
                                                      multiplayer: OwnDraftStore.multiplayerShown() || store.setup != nil,
                                                      visibleFrame: visibleScreen) else {
      if let p = panel, p.isVisible { p.orderOut(nil) }
      lastShown = nil
      return
    }
    if place.width != w.width { place.width = w.width }
    if place.standalone != (anchor == nil) { place.standalone = anchor == nil }
    let p = panel ?? makePanel()
    p.place(surface: w.rect)
    if cause.raise(visible: p.isVisible, active: p.isOnActiveSpace, covered: !p.occlusionState.contains(.visible)) {
      p.stageFrontRegardless()
    }
    // Przejście na szkic przy kluczowym oknie (lista → szkic po wyborze adresata): zdarzenia kluczowości nie będzie,
    // więc fokus dostaje szkic teraz.
    let shownNow = store.shown
    if shownNow == .other(.draft), lastShown != shownNow, p.isKeyWindow { p.onKeyStatus?(true) }
    let wantsKey: Bool
    switch store.shown {
    case .other(.draft): wantsKey = store.draftWantsKey
    // Esc działa także na pustej liście. Odczyt w tle nie może zabrać klawiatury aplikacji, do której wrócono.
    case .people: wantsKey = lastShown != shownNow
    case .other(.list): wantsKey = s.focused
    case .other(.control): wantsKey = store.controlModel.focused
    case .other(.question): wantsKey = store.questionFocused
    default: wantsKey = store.live?.focused == true
    }
    lastShown = shownNow
    if cause.takeKeyboard(requested: wantsKey), !p.isKeyWindow { p.makeKey() }
    // Kursor karty wiadomości idzie za prawdziwą klawiaturą okna: znacznik fokusu ustawiony przy otwarciu karty nie
    // może obiecywać kursora, gdy okno nie zostało kluczowe (i odwrotnie, §19).
    if store.shown == .other(.question) { store.questionWindowKey(p.isKeyWindow) }
  }

  private func makePanel() -> RightSurfacePanel {
    let p = RightSurfacePanel(root: RightSurfaceHost(store: store, place: place))
    p.wire(content: { [weak self] in self?.store.content ?? .none }, list: store.driver, live: store.liveDriver,
           own: OwnDraftStore.shared.driver, control: store.control, question: RightQuestionRoute.wired(store),
           people: store)
    p.draftKey = { [weak self] e in self?.draftKey(e) ?? false }
    p.draftFocus = { [weak self] on in self?.draftFocus(on) }
    panel = p
    return p
  }
}

/// Klawiatura i fokus karty pytania dla okna: zdarzenie przez `MultiplayerPanel.questionKey` (do trasy ekranu pytania
/// tylko przy stojącym pytaniu, nigdy do klawiszy sekcji; schowek przy `⌘V`), `esc` bez pytania zamyka kartę, fokus do
/// magazynu. Osobno od magazynu, żeby uprząż spinała okno z panelem na atrapie usługi tą samą drogą (`over`).
struct RightQuestionRoute {
  var key: (MPKeyEvent) -> Bool
  var focus: (Bool) -> Void

  static func over(_ panel: @escaping () -> MultiplayerPanel?, close: @escaping () -> Void,
                   focus: @escaping (Bool) -> Void, choosing: @escaping () -> Bool = { false },
                   pasteboard: @escaping () -> String?) -> RightQuestionRoute {
    RightQuestionRoute(
      key: { e in
        guard let p = panel() else { return false }
        switch p.questionKey(e, choosing: choosing(), pasteboard: pasteboard) {
        case .taken: return true
        case .ignored: return false
        case .close: close(); return true
        }
      },
      focus: focus)
  }

  static func wired(_ s: RightSurfaceStore) -> RightQuestionRoute {
    over({ [weak s] in s?.question }, close: { [weak s] in s?.closeQuestion() }, focus: { [weak s] on in s?.questionFocus(on) },
         choosing: { [weak s] in s?.requestChoosing == true },
         pasteboard: { NSPasteboard.general.string(forType: .string) })
  }
}

// MARK: - widok

/// Karta „Multiplayer is off on this Mac.” z „Open Settings” (`RightQuestionOff`): ta sama czarna powierzchnia co inne
/// karty pod wcięciem. Przycisk nie bierze fokusu klawiatury (Enter ani spacja go nie naciskają); `esc` zamyka kartę.
struct RightSurfaceOffCard: View {
  var width: CGFloat = SurfaceTokens.width
  var open: () -> Void = {}
  var measured: (CGFloat) -> Void = { _ in }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(verbatim: RightQuestionOff.sentence).font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.tx)
        .fixedSize(horizontal: false, vertical: true)
      Button(RightQuestionOff.button) { open() }
        .moButton(.secondary, size: .small)
        .fullOutline()
        .focusable(false)
    }
    .padding(12)
    .frame(width: width, alignment: .topLeading)
    .background(GeometryReader { g in Color.clear.preference(key: RightOffHeightKey.self, value: g.size.height) })
    .onPreferenceChange(RightOffHeightKey.self) { measured($0) }
    .background(SurfaceUI.shape().fill(SurfaceUI.fill)
      .shadow(color: .black.opacity(SurfaceTokens.shadowAlpha), radius: SurfaceTokens.shadowBlur / 2, y: SurfaceTokens.shadowY))
    .accessibilityElement(children: .contain)
    .accessibilityLabel(RightQuestionOff.sentence)
  }
}

private struct RightOffHeightKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension RightSurfaceLiveActions {
  /// Klik w ikonę hamulca i w pozycje linii klawiszy idzie do sterownika podglądu tą samą drogą co klawisze okna.
  static func wired(_ d: OwnLiveDriver) -> RightSurfaceLiveActions {
    RightSurfaceLiveActions(stop: { d.press(.stop) },
                            run: { k in if let key = OwnLive.click(k) { d.press(key) } },
                            hover: { d.hover($0) },
                            press: { d.press($0) })
  }
}

struct RightSurfaceActions {
  /// Klik w wiersz agenta: jeden gest wybiera adresata (`RightSurfaceDriver.choose`).
  var choose: (String) -> Void = { _ in }
  /// Klik w wiersz innego Maca: rozwija go.
  var expand: (Int) -> Void = { _ in }
  /// Klik w pozycję linii klawiszy.
  var run: (GlaukaSurface.Key) -> Void = { _ in }
  /// Klik w „Ask for context” przy agencie: szkic z gotowym zdaniem, bez wysyłki.
  var ask: (String) -> Void = { _ in }
  /// „Hide from the notch” w wierszu tytułu: ukrywa ten Mac przy wcięciu (`peerId`) i zamyka listę.
  var hide: (String) -> Void = { _ in }
}

extension RightSurfaceActions {
  /// Kliki listy idą do sterownika listy; „Hide from the notch” zapisuje ukrycie tego Maca (znak schodzi z pasa,
  /// przywraca podmenu „Visible in the notch” w menu ikony modularOS) i zamyka listę.
  static func wired(_ d: RightSurfaceDriver, visibility: NotchVisibilityStore = .shared) -> RightSurfaceActions {
    RightSurfaceActions(
      choose: { sid in d.choose(sid) },
      expand: { i in d.expandMac(i) },
      run: { k in if let key = RightSurfaceRoute.click(k) { d.press(key) } },
      ask: { sid in d.askContext(sid) },
      hide: { peerId in
        visibility.setMac(peerId, hidden: true)
        d.close()
      })
  }
}

/// Lista agentów wybranego Maca: wiersz tytułu z wartością po prawej, wiersze agentów 22 pt, zdania stanu, pozostałe
/// Maki i (tylko przy fokusie) jedna linia klawiszy. Czarna powierzchnia bez obrysu; jedyne wypełnienie w środku to
/// podświetlony wiersz.
struct RightSurfaceView: View {
  let surface: RightSurface
  var width: CGFloat = SurfaceTokens.width
  var actions = RightSurfaceActions()
  @State private var hover: String?

  var body: some View {
    let rows = surface.rows(width: width)
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(rows.main.enumerated()), id: \.offset) { _, r in row(r) }
      if !rows.others.isEmpty {
        Color.clear.frame(height: SurfaceTokens.partGap)
        ForEach(Array(rows.others.enumerated()), id: \.offset) { _, r in row(r) }
      }
      if let k = surface.keys {
        SurfaceKeyLine(line: SurfaceYield.keyLine(k, width: width), focused: true, singleGap: true, run: actions.run)
          .padding(.top, SurfaceTokens.keyLineTop)
      }
    }
    .padding(EdgeInsets(top: SurfaceTokens.titleTop, leading: SurfaceTokens.padSide, bottom: SurfaceTokens.padBottom,
                        trailing: SurfaceTokens.padSide))
    .frame(width: width, height: surface.height(width: width), alignment: .topLeading)
    .background(SurfaceUI.shape().fill(SurfaceUI.fill)
      .shadow(color: .black.opacity(SurfaceTokens.shadowAlpha), radius: SurfaceTokens.shadowBlur / 2,
              y: SurfaceTokens.shadowY))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Agents on \(surface.current?.name ?? "your Mac")")
  }

  @ViewBuilder private func row(_ r: RightRow) -> some View {
    switch r {
    case let .title(name, value):
      VStack(spacing: 0) {
        // Bez odstępów poza 8 pt przed wartością i przyciskiem: rachunek cięcia w `RightSurface.title` liczy dokładnie
        // tyle (`titleHideRoom`). Przy wąskiej powierzchni ustępuje nazwa, przycisk zostaje cały.
        SurfaceTitleRow(spacing: 0) {
          SurfaceName(text: name)
        } trailing: {
          if !value.isEmpty {
            Text(verbatim: value).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value).lineLimit(1).fixedSize()
              .padding(.trailing, SurfaceTokens.dotToName)
          }
          if let id = surface.current?.peerId {
            // Cichy przycisk ze słowami (zwykły klik), jak w nagłówku People: ta sama zmiana co prawy klik na znaku.
            Button(NotchVisibilityCopy.hide) { actions.hide(id) }
              .moButton(.quiet, size: .small)
              .focusable(false)
              .fixedSize()
              .layoutPriority(1)
              .help("Hide this Mac from the notch. Show it again under Visible in the notch in the modularOS menu.")
          }
        }
        Color.clear.frame(height: SurfaceTokens.titleGap)
      }
    case let .agent(a):
      agent(a)
    case let .note(text, strong):
      Text(verbatim: text).font(SurfaceUI.body()).foregroundStyle(strong ? SurfaceUI.text : SurfaceUI.value)
        .lineLimit(1).padding(.leading, SurfaceTokens.signColumn)
        .frame(height: SurfaceTokens.bodyLeading, alignment: .leading)
    case let .mac(index, label, name, value):
      Button { actions.expand(index) } label: {
        HStack(spacing: SurfaceTokens.dotToName) {
          RightSurfaceMacSign(label: label, kind: MachineKind.guess(name))
          Text(verbatim: name).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.text).lineLimit(1)
          Spacer(minLength: SurfaceTokens.dotToName)
          Text(verbatim: value).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value).lineLimit(1).fixedSize()
        }
        .frame(height: SurfaceTokens.rowHeight)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("\(name): \(value)")
    }
  }

  private func agent(_ a: RightAgentRow) -> some View {
    let lit = a.usable && (a.cursor || hover == a.sid)
    let tone = a.usable ? SurfaceUI.text : SurfaceUI.muted
    return HStack(spacing: 0) {
      Button { actions.choose(a.sid) } label: {
        HStack(spacing: 0) {
          SurfaceDot(color: SurfaceUI.dot(a.dot)).opacity(a.usable ? 1 : SurfaceTokens.unusableDotAlpha)
            .overlay {
              if a.ring {
                Circle().stroke(SurfaceUI.ring, lineWidth: SurfaceTokens.ringWidth)
                  .frame(width: SurfaceTokens.dot + 2 * (SurfaceTokens.ringGap + SurfaceTokens.ringWidth),
                         height: SurfaceTokens.dot + 2 * (SurfaceTokens.ringGap + SurfaceTokens.ringWidth))
              }
            }
            .padding(.trailing, SurfaceTokens.dotToName)
          Text(verbatim: a.name).font(SurfaceUI.body(a.usable ? .semibold : .regular)).foregroundStyle(tone).lineLimit(1)
          if let p = a.project {
            Text(verbatim: " " + p).font(SurfaceUI.body()).foregroundStyle(a.usable ? SurfaceUI.value : SurfaceUI.muted)
              .lineLimit(1)
          }
          Spacer(minLength: SurfaceTokens.dotToName)
          if !a.askable {
            Text(verbatim: a.word).font(SurfaceUI.body()).foregroundStyle(a.usable ? SurfaceUI.value : SurfaceUI.muted)
              .lineLimit(1).fixedSize()
          }
        }
        .frame(height: SurfaceTokens.rowHeight)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!a.usable)
      .accessibilityLabel("\(a.name)\(a.project.map { " " + $0 } ?? ""): \(a.word)")
      if a.askable {
        // „Ask for context” w miejscu słowa stanu (stan mówi kropka): otwiera szkic z gotowym zdaniem, niczego nie
        // wysyła. Osobny przycisk obok wiersza, nie w nim.
        Button { actions.ask(a.sid) } label: {
          Text(verbatim: OwnContextPrompt.button).font(SurfaceUI.body(.semibold)).foregroundStyle(SurfaceUI.text)
            .lineLimit(1).fixedSize().frame(height: SurfaceTokens.rowHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Ask \(a.name) to sum up its session for you")
        .accessibilityLabel("\(OwnContextPrompt.button) from \(a.name)")
      }
    }
    .frame(height: SurfaceTokens.rowHeight)
    .background(
      RoundedRectangle(cornerRadius: SurfaceTokens.highlightRadius, style: .continuous)
        .fill(lit ? SurfaceUI.highlight : .clear)
        .padding(.horizontal, -SurfaceTokens.highlightOutset))
    .onHover { h in hover = h ? a.sid : (hover == a.sid ? nil : hover) }
  }
}

/// Znak Maca z pasa w skali listy (`macSignListScale`) w komórce 22 × 18 pt (`MachineSign`).
struct RightSurfaceMacSign: View {
  let label: String
  var kind: MachineKind = .mini

  var body: some View {
    MachineSign(kind: kind, label: label, scale: SurfaceTokens.macSignListScale)
      .frame(width: SurfaceTokens.rowHeight, height: SurfaceTokens.macCell.height * SurfaceTokens.macSignListScale)
  }
}

/// Poster bez sieci dla testów (`TestRun.isActive`): każde wywołanie trasy sesji kończy się „brak odpowiedzi”.
struct RightSurfaceNoPoster: DaemonPoster {
  func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
    completion(.failed(timeout: false))
  }
  func postJSONCancellable(path: String, body: Data, timeoutMs: Int,
                           completion: @escaping @Sendable (LocalHTTPResult) -> Void) -> DaemonRequestCancel {
    completion(.failed(timeout: false))
    return .none
  }
}
