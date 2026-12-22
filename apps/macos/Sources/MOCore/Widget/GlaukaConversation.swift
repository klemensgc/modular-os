// Rozmowa z sową w widgecie: klik w sowę albo w garb widgetu → pole (Enter wysyła, Esc zamyka) i fala (klik zaczyna
// nagrywanie, drugi klik kończy i wysyła). Wiadomość pisana albo rozpoznana z mowy idzie do superagenta poleceniem
// silnika (`.superagent` → `modularos app say`, WP-3.0 §7). Dymek: „Sent to your superagent.” z pigułką „Open”; zdanie
// superagenta (`said` w `app.json`, to samo id) zastępuje je i jest czytane głosem tylko wtedy, gdy pytanie padło
// głosem. Odmowa = zdanie w szarej linii, tekst wraca do pola (nic nie ginie). Wątek (≤ 8 wymian, 20 min bez wymiany =
// nowy) trwa po zamknięciu dymku; „‹ 2/3” przegląda poprzednie wymiany. Po odpowiedzi: mowa → koniec mowy + 400 ms →
// nasłuch 6 s (FOLLOW) → mowa = kolejna wiadomość; bezpieczniki pętli w `GlaukaLoopGuard`, halucynacje rozpoznawania
// w `WhisperNoise`. Pierwszy znak z klawiatury w trakcie nagrania kasuje nagranie i przechodzi w pisanie; klik w inne
// okno w trakcie nagrania, rozpoznawania i czekania nie zamyka rozmowy (zamyka Esc i ×); 3 s bez mowy = „I can't hear
// you” z nazwą mikrofonu; przełącznik PL/EN (`inputLang`) idzie do nagrania.
// Maszyna bez AppKit: wejścia (z zegarem ms) → stan + efekty do wykonania przez aplikację.
import Foundation

public enum GlaukaCapsulePhase: String, Equatable, Sendable {
  /// Kapsuły nie ma.
  case closed
  /// Kapsuła z ołówkiem i falą.
  case choose
  /// Pole tekstowe.
  case typing
  /// Nagrywa (fala aktywna; drugi klik albo cisza po mowie kończy).
  case recording
  /// Nagranie skończone, czeka na tekst z rozpoznawania.
  case transcribing
  /// Czeka, aż silnik przyjmie wiadomość.
  case thinking
  /// Odpowiedź w dymku (kapsuła zostaje do dalszej rozmowy).
  case reply
  /// Nasłuch po odpowiedzi (FOLLOW, 6 s): mikrofon otwarty, mowa przechodzi w nagranie.
  case follow
}

public enum GlaukaCapsuleEffect: Equatable, Sendable {
  case startRecording
  case stopRecording
  case cancelRecording
  /// Wiadomość do superagenta; `voice` = padła głosem.
  case superagent(text: String, voice: Bool)
  /// Pole tekstowe dostaje klawiaturę (panel staje się kluczowy).
  case focusText
  /// Klawiatura oddana (panel przestaje być kluczowy).
  case releaseText
  /// Przeczytaj odpowiedź (`say` albo skrót `reply`) w języku rozmowy.
  case speak(text: String, lang: String)
  /// Ucisz mowę (nagranie, wyciszenie, zamknięcie).
  case stopSpeaking
  /// Po końcu mowy + 400 ms otwórz nasłuch FOLLOW (aplikacja odmierza ogon i woła `followOpened`).
  case openFollowMic
  /// „Open” pod wiadomością: rozmowa superagenta.
  case openSuperagent
}

/// Wątek rozmowy (§4): identyfikator `c_` + 12 hex, 8 wymian, 20 min bez wymiany = nowy wątek.
public enum GlaukaThread {
  public static let maxExchanges = 8
  public static let ttlMs: Double = 20 * 60 * 1000

  /// `^c_[0-9a-f]{12}$` (bajt po bajcie, jak identyfikatory mostu).
  public static func isConversationId(_ s: String) -> Bool {
    let b = Array(s.utf8)
    guard b.count == 14, b[0] == 0x63, b[1] == 0x5F else { return false }
    return b[2...].allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
  }

  /// Nowy identyfikator z 48 bitów losowych.
  public static func newId(_ random: UInt64 = UInt64.random(in: 0...UInt64.max)) -> String {
    let hex = String(random & 0xFFFF_FFFF_FFFF, radix: 16)
    return "c_" + String(repeating: "0", count: max(0, 12 - hex.count)) + hex
  }
}

/// Jedna wymiana wątku: wiadomość człowieka i zdanie superagenta.
public struct GlaukaExchange: Equatable, Sendable {
  public var you: String
  /// Chwila odpowiedzi (ms).
  public var at: Double
  /// „Sent to your superagent.”, potem jego zdanie.
  public var say: String?
  public var lang: String
  /// Id wypowiedzi, na której zdanie czekamy; nil = nic nie wróci albo już wróciło.
  public var sayId: String?
  /// Padła głosem: zdanie superagenta też jest czytane.
  public var voice = false
  /// Pigułka „Open” (wiadomość poszła do działającej rozmowy).
  public var opens = false

  public init(you: String, at: Double, say: String?, lang: String) {
    self.you = you
    self.at = at
    self.say = say
    self.lang = lang
  }
}

public struct GlaukaConversation: Equatable, Sendable {
  public private(set) var phase: GlaukaCapsulePhase = .closed
  public var draft = ""
  /// Wątek (§4).
  public private(set) var conversationId: String
  public private(set) var exchanges: [GlaukaExchange] = []
  /// Pytanie w drodze (dymek pokazuje je nad „Thinking…”).
  public private(set) var pending: String?
  /// Chwila wysłania pytania w drodze (ms; 0 = nieznana): linia „Thinking… 12 s” liczy od niej.
  public private(set) var thinkingSince: Double = 0
  /// Przeglądana wymiana (indeks w `exchanges`); nil = najnowsza.
  public private(set) var viewing: Int?
  /// „Open” kliknięte: rozmowa się otwiera.
  public private(set) var opening = false
  /// Jedna szara linia: błąd albo wynik akcji („Sent to Invoices.”).
  public private(set) var note: String?
  /// Głośnik w dymku: cisza do końca wątku.
  public private(set) var muted = false
  /// Bezpieczniki nasłuchu po odpowiedzi.
  public private(set) var loop = GlaukaLoopGuard()
  /// Bieżące nagranie zaczął FOLLOW (bez kliknięcia).
  public private(set) var autoTake = false
  /// Jednorazowa notka głosu („Using Mac voice — …”).
  public private(set) var voiceNote: String?
  /// Ostatnia wymiana (ms) — do 20 min ważności wątku.
  public private(set) var lastAt: Double = 0
  /// Język nagrania (przełącznik PL/EN w polu): `pl` | `en`, domyślnie język z ustawień.
  public private(set) var inputLang: String
  /// Pytanie w drodze padło głosem (odpowiedź czytana tylko wtedy).
  public private(set) var askedByVoice = false
  /// „I can't hear you” w trakcie bieżącego nagrania (nagranie trwa).
  public private(set) var hearWarning: String?
  /// Pierwszy znak skasował nagranie (linia pod polem: „Mic is off while you type”, makieta 02).
  public private(set) var micOffByTyping = false
  /// Numer pytania w drodze: rośnie przy każdym pytaniu i przy jego przerwaniu. Odpowiedź, która wraca z innym numerem,
  /// należy do przerwanego pytania i aplikacja ją pomija.
  public private(set) var ticket = 0
  public init(conversationId: String = GlaukaThread.newId(), inputLang: String = "en") {
    self.conversationId = GlaukaThread.isConversationId(conversationId) ? conversationId : GlaukaThread.newId()
    self.inputLang = GlaukaConversation.validLang(inputLang)
  }

  /// `pl` albo `en` (wszystko inne → `en`).
  public static func validLang(_ l: String) -> String { l.lowercased().hasPrefix("pl") ? "pl" : "en" }

  /// Przełącznik PL/EN. W trakcie nagrania nowy język obowiązuje od następnego nagrania (bieżące trwa).
  public mutating func toggleLang() {
    inputLang = inputLang == "pl" ? "en" : "pl"
    loop.touched()
  }

  /// Język z ustawień (przy otwarciu rozmowy, gdy właściciel nie przełączał w tej rozmowie).
  public mutating func setInputLang(_ l: String) { inputLang = GlaukaConversation.validLang(l) }

  public var isOpen: Bool { phase != .closed }

  /// Wcześniejsze wymiany wątku nad bieżącą (najstarsza pierwsza): w czasie myślenia wszystkie, inaczej bez ostatniej,
  /// którą pokazuje odpowiedź z akcjami. Rozmowa w widżecie przewija je w jednym widoku.
  public var history: [GlaukaExchange] {
    phase == .thinking || pending != nil ? exchanges : Array(exchanges.dropLast())
  }

  /// Wymiana w dymku (przeglądana albo najnowsza).
  public var shown: GlaukaExchange? {
    if let v = viewing, exchanges.indices.contains(v) { return exchanges[v] }
    return exchanges.last
  }

  /// „2/3” — pozycja przeglądanej wymiany (nil przy jednej wymianie).
  public var position: (index: Int, count: Int)? {
    guard exchanges.count > 1 else { return nil }
    let i = (viewing.flatMap { exchanges.indices.contains($0) ? $0 : nil } ?? exchanges.count - 1) + 1
    return (i, exchanges.count)
  }

  /// Przeglądana jest starsza wymiana (akcje i zgoda słowem dotyczą tylko najnowszej).
  public var browsing: Bool { viewing != nil && viewing != exchanges.count - 1 }

  /// Ostatnia wiadomość właściciela (pytanie w drodze albo pytanie pokazanej wymiany).
  public var you: String? { pending ?? (phase == .thinking ? nil : shown?.you) }
  /// Odpowiedź w dymku.
  public var reply: String? { phase == .thinking ? nil : shown?.say }
  /// „Open” pod najnowszą wymianą (przeglądanie starszej = bez akcji).
  public var canOpen: Bool { phase != .thinking && !browsing && exchanges.last?.opens == true }
  /// Język rozmowy (ostatniej odpowiedzi).
  public var lang: String { exchanges.last?.lang ?? "en" }

  /// Podpowiedź w polu / nagłówek kapsuły.
  public var prompt: String { "Ask your superagent" }

  // MARK: otwieranie

  /// Mikrofon pracuje dla tej rozmowy: nagranie, nasłuch albo rozpoznawanie nagranego.
  private var holdsMic: Bool { phase == .recording || phase == .follow || phase == .transcribing }

  /// Klik w sowę. Zamknięta rozmowa: kapsuła; z `listen` (ustawienie „Click starts listening”, domyślnie tak) od razu
  /// nagranie i kursor w polu. Otwarta: z `listen` klik zaczyna albo kończy nagranie (drugi klik wysyła), w trakcie
  /// rozpoznawania i myślenia nic nie robi; bez `listen` — jak dotąd zamyka. Wątek starszy niż 20 min → nowy.
  public mutating func tapOwl(now: Double = 0, listen: Bool = false) -> [GlaukaCapsuleEffect] {
    if phase != .closed {
      guard listen else { return close() }
      switch phase {
      case .transcribing, .thinking: return []
      case .recording: return wave()
      case .choose, .typing, .reply, .follow:
        let fx = wave()
        return phase == .recording ? fx.filter { $0 != .releaseText } + [.focusText] : fx
      case .closed: return []
      }
    }
    expireIfStale(now: now)
    note = nil
    viewing = nil
    loop.touched()
    phase = exchanges.isEmpty ? .choose : .reply
    guard listen else { return [] }
    return wave() + [.focusText]
  }

  /// Pierwszy znak z klawiatury w trakcie klikniętego nagrania: nagranie anulowane, kapsuła w pisaniu, tekst pola
  /// (z tym znakiem) zostaje. W innych fazach to zwykła zmiana szkicu.
  public mutating func typedWhileRecording(_ text: String) -> [GlaukaCapsuleEffect] {
    draft = text
    guard phase == .recording || phase == .follow, !text.isEmpty else { return [] }
    phase = .typing
    autoTake = false
    hearWarning = nil
    micOffByTyping = true
    note = nil
    loop.touched()
    return [.cancelRecording, .focusText]
  }

  /// 3 s bez mowy od startu nagrania (`AutoEndpoint.notHearing`): zdanie z nazwą mikrofonu, nagranie trwa.
  public mutating func notHearing(device: String?) {
    guard phase == .recording, !autoTake else { return }
    hearWarning = GlaukaConversation.cantHear(device: device)
  }

  /// „I can't hear you · Desk Mic USB” — mieści się w polu kapsuły (300 pt); bez nazwy: „· check the mic”.
  public static func cantHear(device: String?) -> String {
    let d = device?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return "I can't hear you · " + (d.isEmpty ? "check the mic" : String(d.prefix(18)))
  }

  /// „New chat”: nowy wątek, pusty dymek. Nagranie starego wątku (także rozpoznawane) jest anulowane: jego tekst nie
  /// trafia do nowego.
  public mutating func newChat(id: String = GlaukaThread.newId()) -> [GlaukaCapsuleEffect] {
    var fx: [GlaukaCapsuleEffect] = []
    if holdsMic { fx.append(.cancelRecording) }
    fx.append(.stopSpeaking)
    let open = phase != .closed
    let next = ticket + 1
    self = GlaukaConversation(conversationId: id)
    ticket = next
    phase = open ? .choose : .closed
    return fx
  }

  public mutating func pencil() -> [GlaukaCapsuleEffect] {
    loop.touched()
    switch phase {
    case .choose, .reply:
      phase = .typing
      note = nil
      return [.focusText]
    case .follow:
      phase = .typing
      autoTake = false
      return [.cancelRecording, .focusText]
    case .typing:
      return [.focusText]
    default:
      return []
    }
  }

  /// Fala (albo garb): klik zaczyna nagrywanie (ucisza mowę: barge-in), drugi klik kończy i wysyła.
  public mutating func wave() -> [GlaukaCapsuleEffect] {
    loop.touched()
    switch phase {
    case .choose, .typing, .reply:
      let wasTyping = phase == .typing
      micOffByTyping = false
      phase = .recording
      autoTake = false
      note = nil
      hearWarning = nil
      return (wasTyping ? [.releaseText] : []) + [.stopSpeaking, .startRecording]
    case .follow:
      // Klik w trakcie nasłuchu: to samo nagranie trwa jako zwykłe (koniec drugim klikiem albo ciszą).
      phase = .recording
      autoTake = false
      return []
    case .recording:
      phase = .transcribing
      hearWarning = nil
      return [.stopRecording]
    default:
      return []
    }
  }

  /// Klik w okno widgetu (skorupa, garb) przy otwartej rozmowie NIE zamyka jej (§9, P0 klik-stop): garb sam prowadzi
  /// nagranie. Klik gdzie indziej poza sową i dymkiem — zamyka (jak Esc).
  /// Autopilot etap 1 (projekt §4 w. 3): w trakcie nagrania, nasłuchu, rozpoznawania i myślenia klik w inne okno
  /// nie zamyka rozmowy — zamyka Esc i ×.
  public mutating func outsideClick(inWidget: Bool) -> [GlaukaCapsuleEffect] {
    guard isOpen, !inWidget else { return [] }
    switch phase {
    case .recording, .transcribing, .thinking, .follow: return []
    default: return close()
    }
  }

  /// Enter w polu tekstowym. W trakcie klikniętego nagrania (pole puste) Enter kończy nagranie i wysyła.
  public mutating func submit(now: Double = 0) -> [GlaukaCapsuleEffect] {
    if phase == .recording, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return wave()
    }
    guard phase == .typing else { return [] }
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return [] }
    draft = ""
    micOffByTyping = false
    loop.touched()
    askedByVoice = false
    return [.releaseText] + send(text, now: now)
  }

  /// Tekst z rozpoznawania mowy (po drugim kliku fali, ciszy albo z FOLLOW).
  public mutating func voiceText(_ text: String, now: Double = 0) -> [GlaukaCapsuleEffect] {
    guard phase == .transcribing || phase == .recording || phase == .follow else { return [] }
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if autoTake {
      autoTake = false
      // Z FOLLOW: szum, halucynacja albo jedno słowo = puste okno (nic nie idzie do planu).
      if WhisperNoise.isNoise(t) {
        loop.emptyWindow()
        phase = exchanges.isEmpty ? .choose : .reply
        return []
      }
      loop.autoQuestion()
    }
    guard !t.isEmpty else {
      phase = exchanges.isEmpty ? .choose : .reply
      if exchanges.isEmpty { note = "I didn't catch that." }
      return []
    }
    askedByVoice = true
    hearWarning = nil
    return send(t, now: now)
  }

  /// Nagranie się nie udało (brak zgody, brak mowy, błąd silnika): jedno zdanie, kapsuła zostaje. Z FOLLOW — cicho.
  public mutating func voiceFailed(_ sentence: String) {
    guard phase == .recording || phase == .transcribing || phase == .follow else { return }
    let quiet = autoTake || phase == .follow
    autoTake = false
    hearWarning = nil
    phase = exchanges.isEmpty ? .choose : .reply
    if quiet { loop.emptyWindow() } else { note = sentence }
  }

  private mutating func send(_ text: String, now: Double) -> [GlaukaCapsuleEffect] {
    expireIfStale(now: now)
    ticket += 1
    pending = text
    thinkingSince = now
    note = nil
    viewing = nil
    phase = .thinking
    return [.superagent(text: text, voice: askedByVoice)]
  }

  private mutating func expireIfStale(now: Double) {
    guard !exchanges.isEmpty, now > 0, lastAt > 0, now - lastAt > GlaukaThread.ttlMs else { return }
    conversationId = GlaukaThread.newId()
    exchanges = []
    viewing = nil
    muted = false
  }

  // MARK: odpowiedzi

  /// Los wiadomości: przyjęta (do działającej albo nowej rozmowy) = wymiana z jednym zdaniem; odmowa = zdanie w szarej
  /// linii, a pytanie wraca do pola (chyba że stoi w nim już nowy tekst). Pole NIE przejmuje wtedy klawiatury: człowiek
  /// może już pisać gdzie indziej. Ponowienie to klik w pole i `↵`.
  public mutating func superagent(_ r: SuperagentSay, now: Double = 0) {
    guard phase == .thinking else { return }
    let you = pending ?? ""
    pending = nil
    note = nil
    if case let .refused(sentence) = r {
      if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = you }
      note = sentence
      phase = .typing
      return
    }
    var ex = GlaukaExchange(you: you, at: now, say: r.sentence, lang: SpeechLanguage.detect(you, fallback: inputLang))
    if case let .running(id) = r { ex.sayId = id; ex.opens = true }
    ex.voice = askedByVoice
    exchanges.append(ex)
    if exchanges.count > GlaukaThread.maxExchanges { exchanges.removeFirst(exchanges.count - GlaukaThread.maxExchanges) }
    lastAt = now
    viewing = nil
    phase = .reply
  }

  /// Look: ta sama wymiana co wiadomość z pola, bez treści człowieka. Numer dla `superagent`.
  public mutating func lookSending(now: Double = 0) -> Int {
    askedByVoice = false
    _ = send("", now: now)
    return ticket
  }

  /// Jakieś zdanie superagenta jeszcze nie wróciło.
  public var awaitsSaid: Bool { exchanges.contains { $0.sayId != nil } }

  /// Zdanie superagenta zastępuje „Sent to your superagent.” przy swojej wiadomości (raz). Głos tylko przy pytaniu
  /// głosem i bez wyciszenia.
  public mutating func said(_ s: EngineState.Said?, now: Double = 0) -> [GlaukaCapsuleEffect] {
    guard let s, let i = exchanges.firstIndex(where: { $0.sayId == s.id }) else { return [] }
    exchanges[i].sayId = nil
    exchanges[i].say = s.text
    exchanges[i].lang = SpeechLanguage.detect(s.text, fallback: exchanges[i].lang)
    lastAt = max(lastAt, now)
    guard exchanges[i].voice, !muted, phase != .closed else { return [] }
    return [.speak(text: s.text, lang: exchanges[i].lang)]
  }

  /// „esc stop” w trakcie myślenia: czekanie przerwane (odpowiedź trasy zostanie pominięta), prośba wraca do pola,
  /// jedno zdanie w szarej linii. Pole nie przejmuje klawiatury (jak po błędzie): ponowienie to klik w pole i `↵`.
  public mutating func stop() -> [GlaukaCapsuleEffect] {
    guard phase == .thinking else { return [] }
    ticket += 1
    if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let p = pending { draft = p }
    pending = nil
    note = lang == "pl" ? "Przerwane. Superagent mógł już to dostać." : "Stopped. Your superagent may already have it."
    phase = .typing
    loop.touched()
    return []
  }

  /// Linia czekania: „Thinking…”, a po 8 s z sekundami („Thinking… 23 s”) — widać, że wysyłka trwa.
  public func thinkingLine(now: Double) -> String {
    guard phase == .thinking, thinkingSince > 0, now - thinkingSince >= 8_000 else { return "Thinking…" }
    return "Thinking… \(Int((now - thinkingSince) / 1000)) s"
  }

  // MARK: mowa i nasłuch

  /// Mowa odpowiedzi skończyła się sama (nie przerwana): FOLLOW, gdy wolno (`keepListening`, bezpieczniki). Aplikacja odmierza 400 ms ogona i woła `followOpened`.
  public mutating func speechFinished(keepListening: Bool) -> [GlaukaCapsuleEffect] {
    guard phase == .reply, keepListening, loop.allowsFollow, !opening, !browsing else { return [] }
    return [.openFollowMic]
  }

  /// Ogon minął: mikrofon się otwiera (nagranie z `auto`). false = stan się zmienił, nie otwierać.
  public mutating func followOpened() -> Bool {
    guard phase == .reply, loop.allowsFollow else { return false }
    phase = .follow
    autoTake = true
    return true
  }

  /// FOLLOW usłyszał mowę: nagranie trwa jako pytanie (auto-stop po ciszy).
  public mutating func followHeard() {
    guard phase == .follow else { return }
    phase = .recording
  }

  /// FOLLOW bez mowy przez 6 s: cichy koniec, odpowiedź zostaje.
  public mutating func followQuiet() -> [GlaukaCapsuleEffect] {
    guard phase == .follow else { return [] }
    autoTake = false
    loop.emptyWindow()
    phase = .reply
    return [.cancelRecording]
  }

  /// Nagranie skończone ciszą po mowie (auto-stop): jak drugi klik.
  public mutating func silenceStop() -> [GlaukaCapsuleEffect] {
    guard phase == .recording else { return [] }
    phase = .transcribing
    return [.stopRecording]
  }

  /// Głośnik w dymku: cisza do końca wątku (i z powrotem).
  public mutating func toggleMute() -> [GlaukaCapsuleEffect] {
    muted.toggle()
    loop.touched()
    return muted ? [.stopSpeaking] : []
  }

  public mutating func setVoiceNote(_ s: String?) { voiceNote = s }

  // MARK: historia

  /// „‹”: poprzednia wymiana wątku.
  public mutating func showPrevious() {
    guard exchanges.count > 1 else { return }
    let cur = viewing ?? exchanges.count - 1
    viewing = max(0, cur - 1)
    loop.touched()
  }

  /// „›”: następna (ostatnia = wróć do bieżącej).
  public mutating func showNext() {
    guard let v = viewing else { return }
    viewing = v + 1 >= exchanges.count - 1 ? nil : v + 1
    loop.touched()
  }

  // MARK: akcje

  /// Klik w „Open”.
  public mutating func tapOpen() -> [GlaukaCapsuleEffect] {
    loop.touched()
    guard !opening, canOpen else { return [] }
    opening = true
    note = nil
    return [.stopSpeaking, .openSuperagent]
  }

  /// Wynik „Open”: zdanie w szarej linii (nil = otwarte).
  public mutating func opened(_ sentence: String?) {
    opening = false
    note = sentence
  }

  /// Esc, „×”, klik poza albo drugi klik w sowę. Wątek zostaje (20 min), dymek znika. Pole z kursorem (pisanie
  /// i kliknięte nagranie) oddaje klawiaturę poprzedniemu oknu (F2-APP: Esc → `releaseKey`).
  public mutating func close() -> [GlaukaCapsuleEffect] {
    var fx: [GlaukaCapsuleEffect] = []
    if phase == .recording || phase == .follow { fx.append(.cancelRecording) }
    if phase == .typing || (phase == .recording && !autoTake) { fx.append(.releaseText) }
    micOffByTyping = false
    if phase == .reply || phase == .follow || phase == .thinking { fx.append(.stopSpeaking) }
    if phase == .thinking {
      pending = nil
      ticket += 1
    }
    phase = .closed
    note = nil
    viewing = nil
    autoTake = false
    hearWarning = nil
    draft = ""
    return fx
  }
}

/// Kiedy dymek rozmowy gaśnie sam (§9): nigdy, dopóki trwa mowa, nasłuch, nagranie, czekanie; poza
/// tym po 2 min bez kursora nad dymkiem.
public enum GlaukaBubbleLife {
  public static let idleMs: Double = 120_000

  public static func shouldClose(_ c: GlaukaConversation, speaking: Bool, lastHoverAt: Double, now: Double) -> Bool {
    guard c.isOpen, !speaking, !c.opening else { return false }
    switch c.phase {
    case .recording, .transcribing, .thinking, .follow, .typing: return false
    default: return now - lastHoverAt >= idleMs
    }
  }
}
