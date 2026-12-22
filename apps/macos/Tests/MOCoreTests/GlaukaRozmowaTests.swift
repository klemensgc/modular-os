// Rozmowa z sową w widgecie: wiadomość do superagenta i jego zdanie (`said`), wątek, mowa odpowiedzi, nasłuch po
// odpowiedzi (FOLLOW) z bezpiecznikami, auto-stop po ciszy, klik-stop garbu, język mowy, głos odpowiedzi (ElevenLabs /
// Mac / cisza, limit dzienny), most `say` modułu, ustawienia. Dane wyłącznie demo.
import Foundation
import Testing
@testable import MOCore

// MARK: - dane demo

enum GlaukaDemo {
  static let cid = "c_0123456789ab"

  static func said(_ id: String, _ text: String) -> EngineState.Said { EngineState.Said(id: id, text: text) }

  static let q1 = "Today Deck built the Wave 12 pitch, Invoices fixed VAT rounding, and the Wave 12 checks workflow completed. Docs is waiting for you."
  static let q2 = "Dziś Deck zbudował 3 slajdy pitchu, a Invoices poprawił zaokrąglanie VAT."
}

/// Rozmowa otwarta, wiadomość wysłana do działającej rozmowy, potem jej zdanie (zegar `now`).
/// Domyślnie pytanie głosem (odpowiedź czytana tylko po pytaniu głosem); `voice: false` = pole tekstowe.
private func answered(_ reply: String, ask: String = "What did we do today?", now: Double = 1_000,
                      voice: Bool = true, into c: inout GlaukaConversation) -> [GlaukaCapsuleEffect] {
  if !c.isOpen { _ = c.tapOwl(now: now) }
  if voice {
    _ = c.wave()
    _ = c.wave()
    _ = c.voiceText(ask, now: now)
  } else {
    _ = c.pencil()
    c.draft = ask
    _ = c.submit(now: now)
  }
  c.superagent(.running(id: "s1"), now: now)
  return c.said(GlaukaDemo.said("s1", reply), now: now + 1)
}

@Suite struct GlaukaRozmowaTests {
  // MARK: sesja dnia (§16.2)

  /// Pytanie idzie do superagenta; „Sent to your superagent.” z pigułką „Open”; cudze zdanie jest pomijane, zdanie
  /// spod tego samego id zastępuje potwierdzenie i mówi raz.
  @Test func pytanieISlowoSuperagenta() {
    var c = GlaukaConversation(conversationId: GlaukaDemo.cid)
    _ = c.tapOwl(now: 1_000)
    _ = c.wave()
    _ = c.wave()
    #expect(c.voiceText("What did we do today?", now: 1_000) == [.superagent(text: "What did we do today?", voice: true)])
    #expect(c.phase == .thinking && !c.canOpen)
    c.superagent(.running(id: "s1"), now: 1_000)
    #expect(c.reply == "Sent to your superagent." && c.phase == .reply && c.canOpen && c.awaitsSaid)
    #expect(c.said(nil, now: 1_050).isEmpty && c.said(GlaukaDemo.said("s0", "old"), now: 1_100).isEmpty)
    #expect(c.reply == SuperagentSay.sent)
    #expect(c.said(GlaukaDemo.said("s1", GlaukaDemo.q1), now: 1_200) == [.speak(text: GlaukaDemo.q1, lang: "en")])
    #expect(c.reply == GlaukaDemo.q1 && !c.awaitsSaid)
    #expect(c.said(GlaukaDemo.said("s1", "Later."), now: 2_000).isEmpty && c.reply == GlaukaDemo.q1, "raz na wysłanie")
    #expect(c.tapOpen() == [.stopSpeaking, .openSuperagent] && c.opening)
    #expect(c.tapOpen().isEmpty, "drugi klik w trakcie otwierania")
    c.opened(SuperagentSay.failed)
    #expect(!c.opening && c.note == SuperagentSay.failed)
  }

  /// Nowa rozmowa: zdanie mówi, gdzie jest odpowiedź; nie ma na co czekać ani czego otwierać.
  @Test func nowaRozmowaNieCzekaNaSlowo() {
    var c = GlaukaConversation()
    _ = c.tapOwl(now: 0)
    _ = c.pencil()
    c.draft = "Plan my day"
    #expect(c.submit(now: 10) == [.releaseText, .superagent(text: "Plan my day", voice: false)])
    c.superagent(.new, now: 20)
    #expect(c.reply == SuperagentSay.sentNew && !c.canOpen && !c.awaitsSaid)
  }

  /// Zdanie po zamknięciu dymka: wątek je pokaże przy następnym otwarciu, ale nic nie mówi na głos.
  @Test func zdaniePoZamknieciuJestCiche() {
    var c = GlaukaConversation()
    _ = c.tapOwl(now: 1_000)
    _ = c.wave()
    _ = c.wave()
    _ = c.voiceText("What waits for me?", now: 1_000)
    c.superagent(.running(id: "s1"), now: 1_000)
    _ = c.close()
    #expect(c.said(GlaukaDemo.said("s1", "Docs waits for you."), now: 2_000).isEmpty)
    _ = c.tapOwl(now: 3_000)
    #expect(c.reply == "Docs waits for you.")
  }

  /// Odmowa: zdanie w szarej linii, pytanie wraca do pola, wymiany nie ma. Przerwanie mówi to samo inaczej.
  @Test func odmowaWracaDoPola() {
    var c = GlaukaConversation()
    _ = c.tapOwl(now: 0)
    _ = c.pencil()
    c.draft = "Close Docs"
    _ = c.submit(now: 10)
    c.superagent(.refused(SuperagentSay.noClient), now: 20)
    #expect(c.phase == .typing && c.draft == "Close Docs" && c.note == SuperagentSay.noClient && c.exchanges.isEmpty)
    _ = c.submit(now: 30)
    let t = c.ticket
    #expect(c.stop().isEmpty && c.draft == "Close Docs" && c.ticket != t)
    c.superagent(.running(id: "s1"), now: 40)
    #expect(c.exchanges.isEmpty, "spóźniona odpowiedź przerwanego pytania")
  }

  @Test func lookToWymianaBezTresci() {
    var c = GlaukaConversation()
    _ = c.tapOwl(now: 0)
    #expect(c.lookSending(now: 5) == c.ticket && c.phase == .thinking)
    c.superagent(.running(id: "s1"), now: 6)
    #expect(c.you == "" && c.reply == SuperagentSay.sent)
  }

  /// Zgody słowem nie ma: „yes” po odpowiedzi to zwykła wiadomość.
  @Test func takPoOdpowiedziToZwyklaWiadomosc() {
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, now: 10_000, into: &c)
    _ = c.wave()
    _ = c.wave()
    #expect(c.voiceText("Yes.", now: 11_000) == [.superagent(text: "Yes.", voice: true)])
  }

  @Test func watekIdentyfikator() {
    #expect(GlaukaThread.isConversationId("c_0123456789ab"))
    #expect(!GlaukaThread.isConversationId("c_0123456789AB") && !GlaukaThread.isConversationId("c_0123"))
    for _ in 0..<50 { #expect(GlaukaThread.isConversationId(GlaukaThread.newId())) }
    #expect(GlaukaThread.newId(0) == "c_000000000000")
  }

  // MARK: wątek i mowa

  @Test func odpowiedzMowiSayWJezykuPytania() {
    var c = GlaukaConversation(conversationId: GlaukaDemo.cid)
    let fx = answered(GlaukaDemo.q1, into: &c)
    #expect(fx == [.speak(text: GlaukaDemo.q1, lang: "en")])
    #expect(c.reply == GlaukaDemo.q1 && c.phase == .reply)
    var p = GlaukaConversation()
    #expect(answered(GlaukaDemo.q2, ask: "Co zrobiliśmy dzisiaj?", into: &p) == [.speak(text: GlaukaDemo.q2, lang: "pl")])
    // Pytanie pisane: odpowiedź bez głosu.
    var t = GlaukaConversation()
    #expect(answered(GlaukaDemo.q1, voice: false, into: &t).isEmpty && t.reply == GlaukaDemo.q1)
  }

  @Test func watekOsiemWymianHistoriaIDwadziesciaMinut() {
    var c = GlaukaConversation(conversationId: GlaukaDemo.cid)
    for i in 0..<10 { _ = answered(GlaukaDemo.q1, ask: "Question \(i)", now: 1_000 + Double(i) * 1000, into: &c) }
    #expect(c.exchanges.count == 8 && c.exchanges.first?.you == "Question 2", "≤ 8 wymian")
    #expect(c.position?.index == 8 && c.position?.count == 8)
    c.showPrevious()
    c.showPrevious()
    #expect(c.position?.index == 6 && c.you == "Question 7" && c.browsing && !c.canOpen, "historia bez akcji")
    c.showNext()
    c.showNext()
    #expect(!c.browsing && c.position?.index == 8)
    // Zamknięcie dymku nie kończy wątku; po 20 min bez wymiany — nowy wątek.
    _ = c.close()
    _ = c.tapOwl(now: 10_000 + 60_000)
    #expect(c.exchanges.count == 8 && c.conversationId == GlaukaDemo.cid && c.phase == .reply)
    _ = c.close()
    _ = c.tapOwl(now: 10_001 + GlaukaThread.ttlMs + 1)   // ostatnia odpowiedź o 10 001
    #expect(c.exchanges.isEmpty && c.conversationId != GlaukaDemo.cid && c.phase == .choose)
    // „New chat”: nowy identyfikator, pusty dymek.
    _ = answered(GlaukaDemo.q1, into: &c)
    let before = c.conversationId
    _ = c.newChat()
    #expect(c.exchanges.isEmpty && c.conversationId != before && c.phase == .choose)
  }

  @Test func wyciszenieDoKoncaWatku() {
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, into: &c)
    #expect(c.toggleMute() == [.stopSpeaking] && c.muted)
    #expect(answered(GlaukaDemo.q2, ask: "A wczoraj?", now: 2_000, into: &c).isEmpty, "wyciszona nie mówi")
    #expect(c.toggleMute().isEmpty && !c.muted)
  }

  // MARK: nasłuch po odpowiedzi (FOLLOW) i bezpieczniki

  @Test func followPoMowieMowaWNagranieCiszaCichyKoniec() {
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, into: &c)
    #expect(c.speechFinished(keepListening: false).isEmpty, "wyłączone w ustawieniach")
    #expect(c.speechFinished(keepListening: true) == [.openFollowMic])
    let opened186 = c.followOpened()
    #expect(opened186 && c.phase == .follow && c.autoTake)
    c.followHeard()
    #expect(c.phase == .recording)
    #expect(c.silenceStop() == [.stopRecording] && c.phase == .transcribing, "cisza po mowie = stop")
    #expect(c.voiceText("And yesterday?", now: 3_000) == [.superagent(text: "And yesterday?", voice: true)])
    #expect(c.loop.autoQuestions == 1)
    c.superagent(.running(id: "s2"), now: 4_000)
    _ = c.said(GlaukaDemo.said("s2", GlaukaDemo.q1), now: 4_001)
    #expect(c.speechFinished(keepListening: true) == [.openFollowMic])
    let opened194 = c.followOpened()
    #expect(opened194)
    #expect(c.followQuiet() == [.cancelRecording] && c.phase == .reply && c.loop.emptyWindows == 1)
    #expect(c.reply != nil, "odpowiedź zostaje na ekranie")
  }

  @Test func dwaPusteOknaWylaczajaNasluch() {
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, into: &c)
    for _ in 0..<2 {
      #expect(c.speechFinished(keepListening: true) == [.openFollowMic])
      let opened204 = c.followOpened()
      #expect(opened204)
      _ = c.followQuiet()
    }
    #expect(c.speechFinished(keepListening: true).isEmpty && c.loop.offReason == "off")
    // Klik zeruje bezpieczniki.
    _ = c.wave()
    #expect(c.loop.allowsFollow)
  }

  @Test func trzyPytaniaBezDotykuWylaczajaNasluch() {
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, into: &c)
    for i in 0..<3 {
      #expect(c.speechFinished(keepListening: true) == [.openFollowMic], "pytanie \(i)")
      let opened218 = c.followOpened()
      #expect(opened218)
      c.followHeard()
      _ = c.silenceStop()
      _ = c.voiceText("And what about Docs?", now: 2_000 + Double(i))
      c.superagent(.running(id: "s2"), now: 3_000 + Double(i))
      _ = c.said(GlaukaDemo.said("s2", GlaukaDemo.q1), now: 3_500 + Double(i))
    }
    #expect(c.loop.autoQuestions == 3 && c.speechFinished(keepListening: true).isEmpty && c.loop.offReason == "cap")
  }

  @Test func halucynacjaWhisperaToPusteOkno() {
    for t in ["Dziękuję.", "Thank you.", "Thanks for watching!", "Napisy wykonane przez społeczność", "Subtitles by the team",
              "hmm", "", "  ok  "] {
      #expect(WhisperNoise.isNoise(t), "\(t)")
    }
    for t in ["yes", "send it", "nie", "And yesterday?", "Co czeka na mnie?"] { #expect(!WhisperNoise.isNoise(t), "\(t)") }
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, into: &c)
    _ = c.speechFinished(keepListening: true)
    _ = c.followOpened()
    c.followHeard()
    _ = c.silenceStop()
    #expect(c.voiceText("Thank you.", now: 2_000).isEmpty && c.phase == .reply && c.loop.emptyWindows == 1,
            "nic nie idzie do planu")
  }

  @Test func nieMowiINieSluchaNaraz() {
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, into: &c)
    // Klik w trakcie mowy (barge-in): najpierw cisza, potem nagranie.
    #expect(c.wave() == [.stopSpeaking, .startRecording])
    // FOLLOW tylko z odpowiedzi; w trakcie nagrania koniec mowy nic nie otwiera.
    #expect(c.speechFinished(keepListening: true).isEmpty)
    // Ogon: `followOpened` po zmianie stanu (np. klik) nie otwiera mikrofonu.
    var d = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, into: &d)
    _ = d.speechFinished(keepListening: true)
    _ = d.pencil()
    let opened255 = d.followOpened()
    #expect(!opened255)
    #expect(AutoEndpoint.speakerTailMs == 400 && AutoEndpoint.followWindowMs == 6000)
  }

  // MARK: auto-stop

  @Test func autoEndpointMowaCiszaLimity() {
    let loud = AutoEndpoint.level(dbfs: -30), quiet = AutoEndpoint.level(dbfs: -48)
    #expect(abs(AutoEndpoint.speechLevel - 0.2) < 1e-9, "−40 dBFS")
    var e = AutoEndpoint(mode: .click)
    // Pierwsze 250 ms pomijane (klik, ogon głośnika).
    for ms in stride(from: 0, to: 250, by: 50) { #expect(e.sample(level: loud, ms: ms) == .keep) }
    var heardAt: Int?
    for ms in stride(from: 250, through: 800, by: 50) where heardAt == nil {
      if e.sample(level: loud, ms: ms) == .heard { heardAt = ms }
    }
    #expect(heardAt == 700, "mowa > 400 ms od 250 ms")
    #expect(e.sample(level: loud, ms: 1_500) == .keep)
    #expect(e.sample(level: quiet, ms: 2_000) == .keep)
    // Autopilot etap 1: kliknięte nagranie nie kończy się ciszą po mowie (koniec drugim klikiem, Enterem, limitem).
    #expect(e.sample(level: quiet, ms: 2_700) == .keep)
    #expect(e.sample(level: quiet, ms: 10_000) == .keep, "pauza nie kończy")
    // Nasłuch po odpowiedzi (FOLLOW) po mowie dalej kończy ciszą 1,2 s.
    var fs = AutoEndpoint(mode: .follow)
    for ms in stride(from: 250, through: 800, by: 50) { _ = fs.sample(level: loud, ms: ms) }
    #expect(fs.sample(level: loud, ms: 1_500) == .keep)
    #expect(fs.sample(level: quiet, ms: 2_699) == .keep)
    #expect(fs.sample(level: quiet, ms: 2_700) == .stop, "cisza 1,2 s po mowie (FOLLOW)")
    #expect(fs.sample(level: quiet, ms: 3_000) == .keep, "decyzja raz")
    // FOLLOW bez mowy: cichy koniec po 6 s; krótki stuk nie jest mową.
    var f = AutoEndpoint(mode: .follow)
    #expect(f.sample(level: loud, ms: 300) == .keep)
    #expect(f.sample(level: quiet, ms: 500) == .keep)
    #expect(f.sample(level: quiet, ms: 5_999) == .keep)
    #expect(f.sample(level: quiet, ms: 6_000) == .quiet)
    // Kliknięte nagranie bez mowy nie kończy się po 6 s, tylko limitem 29 s.
    var k = AutoEndpoint(mode: .click)
    #expect(k.sample(level: quiet, ms: 6_000) == .keep)
    #expect(k.sample(level: quiet, ms: 29_000) == .stop)
  }

  // MARK: klik-stop garbu (§9 P0)

  @Test func drugiKlikGarbuKonczyNagranieNieAnuluje() {
    // talkVoice: rozmowa otwarta, nagranie z garbu.
    var c = GlaukaConversation()
    _ = c.tapOwl(now: 1_000)
    #expect(c.wave() == [.stopSpeaking, .startRecording])
    // Drugi klik w garb: monitor „klik poza” widzi okno widgetu i NIE zamyka rozmowy (było: close → cancel + nowy start).
    #expect(c.outsideClick(inWidget: true).isEmpty && c.phase == .recording)
    #expect(c.wave() == [.stopRecording] && c.phase == .transcribing, "stop i wysyłka")
    // Autopilot etap 1: klik gdzie indziej w trakcie nagrania NIE zamyka; zamyka Esc (anuluje nagranie).
    var d = GlaukaConversation()
    _ = d.tapOwl()
    _ = d.wave()
    #expect(d.outsideClick(inWidget: false).isEmpty && d.phase == .recording)
    #expect(d.close() == [.cancelRecording, .releaseText] && !d.isOpen, "F2-APP: Esc oddaje klawiaturę")
    // Bez nagrania klik gdzie indziej zamyka jak dotąd.
    var e = GlaukaConversation()
    _ = e.tapOwl()
    #expect(e.outsideClick(inWidget: false).isEmpty && !e.isOpen)
  }

  @Test func dymekNieGasnieWTrakcieMowyINasluchu() {
    var c = GlaukaConversation()
    _ = answered(GlaukaDemo.q1, now: 1_000, into: &c)
    let late = 1_000 + GlaukaBubbleLife.idleMs
    #expect(!GlaukaBubbleLife.shouldClose(c, speaking: true, lastHoverAt: 1_000, now: late))
    #expect(GlaukaBubbleLife.shouldClose(c, speaking: false, lastHoverAt: 1_000, now: late))
    #expect(!GlaukaBubbleLife.shouldClose(c, speaking: false, lastHoverAt: late - 1, now: late))
    _ = c.speechFinished(keepListening: true)
    _ = c.followOpened()
    #expect(!GlaukaBubbleLife.shouldClose(c, speaking: false, lastHoverAt: 1_000, now: late), "nasłuch")
  }

  // MARK: język mowy (stary demon)

  @Test func jezykZPytania() {
    #expect(SpeechLanguage.detect("Co zrobiliśmy dzisiaj?") == "pl")
    #expect(SpeechLanguage.detect("co czeka na mnie") == "pl")
    #expect(SpeechLanguage.detect("What did we do today?", fallback: "pl") == "en")
    #expect(SpeechLanguage.detect("Deck", fallback: "pl") == "pl", "remis = profil")
    #expect(SpeechLanguage.detect("", fallback: "de") == "en")
  }

  // MARK: głos odpowiedzi (§7.2, §10)

  @Test func glosOdpowiedziKluczWylacznikLimit() {
    #expect(ReplyVoice.resolved(nil, hasKey: true, cloudVoice: true) == .cloud)
    #expect(ReplyVoice.resolved(nil, hasKey: false, cloudVoice: true) == .mac)
    #expect(ReplyVoice.resolved(nil, hasKey: true, cloudVoice: false) == .mac)
    #expect(ReplyVoice.resolved(.off, hasKey: true, cloudVoice: true) == .off)
    #expect(ReplyVoiceRoute.decide(voice: .cloud, hasKey: false, chars: 80, used: 0) == ReplyVoiceRoute(engine: .mac, note: .noKey))
    #expect(ReplyVoiceRoute.decide(voice: .off, hasKey: true, chars: 80, used: 0) == ReplyVoiceRoute(engine: .off))
    #expect(ReplyVoiceRoute.decide(voice: .cloud, hasKey: true, chars: 80, used: 29_950) == ReplyVoiceRoute(engine: .mac, note: .dayCap))
    #expect(ReplyVoiceRoute.decide(voice: .cloud, hasKey: true, chars: 80, used: 29_920) == ReplyVoiceRoute(engine: .cloud))
    #expect(ReplyVoiceNote.noKey.text == "Using Mac voice — add an ElevenLabs key in Settings › Plugins › Voice")
    #expect(ElevenLabsBudget.dailyChars == 30_000)
  }

  @Test func dzienRoboczyLicznikaOdPiatej() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    let d133 = cal.date(from: DateComponents(year: 2030, month: 1, day: 16, hour: 1, minute: 33))!
    let d501 = cal.date(from: DateComponents(year: 2030, month: 1, day: 16, hour: 5, minute: 1))!
    #expect(ElevenLabsBudget.workDay(d133, calendar: cal) == "2030-01-15", "01:33 = poprzedni dzień roboczy")
    #expect(ElevenLabsBudget.workDay(d501, calendar: cal) == "2030-01-16")
    let b = ElevenLabsBudget(day: "2030-01-15", chars: 29_000)
    #expect(b.used(today: "2030-01-15") == 29_000 && b.used(today: "2030-01-16") == 0)
    #expect(b.adding(200, today: "2030-01-16") == ElevenLabsBudget(day: "2030-01-16", chars: 200))
  }

  /// Ścieżka mowy przez `RoutedSpeech` z atrapą chmury: brak klucza → Mac; klucz → chmura; błąd przed dźwiękiem →
  /// Mac; `.glauka` mówi mimo wyłączonego czytania odpowiedzi i w języku pytania.
  @Test func mowaGlaukiPrzezRoutedSpeech() {
    let apple = GlaukaFakeSynth()
    let cloud = GlaukaFakeCloud()
    let routed = RoutedSpeech(apple: apple, cloud: cloud)
    let speech = SpeechCoordinator(synth: routed, enabled: false, language: "pl")
    var key: String? = nil
    routed.cloudKey = { key }
    #expect(speech.say("Today Deck built the pitch.", source: .glauka, language: "en"))
    #expect(apple.spoken.last?.locale == "en-US" && cloud.spoken.isEmpty, "bez klucza: Mac, język pytania")
    #expect(!speech.say("Hello.", source: .reply), "readAloud wyłączone dotyczy starych odpowiedzi")
    key = "test-key-not-real"
    #expect(speech.say("Dziś Deck skończył.", source: .glauka, language: "pl"))
    #expect(cloud.spoken.last?.lang == "pl")
    cloud.finish(.failed(.network, started: false))
    #expect(apple.spoken.last?.text == "Dziś Deck skończył.", "błąd przed dźwiękiem = ten sam tekst głosem Maca")
    speech.recordingStarted()
    #expect(!speech.say("x.", source: .glauka), "R4: nie mówi w trakcie nagrania")
  }

  // MARK: most `say` modułu (§7.3)

  @Test func mostSayIFollowModulu() {
    let ok = BridgeMessage.parse(["say": ["rid": "s1abc", "text": String(repeating: "a", count: 300), "lang": "en"]])
    #expect(ok == .message(.say(.speak(rid: "s1abc", text: String(repeating: "a", count: 200), lang: "en"))))
    #expect(BridgeMessage.parse(["say": "stop"]) == .message(.say(.stop)))
    #expect(BridgeMessage.parse(["say": ["rid": "S1", "text": "x", "lang": "en"]]) == .invalid(.say, .badField))
    #expect(BridgeMessage.parse(["say": ["rid": "s1", "text": "x", "lang": "de"]]) == .invalid(.say, .badField))
    #expect(BridgeMessage.parse(["say": "start"]) == .invalid(.say, .unsupported))
    var ctx = BridgeContext(surface: .module, isMainFrame: true, fromBoardOrigin: true, msSinceModuleTouch: 60_000,
                            moduleKeyboard: false, trustedDaemon: true)
    let say = BridgeMessage.say(.speak(rid: "s1", text: "Hi.", lang: "en"))
    #expect(BridgeRules.admit(say, context: ctx) == .accept(say), "bez gestu")
    var win = ctx
    win.surface = .window
    #expect(BridgeRules.admit(say, context: win) == .refuse(say, .surface))
    // FOLLOW: `auto:true` bez dotyku tylko w oknie nasłuchu hosta.
    let start = VoiceStart(rid: "abcdefgh12", which: .ask, lang: .enUS, context: [], auto: true)
    #expect(BridgeRules.admit(.voice(.start(start)), context: ctx) == .refuse(.voice(.start(start)), .noGesture))
    ctx.autoListen = true
    #expect(BridgeRules.admit(.voice(.start(start)), context: ctx) == .accept(.voice(.start(start))))
    let plain = VoiceStart(rid: "abcdefgh12", which: .ask, lang: .enUS, context: [])
    #expect(BridgeRules.admit(.voice(.start(plain)), context: ctx) == .refuse(.voice(.start(plain)), .noGesture),
            "okno nasłuchu nie otwiera zwykłego startu")
    let parsed = BridgeMessage.parse(["voice": "start", "rid": "abcdefgh12", "which": "ask", "lang": "en-US", "context": [],
                                      "auto": true])
    #expect(parsed == .message(.voice(.start(start))))
    #expect(BridgeMessage.parse(["voice": "start", "rid": "abcdefgh12", "which": "ask", "lang": "en-US", "auto": 1])
            == .invalid(.voice, .badType))
    #expect(SayReply(rid: "s1", state: .done, engine: "cloud").script
            == #"window.__moSay && window.__moSay({"engine":"cloud","rid":"s1","state":"done"});"#)
  }

  @Test func autoStartWidgetuCichyKoniec() {
    var m = WidgetVoiceModel()
    let fx = m.startAuto(newRid: "abcdefgh12", lang: .enUS)
    #expect(fx.count == 2 && m.auto)
    guard case let .start(s)? = fx.last else { Issue.record("brak startu"); return }
    #expect(s.auto && fx.first == .silenceSpeech)
    _ = m.receive(VoiceHostEvent(rid: "abcdefgh12", which: .ask, event: .error(.nothingHeard)))
    #expect(m.state == .idle && m.notice == nil, "FOLLOW bez notki")
    #expect(m.startAuto(newRid: "x", lang: .enUS).isEmpty, "zły rid")
  }

  // MARK: ustawienia (§10)

  @Test func ustawieniaGlosuINasluchu() throws {
    var s = WidgetSettings()
    #expect(s.replyVoice == nil && !s.keepListening, "autopilot etap 1: nasłuch po odpowiedzi domyślnie wyłączony")
    s.keepListening = true
    s.replyVoice = .off
    s.keepListening = false
    s.eleven = ElevenLabsBudget(day: "2030-01-15", chars: 1234)
    let back = WidgetSettings.decode(s.encoded())
    #expect(back.replyVoice == .off && !back.keepListening && back.eleven == ElevenLabsBudget(day: "2030-01-15", chars: 1234))
    let text = String(decoding: s.encoded(), as: UTF8.self)
    #expect(!text.contains("sk_") && !text.lowercased().contains("key"), "bez klucza i treści")
    #expect(WidgetSettings.decode(Data(#"{"replyVoice":"loud","elevenChars":-3,"elevenDay":"2030-01-15"}"#.utf8)).replyVoice == nil)
    #expect(GlaukaJournalSetting.fromCapabilities(Data(#"{"commander":{"glauka":{"v":1,"journal":"off"}}}"#.utf8)) == false)
    #expect(GlaukaJournalSetting.fromCapabilities(Data(#"{"commander":{}}"#.utf8)) == nil, "stary demon")
    #expect(GlaukaJournalSetting.fromSettings(Data(#"{"settings":{"glauka":true},"glauka":{"journal":true}}"#.utf8)) == true)
    let body = try #require(try JSONSerialization.jsonObject(with: GlaukaJournalSetting.body(on: false)) as? [String: Any])
    #expect((body["glauka"] as? [String: Any])?["journal"] as? Bool == false)
    #expect(VoicePaneCopy.replyVoiceSub(.cloud, hasKey: true)
            == "The superagent's answer is sent to ElevenLabs to be read aloud. Nothing else is sent.")
  }
}

// MARK: - atrapy syntezatorów

private final class GlaukaFakeSynth: SpeechSynthesizing {
  var spoken: [(text: String, locale: String)] = []
  var voices: [SpeechVoice] { [] }
  func speak(_ text: String, voiceID: String?, locale: String) { spoken.append((text, locale)) }
  func stop() {}
}

private final class GlaukaFakeCloud: CloudSpeaking {
  var spoken: [(text: String, lang: String)] = []
  private var done: ((CloudSpeechEnd) -> Void)?
  func speak(_ text: String, language: String, key: String, done: @escaping (CloudSpeechEnd) -> Void) {
    spoken.append((text, language))
    self.done = done
  }
  func stop() {}
  func finish(_ e: CloudSpeechEnd) { done?(e) }
}
