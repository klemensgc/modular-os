// Głos widgetu do Glauki (WP-DESKTOP DT-8…DT-11; K0-82…K0-84): klej aplikacji nad logiką MOCore.
//   · mikrofon (DT-8): klik → `WidgetVoiceModel` → `VoiceBridge.widgetStart/Stop` (widget = trzeci właściciel jedynego
//     nagrania, `VoiceOwner.widget`; te same zgody, silniki i limit `maxMs`, `.deny` mikrofonu `WKWebView` bez zmian);
//     zdarzenia nagrania wracają tu przez `VoiceWidgetSink` zamiast do strony;
//   · czytanie (DT-10): start nagrania ucisza syntezator i blokuje
//     mówienie do końca nagrania (R4); wyłącznik `speechEnabled` (Ustawienia, DT-19); komentarze Glauki nieczytane;
//   · głos (GLOS): `SpeechCoordinator` mówi przez `RoutedSpeech` — ElevenLabs (`ElevenLabsSpeaker`), gdy w pęku kluczy
//     jest klucz i w Ustawieniach wybrany głos z chmury (`cloudVoice`), inaczej i przy błędzie przed pierwszym dźwiękiem
//     najlepszy głos Apple (`SpeechReader`); „Test voice” (`testVoice`).
//   · Glauka w rozmowie (WP-GLAUKA-ROZMOWA §7): `speakGlauka` czyta `glauka.say` w języku pytania silnikiem z
//     `replyVoice` (ElevenLabs / Mac / cisza; brak klucza → Mac + jednorazowa notka; 30 000 znaków ElevenLabs na dzień
//     roboczy → Mac + notka), `onGlaukaSpeechEnd(natural)` → nasłuch po odpowiedzi (FOLLOW); nagranie kapsuły ma
//     `AutoEndpoint` (cisza po mowie = stop, FOLLOW 6 s bez mowy = cichy koniec) — decyzje przez `onCapsuleEndpoint`.
// Język nagrania: `BoardWebConfig.language` (jak `__mo.lang` strony); język czytania: `commander.voice.language`
// z `GET /api/capabilities` (zapas: ten sam `BoardWebConfig.language`). Log tylko klasami (K0-32): nigdy tekst nagrania,
// odpowiedzi ani nazwy agentów. Wątek główny.
//
// Wpięcie (integrator, K0-29 — jeden pisarz `AppDelegate`): po `VoiceBridge.install()` i przed `AppUpdater.start` —
// `WidgetVoice.shared.install(port: AppConfig.paths.port)`; w `daemonStateChanged(.running)` —
// `WidgetVoice.shared.refreshDaemonInfo()`; widget chowany/wyłączony → `widgetHidden()`.
import AppKit
import MOCore
import SwiftUI

/// Nagranie widgetu w moście głosu (`VoiceBridge`); test podstawia atrapę zamiast mikrofonu i silnika rozpoznawania.
protocol WidgetVoiceBridge: AnyObject {
  func widgetStart(_ start: VoiceStart)
  func widgetStop(rid: String)
  func widgetCancel(rid: String)
  func widgetGone()
}

extension VoiceBridge: WidgetVoiceBridge {}

final class WidgetVoice: ObservableObject, VoiceWidgetSink, @unchecked Sendable {   // wyłącznie wątek główny
  static let shared = WidgetVoice()

  @Published private(set) var mic = WidgetVoiceModel()
  @Published private(set) var speaking = false
  /// Monit zgody macOS na ekranie (widget może się na ten czas schować).
  @Published private(set) var promptActive = false
  /// Wynik „Test voice” (Ustawienia › Voice).
  @Published private(set) var voiceTest: VoiceTestState = .idle

  /// Most nagrania; zdarzenia wracają przez `voiceEvent` (`VoiceWidgetSink`).
  var bridge: WidgetVoiceBridge = VoiceBridge.shared
  /// Słownik dla rozpoznawania (np. nazwy agentów z migawki DT-5). Domyślnie pusty.
  var context: () -> [String] = { [] }
  /// R2 (D2): nagranie z mikrofonu karty idzie do agenta (`POST /api/answer {id, text}`), nie do Glauki.
  private(set) var answerTarget: String?
  /// Id pytania widocznego przy starcie nagrania; jedzie z tekstem, żeby odpowiedź nie trafiła do nowszego pytania.
  private(set) var answerRequestId: String?
  /// Tekst z dyktowania dla agenta (ustawia integrator: `WidgetController.answerText`).
  var onAnswerText: ((_ agentId: String, _ requestId: String?, _ text: String) -> Void)?
  /// R3 W2 (addytywnie): nagranie z fali kapsuły Glauki idzie do rozmowy z personą (`GlaukaPetController`), nie do
  /// dymka komendanta. `capsuleTarget` trwa od startu nagrania do tekstu albo do końca bez tekstu.
  private(set) var capsuleTarget = false
  /// `rid` nagrania kapsuły (jedzie z tekstem, żeby rozmowa przyjęła tylko tekst nagrania, które sama zaczęła).
  private(set) var capsuleRid: String?
  var onCapsuleText: ((_ text: String, _ rid: String?) -> Void)?
  /// Nagranie kapsuły skończyło się bez tekstu: zdanie z notki mikrofonu („I didn't catch that.”).
  var onCapsuleFailed: ((String) -> Void)?
  /// Decyzja końca nagrania kapsuły z poziomów (`AutoEndpoint`): mowa usłyszana, stop po ciszy, cichy koniec FOLLOW.
  var onCapsuleEndpoint: ((AutoEndpoint.Decision) -> Void)?
  /// Kliknięte nagranie kapsuły: 3 s bez mowy (autopilot etap 1, projekt §4 w. 5).
  var onCapsuleNotHearing: (() -> Void)?
  private var endpoint: AutoEndpoint?
  /// Mowa odpowiedzi Glauki skończyła się: `natural` = sama (nie przerwana klikiem, nagraniem ani nową mową).
  var onGlaukaSpeechEnd: ((_ natural: Bool) -> Void)?
  /// Moduł mówi przez most `say` (WP-GLAUKA-ROZMOWA §7.3): koniec wypowiedzi modułu (`natural`).
  var onModuleSpeechEnd: ((_ natural: Bool) -> Void)?
  private enum SpeechOwner { case none, glauka, module }
  private var speechOwner: SpeechOwner = .none
  private var speechInterrupted = false
  /// Na tę jedną wypowiedź: głos Maca zamiast chmury (ustawienie, brak klucza, limit dzienny).
  private var forceMac = false
  private var noKeyNoted = false
  private var unreadableNoted = false
  private var dayCapNotedFor: String?

  private let reader = SpeechReader()
  private let cloud = ElevenLabsSpeaker()
  private let routed: RoutedSpeech
  let speech: SpeechCoordinator
  private var testing = false
  private var port = AppConfig.paths.port
  private var installed = false

  private init() {
    routed = RoutedSpeech(apple: reader, cloud: cloud)
    speech = SpeechCoordinator(synth: routed, enabled: true, language: BoardWebConfig.language)
    routed.cloudKey = { [weak self] in
      if self?.forceMac == true { return nil }
      return CloudVoiceKey.key(voicePlugin: WidgetVoice.voiceOn, cloudVoice: WidgetSettingsStore.app.value.cloudVoice) {
        AppKeys.shared.appKey(cloudVoice: true)
      }
    }
    routed.onFinish = { [weak self] in self?.speech.finished() }
    routed.onEngine = { [weak self] engine, failure in
      guard let self, self.testing else { return }
      self.voiceTest = engine == .cloud ? .playing(.cloud) : .fellBack(failure)
    }
    routed.log = { line in log("widget.\(line)") }
    cloud.log = { line in log("widget.\(line)") }
    reader.onFinish = { [weak self] in self?.speech.finished() }
    speech.onSpeakingChange = { [weak self] on in
      guard let self else { return }
      self.speaking = on
      guard !on else { return }
      let owner = self.speechOwner, natural = !self.speechInterrupted
      self.speechOwner = .none
      self.speechInterrupted = false
      switch owner {
      case .glauka: self.onGlaukaSpeechEnd?(natural)
      case .module: self.onModuleSpeechEnd?(natural)
      case .none: break
      }
    }
    speech.log = { line in log("widget.\(line)") }
  }

  /// Dodatek Voice włączony.
  static var voiceOn: Bool { Plugins.standard.isOn(.voice) }

  /// Głos wypowiedzi Glauki. Wybór ElevenLabs przy wyłączonym głosie z chmury (`cloudVoice`) mówi głosem Maca, bo
  /// klucza wtedy nie dostaje syntezator (`CloudVoiceKey`): trasa, licznik znaków i log mówią to samo.
  static func replyVoice(_ s: WidgetSettings, hasKey: Bool) -> ReplyVoice {
    let v = ReplyVoice.resolved(s.replyVoice, hasKey: hasKey, cloudVoice: s.cloudVoice)
    return v == .cloud && !s.cloudVoice ? .mac : v
  }

  /// Rejestracja w moście głosu. Idempotentne.
  func install(port: Int) {
    self.port = port
    VoiceBridge.shared.widgetSink = self
    if !installed { log("widget.voice gotowy") }
    installed = true
    refreshDaemonInfo()
  }

  /// Język czytania z `GET /api/capabilities` (po starcie demona i na żądanie).
  func refreshDaemonInfo() {
    LocalHTTP.shared.get(port: port, path: "/api/capabilities", timeoutMs: 2000) { [weak self] r in
      guard case let .response(200, body) = r else { return }
      let lang = (try? APICapabilities.decode(body))?.commander?.voiceLanguage
      DispatchQueue.main.async {
        guard let self else { return }
        self.speech.language = lang == "en" || lang == "pl" ? lang! : BoardWebConfig.language
      }
    }
  }

  // MARK: głos (GLOS)

  /// „Test voice”: jedno zdanie w języku czytania, także przy wyłączonym czytaniu odpowiedzi (nie w trakcie nagrania).
  func testVoice() {
    guard !speech.recording else { return }
    speech.stop()
    testing = true
    voiceTest = .idle
    let locale = SpeechPolicy.locale(forLanguage: speech.language)
    let voice = SpeechPolicy.chooseVoice(locale: locale, from: routed.voices, preferred: routed.defaultVoiceID(locale: locale))
    log("widget.voice-test")
    routed.speak(VoicePaneCopy.sample(language: speech.language), voiceID: voice?.id, locale: locale)
  }

  // MARK: mikrofon (DT-8)

  /// R3 W2: fala kapsuły Glauki — pierwszy klik zaczyna nagrywanie dla rozmowy, drugi kończy i wysyła.
  /// false = klik niczego nie zaczyna ani nie kończy: mikrofon zajęty innym nagraniem (np. odpowiedzią do karty) albo
  /// jeszcze rozpoznaje poprzednie nagranie; tamto trwa, a rozmowa nie pokazuje nagrywania.
  @discardableResult
  func micClickedForCapsule(lang: String? = nil) -> Bool {
    guard mic.capsuleClickActs(ownsRecording: capsuleTarget) else { return false }
    let starting = mic.state == .idle
    if starting {
      answerTarget = nil
      capsuleTarget = true
      endpoint = AutoEndpoint(mode: .click)
    }
    let rid = String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16))
    // Przełącznik PL/EN rozmowy (projekt §4 w. 6) zamiast stałego języka tablicy.
    run(mic.click(newRid: rid, lang: VoiceLocale(language: lang ?? BoardWebConfig.language), context: context()))
    if starting { capsuleRid = mic.rid }
    return true
  }

  /// WP-GLAUKA-ROZMOWA §7.1: nasłuch po odpowiedzi (FOLLOW) — nagranie bez kliknięcia, koniec po ciszy albo cichy
  /// koniec po 6 s bez mowy. false = mikrofon zajęty.
  @discardableResult
  func startFollowForCapsule(lang: String? = nil) -> Bool {
    guard mic.state == .idle else { return false }
    answerTarget = nil
    capsuleTarget = true
    endpoint = AutoEndpoint(mode: .follow)
    let rid = String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16))
    run(mic.startAuto(newRid: rid, lang: VoiceLocale(language: lang ?? BoardWebConfig.language), context: context()))
    capsuleRid = mic.rid
    return true
  }

  /// R3 W2: kapsuła zamknięta w trakcie nagrania — nagranie anulowane bez wysyłki.
  func cancelCapsuleRecording() {
    guard capsuleTarget else { return }
    capsuleTarget = false
    capsuleRid = nil
    endpoint = nil
    run(mic.gone())
    bridge.widgetGone()
  }

  /// Klik w mikrofon karty (R2): start nagrania odpowiedzi dla `agentId`; drugi klik kończy i wysyła do agenta.
  /// Klik w trakcie nagrania (dowolny mikrofon) kończy bieżące nagranie, a cel zostaje ten z początku.
  func micClicked(answerTo agentId: String, requestId: String? = nil) {
    if mic.state == .idle { answerTarget = agentId; answerRequestId = requestId }
    let rid = String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16))
    run(mic.click(newRid: rid, lang: VoiceLocale(language: BoardWebConfig.language), context: context()))
  }

  /// Widget schowany albo wyłączony: trwające nagranie anulowane, syntezator milknie, dymek znika.
  func widgetHidden() {
    run(mic.gone())
    bridge.widgetGone()
    speech.stop()
    speech.recordingEnded()
  }

  func voiceEvent(_ event: VoiceHostEvent) {
    if capsuleTarget, case let .recording(level, ms) = event.event, event.rid == mic.rid, var e = endpoint {
      let d = e.sample(level: level, ms: ms)
      let deaf = e.checkHearing(ms: ms)
      endpoint = e
      if d != .keep { onCapsuleEndpoint?(d) }
      if deaf { onCapsuleNotHearing?() }
    }
    run(mic.receive(event))
  }

  // MARK: mowa Glauki (WP-GLAUKA-ROZMOWA §7.2)

  /// Przeczytaj krótką odpowiedź Glauki w języku rozmowy. Zwraca silnik i jednorazową notkę („Using Mac voice — …”).
  @discardableResult
  func speakGlauka(_ text: String, lang: String) -> (engine: ReplyVoiceRoute.Engine, note: String?) {
    // Bez dodatku Voice Glauka nie mówi i nie dotyka sejfu kluczy.
    guard Self.voiceOn else {
      log("widget.speech.say src=glauka engine=off chars=0")
      return (.off, nil)
    }
    let s = WidgetSettingsStore.app.value
    let key = AppKeys.shared.elevenlabs
    let voice = Self.replyVoice(s, hasKey: key.masked != nil)
    let short = SpeechPolicy.shorten(text)
    let chars = ElevenLabsTTS.cloudText(short).count
    let today = ElevenLabsBudget.workDay(Date())
    let route = ReplyVoiceRoute.decide(voice: voice, key: key, chars: chars, used: s.eleven.used(today: today))
    var note = self.note(route.note, today: today)
    guard route.engine != .off, !short.isEmpty else {
      log("widget.speech.say src=glauka engine=off chars=0")
      return (.off, note)
    }
    speechInterrupted = false
    testing = false
    forceMac = route.engine == .mac
    speechOwner = .glauka
    let ok = speech.say(short, source: .glauka, language: lang)
    forceMac = false
    if !ok { speechOwner = .none }
    let spoken = route.after(key: AppKeys.shared.elevenlabs)           // pierwszy odczyt klucza mógł właśnie odmówić
    if spoken.note != route.note, let n = self.note(spoken.note, today: today) { note = n }
    if ok, spoken.engine == .cloud {
      WidgetSettingsStore.app.update { $0.eleven = $0.eleven.adding(chars, today: today) }
    }
    log("widget.speech.say src=glauka engine=\(ok ? spoken.engine.rawValue : "off") chars=\(ok ? chars : 0)")
    return (ok ? spoken.engine : .off, note)
  }

  /// Jednorazowa notka przy mowie Glauki (brak klucza i nieczytelny klucz raz na sesję, limit raz na dzień roboczy).
  private func note(_ n: ReplyVoiceNote?, today: String) -> String? {
    switch n {
    case .noKey?:
      guard !noKeyNoted else { return nil }
      noKeyNoted = true
      log("widget.speech.cloud nokey")
    case .unreadable?:
      guard !unreadableNoted else { return nil }
      unreadableNoted = true
      log("widget.speech.cloud unreadable")
    case .dayCap?:
      guard dayCapNotedFor != today else { return nil }
      dayCapNotedFor = today
      log("widget.speech.cloud daycap")
    case nil:
      return nil
    }
    return n?.text
  }

  /// Most `say` modułu: te same zasady co mowa Glauki w widgecie (jeden `SpeechCoordinator`, nowa wypowiedź przerywa
  /// starą — także widgetu). Zwraca silnik albo nil (nic nie powiedziane).
  func speakForModule(_ text: String, lang: String) -> ReplyVoiceRoute.Engine? {
    let r = speakGlauka(text, lang: lang)
    guard r.engine != .off else { return nil }
    speechOwner = .module
    return r.engine
  }

  /// Klik w trakcie FOLLOW: nagranie trwa jako zwykłe (koniec drugim klikiem albo ciszą po mowie).
  func promoteCapsuleEndpoint() {
    guard capsuleTarget, endpoint?.mode == .follow else { return }
    endpoint = AutoEndpoint(mode: .click)
  }

  /// Ucisz mowę Glauki (głośnik, nowe nagranie, zamknięcie): koniec nie otwiera FOLLOW.
  func stopGlaukaSpeech() {
    guard speechOwner != .none || speaking else { return }
    speechInterrupted = true
    speech.stop()
  }

  func voicePrompt(active: Bool) {
    promptActive = active
  }

  private func run(_ actions: [WidgetVoiceAction]) {
    for a in actions {
      switch a {
      case .silenceSpeech:
        if speechOwner != .none { speechInterrupted = true }
        speech.recordingStarted()
      case let .start(s):
        bridge.widgetStart(s)
      case let .stop(rid):
        bridge.widgetStop(rid: rid)
      case let .cancel(rid):
        bridge.widgetCancel(rid: rid)
      case let .ask(text, cut):
        if capsuleTarget {
          let rid = capsuleRid
          capsuleTarget = false
          capsuleRid = nil
          mic.answered()
          log("widget.capsule-dictated\(cut ? " too-long" : "")")
          onCapsuleText?(text, rid)
        } else if let t = answerTarget {
          answerTarget = nil
          mic.answered()
          log("widget.answer-dictated\(cut ? " too-long" : "")")
          onAnswerText?(t, answerRequestId, text)
        } else {
          mic.answered()
        }
      }
    }
    if mic.state == .idle { answerTarget = nil }
    if mic.state == .idle && capsuleTarget {
      capsuleTarget = false
      capsuleRid = nil
      endpoint = nil
      onCapsuleFailed?(mic.notice?.text ?? "I didn't catch that.")
    }
    if mic.state == .idle || mic.state == .thinking { endpoint = nil }
    if !mic.state.busy { speech.recordingEnded() }
  }

  /// Klik w głośnik: cisza.
  func stopSpeaking() { speech.stop() }
}
