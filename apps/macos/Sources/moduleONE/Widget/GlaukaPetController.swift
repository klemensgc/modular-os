// Glauka-pet — sterownik (R3 W2, G1; kontrakt R3 §11): jedyny pisarz stanu peta. Dane wyłącznie z mostka W1 → W2
// (`WidgetR3Bridge.onSnapshotData`, surowe bajty `GET /api/agents?monitor=1`) — zero własnego odpytywania demona poza
// jednorazowym pobraniem arkusza (`/api/pets`, `/assets/pet/glauka/sheet`), możliwościami usługi i trasami po kliknięciu.
// WP-SUPERAGENT-CC §16 (2.10.0, „jeden mózg”): rozmowa z sową, mikrofon widżetu, tryb celu, Look i pytanie do doradcy
// idą wyłącznie do sesji dnia Superagenta (`SuperagentClient.openSession`, `POST /api/superagent/session`). Autopilotu
// R3 (auto, odliczanie, cel), szkiców Glauki do agentów, pętli „patrzy i słucha”, skrótu Look, bębna perspektyw
// i karty opinii doradcy już nie ma.
// Autopilot etap 1 (F2-APP, projekt §3): sowa PŁYWA po pulpicie niezależnie od widgetu (`widgetLive` mówi już tylko,
// gdzie jest skorupa do ominięcia i cel upuszczenia), przeciąganie z pamięcią miejsca per układ ekranów
// (`GlaukaFloatPlacement`, `GlaukaFloatMemory`), najechanie = pigułka, prawy klik = menu, chowanie do pasa (Hide,
// upuszczenie na wcięcie, menu, „Hide Glauka” w pasku stanu) z głową i bursztynową kropką w pasie (mostek:
// `glaukaHidden`, `glaukaPending`, `showGlauka`), powrót 0,35 s na ostatnie miejsce.
// Log tylko klasami (K0-32): nigdy tekst rozmowy, promptu ani nazwy agenta. Wątek główny.
import AppKit
import Combine
import CoreAudio
import MOCore
import SwiftUI

final class GlaukaPetController: @unchecked Sendable {   // wyłącznie wątek główny
  static let shared = GlaukaPetController()

  let store = GlaukaPetStore()
  var port: () -> Int = { AppConfig.paths.port }

  private(set) var model = GlaukaPetModel()
  private var panel: GlaukaPetPanel?
  private var snapshot: GlaukaPetSnapshot?
  lazy var client = SuperagentClient(poster: Self.defaultPoster(test: TestRun.isActive, port: port()))
  /// Domyślny transport klienta sowy: w przebiegu testów odmowa bez sieci (nic nie idzie na prawdziwy port usługi,
  /// także gdy test steruje `shared` bez podmiany `client`); poza testami `LocalDaemonPoster` na porcie usługi.
  static func defaultPoster(test: Bool, port: Int) -> DaemonPoster {
    test ? RefusingPoster() : LocalDaemonPoster(port: port)
  }
  struct RefusingPoster: DaemonPoster {
    func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
      completion(.failed(timeout: false))
    }
  }
  /// Pytanie do Glauki w drodze (zrywa je „esc stop”, Esc, × i „New chat”).
  private var planCancel = DaemonRequestCancel.none
  private var deadline: Timer?
  private var hideWork: DispatchWorkItem?
  private var monitors: [Any] = []
  private var subs = Set<AnyCancellable>()
  private var installed = false
  /// Widget W1 stoi na ekranie (ostatnia ramka skorupy z `onShellFrame` nie była nil).
  private var widgetLive = false
  /// F2-APP: ostatnia ramka od W1 (punkty ekranu, skorupa z zasięgiem rozwinięcia) — dom, strefa omijania i cel
  /// upuszczenia (`GlaukaWidgetZone`).
  private var shellFrame: CGRect?
  /// `layout()` znalazł ekran i ustawił panel przy sowie.
  private var placed = false
  /// Pamięć miejsca (per układ ekranów) i schowania — przeżywa restart.
  private var memory = GlaukaFloatMemory.load()
  /// Lewy dolny róg sowy (punkty ekranu); nil = jeszcze nie policzony.
  private var origin: CGPoint?
  /// Przeciąganie: kursor i sowa na starcie.
  private var dragStart: (mouse: CGPoint, origin: CGPoint)?
  /// Sowa w trakcie przeciągania nad wcięciem (pas podświetla cel: głowa w pasie).
  private var dropHover = false
  /// Lot do pasa / z pasa w toku (panel animuje ramkę).
  private var flying = false
  private var enabled = true
  private var sheetState = 0   // 0 = nie pobrano, 1 = w toku, 2 = gotowe/porażka (raz na uruchomienie)
  /// Treść (sowa + dymek + kapsuła) w układzie panelu, y w dół.
  private var contentFrame = CGRect.zero
  /// Takt odliczania zgody i życia dymku (250 ms, tylko gdy rozmowa otwarta).
  private var convTicker: Timer?
  private var lastHoverAt: Double = 0
  /// Ogon głośnika przed FOLLOW (400 ms po końcu mowy).
  private var followWork: DispatchWorkItem?
  /// Nagranie kapsuły i wątek, w którym naprawdę wystartowało; tekst spoza tego nagrania albo po „New chat” odpada.
  private var voiceTake = GlaukaVoiceTake()

  /// Skróty pokaż/schowaj i Write, Look z kliknięcia, możliwości usługi i lista doradców.
  let loop = GlaukaLoopState()

  private init() {}

  // MARK: wpięcie

  /// Wpięcie (DesktopWiring). Idempotentne.
  func install() {
    guard !installed else { return }
    installed = true
    let bridge = WidgetR3Bridge.shared
    bridge.onSnapshotData = { [weak self] data in
      let runs = MPRunLine.decode(snapshot: data)
      let apply = { if bridge.mpRuns != runs { bridge.mpRuns = runs } }
      if Thread.isMainThread { apply(); self?.ingest(data) } else { DispatchQueue.main.async { apply(); self?.ingest(data) } }
    }
    bridge.$leftWing
      .removeDuplicates()
      .sink { [weak self] w in DispatchQueue.main.async { self?.leftWingChanged(w) } }
      .store(in: &subs)
    let voice = WidgetVoice.shared
    wireCapsuleVoice(voice)
    voice.$mic
      .sink { [weak self] m in
        DispatchQueue.main.async {
          guard let self else { return }
          // WIDGET-R4: W1 trzyma skorupę i linię „Listening…”, dopóki rozmowa nagrywa (start albo nagranie).
          let rec = WidgetVoice.shared.capsuleTarget && m.state.stopsOnClick && self.store.conversation.isOpen
            && self.store.conversation.phase != .follow
          let heard: String? = rec ? (m.partial ?? "") : nil
          if bridge.glaukaListening != heard { bridge.glaukaListening = heard }
          if !rec, self.widgetRecording, m.state != .idle || !self.store.conversation.isOpen
            || self.store.conversation.phase != .recording {
            // Koniec nagrania z garbu (stop, błąd, anulowanie): sowa wraca na zwykłych zasadach.
            self.widgetRecording = false
            self.apply()
          }
          guard WidgetVoice.shared.capsuleTarget else { return }
          self.store.levels = m.levels
          if self.store.heard != m.partial { self.store.heard = m.partial }
        }
      }
      .store(in: &subs)
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                           queue: .main) { [weak self] _ in self?.apply() }
    bridge.talk = { [weak self] in self?.talk() }
    bridge.talkVoice = { [weak self] in self?.talkVoice() }
    bridge.showGlauka = { [weak self] in self?.show() }
    bridge.hideGlauka = { [weak self] in self?.hide() }
    let status = GlaukaStatusToggle.shared
    status.available = { WidgetSettingsStore.app.value.glaukaCharacter }
    status.isHidden = { [weak self] in self?.model.userHidden ?? false }
    status.toggle = { [weak self] in
      guard let self else { return }
      if self.model.userHidden { self.show() } else { self.hide() }
    }
    model.setHidden(memory.hidden, now: nowMs())
    bridge.glaukaHidden = memory.hidden
    installMonitors()
    // Ustawienie „Glauka” (lokalne): wyłączenie chowa postać i zamyka rozmowę od razu.
    enabled = WidgetSettingsStore.app.value.glaukaCharacter
    _ = WidgetSettingsStore.app.observe { [weak self] st in
      DispatchQueue.main.async {
        guard let self, self.enabled != st.glaukaCharacter else { return }
        self.enabled = st.glaukaCharacter
        if !st.glaukaCharacter { self.closeConversation() }
        self.apply()
      }
    }
    installLoop()
    apply()
    log("widget.pet gotowy hidden=\(memory.hidden ? 1 : 0)")
  }

  /// Wyniki nagrania kapsuły z `WidgetVoice` do rozmowy: tekst (tylko z nagrania, które wystartowało w bieżącym
  /// wątku), porażka, koniec po ciszy, „nie słyszę” i koniec mowy Glauki.
  func wireCapsuleVoice(_ voice: WidgetVoice) {
    voice.onCapsuleText = { [weak self] text, rid in
      guard let self else { return }
      guard self.voiceTake.accept(rid: rid, conversationId: self.store.conversation.conversationId) else {
        log("widget.voice text dropped (other recording or chat)")
        return
      }
      let now = self.nowMs()   // zgoda słowem liczy okno 2 min od odpowiedzi (§6.4)
      self.perform(self.mutateConversation { $0.voiceText(text, now: now) })
    }
    voice.onCapsuleFailed = { [weak self] s in
      self?.mutateConversation { $0.voiceFailed(s); return [] }
      self?.syncConversationMood()
    }
    voice.onCapsuleEndpoint = { [weak self] d in self?.endpoint(d) }
    voice.onCapsuleNotHearing = { [weak self] in
      // 3 s bez mowy od startu: zdanie z nazwą mikrofonu, nagranie trwa (projekt §4 w. 5).
      DispatchQueue.main.async {
        log("widget.voice not-hearing")
        let device = GlaukaPetController.inputDeviceName()
        self?.mutateConversation { $0.notHearing(device: device); return [] }
      }
    }
    voice.onGlaukaSpeechEnd = { [weak self] natural in self?.speechEnded(natural: natural) }
  }

  /// Skorupa widgetu z W1 (`WidgetController.onShellFrame`, wpięte w DesktopWiring): ramka = widget stoi na ekranie
  /// z wcięciem, nil = schowany (brak ekranu z wcięciem, `stop()`). O tym, czy pet żyje, decyduje W1 — nie przyjście
  /// migawki: odpytywanie demona trwa też przy schowanym widgecie (zatrzymuje je dopiero `stop()`), więc migawka
  /// sama w sobie nie znaczy, że jest przy czym usiąść.
  func widgetShell(_ shell: CGRect?) {
    guard let shell else { widgetHidden(); return }
    let was = widgetLive
    widgetLive = true
    guard shellFrame != shell || !was else { return }
    shellFrame = shell
    if !was { log("widget.pet live") }
    apply()
  }

  /// Widget schowany albo wyłączony. F2-APP: sowa pływa dalej (nie zależy od widgetu); znika tylko skorupa do
  /// ominięcia i cel upuszczenia. Schowana sowa nie ma wtedy głowy w pasie — wraca przez „Show Glauka” w pasku stanu.
  func widgetHidden() {
    guard widgetLive || shellFrame != nil else { return }
    widgetLive = false
    shellFrame = nil
    dropHover = false
    apply()
  }

  // MARK: migawka

  func ingest(_ data: Data) {
    guard let s = GlaukaPetSnapshot.decode(data) else { return }
    let now = nowMs()
    snapshot = s
    // Autopilot etap 1 (projekt §4 w. 9): postać żyje według lokalnego ustawienia „Glauka”, nie według komentarzy
    // po zdarzeniach (`s.glauka` z usługi to tylko komentarze).
    enabled = WidgetSettingsStore.app.value.glaukaCharacter
    let events = model.observe(s, now: now, hour: Calendar.current.component(.hour, from: Date()))
    for e in events { log("widget.pet \(GlaukaPetController.eventClass(e))") }
    if sheetState == 0 { loadSheet() }
    loopSnapshot()
    if store.conversation.superagentSentAt != nil {
      let v = SuperagentSessionClient.view(agentsJSON: data)
      perform(mutateConversation { $0.superagentReply(v, now: now) })
    }
    apply()
  }

  static func eventClass(_ e: GlaukaPetEvent) -> String {
    switch e {
    case let .workflowEnd(failed): return "wfend \(failed ? "failed" : "ok")"
    case .waiting: return "waiting"
    case .failure: return "failure"
    }
  }

  /// „Talk to Glauka” (menu prawego kliku pasa, MINIMAL-A §8.2): sowa się wysuwa i od razu otwiera kapsułę (faza
  /// wyboru ołówek | fala). Glauka wyłączona albo widget schowany → nic.
  func talk() {
    guard enabled else { return }
    log("widget.pet talk")
    // Rozmowa wywołana wprost wygrywa z kartą agenta, także gdy rozmowa jest już otwarta pod kartą.
    AgentCardStore.shared.close()
    if model.userHidden { show() }
    if blockedByMissingClaude() { return }
    if !store.conversation.isOpen {
      let now = nowMs()
      let fx = mutateConversation { $0.tapOwl(now: now) }
      setConversation(true)
      perform(fx)
    }
    apply()
  }

  /// WIDGET-R4: przycisk Glauki w widgecie — ta sama rozmowa co „Talk to Glauka”, od razu w trybie głosu: zamknięta
  /// rozmowa otwiera się i zaczyna nagranie (fala), nagrywająca kończy i wysyła (dalej zwykła ścieżka: rozpoznanie,
  /// plan, odpowiedź w kapsule sowy). Brak mikrofonu albo zgody → istniejąca notka w kapsule (`voiceFailed`).
  func talkVoice() {
    guard enabled else { return }
    log("widget.pet talk-voice")
    AgentCardStore.shared.close()
    if model.userHidden { show() }
    if blockedByMissingClaude() { return }
    if store.conversation.phase != .recording { widgetRecording = true }
    if !store.conversation.isOpen {
      let now = nowMs()
      let fx = mutateConversation { $0.tapOwl(now: now) }
      setConversation(true)
      perform(fx)
    }
    switch store.conversation.phase {
    case .choose, .typing, .reply, .recording, .follow:
      // Klik-stop (§9 P0): drugi klik w garb kończy TO nagranie i wysyła; klik w trakcie FOLLOW = zwykłe nagranie.
      if store.conversation.phase == .follow { WidgetVoice.shared.promoteCapsuleEndpoint(); widgetRecording = false }
      log("widget.pet hump \(store.conversation.phase == .recording ? "stop" : "start")")
      perform(mutateConversation { $0.wave() })
    default:
      break
    }
    syncConversationMood()
    apply()
  }

  /// Skorupa widgetu rozwinięta z listą (F2-APP: pływającej sowy nie chowa; ramkę skorupy omija `layout()`).
  func shellExpanded(_ on: Bool) {
    guard model.shellExpanded != on else { return }
    model.setShellExpanded(on, now: nowMs())
    apply()
  }

  private func setConversation(_ open: Bool) {
    model.setConversation(open, now: nowMs())
    let bridge = WidgetR3Bridge.shared
    if bridge.conversationOpen != open { bridge.conversationOpen = open }
  }

  // MARK: rozmowa

  /// Wynik trasy sesji dla wiadomości z kapsuły. Odpowiedź przerwanego pytania (inny numer) pomijana.
  private func superagentArrived(_ r: Result<SuperagentSessionReply, SuperagentSessionFailure>, ticket: Int) {
    guard store.conversation.ticket == ticket else { return }
    let now = nowMs()
    switch r {
    case let .success(reply):
      log("widget.pet superagent \(reply.result.rawValue)")
      perform(mutateConversation { $0.superagentSent(reply, now: now) })
    case let .failure(f):
      log("widget.pet superagent refused")
      perform(mutateConversation { $0.superagentFailed(SuperagentSessionClient.sentence(f)) })
    }
    syncConversationMood()
  }

  private var actions: GlaukaPetActions {
    GlaukaPetActions(
      tapFigure: { [weak self] in self?.typeToGlauka() },
      pencil: { [weak self] in self?.perform(self?.mutateConversation { $0.pencil() } ?? []) },
      wave: { [weak self] in
        guard let self else { return }
        if self.store.conversation.phase == .follow { WidgetVoice.shared.promoteCapsuleEndpoint() }
        self.perform(self.mutateConversation { $0.wave() })
      },
      submit: { [weak self] in
        guard let self else { return }
        let now = self.nowMs()
        self.perform(self.mutateConversation { $0.submit(now: now) })
      },
      setDraft: { [weak self] t in
        guard let self else { return }
        let p = self.store.conversation.phase
        if p == .recording || p == .follow, !t.isEmpty {
          // Pierwszy znak z klawiatury w trakcie nagrania: nagranie skasowane, znak zostaje w polu.
          log("widget.pet typed-cancels-recording")
          self.perform(self.mutateConversation { $0.typedWhileRecording(t) })
        } else {
          self.store.conversation.draft = t
        }
      },
      close: { [weak self] in self?.closeConversation() },
      stop: { [weak self] in
        guard let self else { return }
        log("widget.pet stop")
        self.perform(self.mutateConversation { $0.stop() })
      },
      tapSuggestion: { [weak self] id in
        guard let self else { return }
        let now = self.nowMs()
        self.log2("widget.pet suggestion tap")
        self.perform(self.mutateConversation { $0.tapSuggestion(id, now: now) })
      },
      cancelCountdown: { [weak self] in
        self?.mutateConversation { $0.cancelCountdown(); return [] }
        log("widget.pet confirm cancel")
        self?.syncTicker()
      },
      toggleMute: { [weak self] in self?.perform(self?.mutateConversation { $0.toggleMute() } ?? []) },
      newChat: { [weak self] in
        log("widget.pet new-chat")
        self?.perform(self?.mutateConversation { $0.newChat() } ?? [])
      },
      previous: { [weak self] in self?.mutateConversation { $0.showPrevious(); return [] } },
      next: { [weak self] in self?.mutateConversation { $0.showNext(); return [] } },
      toggleLang: { [weak self] in
        self?.mutateConversation { $0.toggleLang(); return [] }
        log("widget.pet lang \(self?.store.conversation.inputLang ?? "-")")
      },
      talk: { [weak self] in self?.speak() },
      type: { [weak self] in self?.typeToGlauka() },
      look: { [weak self] in self?.lookPressed(source: "menu") },
      eye: { [weak self] in self?.lookPressed(source: "eye") },
      askAdvisor: { [weak self] id in self?.askAdvisor(id: id, source: "owl-menu") },
      hide: { [weak self] in self?.hide() },
      openDesk: { GalleryWindow.show() },                          // menu prawego kliku → „Agent Gallery…”
      drag: { [weak self] on in self?.drag(on) },
      contentFrame: { [weak self] r in self?.contentFrame = r },
      installClaude: { [weak self] in self?.installClaude() })
  }

  /// Look na lewej powierzchni: odpowiedzi na pytanie o sekret (tylko kursor) i anulowanie.
  private var lookActions: GlaukaLookActions {
    GlaukaLookActions(
      secret: { [weak self] c in self?.lookDo { $0.answerSecret(c) } },
      cancel: { [weak self] in self?.lookDo { $0.cancel() } })
  }

  private func log2(_ s: String) { log(s) }

  /// Bez Claude Code Glauka nie myśli: zamiast pola albo nagrania dymek „Glauka needs Claude Code…” z „Install
  /// Claude Code”. Nic nie wychodzi do usługi, mikrofon i zrzut ekranu nie startują. true = zatrzymano.
  private func blockedByMissingClaude() -> Bool {
    guard store.needsClaude else { return false }
    if store.conversation.isOpen { closeConversation() }
    WidgetVoice.shared.showNeedsClaude()
    apply()
    return true
  }

  /// „Install Claude Code” z dymka: Set Up na kroku „Connect your agents”.
  private func installClaude() {
    log("glauka.needs-claude install")
    WidgetVoice.shared.dismissBubble()
    HubWindow.show(.connect)
  }

  /// „Type” w pigułce: pole tekstowe od razu, bez mikrofonu.
  private func typeToGlauka() {
    AgentCardStore.shared.close()
    if blockedByMissingClaude() { return }
    let now = nowMs()
    if !store.conversation.isOpen {
      mutateConversation { $0.setInputLang(BoardWebConfig.language); return [] }
      perform(mutateConversation { $0.tapOwl(now: now, listen: false) })
      setConversation(true)
    }
    log("widget.pet type")
    perform(mutateConversation { $0.pencil() })
    apply()
  }

  /// ⌃⌥G (skrót Write): pole pisania przy postaci; przy otwartym polu nic nie zmienia.
  func writeFromHotkey() {
    guard store.visibility != .hidden else { return }
    AgentCardStore.shared.close()
    if store.conversation.isOpen, store.conversation.phase == .typing { return }
    typeToGlauka()
  }

  /// „Speak”: otwiera rozmowę i zawsze słucha (klik w postać już nie słucha; „Write” nigdy nie słucha).
  private func speak() {
    if blockedByMissingClaude() { return }
    guard !store.conversation.isOpen else {
      // ⌘D / Speak przy otwartym polu: w nagraniu kończy je, w pisaniu i po odpowiedzi zaczyna słuchać.
      switch store.conversation.phase {
      case .recording: perform(mutateConversation { $0.wave() })
      case .typing, .choose, .reply:
        log("widget.pet speak-switch")
        let go = { [weak self] in
          guard let self else { return }
          self.perform(self.mutateConversation { $0.wave() })
          self.apply()
        }
        if !GlaukaDeskPrefs.shared.consentShown { GlaukaPermissionsSheet.ifNeeded(.talk, then: go) } else { go() }
      default: break
      }
      return
    }
    let wasOpen = false
    let listen = true
    // F4: pierwsze Talk (klik, który otwiera mikrofon) pokazuje arkusz zgód raz, potem rusza dalej.
    if listen, !wasOpen, !GlaukaDeskPrefs.shared.consentShown {
      GlaukaPermissionsSheet.ifNeeded(.talk) { [weak self] in self?.openOwl(listen: listen, wasOpen: wasOpen) }
      return
    }
    openOwl(listen: listen, wasOpen: wasOpen)
  }

  private func openOwl(listen: Bool, wasOpen: Bool) {
    AgentCardStore.shared.close()
    let now = nowMs()
    if !wasOpen { mutateConversation { $0.setInputLang(BoardWebConfig.language); return [] } }
    let fx = mutateConversation { $0.tapOwl(now: now, listen: listen) }
    setConversation(store.conversation.isOpen)
    log("widget.pet capsule \(wasOpen ? (store.conversation.isOpen ? "tap" : "close") : "open")\(listen ? " listen" : "")")
    perform(fx)
    apply()
  }

  func closeConversation() {
    guard store.conversation.isOpen else { return }
    followWork?.cancel()
    followWork = nil
    perform(mutateConversation { $0.close() })
    setConversation(false)
    syncTicker()
    apply()
  }

  @discardableResult
  func mutateConversation(_ f: (inout GlaukaConversation) -> [GlaukaCapsuleEffect]) -> [GlaukaCapsuleEffect] {
    var c = store.conversation
    let fx = f(&c)
    store.conversation = c
    return fx
  }

  private func syncConversationMood() {
    let p = store.conversation.phase
    model.conversationMood = p == .recording || p == .follow ? .listening
      : (p == .thinking || p == .transcribing) ? .working : nil
    syncTicker()
    apply()
  }

  // MARK: mowa, nasłuch, odliczanie (WP-GLAUKA-ROZMOWA §6.4, §7)

  /// Mowa odpowiedzi skończona: sama → po 400 ms ogona FOLLOW (gdy wolno), przerwana → nic.
  private func speechEnded(natural: Bool) {
    store.speaking = false
    guard natural, store.conversation.isOpen else { return }
    let keep = WidgetSettingsStore.app.value.keepListening
    let fx = mutateConversation { $0.speechFinished(keepListening: keep) }
    if fx.isEmpty, keep, let r = store.conversation.loop.offReason { log("widget.follow \(r)") }
    perform(fx)
  }

  /// Decyzja `AutoEndpoint` z poziomów nagrania kapsuły.
  private func endpoint(_ d: AutoEndpoint.Decision) {
    switch d {
    case .keep: return
    case .heard:
      guard store.conversation.phase == .follow else { return }
      log("widget.follow speech")
      mutateConversation { $0.followHeard(); return [] }
      syncConversationMood()
    case .stop:
      log("widget.voice auto-stop")
      perform(mutateConversation { $0.silenceStop() })
    case .quiet:
      guard store.conversation.phase == .follow else { return }
      log("widget.follow timeout")
      perform(mutateConversation { $0.followQuiet() })
    }
  }

  /// Takt 250 ms przy otwartej rozmowie: koniec odliczania zgody i życie dymku (2 min bez kursora).
  private func syncTicker() {
    guard store.conversation.isOpen else {
      convTicker?.invalidate()
      convTicker = nil
      return
    }
    store.now = nowMs()
    guard convTicker == nil else { return }
    lastHoverAt = nowMs()
    let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common)
    convTicker = t
  }

  private func tick() {
    let now = nowMs()
    store.now = now
    if store.conversation.countdown != nil {
      let fx = mutateConversation { $0.tick(now: now) }
      if !fx.isEmpty { log("widget.pet confirm run") }
      perform(fx)
    }
    if GlaukaBubbleLife.shouldClose(store.conversation, speaking: store.speaking, lastHoverAt: lastHoverAt, now: now) {
      log("widget.pet bubble idle-close")
      closeConversation()
    }
  }

  /// Pigułka pod odpowiedzią: jedyna to „Open” pod wiadomością do Superagenta (§16.2) — ta sama droga co „Open
  /// Superagent…” w menu paska. Innych akcji z rozmowy (wysyłka planu, odpowiedź agentowi) już nie ma.
  private func run(_ s: GlaukaSuggestion) {
    log("widget.pet run \(s.kind.rawValue)")
    guard s.id == GlaukaConversation.superagentOpenId else {
      mutateConversation { $0.suggestionDone(s.id, ok: false, sentence: nil); return [] }
      return
    }
    HubController.askClaudeFromMenu()
    mutateConversation { $0.suggestionDone(s.id, ok: true, sentence: nil); return [] }
    syncConversationMood()
  }

  func perform(_ effects: [GlaukaCapsuleEffect]) {
    for e in effects {
      switch e {
      case .startRecording, .stopRecording:
        let v = WidgetVoice.shared
        // Nagranie tej rozmowy już się kończy (silnik rozpoznaje): drugi klik czeka na tekst, niczego nie zaczyna.
        if e == .stopRecording, v.capsuleTarget, !v.mic.state.stopsOnClick { break }
        if !v.micClickedForCapsule(lang: store.conversation.inputLang) {
          // Mikrofon nagrywa coś innego (np. odpowiedź do karty) albo jeszcze rozpoznaje poprzednie nagranie: nic nie
          // wystartowało, więc kapsuła wraca do wyboru z jednym zdaniem zamiast pokazywać nagrywanie.
          if e == .startRecording { voiceTake.clear() }
          mutateConversation { $0.voiceFailed("The microphone is busy — finish the other recording first."); return [] }
        } else if e == .startRecording {
          voiceTake.started(rid: v.capsuleRid, conversationId: store.conversation.conversationId)
        }
      case .cancelRecording:
        voiceTake.clear()
        WidgetVoice.shared.cancelCapsuleRecording()
      case let .speak(text, lang):
        let r = WidgetVoice.shared.speakGlauka(text, lang: lang)
        store.speaking = r.engine != .off
        if let n = r.note { mutateConversation { $0.setVoiceNote(n); return [] } }
      case .stopSpeaking:
        followWork?.cancel()
        followWork = nil
        WidgetVoice.shared.stopGlaukaSpeech()
        store.speaking = false
      case .openFollowMic:
        followWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
          guard let self else { return }
          self.followWork = nil
          guard self.mutateConversation({ c in c.followOpened() ? [.startRecording] : [] }).isEmpty == false else { return }
          if WidgetVoice.shared.startFollowForCapsule(lang: self.store.conversation.inputLang) {
            self.voiceTake.started(rid: WidgetVoice.shared.capsuleRid, conversationId: self.store.conversation.conversationId)
            log("widget.follow open")
          } else {
            self.mutateConversation { $0.voiceFailed(""); return [] }
          }
          self.syncConversationMood()
        }
        followWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(AutoEndpoint.speakerTailMs) / 1000, execute: w)
      case let .runSuggestion(s):
        run(s)
      case .focusText:
        guard let p = panel else { break }
        p.stageFrontRegardless()
        p.makeKey()
      case .releaseText:
        panel?.releaseKey()
      case .cancelPlan:
        log("widget.pet ask cancelled")
        planCancel.cancel()
        planCancel = .none
      case let .superagent(text, voice):
        // WP-SUPERAGENT-CC §3.1: rozmowa z sową = sesja dnia Superagenta (bez planu Glauki i bez szkicu z rozmowy).
        log("widget.pet superagent voice=\(voice ? 1 : 0)")
        let ticket = store.conversation.ticket
        client.openSession(.owl(text, voice: voice)) { [weak self] r in
          DispatchQueue.main.async { self?.superagentArrived(r, ticket: ticket) }
        }
      }
    }
    syncConversationMood()
  }

  private func say(_ text: String, ms: Double = GlaukaPetTiming.outMs) {
    model.say(text, now: nowMs(), ms: ms)
    apply()
  }

  // MARK: widok, położenie, mysz

  private func apply() {
    let now = nowMs()
    let bridge = WidgetR3Bridge.shared
    // Głowa w pasie (W1 rysuje śpiącą Glaukę, gdy `petActive` jest fałszem): schowana albo nad celem upuszczenia.
    let head = model.userHidden || dropHover || !enabled
    if bridge.petActive != (enabled && !head) { bridge.petActive = enabled && !head }
    if bridge.glaukaHidden != model.userHidden { bridge.glaukaHidden = model.userHidden }
    let pend = enabled && model.userHidden && model.pending
    if bridge.glaukaPending != pend { bridge.glaukaPending = pend }
    if bridge.glaukaDropTarget != dropHover { bridge.glaukaDropTarget = dropHover }
    ensurePanel()
    if !flying { placed = layout() }
    let vis = currentVisibility
    let mood = model.mood(now: now)
    if store.mood != mood { store.mood = mood }
    if store.bubble != model.bubble { store.bubble = model.bubble }
    if vis != .hidden {
      hideWork?.cancel()
      hideWork = nil
      if panel?.isVisible == false {
        // Okno najpierw na ekran przezroczyste, pojawienie się w następnej klatce (inaczej pierwsze rysowanie zjada
        // animację).
        store.visibility = .hidden
        panel?.stageFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
          guard let self else { return }
          let v = self.currentVisibility
          if self.store.visibility != v { self.store.visibility = v }
        }
      } else if store.visibility != vis {
        store.visibility = vis
      }
    } else if store.visibility != vis {
      store.visibility = vis
    }
    if vis == .hidden, panel?.isVisible == true, hideWork == nil, !flying {
      // Po zgaśnięciu panel znika (zero rysowania w spoczynku).
      let w = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.hideWork = nil
        if self.store.visibility == .hidden { self.panel?.releaseKey(); self.panel?.orderOut(nil) }
      }
      hideWork = w
      DispatchQueue.main.asyncAfter(deadline: .now() + GlaukaPetTiming.slideIn + 0.05, execute: w)
    }
    scheduleDeadline(now: now)
  }

  /// Nagranie zaczęte z garbu widgetu — jeden widok jednego nagrania: sowa
  /// z kapsułą czeka schowana, aż nagranie się skończy (odpowiedź przychodzi dotychczasową drogą, kapsułą).
  private var widgetRecording = false

  /// F2-APP: sowa nie zależy od widgetu (`widgetLive`); schowana tylko decyzją właściciela, wyłączona postać, brak
  /// ekranu albo nagranie z garbu.
  private var currentVisibility: GlaukaVisibility {
    enabled && placed && !widgetRecording ? model.visibility : .hidden
  }

  // MARK: chowanie do pasa i powrót (F2-APP, projekt §3)

  /// Hide (pigułka, menu, pasek stanu, upuszczenie na wcięcie): rozmowa się zamyka (nagranie anulowane), sowa leci
  /// do pasa i zostaje tam głową. Stan przeżywa restart.
  func hide() {
    guard !model.userHidden else { return }
    log("widget.pet hide")
    closeConversation()
    model.setHidden(true, now: nowMs())
    memory.hidden = true
    memory.store()
    fly(toBand: true)
    apply()
  }

  /// Klik w głowę w pasie albo „Show Glauka”: sowa wraca na ostatnie miejsce (0,35 s).
  func show() {
    guard model.userHidden else { return }
    log("widget.pet show")
    model.setHidden(false, now: nowMs())
    memory.hidden = false
    memory.store()
    fly(toBand: false)
    apply()
  }

  /// Schowana do pasa (pasek stanu: „Show Glauka” / „Hide Glauka”).
  var isHidden: Bool { model.userHidden }

  /// Punkt pasa, gdzie mieszka głowa: lewy koniec skorupy, inaczej środek górnej krawędzi ekranu głównego.
  private func bandHead() -> CGPoint {
    let w = WidgetR3Bridge.shared.leftWing.frame
    if w.width > 0 { return CGPoint(x: w.minX, y: w.midY) }
    if let s = shellFrame { return CGPoint(x: s.minX + 12, y: s.midY) }
    let m = GlaukaFloatPlacement.main(GlaukaPetController.screens())?.frame ?? .zero
    return CGPoint(x: m.midX, y: m.maxY - 12)
  }

  /// Lot panelu: do pasa (sowa maleje i gaśnie) albo z pasa na ostatnie miejsce.
  private func fly(toBand: Bool) {
    guard let p = panel, let o = origin else { return }
    let g = GlaukaFloatPanelGeometry.compute(origin: o, opening: GlaukaFloatOpening(pillLeft: store.mirrored, bubbleAbove: store.bubbleAbove))
    let h = bandHead()
    let at = GlaukaFloatPanelGeometry.compute(origin: CGPoint(x: h.x - GlaukaPetLayout.owl.width / 2, y: h.y - GlaukaPetLayout.owl.height / 2),
                                              opening: GlaukaFloatOpening(pillLeft: store.mirrored, bubbleAbove: store.bubbleAbove))
    flying = true
    if !toBand { p.setFrame(at.panel, display: false); p.stageFrontRegardless() }
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = GlaukaFloatFlags.returnDuration
      ctx.timingFunction = CAMediaTimingFunction(name: toBand ? .easeIn : .easeOut)
      p.animator().setFrame(toBand ? at.panel : g.panel, display: true)
    }, completionHandler: { [weak self] in
      guard let self else { return }
      self.flying = false
      self.apply()
    })
  }

  // MARK: przeciąganie

  private func drag(_ on: Bool) {
    let mouse = NSEvent.mouseLocation
    guard let o = origin else { return }
    if on {
      if dragStart == nil {
        dragStart = (mouse, o)
        store.dragging = true
        log("widget.pet drag")
      }
      guard let st = dragStart else { return }
      let next = CGPoint(x: st.origin.x + mouse.x - st.mouse.x, y: st.origin.y + mouse.y - st.mouse.y)
      let over = band().map { GlaukaFloatPlacement.isDrop(next, band: $0) } ?? false
      if over != dropHover { dropHover = over; apply() }
      // W trakcie ruchu tylko dociśnięcie do ekranów (pod skorupę wypycha dopiero puszczenie, żeby dało się celować
      // w wcięcie).
      origin = GlaukaFloatPlacement.clamp(next, screens: GlaukaPetController.screens())
      placed = layout()
      return
    }
    guard dragStart != nil else { return }
    dragStart = nil
    store.dragging = false
    if dropHover {
      dropHover = false
      // Upuszczona na wcięcie: miejsce zostaje to sprzed przeciągania.
      log("widget.pet drop-notch")
      hide()
      return
    }
    let screens = GlaukaPetController.screens()
    let fixed = GlaukaFloatPlacement.clamp(origin ?? o, screens: screens, avoid: avoidZones())
    origin = fixed
    memory.save(fixed, layout: GlaukaFloatPlacement.layoutKey(screens))
    memory.store()
    apply()
  }

  /// Dom, cel upuszczenia i strefa omijania z jednej ramki od widgetu (skorupa z zasięgiem rozwinięcia).
  private var nearWidget: GlaukaWidgetZone { GlaukaWidgetZone(figure: shellFrame) }

  /// Cel upuszczenia: pas wcięcia z zasięgiem rozwinięcia (ta sama ramka co dom i strefa omijania); nil = widget nie stoi.
  private func band() -> CGRect? { nearWidget.drop(live: widgetLive) }

  /// Strefy, których sowa i dymek nie zasłaniają: ramka widgetu (ostatnia z W1).
  private func avoidZones() -> [CGRect] { nearWidget.avoid }

  /// Ekrany dla logiki położenia (identyfikator = UUID wyświetlacza, inaczej numer).
  static func screens() -> [GlaukaFloatScreen] {
    let main = NSScreen.screens.first
    return NSScreen.screens.map { s in
      let num = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
      var id = "d\(num)"
      if let u = CGDisplayCreateUUIDFromDisplayID(num)?.takeRetainedValue() {
        id = (CFUUIDCreateString(nil, u) as String?) ?? id
      }
      return GlaukaFloatScreen(id: id, frame: s.frame, visible: s.visibleFrame, isMain: s === main)
    }
  }

  private func scheduleDeadline(now: Double) {
    deadline?.invalidate()
    deadline = nil
    guard let at = model.nextDeadline(now: now) else { return }
    let t = Timer(timeInterval: max(0.05, (at - now) / 1000 + 0.02), repeats: false) { [weak self] _ in
      guard let self else { return }
      self.deadline = nil
      self.model.tick(now: self.nowMs())
      self.apply()
    }
    RunLoop.main.add(t, forMode: .common)
    deadline = t
  }

  private func ensurePanel() {
    guard panel == nil else { return }
    panel = GlaukaPetPanel(root: GlaukaPetRootHost(store: store, actions: actions, lookActions: lookActions))
    // Karta agenta bierze klawiaturę przy otwarciu (esc, ⌘R, ↵).
    AgentCardStore.shared.onFocus = { [weak self] in
      guard let p = self?.panel else { return }
      p.stageFrontRegardless()
      p.makeKey()
    }
    // Szkic do agenta na innym Macu bierze klawiaturę raz, przy otwarciu (tylko przy włączonym Multiplayerze).
    OwnDraftStore.shared.onFocus = { [weak self] in
      guard let p = self?.panel else { return }
      p.stageFrontRegardless()
      p.makeKey()
    }
    layout()
  }

  private func leftWingChanged(_ w: WidgetLeftWingInfo) {
    model.setFocus(w.focusActive, now: nowMs())
    apply()
  }

  /// F2-APP: panel wokół sowy w jej miejscu (pamięć per układ ekranów, dociśnięte do ekranu i spod skorupy W1);
  /// strona pigułki i dymku tam, gdzie jest miejsce. false = brak ekranu.
  @discardableResult
  func layout() -> Bool {
    let screens = GlaukaPetController.screens()
    guard !screens.isEmpty else { return false }
    let key = GlaukaFloatPlacement.layoutKey(screens)
    // Poza przeciąganiem: zapis, ostatnie miejsce albo dom przy widgecie, dociśnięte spod ramki widgetu.
    let o = dragStart != nil ? (origin ?? GlaukaFloatPlacement.defaultOrigin(screens))
      : nearWidget.place(saved: memory.position(layout: key) ?? origin, screens: screens)
    origin = o
    let open = GlaukaFloatPlacement.opening(o, screens: screens, avoid: avoidZones())
    let owlX = GlaukaFloatPanelGeometry.owlLeft + GlaukaPetLayout.owl.width / 2
    if store.owlX != owlX { store.owlX = owlX }
    // Kierunek nie zmienia się w trakcie przeciągania (treść nie skacze pod kursorem).
    if dragStart == nil || !store.dragging {
      if store.mirrored != open.pillLeft { store.mirrored = open.pillLeft }
      if store.bubbleAbove != open.bubbleAbove { store.bubbleAbove = open.bubbleAbove }
    }
    let gg = GlaukaFloatPanelGeometry.compute(origin: o, opening: GlaukaFloatOpening(pillLeft: store.mirrored, bubbleAbove: store.bubbleAbove))
    if store.owlTop != gg.owlTop { store.owlTop = gg.owlTop }
    // Powierzchnia rozmowy zawsze po lewej; przy ciasnym ekranie pod postacią (300…360 pt, nie poza ekranem).
    let scr = screens.first { $0.frame.contains(o) } ?? screens.first { $0.isMain } ?? screens[0]
    let room = o.x - scr.visible.minX
    let fit = GlaukaSurface.fit(room: room)
    if store.surfaceRoom != room { store.surfaceRoom = room }
    if store.surfaceWidth != fit.width { store.surfaceWidth = fit.width }
    if store.surfaceBelow != fit.below { store.surfaceBelow = fit.below }
    // Widoczny pas panelu (y w dół): część panelu pod paskiem menu albo poza krawędzią ekranu nie jest miejscem na treść.
    let vTop = min(max(0, gg.panel.maxY - scr.visible.maxY), gg.panel.height)
    let vBottom = max(vTop, min(gg.panel.height, gg.panel.maxY - scr.visible.minY))
    if store.visibleTop != vTop { store.visibleTop = vTop }
    if store.visibleBottom != vBottom { store.visibleBottom = vBottom }
    if let p = panel, p.frame != gg.panel { p.setFrame(gg.panel, display: false) }
    return panel != nil
  }

  private func installMonitors() {
    guard monitors.isEmpty else { return }
    let moved: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
    if let m = NSEvent.addGlobalMonitorForEvents(matching: moved, handler: { [weak self] _ in self?.pointer() }) {
      monitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(matching: moved, handler: { [weak self] e in self?.pointer(); return e }) {
      monitors.append(m)
    }
    if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
      self?.clickedOutside(inWidget: false)
    }) { monitors.append(m) }
    if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
      // Klik w okno widgetu (skorupa, garb) nie zamyka rozmowy: garb sam kończy nagranie (§9 P0 klik-stop).
      if e.window !== self?.panel { self?.clickedOutside(inWidget: e.window is NotchPanel) }
      return e
    }) { monitors.append(m) }
  }

  private var contentOnScreen: CGRect {
    guard let p = panel, contentFrame != .zero else { return .zero }
    let f = p.frame
    return CGRect(x: f.minX + contentFrame.minX, y: f.maxY - contentFrame.maxY,
                  width: contentFrame.width, height: contentFrame.height).insetBy(dx: -4, dy: -4)
  }

  private func pointer() {
    let p = NSEvent.mouseLocation
    let onPet = store.visibility != .hidden && (contentOnScreen.contains(p) || dragStart != nil)
    if let panel, panel.ignoresMouseEvents == onPet { panel.ignoresMouseEvents = !onPet }
    if onPet { lastHoverAt = nowMs() }
    if store.hovering != onPet { store.hovering = onPet }
    if model.hovering != onPet {
      model.setHover(onPet, now: nowMs())
      apply()
    }
  }

  /// Klik poza sową i dymkiem zamyka rozmowę (jak Esc) — poza oknem widgetu (§9 P0).
  private func clickedOutside(inWidget: Bool) {
    guard store.conversation.isOpen else { return }
    if contentOnScreen.contains(NSEvent.mouseLocation) { return }
    if inWidget { log("widget.pet click-in-widget keep") }
    let fx = mutateConversation { $0.outsideClick(inWidget: inWidget) }
    guard !store.conversation.isOpen else { return }
    perform(fx)
    setConversation(false)
    apply()
  }

  // MARK: arkusz

  private func loadSheet() {
    sheetState = 1
    let port = port()
    LocalHTTP.shared.get(port: port, path: "/api/pets", timeoutMs: 3000) { [weak self] r in
      guard case let .response(200, body) = r, let path = GlaukaPetController.sheetPath(fromPets: body) else {
        DispatchQueue.main.async { self?.sheetState = 2; log("widget.pet sheet none") }
        return
      }
      LocalHTTP.shared.get(port: port, path: path, timeoutMs: 8000) { r2 in
        var sheet: GlaukaSheet?
        if case let .response(200, data) = r2, data.count <= 16 * 1024 * 1024 {
          sheet = GlaukaSheet.make(from: data, pixelWidth: Int(GlaukaPetLayout.owl.width * 2.5))
        }
        DispatchQueue.main.async {
          guard let self else { return }
          self.sheetState = 2
          self.store.sheet = sheet
          GlaukaAdvisorLook.setOwl(sheet)
          log("widget.pet sheet \(sheet == nil ? "fail" : "ok rows=\(sheet!.rows)")")
        }
      }
    }
  }

  /// Ścieżka arkusza Glauki z `GET /api/pets` (tylko `/assets/pet/<id>/sheet`).
  static func sheetPath(fromPets data: Data) -> String? {
    guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let pets = o["pets"] as? [[String: Any]],
          let g = pets.first(where: { ($0["id"] as? String) == "glauka" }),
          let s = g["sheet"] as? String, s.hasPrefix("/assets/pet/"), !s.contains("..") else { return nil }
    return s
  }

  private func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }

  /// Nazwa domyślnego wejścia dźwięku (CoreAudio, bez otwierania mikrofonu i bez zgody); nil = nieznane.
  static func inputDeviceName() -> String? {
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
          id != 0 else { return nil }
    var name: Unmanaged<CFString>?
    var nsize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    addr.mSelector = kAudioObjectPropertyName
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &nsize, &name) == noErr, let n = name else { return nil }
    return n.takeRetainedValue() as String
  }
}

// MARK: - skróty, Look z kliknięcia, możliwości usługi

/// Stan poza automatami: skróty pokaż/schowaj i Write, Esc przy pytaniu o sekret, możliwości usługi, doradcy, zrzut
/// Look w pamięci. Wątek główny. Look NIE ma skrótu (WP-SUPERAGENT-CC §16.2, A-N2).
final class GlaukaLoopState {
  /// Galeria 1A: ⌥G pokaż/schowaj.
  let toggleKeys = GlaukaHotkeyRegistrar(id: GlaukaHotkey.toggleId)
  var togglePlan = GlaukaHotkeyPlan()
  /// Runda 3 (K2): ⌃⌥G „Write”.
  let writeKeys = GlaukaHotkeyRegistrar(id: GlaukaHotkey.writeId)
  var writePlan = GlaukaHotkeyPlan()
  /// Esc na czas pytania o sekret na zrzucie, także gdy fokus jest w innym programie (anuluje, niczego nie wysyła).
  let escKeys = GlaukaHotkeyRegistrar(id: GlaukaHotkey.escapeId)
  /// Śledzi fazę Look: skrót Esc stoi dokładnie tak długo jak pytanie o sekret.
  var escWatch: AnyCancellable?
  var capabilityAt: Double = 0
  var capabilityLoading = false
  /// Usługa raz odpowiedziała na `/api/capabilities` z blokiem `glauka` (2.10.2).
  var capabilityKnown = false
  var keyMonitor: Any?
  var settingsObserver: Any?
  var lastLookAt: Double = 0
  var lastShot: String?
  var lockObservers: [Any] = []
  /// Doradcy do „Ask an advisor ›” (lista z `/api/glauka/advisors`), obserwator zmian z Agent Gallery.
  lazy var gallery = GalleryClient(poster: LocalDaemonPoster(port: AppConfig.paths.port))
  var galleryOn = false
}

extension GlaukaPetController {
  var lookStore: GlaukaLookStore { WidgetR3Bridge.shared.glaukaLook }
  private var lookDir: String { AppConfig.paths.captures }

  func installLoop() {
    sweepLookShots()
    installLockObservers()
    loop.toggleKeys.onPressed = {
      log("glauka.toggle hotkey")
      GlaukaStatusToggle.shared.toggle()
    }
    loop.writeKeys.onPressed = { [weak self] in
      log("glauka.write hotkey")
      self?.writeFromHotkey()
    }
    GlaukaStatusToggle.shared.toggleKey = { [weak self] in
      guard let self, let hk = self.loop.togglePlan.registered else { return nil }
      return hk.display
    }
    loop.settingsObserver = WidgetSettingsStore.app.observe { [weak self] _ in
      DispatchQueue.main.async { self?.syncHotkey() }
    }
    // Esc przy trwającym Look (zrzut albo pytanie o sekret) anuluje i kasuje zrzut. Enter i spacja nic nie wybierają.
    loop.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self else { return e }
      let mods = !e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
      guard GlaukaLoopKeyPolicy.routes(keyCode: e.keyCode, modifiers: mods, source: e.window === self.panel ? .owl : .other,
                                       lookActive: self.lookStore.look.active) else { return e }
      self.lookDo { $0.cancel() }
      return nil
    }
    loop.escWatch = lookStore.$look.map { GlaukaLoopKeyPolicy.escapeEverywhere($0.phase) }.removeDuplicates()
      .sink { [weak self] on in
        guard let self else { return }
        if on { self.loop.escKeys.register(.escape) } else { self.loop.escKeys.unregister() }
      }
    loop.escKeys.onPressed = { [weak self] in
      guard let self, case .askingSecret = self.lookStore.look.phase else { return }
      log("glauka.look esc everywhere")
      self.lookDo { $0.cancel() }
    }
    // Zmiana listy w Agent Gallery odświeża „Ask an advisor ›” niezależnie od tego, kiedy usługa podała możliwość
    // (`refreshAdvisors` sam sprawdza `galleryOn`).
    GlaukaDeskController.advisorsChanged = { [weak self] in self?.refreshAdvisors() }
    refreshCapability()
  }

  // MARK: możliwości usługi i skróty

  /// `GET /api/capabilities` → galeria doradców i brak Claude Code.
  func refreshCapability() {
    guard !loop.capabilityLoading else { return }
    loop.capabilityLoading = true
    loop.capabilityAt = nowMs()
    LocalHTTP.shared.get(port: port(), path: "/api/capabilities", timeoutMs: 2000) { [weak self] r in
      DispatchQueue.main.async {
        guard let self else { return }
        self.loop.capabilityLoading = false
        if case let .response(200, body) = r {
          let gallery = GalleryCapability.state(fromCapabilities: body)
          // Komendant bez bloku `glauka` jeszcze wstaje: pytamy dalej (`GlaukaCapabilityRetry`).
          if gallery != .notReady { self.loop.capabilityKnown = true }
          self.galleryCapability(gallery == .on)
          // nil (komendant jeszcze nie wstał albo zatrzymany) nie zmienia stanu: zostaje poprzedni fakt.
          if let needs = NeedsClaude.fromCapabilities(body), needs != self.store.needsClaude {
            log("glauka.needs-claude \(needs ? 1 : 0)")
            self.store.needsClaude = needs
          }
        }
        self.syncHotkey()
      }
    }
  }

  /// Migawka: do pierwszej odpowiedzi usługi co 5 s, potem bez Claude Code co minutę (`GlaukaCapabilityRetry`).
  func loopSnapshot() {
    if GlaukaCapabilityRetry.due(known: loop.capabilityKnown, needsClaude: store.needsClaude, lastAt: loop.capabilityAt, now: nowMs()) {
      refreshCapability()
    }
  }

  /// Skróty pokaż/schowaj i Write. Look jest zawsze w menu sowy i w kapsule (kliknięcie), bez skrótu (§16.2).
  func syncHotkey() {
    syncToggleHotkey()
    syncWriteHotkey()
    if !store.lookAvailable { store.lookAvailable = true }
  }

  private var enabledForLoop: Bool { WidgetSettingsStore.app.value.glaukaCharacter }

  /// Galeria 1A (projekt §3): ⌥G nie zależy od usługi; postać wyłączona = skrót niezarejestrowany.
  func syncToggleHotkey() {
    let s = WidgetSettingsStore.app.value
    switch loop.togglePlan.update(setting: s.toggleHotkey, draftAvailable: enabledForLoop) {
    case .none: break
    case .unregister:
      loop.toggleKeys.unregister()
      log("glauka.toggle-hotkey off")
    case let .register(hk):
      let st = loop.toggleKeys.register(hk)
      if case let .failed(code) = st {
        log("glauka.toggle-hotkey failed \(code)")
        _ = loop.togglePlan.registered(hk, status: st)
        say(hk.takenSentence())
      } else {
        log("glauka.toggle-hotkey on")
        if let sentence = loop.togglePlan.registered(hk, status: st) { say(sentence) }
      }
    }
  }

  /// Runda 3 (K2): ⌃⌥G otwiera pole pisania przy postaci (postać wyłączona = brak skrótu).
  func syncWriteHotkey() {
    let s = WidgetSettingsStore.app.value
    let want = s.writeHotkey == s.toggleHotkey ? nil : s.writeHotkey
    let shown = want?.display
    if store.writeKey != shown { store.writeKey = shown }
    switch loop.writePlan.update(setting: want, draftAvailable: enabledForLoop) {
    case .none: break
    case .unregister:
      loop.writeKeys.unregister()
      if store.writeKey != nil { store.writeKey = nil }
      log("glauka.write-hotkey off")
    case let .register(hk):
      let st = loop.writeKeys.register(hk)
      if case let .failed(code) = st {
        log("glauka.write-hotkey failed \(code)")
        _ = loop.writePlan.registered(hk, status: st)
        store.writeKey = nil
        say(hk.takenSentence())
      } else {
        log("glauka.write-hotkey on")
        if let sentence = loop.writePlan.registered(hk, status: st) { say(sentence) }
      }
    }
  }

  // MARK: Look z kliknięcia → sesja dnia Superagenta (WP-SUPERAGENT-CC §16.2)

  /// Jedyne wejścia: pozycja „Look at my screen” w menu sowy (`menu`) i oko w kapsule (`eye`). Bez skrótu, bez
  /// nasłuchu: zrzut → reguły (menedżer haseł = zdanie, sekret = pytanie kursorem) → `openSession(.look)`.
  func lookPressed(source: String) {
    let now = nowMs()
    log("glauka.look press \(source)")
    if blockedByMissingClaude() { return }
    // Zrzut w toku albo pytanie o sekret: kolejne kliknięcie nic nie robi (odpowiada tylko kursor na pytaniu).
    if lookStore.look.active { return }
    if now - loop.lastLookAt < 400 { return }       // podwójne kliknięcie
    loop.lastLookAt = now
    // F4: pierwszy Look pokazuje arkusz zgód raz (prośba systemowa dopiero po „Allow”).
    if !GlaukaDeskPrefs.shared.consentShown {
      GlaukaPermissionsSheet.ifNeeded(.look) {}
    }
    if store.conversation.isOpen { closeConversation() }
    lookStore.thumb = nil
    // „Never send images” = sam tekst odczytany lokalnie, bez obrazu.
    let serviceLook: String? = GlaukaDeskPrefs.noImage(serviceLook: nil,
                                                       neverSendImages: GlaukaDeskPrefs.shared.neverSendImages) ? "text" : nil
    lookDo { $0.trigger(serviceLook: serviceLook) }
    GlaukaLook.capture(directory: lookDir) { [weak self] r in
      guard let self else { return }
      switch r {
      case let .success(shot):
        self.lookStore.thumb = shot.thumb
        GlaukaShotLedgerStore.add(shot.name, at: self.nowMs())
        self.lookDo { $0.shotReady(name: shot.name, text: shot.text, frontApp: shot.frontApp) }
      case let .failure(f):
        if f == .noPermission { GlaukaLook.openScreenSettings() }
        self.lookDo { $0.shotFailed(f.sentence) }
      }
    }
  }

  private func lookDo(_ f: (inout GlaukaLookSession) -> [GlaukaLookEffect]) {
    var s = lookStore.look
    let fx = f(&s)
    lookStore.look = s
    for e in fx {
      switch e {
      case .deleteShot:
        let name = s.shot ?? loop.lastShot
        GlaukaLook.discard(name, directory: lookDir)
        GlaukaShotLedgerStore.remove(name)
        loop.lastShot = nil
        lookStore.thumb = nil
      case let .say(text):
        say(text)
      case let .submit(look):
        // §16.2: jeden mózg — zrzut (albo sam tekst po masce) idzie do sesji dnia; bez szkicu i bez doradcy.
        lookToSession(look)
      }
    }
    if let n = lookStore.look.shot { loop.lastShot = n }
    if !lookStore.look.active { lookStore.thumb = nil }
    if lookStore.look.active, let p = panel, !p.isKeyWindow {
      // Esc anuluje Look także przy klawiaturze w panelu sowy.
      p.stageFrontRegardless()
      p.makeKey()
    }
    apply()
  }

  /// `POST /api/superagent/session {from:"look", shot | lookText, noImage}`. Udany wpis: usługa przenosi plik zrzutu do
  /// `.modularos/look/` (oryginał kasuje), rozmowa pokazuje „Sent to your Superagent · Open”. Odmowa: zrzut kasowany
  /// tu, jedno zdanie w rozmowie.
  static func lookRequest(message: String, look: GlaukaLookPayload) -> SuperagentSessionRequest {
    let t = message.trimmingCharacters(in: .whitespacesAndNewlines)
    let shot = look.noImage ? nil : look.shot
    let text = look.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return .look(shot: shot, lookText: shot == nil && !text.isEmpty ? look.text : nil, noImage: shot == nil,
                 text: t.isEmpty ? nil : t)
  }

  private func lookToSession(_ look: GlaukaLookPayload) {
    let name = look.shot
    let req = Self.lookRequest(message: "", look: look)
    log("glauka.look session image=\(req.shot == nil ? 0 : 1)")
    let ticket = openForSession()
    client.openSession(req) { [weak self] r in
      DispatchQueue.main.async {
        guard let self else { return }
        self.lookStore.look.finish()
        self.lookStore.thumb = nil
        switch r {
        case let .success(reply):
          log("glauka.look session \(reply.result.rawValue)")
          if req.shot != nil { GlaukaShotLedgerStore.remove(name) }
        case .failure:
          log("glauka.look session refused")
          GlaukaLook.discard(name, directory: self.lookDir)
          GlaukaShotLedgerStore.remove(name)
        }
        if self.loop.lastShot == name { self.loop.lastShot = nil }
        self.superagentArrived(r, ticket: ticket)
      }
    }
  }

  /// Rozmowa przy sowie otwarta (jeśli była zamknięta) i w „Thinking” pod nowym numerem — miejsce na wynik trasy sesji.
  func openForSession(_ text: String = "") -> Int {
    let now = nowMs()
    AgentCardStore.shared.close()
    if model.userHidden { show() }
    if !store.conversation.isOpen {
      mutateConversation { $0.setInputLang(BoardWebConfig.language); return [] }
      perform(mutateConversation { $0.tapOwl(now: now, listen: false) })
      setConversation(true)
    }
    var ticket = 0
    mutateConversation { c in ticket = c.advisorSending(text, now: now); return [] }
    syncConversationMood()
    return ticket
  }
}

// MARK: - Z10b/c: blokada ekranu i sprzątanie zrzutów Look

extension GlaukaPetController {
  /// Blokada ekranu (`com.apple.screenIsLocked`) i przełączenie użytkownika (`sessionDidResignActive`).
  func installLockObservers() {
    guard loop.lockObservers.isEmpty else { return }
    let ws = NSWorkspace.shared.notificationCenter
    loop.lockObservers.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil,
                                             queue: .main) { [weak self] _ in self?.screenLocked("session") })
    loop.lockObservers.append(DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
        self?.screenLocked("lock")
      })
  }

  /// Look gaśnie bez wysyłki, zrzut znika, rozmowa zamknięta.
  func screenLocked(_ why: String) {
    let look = lookStore
    let steps = GlaukaLockReaction.steps(lookActive: look.look.active, hasShot: look.look.shot != nil || loop.lastShot != nil,
                                         conversationOpen: store.conversation.isOpen)
    for st in steps {
      switch st {
      case .cancelLook:
        var s = look.look
        let fx = s.lock()
        look.look = s
        if fx.contains(.deleteShot) { discardLockShot(s.shot) }
      case .deleteShot: discardLockShot(nil)
      case .closeConversation: closeConversation()
      }
    }
    look.thumb = nil
    apply()
    log("glauka.loop \(why) steps=\(steps.count)")
  }


  private func discardLockShot(_ name: String?) {
    let dir = AppConfig.paths.captures
    for n in Set([name, lookStore.look.shot, loop.lastShot].compactMap { $0 }) {
      GlaukaLook.discard(n, directory: dir)
      GlaukaShotLedgerStore.remove(n)
    }
    loop.lastShot = nil
  }

  /// Start: zrzuty Look starsze niż 15 min (wyłącznie te ze spisu aplikacji, nie zwykłe zrzuty) do kosza.
  func sweepLookShots() {
    let dir = AppConfig.paths.captures
    let stale = GlaukaShotLedgerStore.sweep(now: nowMs()) { name in
      guard let p = CaptureLogic.path(directory: dir, name: name) else { return false }
      return FileManager.default.fileExists(atPath: p)
    }
    for n in stale { GlaukaLook.discard(n, directory: dir) }
    if !stale.isEmpty { log("glauka.look sweep \(stale.count)") }
  }
}

/// Spis zrzutów Look w UserDefaults (nazwy plików, bez treści); czysta logika w `GlaukaShotLedger`.
enum GlaukaShotLedgerStore {
  static let key = "glauka.lookShots"
  private static var defaults: UserDefaults { .standard }

  static func load() -> GlaukaShotLedger {
    GlaukaShotLedger(shots: (defaults.dictionary(forKey: key) as? [String: Double]) ?? [:])
  }
  static func save(_ l: GlaukaShotLedger) {
    if l.shots.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(l.shots, forKey: key) }
  }
  static func add(_ name: String, at now: Double) { var l = load(); l.add(name, at: now); save(l) }
  static func remove(_ name: String?) {
    guard let name else { return }
    var l = load()
    guard l.shots[name] != nil else { return }
    l.remove(name); save(l)
  }
  static func sweep(now: Double, exists: (String) -> Bool) -> [String] {
    var l = load()
    let stale = l.sweep(now: now, exists: exists)
    save(l)
    return stale
  }
}

// MARK: - Doradcy: „Ask an advisor ›” w menu sowy (WP-SUPERAGENT-CC §16.2)

extension GlaukaPetController {
  /// Usługa umie doradców: lista włączonych (stan `ready`) z `/api/glauka/advisors`, obserwator zmian z okna galerii.
  fileprivate func galleryCapability(_ on: Bool) {
    guard on != loop.galleryOn else { if on { refreshAdvisors() }; return }
    loop.galleryOn = on
    log("glauka.gallery capability \(on ? 1 : 0)")
    if on {
      refreshAdvisors()
    } else {
      store.advisors = []
    }
  }

  func refreshAdvisors() {
    guard loop.galleryOn else { return }
    loop.gallery.list { [weak self] r in
      DispatchQueue.main.async {
        guard let self, case let .success(l) = r else { return }
        let on = l.advisors.filter { $0.enabled && !$0.isHost && $0.state == .ready }
          .sorted { ($0.order ?? 99) < ($1.order ?? 99) }
        if self.store.advisors != on { self.store.advisors = on }
      }
    }
  }

  /// Pytanie do doradcy idzie do sesji dnia (`from:"advisor", advisorId`) — sesja czyta plik doradcy u siebie; wynik
  /// jak w rozmowie z sową („Sent to your Superagent · Open”, potem pierwsza linia). Wstrzymany albo nieznany doradca
  /// = jedno zdanie (409 `advisor-paused|advisor-unknown`).
  func askAdvisor(id: String, source: String) {
    guard id != Advisor.hostId else { return }
    if blockedByMissingClaude() { return }
    log("glauka.advisor session src=\(source)")
    let ticket = openForSession()
    client.openSession(.advisor(id: id, text: nil)) { [weak self] r in
      DispatchQueue.main.async { self?.superagentArrived(r, ticket: ticket) }
    }
  }
}
