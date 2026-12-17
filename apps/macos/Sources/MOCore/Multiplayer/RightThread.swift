// Wątek rozmowy z jedną osobą w powierzchni People pod wcięciem jako dane: odczyt `GET thread/{peerId}` (jeden odczyt
// na cały wątek, z pełnymi tekstami obu stron), rozkład na dymki, separatory dni i linie stanu. Czysta logika bez AppKit; rysunek: `RightSurfacePeopleView` (aplikacja), sterowanie:
// `RightPeopleDriver`, zgoda na wpisy próśb: `RightThreadConsent`.
//
// Etap 3 (MULTIPLAYER-OD-NOWA §2.4–2.6): pod moją ostatnią wiadomością jedna linia stanu, która mówi prawdę
// (`Sent → Delivered → Sam’s agent started → Working 2 min → Answered`; przy czekaniu przyczyna z etapu 1 i że
// wiadomość czeka); zanim przyjdzie odpowiedź agenta, po ich stronie stoi dymek-zastępca z metką i tą linią (jeden
// sygnał naraz, linia pod moją wiadomością wtedy nie stoi); odpowiedź to dymek z jedną linią nadawcy („Sam’s agent”,
// „Your agent”); zakryty fragment to „•••” i „1 item hidden · Show” (oryginał zna tylko pamięć aplikacji nadawcy);
// prośby przychodzące stoją jako wpisy rozmowy (`.request`: Let my agent answer · Always for Nora · Decline; szkic:
// Send · Edit · Don’t send; „nie wiem”: Answer yourself), praca agenta tutaj jako wpis ze Show i Stop; brak Claude Code
// po stronie odpowiadającej jest nazwany jedną linią.
// WP-SUPERAGENT-CC: pytanie Superagenta ma nad dymkiem „Your Superagent asked” (`via: "superagent"`), pod odpowiedzią
// drugiej strony stoi „Continue in Superagent” i „Copy” (dawna lista sesji pod odpowiedzią znika), a osoba ze starszą wersją
// (`agentAnswers: false`) ma jedno zdanie, że jej agent jeszcze nie odpowie.
// Etap 4 (`/ask`): prośba agenta tego Maca czekająca na „Send” jest wpisem rozmowy w tym samym stylu (`.askSend`:
// kto chce wysłać, tekst, Send · Not now); pytanie zadane z sesji ma nad dymkiem linię nadawcy („You asked from
// Claude · api”), a odpowiedź oddana poleceniu dopisek „returned to Claude” w linii nadawcy odpowiedzi.
//
// Zasady, których pilnuje (testy w `RightThreadTests`):
//   · stan pod moją wiadomością bierze się wyłącznie ze stanu wiersza, który przyszedł przez sieć (`queued`,
//     `delivered`, `seen`, `working`, odpowiedź, odmowa…); szkicowanie po drugiej stronie niczego nie wysyła, więc
//     wątek nie ma stanu „pisze” ani żadnego słowa dla stanu, którego nie zna (nieznany stan = brak linii);
//   · gdy moja ostatnia wiadomość czeka, a usługa zna przyczynę (`wait {why, reason}` wiersza, stan pary z `GET peers`),
//     zamiast „Sending…” stoi jedna linia przyczyny (`MPWaitCause`: Mac uśpiony, aplikacja zamknięta, połączenie do
//     odnowienia, aktualizacja) z dopiskiem, że wiadomość czeka, a przy naprawie jeden przycisk (Reconnect, „Ask … to
//     update”); bez przyczyny neutralne „Sending…”. Stan pary, który nie minie sam, stoi też na końcu rozmowy;
//   · `allowed` to „Allowed · waiting for <imię>’s agent” (z blokadą sesji tam: „… agent is busy”), nigdy „Working”,
//     zanim prompt wpisano;
//   · znaczek „written with their agent” stoi wyłącznie przy odpowiedzi z `answer.viaAgent == true`;
//   · tekst drugiej strony (pytanie, odpowiedź, linia odmowy, nazwa) to dane: bez znaków sterujących i zmiany kierunku
//     pisma, pokazany w całości (zawijany), nic z niego nie jest wykonywane;
//   · „Continue in Superagent” niczego nie wkleja: klik woła trasę sesji dnia (`from: "answer"`), która wpisuje stałą
//     linię `[modularOS] …` (treść odpowiedzi wraca tylko przez `ask --wait` w trybie bezpiecznym, §4.4–4.5).
import Foundation

/// `GET /api/multiplayer/thread/{peerId}`: rozmowa z jedną parą, od najstarszej do najnowszej.
public struct MPThread: Decodable, Equatable, Sendable {
  public struct Answer: Decodable, Equatable, Sendable {
    public var text: String
    public var truncated: Bool
    public var masked: Int?
    /// Chwila odpowiedzi (nil = nieznana).
    public var at: Double?
    /// Odpowiedź wysłano, gdy dla tej wiadomości istniał gotowy szkic agenta (starsza usługa: brak pola).
    public var viaAgent: Bool?
    /// Dokąd odpowiedź wróciła jako wynik `ask --wait` (`superagent` = sesja dnia, `session` = inna sesja Claude Code);
    /// nil = nie wróciła (czeka w People) albo starsza usługa (§10.4).
    public var returned: String?
    public init(text: String, truncated: Bool = false, masked: Int? = 0, at: Double?, viaAgent: Bool? = false,
                returned: String? = nil) {
      self.text = text; self.truncated = truncated; self.masked = masked; self.at = at; self.viaAgent = viaAgent
      self.returned = returned
    }
  }

  public struct Item: Decodable, Equatable, Sendable {
    public var id: String
    /// `out` = moja wiadomość, `in` = ich.
    public var dir: String
    public var kind: String
    /// Moja wiadomość: skąd wyszła (`people` = pole People, `superagent` = sesja dnia, `session` = inna sesja Claude
    /// Code, `codex`); nil = starsza usługa (§10.4).
    public var via: String?
    /// Pytanie Superagenta wysłane do starszej wersji jako zwykła wiadomość z prośbą o aktualizację (§5.2).
    public var asUpdate: Bool?
    public var quote: String
    /// `out`: utworzenie, `in`: doręczenie (ms).
    public var at: Double
    public var state: String
    public var ladder: [MultiplayerOutboxRow.Step]?
    public var declineText: String?
    /// Stan przerwania po stronie rozmówcy. Starsza usługa nie wysyła tego pola.
    public var stop: String?
    /// Tylko otwarta przychodząca: czas do wygaśnięcia w chwili odczytu.
    public var remainingMs: Double?
    public var answer: Answer?
    /// Etap 1, opcjonalne (starsza usługa ich nie podaje): dlaczego wiadomość czeka (`{why, reason}`), termin decyzji
    /// tamtego Maca i znacznik `note` (`update` = prośba o aktualizację modularOS).
    public var wait: MultiplayerOutboxRow.Wait?
    public var decideBy: Double?
    public var note: String?
    /// Etap 2, opcjonalne: odpowiada agent drugiej strony (`queued`/`working`/`review`/`needs-owner`).
    /// `stage` jest `null` poza stanem `allowed` (odpowiedź, odmowa, błąd) — wtedy samo `agent` mówi tylko, że
    /// odpowiadał agent; nieopcjonalny `stage` wywracał dekodowanie całego wątku.
    public struct Agent: Decodable, Equatable, Sendable { public var stage: String?; public var since: Double? }
    public var agent: Agent?
    /// Etap 3, opcjonalne: zakryte fragmenty mojej wiadomości („1 item hidden”), nazwany powód końca, gest, który czeka
    /// tutaj (`decide`, `start`, `reply`, `send`; `send` przy mojej pozycji `needs-send` = prośba agenta tego Maca
    /// czeka na „Send”), kto odpowiada tutaj (metka sesji) i od kiedy trwa praca.
    public var hidden: Int?
    public var reason: String?
    public var needs: String?
    public struct Executor: Decodable, Equatable, Sendable {
      public var kind: String
      public var session: String?
      /// Etykieta folderu sesji (`claude-session`, WP-MP6).
      public var project: String?
      public init(kind: String, session: String? = nil, project: String? = nil) { self.kind = kind; self.session = session; self.project = project }
    }
    public var executor: Executor?
    public var workingAt: Double?
    /// WP-MP6, opcjonalne (przychodzące): skąd szkic odpowiedzi.
    public var source: MPAnswerSource?
    /// Etap 4, opcjonalne: o to zapytał agent sesji tego Maca (`/ask` wpisane przez człowieka albo prośba agenta).
    /// Prośba czekająca na „Send” to osobny wiersz (`state: "needs-send"`, `needs: "send"`, id `mpa_…`) z `masked`
    /// i `confirm`. `masked` (ile fragmentów zakryje maska przy wysyłce) to nie `hidden` (ile zakryła przy wysłanej).
    public struct Ask: Decodable, Equatable, Sendable {
      public var by: String
      public var session: String?
      public var typed: Bool
      public var returned: Bool
      public var masked: Int?
      public var confirm: String?
      public init(by: String = "claude", session: String?, typed: Bool, returned: Bool = false, masked: Int? = nil, confirm: String? = nil) {
        self.by = by; self.session = session; self.typed = typed; self.returned = returned; self.masked = masked; self.confirm = confirm
      }
    }
    public var ask: Ask?
    public init(id: String, dir: String, kind: String = "ask-person", quote: String, at: Double, state: String,
                ladder: [MultiplayerOutboxRow.Step]? = nil, declineText: String? = nil, remainingMs: Double? = nil,
                answer: Answer? = nil, wait: MultiplayerOutboxRow.Wait? = nil, decideBy: Double? = nil, note: String? = nil,
                agent: Agent? = nil, hidden: Int? = nil, reason: String? = nil, needs: String? = nil, executor: Executor? = nil,
                workingAt: Double? = nil, ask: Ask? = nil, source: MPAnswerSource? = nil, via: String? = nil,
                asUpdate: Bool? = nil) {
      self.id = id; self.dir = dir; self.kind = kind; self.quote = quote; self.at = at; self.state = state
      self.via = via; self.asUpdate = asUpdate
      self.ladder = ladder; self.declineText = declineText; self.remainingMs = remainingMs; self.answer = answer
      self.wait = wait; self.decideBy = decideBy; self.note = note; self.agent = agent; self.hidden = hidden
      self.reason = reason; self.needs = needs; self.executor = executor; self.workingAt = workingAt; self.ask = ask
      self.source = source
    }
    public var mine: Bool { dir == "out" }
  }

  public var peerId: String
  public var displayName: String?
  public var items: [Item]
  /// Są starsze wymiany niż pokazane.
  public var more: Bool
  /// Etap 3, opcjonalne: dlaczego agent, który odpowiada, nie może tutaj ruszyć (`no-claude`, `not-in-beta`); usługa
  /// podaje to tylko przy „Always allow” albo czekającej decyzji.
  public var agentBar: String?
  public init(peerId: String, displayName: String?, items: [Item], more: Bool = false, agentBar: String? = nil) {
    self.peerId = peerId; self.displayName = displayName; self.items = items; self.more = more; self.agentBar = agentBar
  }
}

extension MultiplayerDecode {
  public static func thread(_ d: Data) throws -> MPThread { try JSONDecoder().decode(MPThread.self, from: d) }
}

/// Wpis prośby przychodzącej w rozmowie: gest, który czeka tutaj (etap 3). Treść karty (zakres, skrót zgody) czyta
/// `RightThreadConsent` z `GET inbox/{id}`; wiersz mówi tylko, co i dla której prośby.
public struct RightThreadEntry: Equatable, Sendable {
  public enum Need: String, Equatable, Sendable {
    /// Karta zgody: Let my agent answer · Always for Nora · Decline.
    case decide
    /// Szkic odpowiadającego czeka na człowieka: Send · Edit · Don’t send, a przy „nie wiem” pole Answer yourself
    /// (który wariant, mówi karta `inbox/{id}`: `superagent.stage`).
    case send
    /// Prośba o aktualizację od nich (`note: "update"`): zwykła odpowiedź w karcie wiadomości („Reply”). Nie dotyczy
    /// agenta: pytań odpowiadającego do swojej osoby już nie ma.
    case reply

    /// Gest z pola `needs` wątku. Dawne `start` (propozycja sesji) i `reply` (pytanie agenta do swojej osoby) zniknęły
    /// razem ze starym mechanizmem (§7): taki wpis nie ma już przycisku w rozmowie.
    public static func of(_ raw: String?) -> Need? {
      switch raw {
      case "decide"?: return .decide
      case "send"?, "review"?, "answer"?, "needs-owner"?: return .send
      default: return nil
      }
    }
  }
  public var taskId: String
  public var need: Need
  /// Stare pytanie do osoby (`ask-person`, np. od starszego wydania): dodatkowo „Reply myself”.
  public var person: Bool
  /// Dlaczego agent tutaj nie może (`no-claude`, `not-in-beta`); nil = może (albo nieznane).
  public var bar: String?
  /// „Expires in 23 h” przy otwartej decyzji; nil poza nią.
  public var expires: String?
  /// Odbiorca szkicu z wątku, do porównania z osobno odczytaną kartą.
  public var draftPeerId: String?
  public init(taskId: String, need: Need, person: Bool = false, bar: String? = nil, expires: String? = nil,
              draftPeerId: String? = nil) {
    self.taskId = taskId; self.need = need; self.person = person; self.bar = bar; self.expires = expires
    self.draftPeerId = draftPeerId
  }
}

/// Etap 4: wpis prośby agenta tego Maca, która czeka na „Send” (`needs-send`): kto chce wysłać, dokładny tekst (zna go
/// tylko ten Mac) i wartość `confirm` dla wysyłki, gdy maska coś zakryje.
public struct RightThreadAskEntry: Equatable, Sendable {
  public var askId: String
  /// „Claude wants to send this · api · 2 parts masked”.
  public var line: String
  public var text: String
  public var confirm: String?
  public init(askId: String, line: String, text: String, confirm: String?) {
    self.askId = askId; self.line = line; self.text = text; self.confirm = confirm
  }
}

/// Wiersz wątku do rysunku (stały `id` na potrzeby listy).
public struct RightThreadRow: Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    /// Separator dnia („Today”, „Yesterday”, „3 Dec”).
    case day(String)
    /// Dymek: mój po prawej, ich po lewej.
    case bubble(mine: Bool, text: String)
    /// Jedna linia nadawcy nad dymkiem odpowiedzi („Sam’s agent”, „Your agent · clinic-site”), po stronie dymka.
    case sender(mine: Bool, text: String)
    /// Linia pod dymkiem (stan, godzina, znaczek), po stronie dymka.
    case meta(mine: Bool, text: String, tone: MPTone)
    /// Pod moją wiadomością z zakrytym fragmentem: „1 item hidden” i „Show”/„Hide” (nil = oryginału nie ma w pamięci).
    case hidden(taskId: String, text: String, action: String?)
    /// Dymek-zastępca, zanim przyjdzie odpowiedź: metka, linia stanu i trzy kropki; `stop` = agent tutaj (przycisk Stop).
    case working(mine: Bool, label: String, text: String, stop: String?)
    /// Prośba przychodząca, która czeka na gest tutaj (karta w rozmowie).
    case request(RightThreadEntry)
    /// Pod odpowiedzią drugiej strony: „Continue in Superagent” i „Copy”.
    case tools(taskId: String, answer: String)
    /// Jeden przycisk naprawy pod linią przyczyny (Reconnect, prośba o aktualizację) albo pod prośbą o aktualizację od
    /// nich (droga aktualizacji tej aplikacji); po stronie dymka.
    case fix(mine: Bool, fix: MPPairFix, button: String)
    /// Etap 4: prośba agenta tego Maca czeka na człowieka — wpis rozmowy jak karta prośby: kto chce wysłać, tekst,
    /// „Send” (z `confirm`, gdy coś zamaskowano) i „Not now”.
    case askSend(RightThreadAskEntry)
  }
  public var id: String
  public var kind: Kind
  public init(id: String, kind: Kind) { self.id = id; self.kind = kind }
}

/// Tarcza w nagłówku wątku: kto to jest (te same dane co karta wiadomości), widoczne po kliknięciu.
public struct RightThreadIdentity: Equatable, Sendable {
  public var login: String
  public var words: String?
  public static let verified = "Verified by Tailscale"
}

/// Wątek do rysunku.
public struct RightThreadView: Equatable, Sendable {
  public var peerId: String
  public var name: String
  /// Nazwa Maca drobnym drukiem przy imieniu.
  public var mac: String
  public var metal: String
  public var identity: RightThreadIdentity?
  public var identityOpen: Bool
  /// nil = pierwszy odczyt jeszcze w drodze.
  public var rows: [RightThreadRow]?
  public var more: Bool
  /// Pierwszy odczyt się nie udał.
  public var failed: Bool
  /// Zdanie pod odpowiedzią po kliku „Continue in Superagent” (`taskId`, zdanie, barwa); nil = nic nie kliknięto.
  public var continued: RightThreadContinued? = nil
}

/// Wynik „Continue in Superagent” pod odpowiedzią: jedno zdanie (wysłano do sesji albo dlaczego nie).
public struct RightThreadContinued: Equatable, Sendable {
  public var taskId: String
  public var text: String
  public var tone: MPTone
  public init(taskId: String, text: String, tone: MPTone) { self.taskId = taskId; self.text = text; self.tone = tone }
}

/// Linia stanu pod moją ostatnią wiadomością (§2.4): tekst, barwa, przycisk naprawy i czy stoi jako dymek-zastępca
/// po ich stronie (agent pracuje), a nie pod moją wiadomością.
public struct RightThreadOutLine: Equatable, Sendable {
  public var text: String
  public var tone: MPTone
  public var fix: MPPairFix?
  /// Metka dymka-zastępcy („Sam’s agent”); nil = zwykła linia pod moją wiadomością.
  public var working: String?
}

public enum RightThread {
  // MARK: słowa (tylko stany, które przychodzą przez sieć)

  /// Stan `queued`: wiadomość jeszcze nie wyszła z tego Maca (§5.1, dawniej „Sent”).
  public static let sending = "Sending…"
  public static let delivered = "Delivered"
  public static let seen = "Seen"
  public static let working = "Working"
  /// Zgoda tam, prompt jeszcze nie wpisany (bez imienia; z imieniem: `allowedWord`).
  public static let allowed = "Allowed · waiting for their agent"
  public static let declinedHere = "You declined"
  public static let declinedThere = "They declined"
  public static let replyFailed = "Couldn’t send a reply"
  public static let agentFailed = "Your agent couldn’t answer. No reply was sent."
  public static let expired = "Expired"
  public static let failed = "Delivery not confirmed"
  public static let canceled = "Canceled"
  public static let canceling = "Canceling…"
  public static let answered = "Answered"
  /// Pod odpowiedzią drugiej strony: stała linia do sesji dnia Superagenta (§4.5), nic nie wkleja.
  public static let continueWord = "Continue in Superagent"
  public static let copy = "Copy"
  public static let earlier = "Earlier messages"
  public static let loading = "Loading the conversation…"
  public static let unreachable = "The conversation didn’t load. It tries again in a moment."
  public static let yourAgent = "Your agent"
  public static let show = "Show"
  public static let hide = "Hide"
  public static let mask = "•••"
  public static let alwaysAllowBroken = "Always allow is on, but your agent can’t run here."
  /// Pole wiadomości: zwykła wiadomość do osoby (`ask-person`, §5.1), nie do jej agenta.
  public static func placeholder(_ name: String) -> String {
    name.isEmpty ? "Message…" : MultiplayerPane.fit("Message \(name)…", "Message…", max: 40)
  }
  /// Linia nadawcy nad pytaniem z sesji dnia Superagenta (`via: "superagent"`).
  public static let superagentAsked = "Your Superagent asked"
  /// Osoba ze starszą wersją (`agentAnswers: false`, §5.2): pytanie doszło jako zwykła wiadomość.
  public static func olderVersion(_ name: String) -> String {
    name.isEmpty ? "They have an older modularOS · their agent can’t answer yet"
      : MultiplayerPane.fit("\(name) has an older modularOS · their agent can’t answer yet",
                            "They have an older modularOS · their agent can’t answer yet", max: 70)
  }
  public static func hiddenText(_ n: Int) -> String { n == 1 ? "1 item hidden" : "\(max(1, n)) items hidden" }
  public static let askSendButton = "Send"
  public static let askNotNow = "Not now"
  private static func asker(_ a: MPThread.Item.Ask) -> String {
    a.by == "codex" ? "Codex" : a.by == "claude" ? "Claude" : "your agent"
  }

  /// Etap 4: skąd moja wiadomość, gdy zapytał agent sesji tego Maca (linia nadawcy nad moim dymkiem): „You asked from
  /// Claude · api” (wpisane `/ask`), „Claude asked · api” (prośba agenta wysłana „Send”); sesji już nie ma = bez nazwy.
  public static func askOrigin(_ a: MPThread.Item.Ask) -> String {
    let agent = asker(a)
    let session = a.session.map { MultiplayerPane.clean($0).trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : String($0.prefix(40)) }
    let base = a.typed ? "You asked from \(agent)" : "\(agent) asked"
    return session.map { "\(base) · \($0)" } ?? base
  }

  /// Etap 4: pierwsza linia wpisu prośby czekającej na „Send”.
  public static func askWaiting(_ a: MPThread.Item.Ask?) -> String {
    let agent = a?.by == "codex" ? "Codex" : a?.by == "claude" ? "Claude" : "Your agent"
    let session = a?.session.map { MultiplayerPane.clean($0).trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : String($0.prefix(40)) }
    var line = session.map { "\(agent) wants to send this · \($0)" } ?? "\(agent) wants to send this"
    if let m = a?.masked, m > 0 { line += " · \(m) part\(m == 1 ? "" : "s") masked" }
    return line
  }

  /// Słowo stanu pod moją wiadomością bez odpowiedzi; nil = brak linii (odpowiedź jest dymkiem, a stanu, którego
  /// aplikacja nie zna, nie zgaduje).
  public static func outWord(_ state: String) -> String? {
    switch state {
    case "queued", "waiting-for-peer", "held": return sending
    case "delivered": return delivered
    case "seen": return seen
    case "allowed": return allowed
    case "working": return working
    case "canceling": return canceling
    case "answered": return answered
    case "declined": return declinedThere
    case "expired": return expired
    case "failed": return failed
    case "canceled": return canceled
    default: return nil
    }
  }

  /// Słowo pod ich wiadomością, gdy nie czeka już na mnie i nie ma mojej odpowiedzi; nil = brak linii.
  public static func inWord(_ state: String) -> String? {
    switch state {
    case "allowed", "working", "answer-ready": return working
    case "declined": return declinedHere
    case "expired": return expired
    case "failed": return replyFailed
    case "canceled": return canceled
    default: return nil
    }
  }

  /// Po zgodzie, zanim prompt wpisano: „Allowed · waiting for Sam’s agent”, a gdy tamten Mac podał blokadę sesji,
  /// „Allowed · Sam’s agent is busy”. Bez imienia (albo zbyt długie) zdanie bez imienia.
  public static func allowedWord(_ name: String, busy: Bool) -> String {
    let fit = { (named: String, plain: String) in name.isEmpty ? plain : MultiplayerPane.fit(named, plain, max: 60) }
    return busy ? fit("Allowed · \(name)’s agent is busy", "Allowed · their agent is busy")
      : fit("Allowed · waiting for \(name)’s agent", allowed)
  }

  /// „Working 2 min” (od pełnej minuty), wcześniej samo „Working”.
  public static func workingWord(since: Double?, now: Double) -> String {
    guard let since else { return working }
    let m = Int(max(0, now - since) / 60_000)
    return m >= 1 ? "Working \(m) min" : working
  }

  /// „Sam’s agent” (bez imienia: „Their agent”).
  public static func theirAgent(_ name: String) -> String {
    name.isEmpty ? "Their agent" : MultiplayerPane.fit("\(name)’s agent", "Their agent", max: 40)
  }

  /// Metka własnego agenta z sesją („Your agent · fix login”); Superagent bez dopisku.
  public static func ownLabel(_ e: MPThread.Item.Executor?) -> String {
    guard let e else { return yourAgent }
    let tag: String?
    switch e.kind {
    case "superagent": tag = nil
    case "codex-task": tag = "Codex"
    default: tag = e.session.map { MultiplayerPane.clean($0) }
    }
    guard let t = tag, !t.isEmpty else { return yourAgent }
    return MultiplayerPane.fit("\(yourAgent) · \(t)", yourAgent, max: 48)
  }

  /// Nazwany powód, gdy moja wiadomość nie doszła albo agent tam nie ruszył (nil = samo słowo końca).
  public static func outReason(_ reason: String?, name: String) -> String? {
    let n = { (named: String, plain: String) in name.isEmpty ? plain : MultiplayerPane.fit(named, plain, max: 60) }
    switch reason {
    case "not-in-beta"?, "update-needed"?: return n("\(name)’s Mac needs an update", "Their Mac needs an update")
    case "no-agent"?, "agent-unavailable"?: return n("\(name)’s agent couldn’t start", "Their agent couldn’t start")
    case "timeout"?: return n("\(name)’s agent took too long", "Their agent took too long")
    case "secret-blocked"?: return "The answer looked like a secret · nothing came back"
    case "expired"?: return expired
    default: return nil
    }
  }

  /// Linia pod moją ostatnią wiadomością (tabela §4 planu etapu 3); nil = brak linii (nieznany stan).
  public static func outLine(_ it: MPThread.Item, name: String, now: Double, peer: MultiplayerPeer?, peerId: String,
                             zone: TimeZone = .current) -> RightThreadOutLine? {
    let line = { (t: String) in RightThreadOutLine(text: t, tone: .dim, fix: nil, working: nil) }
    switch it.state {
    case "queued", "waiting-for-peer", "held":
      if let c = MPWaitCause.of(why: it.wait?.why, reason: it.wait?.reason, peer: peer) {
        return RightThreadOutLine(text: c.sentence(name), tone: .tx2, fix: c.fix(peerId, peer: peer), working: nil)
      }
      return line(sending)
    case "delivered": return line(delivered)
    case "seen":
      // Pytanie do agenta czeka na zgodę tamtej osoby; zwykła wiadomość jest po prostu przeczytana.
      guard it.kind == "ask-agent", !name.isEmpty else { return line(seen) }
      return line(MultiplayerPane.fit("\(name) sees it · waiting for OK", "They see it · waiting for OK", max: 60))
    case "allowed", "working":
      switch it.agent?.stage {
      case "queued"?, "working"?:
        return RightThreadOutLine(text: looking(name), tone: .dim, fix: nil, working: theirAgent(name))
      case "review"?, "needs-owner"?:
        // Szkic tam czeka na „Send” tamtej osoby.
        return line(reviewing(name))
      default: break
      }
      if it.state == "allowed" { return line(allowedWord(name, busy: it.wait?.reason != nil)) }
      return RightThreadOutLine(text: workingWord(since: it.workingAt, now: now), tone: .dim, fix: nil,
                                working: it.agent != nil ? theirAgent(name) : (name.isEmpty ? "Their side" : name))
    case "canceling": return line(canceling)
    case "answered":
      return line(it.answer?.at.map { "\(answered) \(clock($0, zone: zone))" } ?? answered)
    case "declined": return line(declinedThere)
    case "expired": return line(expired)
    case "failed":
      let received = it.ladder?.contains { $0.at != nil && ["Delivered", "Seen", "Allowed", "Working"].contains($0.label) } == true
      if received {
        let detail = outReason(it.reason, name: name) ?? "No reply received"
        return RightThreadOutLine(text: "\(delivered) · \(detail)", tone: .tx2, fix: nil, working: nil)
      }
      if let r = outReason(it.reason, name: name) {
        let fix: MPPairFix? = it.reason == "not-in-beta" || it.reason == "update-needed" ? .askUpdate(peerId) : nil
        return RightThreadOutLine(text: "\(failed) · \(r)", tone: .tx2, fix: fix, working: nil)
      }
      return line(failed)
    case "canceled": return line(canceled)
    default: return nil
    }
  }

  /// Stany, w których wiadomość jeszcze nie doszła (przyczynę mówi `MPWaitCause`).
  static let pendingOut: Set<String> = ["queued", "waiting-for-peer", "held"]

  /// Stany, które przy mojej ostatniej wiadomości mówią, co dzieje się teraz (przy starszych linii nie ma).
  static let transient: Set<String> = ["queued", "waiting-for-peer", "held", "delivered", "seen", "allowed", "working", "canceling"]
  static let openIn: Set<String> = ["received", "answering"]

  /// Coś w wątku jest w toku (wątek czyta się wtedy co 2 s).
  public static func live(_ t: MPThread?) -> Bool {
    guard let t else { return false }
    return t.items.contains { it in
      it.mine ? transient.contains(it.state) : ["allowed", "working", "answering"].contains(it.state)
    }
  }

  /// Zakryte fragmenty (`[redacted:…]`) jako „•••”.
  public static func masked(_ s: String) -> String {
    s.replacingOccurrences(of: "\\[redacted:[^\\]]*\\]", with: mask, options: .regularExpression)
  }

  // MARK: rozkład

  /// Wiersze wątku: separatory dni, dymki obu stron, linie stanu, wpisy próśb i przyciski. `readAt` = chwila odczytu
  /// (odliczanie otwartych przychodzących). `peer` = para z `GET peers` (stan pary: rozłączenie, naprawa, aktualizacja; nil = nieznana albo starsza
  /// usługa), `name` = imię do zdań (puste = zdania bez imienia). `originals` = oryginały moich wiadomości z zakrytym
  /// fragmentem (tylko pamięć aplikacji), `revealed` = te z nich, które człowiek odsłonił („Show”).
  public static func rows(_ t: MPThread, now: Double, readAt: Double, zone: TimeZone,
                          peer: MultiplayerPeer? = nil, name: String = "", originals: [String: String] = [:],
                          revealed: Set<String> = []) -> [RightThreadRow] {
    var out: [RightThreadRow] = []
    // Przyczyna stanu pary już powiedziana pod moją wiadomością (wtedy nie powtarza się na końcu rozmowy).
    var told: MPWaitCause?
    var lastDay: String?
    func day(_ at: Double, _ key: String) {
      let d = dayLabel(at, now: now, zone: zone)
      if d != lastDay { out.append(RightThreadRow(id: "day:\(key)", kind: .day(d))); lastDay = d }
    }
    let lastOut = t.items.last { $0.mine && $0.state != "needs-send" }?.id
    let lastAnswer = t.items.last { $0.mine && $0.state == "answered" && $0.answer != nil }?.id
    var decideOpen = false
    // Pytanie Superagenta do osoby ze starszą wersją: zdanie stoi nad ostatnim takim pytaniem (§5.2); bez takiego
    // pytania na końcu rozmowy, gdy usługa zna protokół drugiej strony (`agentAnswers: false`; nil = nic).
    let older = peer?.agentAnswers == false
    let olderAt = older ? t.items.last(where: { $0.mine && $0.asUpdate == true })?.id : nil
    for it in t.items {
      day(it.at, it.id)
      let quote = MultiplayerQuestionPane.cleanMultiline(it.quote)
      // Etap 4: prośba agenta tego Maca czeka na człowieka (`needs-send`, `needs: "send"`): jeden wpis rozmowy jak karta
      // prośby — kto chce wysłać, tekst i „Send” / „Not now”; dymka nie ma, bo nic jeszcze nie wyszło.
      if it.mine, it.state == "needs-send" {
        out.append(RightThreadRow(id: "k:\(it.id)", kind: .askSend(RightThreadAskEntry(
          askId: it.id, line: askWaiting(it.ask), text: quote, confirm: it.ask?.confirm))))
        continue
      }
      let line = it.declineText.map { MultiplayerPane.clean($0).trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
      if it.mine {
        let hidden = max(0, it.hidden ?? 0)
        let original = hidden > 0 ? originals[it.id] : nil
        let shown = original != nil && revealed.contains(it.id) ? MultiplayerQuestionPane.cleanMultiline(original!) : masked(quote)
        if it.id == olderAt {
          out.append(RightThreadRow(id: "u:\(it.id)", kind: .meta(mine: true, text: olderVersion(name), tone: .tx2)))
        }
        // Pytanie z sesji dnia Superagenta: „Your Superagent asked”; z innej sesji tego Maca (etap 4): „You asked from
        // Claude · api”.
        if it.via == "superagent" {
          out.append(RightThreadRow(id: "o:\(it.id)", kind: .sender(mine: true, text: superagentAsked)))
        } else if let a = it.ask {
          out.append(RightThreadRow(id: "o:\(it.id)", kind: .sender(mine: true, text: askOrigin(a))))
        }
        out.append(RightThreadRow(id: "q:\(it.id)", kind: .bubble(mine: true, text: shown)))
        if hidden > 0 {
          out.append(RightThreadRow(id: "h:\(it.id)", kind: .hidden(taskId: it.id, text: hiddenText(hidden),
                                                                    action: original == nil ? nil : (revealed.contains(it.id) ? hide : show))))
        }
        let isLast = it.id == lastOut
        let status = isLast || it.state == "failed" ? outLine(it, name: name, now: now, peer: peer, peerId: t.peerId, zone: zone) : nil
        if it.state == "answered", let a = it.answer {
          if let s = status { out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: true, text: s.text, tone: s.tone))) }
          if let at = a.at { day(at, "a:\(it.id)") }
          let agent = it.agent != nil || a.viaAgent == true
          var label = agent ? theirAgent(name) : (name.isEmpty ? "" : name)
          if !isLast, let at = a.at { label += label.isEmpty ? clock(at, zone: zone) : " · \(clock(at, zone: zone))" }
          if a.truncated { label += label.isEmpty ? "shortened" : " · shortened" }
          if a.returned == "superagent" {
            label += (label.isEmpty ? "" : " · ") + "returned to your Superagent"
          } else if let ask = it.ask, ask.returned || a.returned == "session" {
            label += (label.isEmpty ? "" : " · ") + "returned to " + asker(ask)
          }
          if !label.isEmpty { out.append(RightThreadRow(id: "s:\(it.id)", kind: .sender(mine: false, text: label))) }
          out.append(RightThreadRow(id: "a:\(it.id)", kind: .bubble(mine: false, text: MultiplayerPersonPane.answerText(a.text))))
          if it.id == lastAnswer {
            out.append(RightThreadRow(id: "t:\(it.id)", kind: .tools(taskId: it.id, answer: MultiplayerPersonPane.answerText(a.text))))
          }
        } else if it.state == "declined", let stop = stopStatus(it) {
          out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: true, text: stop, tone: .dim)))
        } else if it.state == "declined", let line {
          out.append(RightThreadRow(id: "d:\(it.id)", kind: .bubble(mine: false, text: line)))
          out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: false, text: declinedThere, tone: .dim)))
        } else if let s = status {
          if let w = s.working {
            // Agent tam pracuje: jeden sygnał, dymek-zastępca po ich stronie zamiast linii pod moją wiadomością.
            out.append(RightThreadRow(id: "w:\(it.id)", kind: .working(mine: false, label: w, text: s.text, stop: nil)))
          } else {
            out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: true, text: s.text, tone: s.tone)))
            if isLast, let f = s.fix { out.append(RightThreadRow(id: "x:\(it.id)", kind: .fix(mine: true, fix: f, button: f.button(name: name)))) }
          }
          if pendingOut.contains(it.state), let c = MPWaitCause.of(why: it.wait?.why, reason: it.wait?.reason, peer: peer) { told = c }
        } else if !transient.contains(it.state), let w = outWord(it.state), it.state != "answered" {
          // Starsza wiadomość: skończona zostaje ze słowem końca (bez powodu, bez przycisku).
          out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: true, text: w, tone: .dim)))
        }
      } else {
        out.append(RightThreadRow(id: "q:\(it.id)", kind: .bubble(mine: false, text: quote)))
        // Prośba o aktualizację od nich (znacznik `note: "update"`): przycisk drogi aktualizacji tej aplikacji.
        if it.note == "update", openIn.contains(it.state) {
          out.append(RightThreadRow(id: "x:\(it.id)", kind: .fix(mine: false, fix: .update, button: MPPairFix.update.button(name: name))))
        }
        let need = RightThreadEntry.Need.of(it.needs)
          ?? (openIn.contains(it.state) && it.note != "update" ? .decide : nil)
        if let need {
          if need == .decide { decideOpen = true }
          let left = max(0, (it.remainingMs ?? 0) - max(0, now - readAt))
          out.append(RightThreadRow(id: "r:\(it.id)", kind: .request(RightThreadEntry(
            taskId: it.id, need: need, person: it.kind == "ask-person", bar: need == .decide ? t.agentBar : nil,
            expires: need == .decide && it.remainingMs != nil ? expires(left) : nil,
            draftPeerId: need == .send ? t.peerId : nil))))
        } else if openIn.contains(it.state) {
          // Prośba o aktualizację od nich: zwykła odpowiedź w karcie wiadomości.
          out.append(RightThreadRow(id: "r:\(it.id)", kind: .request(RightThreadEntry(taskId: it.id, need: .reply, person: true,
                                                                                        expires: it.remainingMs.map { expires(max(0, $0 - max(0, now - readAt))) }))))
        } else if it.state == "allowed" || it.state == "working" {
          let since = it.state == "working" ? it.workingAt : it.agent?.since
          let w = it.agent?.stage == "queued" && it.state == "allowed" ? lookingSoon : lookingWord(since: since, now: now)
          out.append(RightThreadRow(id: "w:\(it.id)", kind: .working(mine: true, label: ownLabel(it.executor), text: w,
                                                                     stop: it.executor?.kind == "superagent" ? it.id : nil)))
        } else if it.state == "answered", let a = it.answer {
          if let at = a.at { day(at, "a:\(it.id)") }
          if it.executor != nil || it.agent != nil {
            out.append(RightThreadRow(id: "s:\(it.id)", kind: .sender(mine: true, text: ownLabel(it.executor))))
          }
          out.append(RightThreadRow(id: "a:\(it.id)", kind: .bubble(mine: true, text: MultiplayerPersonPane.answerText(a.text))))
          if let at = a.at { out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: true, text: clock(at, zone: zone), tone: .dim))) }
        } else if it.state == "declined", let stop = stopStatus(it) {
          out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: false, text: stop, tone: .dim)))
        } else if it.state == "declined", let line {
          out.append(RightThreadRow(id: "d:\(it.id)", kind: .bubble(mine: true, text: line)))
          out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: true, text: declinedHere, tone: .dim)))
        } else if it.state == "failed" {
          let viaAgent = it.kind == "ask-agent" || it.executor?.kind == "superagent"
          let reason = inReason(it.reason, bar: t.agentBar) ?? (viaAgent ? agentFailed : replyFailed)
          out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: false, text: reason, tone: .tx2)))
        } else if let w = inWord(it.state) {
          out.append(RightThreadRow(id: "m:\(it.id)", kind: .meta(mine: false, text: w, tone: .dim)))
        }
      }
    }
    // Agent tutaj nie może ruszyć, a osoba ma „Always allow”: jedna linia (karta prośby mówi to sama).
    if t.agentBar != nil, !decideOpen {
      out.append(RightThreadRow(id: "bar:m", kind: .meta(mine: true, text: alwaysAllowBroken, tone: .tx2)))
    }
    if older, olderAt == nil {
      out.append(RightThreadRow(id: "older:m", kind: .meta(mine: true, text: olderVersion(name), tone: .tx2)))
    }
    // Stan pary, który nie minie sam (rozłączenie, aktualizacja) albo naprawa w toku: na końcu rozmowy jedna linia
    // i jeden przycisk, także gdy nic nie czeka.
    if let c = MPWaitCause.ofPeer(peer), c != told {
      out.append(RightThreadRow(id: "pair:m", kind: .meta(mine: true, text: c.sentence(name), tone: .tx2)))
      if let f = c.fix(t.peerId, peer: peer) {
        out.append(RightThreadRow(id: "pair:x", kind: .fix(mine: true, fix: f, button: f.button(name: name))))
      }
    }
    return out
  }

  /// Zdanie po stronie odpowiadającej, gdy agent tutaj nie ruszył (nil = samo słowo końca).
  public static func inReason(_ reason: String?, bar: String?) -> String? {
    switch reason {
    case "no-agent"?, "agent-unavailable"?:
      return barLine(bar) ?? MPSuperagentText.failed("no-agent")
    case "secret-blocked"?, "timeout"?, "too-much-output"?, "agent-signed-out"?, "agent-claude-old"?: return MPSuperagentText.failed(reason)
    default: return nil
    }
  }

  private static func stopStatus(_ item: MPThread.Item) -> String? {
    switch item.mine ? item.stop : item.reason {
    case "interrupt-confirmed"?, "stopped"?: return item.mine ? "They stopped the agent" : "You stopped the agent"
    case "interrupt-unconfirmed"?, "stop-unconfirmed"?: return "Agent stop not confirmed"
    default: return nil
    }
  }

  /// Zdanie karty prośby, gdy agent tutaj nie może jej wziąć.
  public static func barLine(_ bar: String?) -> String? {
    switch bar {
    case "no-claude"?, "no-agent"?: return MPSuperagentText.unavailable(bar)
    case "not-in-beta"?: return "Your agent can’t answer in this beta."
    case "no-scope"?: return MPSuperagentText.unavailable("no-scope")
    default: return nil
    }
  }

  /// „Expires in M:SS”; od godziny w górę pełne godziny („Expires in 23 h”, okno 24 h).
  public static func expires(_ ms: Double) -> String {
    let s = Int((max(0, ms) / 1000).rounded(.down))
    if s >= 3600 { return "Expires in \(Int((Double(s) / 3600).rounded(.up))) h" }
    return "Expires in \(s / 60):" + String(format: "%02d", s % 60)
  }

  /// Godzina „HH:mm” w strefie Maca.
  public static func clock(_ at: Double, zone: TimeZone) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = "HH:mm"
    return f.string(from: Date(timeIntervalSince1970: at / 1000))
  }

  /// Separator dnia: „Today”, „Yesterday”, inaczej „3 Dec” (z rokiem, gdy inny niż teraz).
  public static func dayLabel(_ at: Double, now: Double, zone: TimeZone) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    let a = Date(timeIntervalSince1970: at / 1000), n = Date(timeIntervalSince1970: now / 1000)
    if cal.isDate(a, inSameDayAs: n) { return "Today" }
    if let y = cal.date(byAdding: .day, value: -1, to: n), cal.isDate(a, inSameDayAs: y) { return "Yesterday" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = cal.component(.year, from: a) == cal.component(.year, from: n) ? "d MMM" : "d MMM yyyy"
    return f.string(from: a)
  }

  // MARK: WP-MP6: szkic, trasa, nauka

  public static let sourceUnnamed = "Source not named"
  public static let editWord = "Edit"
  public static let showSteps = "Show steps"
  public static let hideSteps = "Hide steps"

  /// „Draft for Nora” nad szkicem odpowiedzi.
  public static func draftFor(_ name: String) -> String {
    name.isEmpty ? "Draft" : MultiplayerPane.fit("Draft for \(name)", "Draft", max: 40)
  }

  /// „Sam is checking the answer” po stronie pytającego (szkic tam czeka: `agent.stage` `review` / `needs-owner`).
  public static func reviewing(_ name: String) -> String {
    name.isEmpty ? "They are checking the answer" : MultiplayerPane.fit("\(name) is checking the answer", "They are checking the answer", max: 60)
  }

  /// „Sam’s agent is looking” po stronie pytającego (odpowiadający tam czyta).
  public static func looking(_ name: String) -> String {
    name.isEmpty ? "Their agent is looking" : MultiplayerPane.fit("\(name)’s agent is looking", "Their agent is looking", max: 60)
  }

  /// Dymek roboczy mojego agenta: „Your agent is looking”, od pełnej minuty „Your agent is looking · 2 min”.
  public static let lookingSoon = "Your agent will look in a moment"
  public static func lookingWord(since: Double?, now: Double) -> String {
    guard let since else { return "Your agent is looking" }
    let m = Int(max(0, now - since) / 60_000)
    return m >= 1 ? "Your agent is looking · \(m) min" : "Your agent is looking"
  }

  /// „Answer for Nora · from: api · 13.12” nad szkicem odpowiadającego (metka źródła od usługi, §1.3 pkt 3).
  public static func answerFor(_ name: String, label: String?) -> String {
    let head = name.isEmpty ? "Answer" : MultiplayerPane.fit("Answer for \(name)", "Answer", max: 40)
    let src = label.map { String(MultiplayerPane.clean($0).trimmingCharacters(in: .whitespaces).prefix(40)) }.flatMap { $0.isEmpty ? nil : $0 }
    return src.map { "\(head) · from: \($0)" } ?? head
  }

  /// Karta „nie wiem” (§1.3 pkt 4).
  public static let doesntKnow = "Your agent doesn’t know."
  public static let answerYourself = "Answer yourself…"
  public static let dontSend = "Don’t send"

  /// Metka źródła szkicu: „From shop-site · “pricing v2” · yesterday”, „From “fix login” in clinic-site”,
  /// „From clinic-site · files”, „From your notes”; brak źródła = „Source not named” w bursztynie.
  public static func sourceLine(_ s: MPAnswerSource?, now: Double, zone: TimeZone = .current) -> (text: String, tone: MPTone) {
    guard let s else { return (sourceUnnamed, .amber) }
    let part = { (x: String?) -> String? in
      x.map { String(MultiplayerPane.clean($0).trimmingCharacters(in: .whitespaces).prefix(40)) }.flatMap { $0.isEmpty ? nil : $0 }
    }
    let project = part(s.project), session = part(s.session)
    let quoted = session.map { "“\($0)”" }
    switch s.kind {
    case "notes": return ("From your notes", .dim)
    case "session":
      guard let q = quoted else { return project.map { ("From \($0)", .dim) } ?? (sourceUnnamed, .amber) }
      return (project.map { "From \(q) in \($0)" } ?? "From \(q)", .dim)
    case "files":
      guard let p = project else { return (sourceUnnamed, .amber) }
      return ("From \(p) · files", .dim)
    default:
      let parts = [project, quoted, s.at.map { daysAgo($0, now: now, zone: zone) }].compactMap { $0 }
      return parts.isEmpty ? (sourceUnnamed, .amber) : ("From " + parts.joined(separator: " · "), .dim)
    }
  }

  /// „today”, „yesterday”, „3 days ago”.
  public static func daysAgo(_ at: Double, now: Double, zone: TimeZone) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    let a = cal.startOfDay(for: Date(timeIntervalSince1970: at / 1000)), n = cal.startOfDay(for: Date(timeIntervalSince1970: now / 1000))
    let d = cal.dateComponents([.day], from: a, to: n).day ?? 0
    return d <= 0 ? "today" : d == 1 ? "yesterday" : "\(d) days ago"
  }

  /// Zdanie pod odpowiedzią po „Continue in Superagent” (wynik trasy sesji dnia, §10.1).
  public static func continued(_ code: String?) -> (String, MPTone) {
    switch code {
    case nil: return ("Sent to your Superagent", .dim)
    case "answer-unknown"?: return ("That answer can’t go to your Superagent", .tx2)
    case "busy"?: return ("Your Superagent is busy · try again when it’s done", .tx2)
    case "needs-you"?: return ("Your Superagent waits for you in Terminal", .tx2)
    case "unsafe-mode"?, "mode-unknown"?: return (PeopleCompose.line(code).text, .tx2)
    case "no-claude"?: return ("Claude Code isn’t on this Mac", .tx2)
    case "host-error"?: return ("Terminal didn’t open · allow modularOS to control Terminal", .tx2)
    case "rate-limit"?: return ("Too many in a row · try again in a minute", .tx2)
    default: return ("That didn’t go through. Try again.", .tx2)
    }
  }
}
