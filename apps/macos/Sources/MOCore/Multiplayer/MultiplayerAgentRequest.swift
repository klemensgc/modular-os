// Prośba do Twojego agenta (Settings › Multiplayer › <imię>, stan `asks your agent`) jako dane: kto prosi, czym
// potwierdzono nadawcę, treść jako cytat, odpowiadający (WP-SUPERAGENT-CC §6) z linią zakresu i zgodą, krok
// `decline?`, a po decyzji praca, szkic do przejrzenia (`review`: Send · Edit · Don’t send), „nie wiem” (`needs-owner`:
// Answer yourself · Don’t send), zatrzymanie i wynik. Rysuje ten sam `MultiplayerSettingsView` co sekcję; tu nie ma
// AppKit. Wybór sesji Claude Code albo zadania Codexa jako wykonawcy prośby osoby zniknął razem z tymi wykonawcami
// (§7.1); karty starych zadań z takim wykonawcą nadal się czyta.
//
// Zasady, które ten plik pilnuje (testy w `MultiplayerAgentRequestTests`, `ConsentKeysTests`):
//   · zgoda, wysyłka i odmowa stoją w linii klawiszy wyłącznie jako przyciski (`MPStroke.click`): Enter, spacja, ⌘↵
//     i ⌘G nigdy ich nie dają (§7.2, D10); „Let my agent answer” liczy się dopiero `armMs` po pokazaniu karty;
//   · zakres nad linią klawiszy to linie usługi (ta sama treść wchodzi do skrótu zgody);
//   · `decline` jest wypisane i klikalne w każdym stanie przed decyzją; pierwszy gest otwiera krok powodu;
//   · „nie wiem” nie ma „Send” szkicu: wychodzi tylko tekst człowieka (`inbox/{id}/answer`);
//   · „stopped” pochodzi wyłącznie z karty usługi (`stop: confirmed`); po geście stan to „stopping”, a zatrzymanie
//     niepotwierdzone mówi to wprost; hamulec to mała ikona w wierszu tytułu;
//   · odpowiedź agenta i każdy tekst od osoby są danymi: bez znaków sterujących i znaków zmiany kierunku pisma.
import Foundation

// MARK: klient

extension MultiplayerClient {
  /// Zatrzymanie pracy agenta nad prośbą (obniżenie: odpowiadający kończy całe drzewo procesów).
  public func stopAgent(id: String, _ done: @escaping (MultiplayerCallResult) -> Void) {
    call("POST", "inbox/\(id)/stop", [:], done)
  }
}

// MARK: stan ekranu

/// Ekran prośby do agenta: karta z usługi i to, co człowiek wpisał. Wynik (`allowed`, `working`, `answered`,
/// `declined`, `failed`, `expired`, `canceled`) bierze się wyłącznie z karty.
public struct MPAgentRequestState: Equatable, Sendable {
  public enum Step: Equatable, Sendable {
    case card
    /// Po `decline`: pole powodu.
    case reason
    /// Edycja szkicu odpowiadającego przed „Send” (tekst w `reason`).
    case editHeld
    /// „Answer yourself” przy „nie wiem” (`needs-owner`): własny tekst w `reason`.
    case answerSelf
  }

  public var id: String
  public var card: MultiplayerInboxCard?
  /// Chwila odczytu karty (ms), od niej liczy się `remainingMs`.
  public var cardAt: Double = 0
  public var step: Step = .card
  public var reason = ""
  /// Wywołanie w drodze (`saving…`).
  public var saving = false
  /// Zatrzymanie poproszone z tego ekranu, a karta jeszcze go nie pokazuje.
  public var stopping = false
  public var position = 1
  public var count = 1
  /// Jedna linia w miejscu linii klawiszy i czy `retry` ją powtarza.
  public var sentence: String?
  public var sentenceTone: MPTone = .amber
  public var retry = false
  /// Chwila, gdy „let my agent answer” stanęło na ekranie (zgoda dopiero po `armMs`).
  public var agentArmedAt: Double?

  public init(id: String) { self.id = id }
}

public enum MultiplayerAgentRequestPane {
  /// Zgoda liczy się dopiero po tej przerwie od pokazania karty.
  public static let armMs: Double = MultiplayerQuestionPane.reconfirmPauseMs
  /// Szerokość wiersza treści w znakach (kolumna 360 pt, krój 12 pt).
  public static let width = 44
  public static let readOnly = "read-only"
  public static let workspaceWrite = "workspace-write"
  public static let draftUnavailable = "Couldn’t load the draft."

  /// Odpowiadający może wziąć prośbę: karta przed decyzją, `available`, skrót zgody.
  static func offersAgent(_ r: MPAgentRequestState) -> Bool {
    r.step == .card && r.card?.isOpen == true && r.card?.superagent?.available == true && r.card?.superagent?.contentHash != nil
  }

  /// „Let my agent answer” / „Always for” liczy się po `armMs` od pokazania karty.
  public static func agentArmed(_ r: MPAgentRequestState, now: Double) -> Bool {
    guard offersAgent(r), let at = r.agentArmedAt else { return false }
    return now - at >= armMs
  }

  // MARK: tekst

  /// Linia zakresu usługi jako fragmenty jednej kolumny: zdania łączone ` · `, mała litera na początku (poza nazwami
  /// własnymi), bez kropki na końcu, łamane na 44 znakach. Treść jest ta sama, którą obejmuje skrót zgody.
  public static func scopeRows(_ s: String) -> [String] {
    // Liczba z jednostką (`10 min`) nie rozdziela się między wiersze.
    let joined = scopeText(s).replacingOccurrences(of: #"(\d) (min|s)\b"#, with: "$1\u{00A0}$2", options: .regularExpression)
    return wrap(joined).map { $0.replacingOccurrences(of: "\u{00A0}", with: " ") }
  }

  /// Linia zakresu usługi jako jeden wiersz bez łamania (zdania łączone ` · `); ta sama treść co `scopeRows`.
  public static func scopeText(_ s: String) -> String {
    var t = MultiplayerPane.clean(s).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "'", with: "’")
    while t.hasSuffix(".") { t.removeLast() }
    return t.components(separatedBy: ". ").map(lowerFirst).joined(separator: " · ")
  }

  private static func lowerFirst(_ s: String) -> String {
    let proper = ["Codex", "Claude", "ChatGPT", "Mac", "Tailscale", "modularOS"]
    if proper.contains(where: { s.hasPrefix($0) }) { return s }
    guard let f = s.first else { return s }
    return f.lowercased() + s.dropFirst()
  }

  /// Łamanie na słowach do `width` znaków (słowo dłuższe od wiersza dzielone twardo); najpierw na ` · `.
  public static func wrap(_ s: String, width: Int = width) -> [String] {
    var rows: [String] = []
    var cur = ""
    for w in s.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
      var word = w
      while word.count > width { rows.append(String(word.prefix(width))); word = String(word.dropFirst(width)) }
      if cur.isEmpty { cur = word; continue }
      if cur.count + 1 + word.count <= width { cur += " " + word } else { rows.append(cur); cur = word }
    }
    if !cur.isEmpty { rows.append(cur) }
    // `·` nie zaczyna ani nie kończy wiersza.
    for i in rows.indices.dropLast() where rows[i].hasSuffix(" ·") {
      rows[i].removeLast(2)
      rows[i + 1] = "· " + rows[i + 1]
    }
    return rows.map { $0.hasPrefix("· ") ? String($0.dropFirst(2)) : $0 }
  }

  /// Identyfikator wiersza Codexa w `MPFocus.answerer` (Ustawienia klasyczne rozpoznają go przy starych ekranach).
  public static let codexRow = "+codex"

  /// Tytuł sesji bez nazwy projektu z przodu (lista sesji powrotu na ekranie pytania do agenta osoby). Regułę trzyma
  /// usługa (`sessionTitle`); tu tylko zabezpieczenie na starszą usługę, która podaje „<projekt> · <tytuł>”.
  public static func sessionTitle(_ name: String, project: String?) -> String {
    let n = MultiplayerPane.clean(name).trimmingCharacters(in: .whitespaces)
    guard let p = project.map({ MultiplayerPane.clean($0).trimmingCharacters(in: .whitespaces) }), !p.isEmpty else { return n }
    let lead = p + " · "
    guard n.count > lead.count, n.lowercased().hasPrefix(lead.lowercased()) else { return n }
    return String(n.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
  }

  static func short(_ s: String, _ max: Int = 20) -> String {
    let n = MultiplayerPane.clean(s)
    return n.count <= max ? n : String(n.prefix(max - 1)) + "…"
  }

  /// Ścieżka w jednej linii, ucięta z lewej wielokropkiem (koniec ścieżki zostaje widoczny).
  static func shortLeft(_ s: String, _ max: Int) -> String {
    let n = MultiplayerPane.clean(s)
    return n.count <= max ? n : "…" + String(n.suffix(max - 1))
  }

  static func modeWord(_ write: Bool) -> String { write ? "can change files" : "read only" }

  /// Ile zostało do wygaśnięcia (ms) w chwili `now`.
  public static func remaining(_ r: MPAgentRequestState, now: Double) -> Double {
    guard let c = r.card else { return 0 }
    return max(0, c.remainingMs - max(0, now - r.cardAt))
  }

  /// Stan wyniku: karta poza decyzją albo odliczanie doszło do zera (nil = czeka na decyzję).
  public static func outcome(_ r: MPAgentRequestState, now: Double) -> String? {
    guard let c = r.card else { return nil }
    if !c.isOpen { return c.state }
    return remaining(r, now: now) <= 0 ? "expired" : nil
  }

  /// Powód końca bez odpowiedzi → jedna linia (kod usługi, nigdy treść).
  public static func failedText(_ reason: String?, session: String?) -> String {
    switch reason {
    case "timeout"?: return "stopped at its time limit · no answer"
    case "codex-error"?: return "Codex ended with an error · no answer"
    case "too-much-output"?: return "its output was too long · no answer"
    case "agent-unavailable"?: return "\(short(session ?? "the session", 14)) was never free · nothing typed"
    case "not-confirmed"?: return "\(short(session ?? "the session", 14)) didn’t confirm it · may be typed"
    case "recipient-restarted"?: return "modularOS restarted mid-task · no answer"
    case "no-codex"?: return "Codex isn’t installed on this Mac"
    case "bad-project"?: return "that project is gone · nothing ran"
    case "bypass-session"?, "permissions-unknown"?: return "that session can’t take it · nothing ran"
    case "pair-removed"?: return "the pair was removed · no answer"
    case "key-changed"?: return "their key changed · no answer"
    default: return "ended without an answer · \(MultiplayerPane.clean(reason ?? "error"))"
    }
  }

  // MARK: model

  public static func make(_ r: MPAgentRequestState, now: Double, zone: TimeZone = .current) -> MultiplayerPaneModel {
    let name = MultiplayerQuestionPane.shortName(r.card?.from.displayName ?? "")
    var m = MultiplayerPaneModel(title: "\(MultiplayerPane.title) › \(name.isEmpty ? "…" : name)", state: "", stateTone: .tx,
                                 lines: [], keys: [], sentence: nil, focusOrder: [], focus: .question)
    m.stateWhole = true
    let back = MPKey(.esc, "esc", "back", .later)
    guard let c = r.card else {
      m.state = "…"; m.stateTone = .dim
      m.keys = [back]
      if let s = r.sentence { m.sentence = (s, r.sentenceTone) }
      return m
    }
    let who = MultiplayerPane.clean(c.from.displayName)
    let quote = MultiplayerQuestionPane.cleanMultiline(c.quote)
    let hour = { MultiplayerQuestionPane.hour(c.decidedAt, zone: zone) }
    let tail = { (s: String) in [s, hour()].compactMap { $0 }.joined(separator: " · ") }
    let codex = c.executor?.kind == "codex-task"
    let session = c.executor?.session.map { short($0) }
    let project = c.executor?.project.map { short($0) }
    let unreviewed = MultiplayerPane.fit("its answer goes back to \(who) unreviewed", "its answer goes back to them unreviewed", max: 44)

    // Szkic odpowiadającego czeka na Ciebie (`review`, `needs-owner`, starsze `answer-ready`).
    if c.awaitsOwner, !r.stopping {
      held(&m, r, c, who: who, quote: quote, now: now, back: back)
      if let s = r.sentence {
        m.sentence = (s, r.sentenceTone)
        if r.retry { m.keys.insert(MPKey(.cmdR, "⌘R", "retry", .retry, keeps: true), at: 0) }
      }
      return m
    }

    switch outcome(r, now: now) {
    case nil:
      pending(&m, r, c, who: who, quote: quote, now: now)
    case "allowed"? where c.executor?.kind == "superagent" && !r.stopping,
         "working"? where c.executor?.kind == "superagent" && !r.stopping:
      // Odpowiadający czyta; nic tu nie czeka na Ciebie poza hamulcem.
      let sa = c.superagent
      m.lines = [.quote(quote, done: true), .gap, .text("only reads", .dim)]
      m.state = MPSuperagentText.stage(sa).lowercased(); m.stateTone = .tx2
      m.stateDot = sa?.stage == "working" || sa?.stage == "queued" || sa?.stage == nil
      m.brake = MPBrake(enabled: true, help: "Stop ⌘.", action: .stopWork)
      m.keys = [back]
    case "allowed"?, "working"?:
      // Stare zadanie z wykonawcą sprzed 2.10 (sesja albo Codex): tylko stan, hamulec i wyjście.
      let working = c.state == "working"
      m.lines = [.quote(quote, done: true), .gap] + executorRows(c, codex: codex, session: session, project: project)
      if r.stopping {
        m.state = "stopping"; m.stateTone = .amber
        m.lines += [.text(codex ? "asked Codex to stop · waiting for it to end"
                                : "Esc was sent to \(session ?? "the session") · waiting", .tx2)]
        m.brake = MPBrake(enabled: false, help: "Stop", action: .stopWork)
      } else {
        m.state = working ? "working" : "allowed"; m.stateTone = .tx2; m.stateDot = true
        if !working, !codex, let w = c.wait {
          m.lines += [.text("waiting for \(session ?? "the session") · \(MPExecWait.why(w.reason))", .tx2),
                      .text("it tries for 10 min", .dim)]
        } else if !working {
          m.lines += [.text(codex ? "the Codex task is starting" : "waiting for \(session ?? "the session") to be free", .tx2)]
        } else {
          m.lines += [.text(codex ? "Codex works on it in \(project ?? "the project")"
                                  : "one prompt was typed into \(session ?? "the session")", .tx2)]
        }
        if c.executor?.kind != "superagent" { m.lines.append(.text(unreviewed, .dim)) }
        m.brake = MPBrake(enabled: true, help: working ? "Stop ⌘." : "Cancel ⌘.", action: .stopWork)
      }
      m.keys = [back]
    case "answered"?:
      m.state = tail("answered"); m.stateTone = .tx2
      let by = c.executor?.kind == "superagent" || c.executor == nil ? "your agent"
        : (codex ? "Codex task" : (session ?? "Claude Code"))
      m.lines = [.quote(quote, done: true), .gap,
                 .answerer(MPAnswererRow(id: "done", sign: .dot(.done), name: by,
                                         detail: codex ? (project ?? "") : "", state: "done", stateTone: .tx2, focused: false,
                                         dimmed: false))]
      if let a = c.answer {
        m.lines.append(.signed("✓", MultiplayerQuestionPane.cleanMultiline(a.text), sign: .tx2, tone: .tx2))
        if a.masked == 1 { m.lines.append(.text("1 value was masked before it left", .tx2)) }
        if a.masked > 1 { m.lines.append(.text("\(a.masked) values were masked before they left", .tx2)) }
        if a.truncated { m.lines.append(.text("cut at 16,000 characters", .tx2)) }
      }
      // „went back” dopiero, gdy usługa zapisała, że druga osoba odpowiedź odebrała; wstrzymana nie wychodzi wcale.
      if c.withheld != nil {
        m.lines.append(.text(MultiplayerPane.fit("withheld · \(who) won’t get it", "withheld · they won’t get it", max: 44), .amber))
      } else {
        // Stare zadanie (sesja albo Codex sprzed 2.10) mówi jeszcze, kto odpowiedział; odpowiadający nie ma dopisku.
        let to = c.executor?.kind == "superagent" || c.executor == nil ? ""
          : " · " + (codex ? "Codex in \(project ?? "the project")" : (session ?? "the session"))
        let head = c.answerReadAt != nil ? "went back to" : "ready for"
        m.lines.append(.text(MultiplayerPane.fit("\(head) \(who)\(to)", "\(head) them\(to)", max: 44), .dim))
      }
      m.keys = (c.answer == nil ? [] : [MPKey(.cmdC, "⌘C", "copy answer", .copyAnswer, side: false)]) + [back]
    case "declined"? where c.reason == "stopped" || c.reason == "stop-unconfirmed" || c.stop != nil:
      stopped(&m, r, c, who: who, quote: quote, codex: codex, session: session, hour: hour())
      m.keys = [back]
    case "declined"?:
      m.state = tail("declined"); m.stateTone = .dim
      m.lines = [.quote(quote, done: true)]
      let reason = MultiplayerPane.clean(c.declineText ?? "")
      if !reason.isEmpty {
        m.lines.append(.signed("✗", reason, sign: .red, tone: .tx2))
        m.lines.append(peerSees(c, who: who, saved: ("saved · \(who) sees declined and this line", "saved · they see declined and this line")))
      } else {
        m.lines.append(peerSees(c, who: who, saved: ("saved · \(who) sees declined", "saved · they see declined")))
      }
      m.keys = [back]
    case "failed"?:
      m.state = tail("failed"); m.stateTone = .red
      m.lines = [.quote(quote, done: true), .gap] + executorRows(c, codex: codex, session: session, project: project)
      // Tylko pierwsza litera: „Claude Code” i „Terminal” w zdaniach 2.10.5 zostają nazwami własnymi.
      m.lines += [.text(MPSuperagentText.failed(c.reason).map { $0.prefix(1).lowercased() + $0.dropFirst() } ?? failedText(c.reason, session: session), .tx2),
                  peerSees(c, who: who, saved: ("nothing went back · \(who) sees failed", "nothing went back · they see failed"))]
      m.keys = [back]
    case "canceled"?:
      m.state = tail("canceled"); m.stateTone = .dim
      m.lines = [.quote(quote, done: true), .text(MultiplayerPane.fit("\(who) took the request back", "they took the request back", max: 44), .tx2)]
      switch c.stop {
      case "confirmed"?: m.lines.append(.text(codex ? "the Codex task was ended" : "nothing more runs for it here", .dim))
      case "failed"?: m.lines.append(.text(codex ? "a Codex process may still run here" : "\(session ?? "your agent") may still be working", .amber))
      case "requested"?: m.lines.append(.text(codex ? "asked Codex to stop · waiting for it" : "waiting for it to stop", .dim))
      default: break
      }
      m.keys = [back]
    case let s?:
      // `expired` i każde inne zakończenie bez decyzji tutaj.
      m.state = s == "expired" ? "expired" : "closed"; m.stateTone = s == "expired" ? .red : .dim
      m.lines = [.quote(quote, done: true),
                 peerSees(c, who: who, saved: ("nothing ran · \(who) sees \(s == "expired" ? "expired" : "it closed")",
                                               "nothing ran · they see \(s == "expired" ? "expired" : "it closed")"))]
      m.keys = [back]
    }
    if let s = r.sentence {
      m.sentence = (s, r.sentenceTone)
      if r.retry { m.keys.insert(MPKey(.cmdR, "⌘R", "retry", .retry, keeps: true), at: 0) }
    }
    return m
  }

  /// Szkic czeka na Ciebie: `review` (Send · Edit · Don’t send) albo „nie wiem” (Answer yourself · Don’t send).
  /// Wysyłka i odmowa tylko kliknięciem.
  private static func held(_ m: inout MultiplayerPaneModel, _ r: MPAgentRequestState, _ c: MultiplayerInboxCard, who: String,
                           quote: String, now: Double, back: MPKey) {
    let dontSend = MPKey.click("don’t send", .dontSend, keeps: true)
    m.lines = [.quote(quote, done: true), .gap]
    if c.needsOwner {
      m.state = "your agent doesn’t know"; m.stateTone = .amber
      if let t = c.superagent?.answer?.text.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
        m.lines.append(.signed("?", MultiplayerQuestionPane.cleanMultiline(t), sign: .tx2, tone: .tx2))
      }
      if r.step == .answerSelf {
        m.lines.append(.answerField(r.reason, placeholder: "answer yourself", focused: true))
        let ok = !r.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        m.keys = (ok ? [MPKey.click("send", .sendSelfAnswer)] : []) + [MPKey(.esc, "esc", "back", .back)]
      } else {
        m.lines.append(.text(MultiplayerPane.fit("\(who) gets only what you write", "they get only what you write", max: 44), .dim))
        m.keys = [MPKey.click("answer yourself", .armSelfAnswer), dontSend, back]
      }
      return
    }
    m.state = "your agent’s answer"; m.stateTone = .tx2
    guard let draft = c.heldDraft(for: r.id) else {
      m.lines.append(.text(draftUnavailable, .amber))
      m.keys = [MPKey(.cmdR, "⌘R", "retry", .retry, keeps: true), back]
      return
    }
    if r.step == .editHeld {
      m.lines.append(.answerField(r.reason, placeholder: "your answer", focused: true))
      m.keys = [MPKey.click("send", .sendHeldAnswer), MPKey(.esc, "esc", "back", .back)]
      return
    }
    m.lines.append(.signed("✓", draft, sign: .tx2, tone: .tx))
    if let label = c.superagent?.answer?.source?.label.map({ MultiplayerPane.clean($0) }), !label.isEmpty {
      m.lines.append(.text("from: \(label)", .dim))
    } else {
      let src = RightThread.sourceLine(c.source, now: now)
      m.lines.append(.text(src.text, src.tone))
    }
    m.lines.append(.text(MultiplayerPane.fit("\(who) gets it when you send it", "they get it when you send it", max: 44), .dim))
    m.keys = [MPKey.click("send", .sendHeldAnswer), MPKey(.cmdE, "⌘E", "edit", .editHeldAnswer), dontSend, back]
  }

  /// Wiersze klucz–wartość wykonawcy po zgodzie: kto odpowiada, projekt i tryb (zadanie Codexa).
  static func executorRows(_ c: MultiplayerInboxCard, codex: Bool, session: String?, project: String?) -> [MPLine] {
    guard c.executor != nil else { return [] }
    var out: [MPLine] = [.kv(key: "answers", value: codex ? "new Codex task" : (session ?? "a Claude Code session"), strong: false)]
    if codex {
      out.append(.kv(key: "project", value: project ?? "—", strong: false))
      // Tryb tylko z karty: „read only” wyłącznie przy `read-only`; brak albo inny tryb nie udaje odczytu.
      switch c.executor?.mode {
      case readOnly?: out.append(.kv(key: "access", value: modeWord(false), strong: false))
      case workspaceWrite?: out.append(.kv(key: "access", value: modeWord(true), strong: true))
      default: out.append(.kv(key: "access", value: "not known", strong: true))
      }
    }
    return out + [.gap]
  }

  /// Linia o tym, co widzi druga osoba: `saved`, gdy usługa ma wynik na dysku; przy `declineSaved:false` druga osoba
  /// czyta zadanie tak, jak jest na dysku, więc linia mówi tylko, że wynik nie jest zapisany (`working` = zadanie było
  /// w pracy, gdy zatrzymanie go obniżyło).
  static func peerSees(_ c: MultiplayerInboxCard, who: String, saved: (String, String), working: Bool = false) -> MPLine {
    guard c.declineSaved == false else { return .text(MultiplayerPane.fit(saved.0, saved.1, max: 44), .dim) }
    return .text(working ? MultiplayerPane.fit("not saved · \(who) still sees it working", "not saved · they still see it working", max: 44)
                         : MultiplayerPane.fit("not saved · \(who) doesn’t see it yet", "not saved · they don’t see it yet", max: 44), .amber)
  }

  /// Zatrzymanie przez tego człowieka: słowo „stopped” tylko przy `stop: confirmed` z karty (bez pola nie ma
  /// potwierdzenia), a to, co widzi druga osoba, dopiero po zapisie.
  private static func stopped(_ m: inout MultiplayerPaneModel, _ r: MPAgentRequestState, _ c: MultiplayerInboxCard, who: String,
                              quote: String, codex: Bool, session: String?, hour: String?) {
    m.lines = [.quote(quote, done: true), .gap]
    switch c.stop ?? "failed" {
    case "confirmed":
      m.state = ["stopped", hour].compactMap { $0 }.joined(separator: " · "); m.stateTone = .dim
      m.lines += [.signed("■", codex ? "stopped by you · the Codex task ended" : "stopped by you · \(session ?? "the session") took Esc",
                          sign: .dim, tone: .tx2),
                  peerSees(c, who: who, saved: ("nothing went back · \(who) sees stopped", "nothing went back · they see stopped"),
                           working: true)]
    case "requested":
      m.state = "stopping"; m.stateTone = .amber
      m.lines += [.text(codex ? "asked Codex to stop · waiting for it to end" : "Esc was sent to \(session ?? "the session") · waiting", .tx2)]
      m.brake = MPBrake(enabled: false, help: "Stop", action: .stopWork)
    default:
      m.state = "stop not confirmed"; m.stateTone = .amber
      m.lines.append(.text(codex ? "a Codex process may still run here" : "\(session ?? "the session") may still be working", .tx2))
      // Bez pola `stop` karta nie mówi, co przeczyta druga osoba: zostaje tylko to, że odpowiedź nie wychodzi.
      m.lines.append(c.stop == nil && c.declineSaved != false
                     ? .text("nothing goes back", .dim)
                     : peerSees(c, who: who, saved: ("nothing goes back · \(who) sees not stopped", "nothing goes back · they see not stopped"),
                                working: true))
    }
  }

  /// Karta przed decyzją: kto prosi, prośba, odpowiadający z zakresem i zgodą (przyciski), albo krok powodu.
  private static func pending(_ m: inout MultiplayerPaneModel, _ r: MPAgentRequestState, _ c: MultiplayerInboxCard, who: String,
                              quote: String, now: Double) {
    let left = remaining(r, now: now)
    m.side = MPSide(text: "expires \(MultiplayerPersonPane.left(left))", tone: (left / 1000).rounded(.up) < 120 ? .amber : .dim)
    let decline = MPKey(.cmdDelete, "⌘⌫", "decline", .armDecline, keeps: true)
    let later = MPKey(.esc, "esc", "later", .later)
    switch r.step {
    case .answerSelf:
      // WP-SUPERAGENT-CC §16.2 (A-N4): „Answer yourself” przed zgodą — pole, wychodzi tylko tekst człowieka.
      m.state = "answer yourself"; m.stateTone = .tx
      m.lines = [.quote(quote, done: true), .gap,
                 .answerField(r.reason, placeholder: "answer yourself", focused: true),
                 .text(MultiplayerPane.fit("\(who) gets only what you write", "they get only what you write", max: 44), .dim)]
      let ok = !r.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      m.keys = (ok ? [MPKey.click("send", .sendSelfAnswer)] : []) + [MPKey(.esc, "esc", "back", .back)]
      if r.saving { m.sentence = ("saving…", .dim) }
    case .editHeld:
      // Szkic stoi tylko po zgodzie; przed decyzją nie ma czego wysyłać.
      m.lines = [.quote(quote, done: true)]
      m.keys = [later]
    case .reason:
      m.state = "decline?"; m.stateTone = .amber
      m.lines = [.quote(quote, done: true), .gap,
                 .answerField(r.reason, placeholder: MultiplayerPane.fit("reason for \(who) · optional", "reason · optional", max: 42), focused: true),
                 .text(MultiplayerPane.fit("\(who) sees this line · 80 characters at most", "they see this line · 80 characters at most", max: 44), .dim)]
      m.keys = [MPKey.click("decline", .sendDecline, keeps: true), MPKey(.esc, "esc", "back", .back)]
    case .card:
      m.state = r.count > 1 ? "asks your agent · \(r.position) of \(r.count)" : "asks your agent"; m.stateTone = .tx
      var lines: [MPLine] = [.shield("verified by Tailscale · \(MultiplayerPane.clean(c.from.login))"),
                             .kv(key: "code", value: c.from.keyWords ?? "—", strong: false), .gap,
                             .quote(quote, done: false),
                             .title("your agent", right: "", tone: .tx2, focus: nil)]
      var agentKeys: [MPKey] = []
      if offersAgent(r), let sa = c.superagent {
        if sa.holdAnswers != nil {
          lines.append(.text(RightThreadConsentView.reviewLine(holdAnswers: sa.holdAnswers), sa.holdAnswers == false ? .amber : .tx2))
        }
        for (i, s) in (sa.scope ?? []).enumerated() {
          // Okno klasyczne skleja wiersze kolumny w oryginalne zdanie usługi.
          m.whole[lines.count] = scopeText(s)
          for (k, row) in scopeRows(s).enumerated() {
            if k > 0 { m.joins.insert(lines.count) }
            lines.append(.text(row, i < 2 ? .tx : .tx2))
          }
        }
        let shortWho = MultiplayerQuestionPane.shortName(c.from.displayName)
        agentKeys = [MPKey.click("let my agent answer", .allowSuperagent)]
        if !sa.alwaysAllow {
          agentKeys.append(MPKey.click(shortWho.isEmpty ? "always for this person" : "always for \(shortWho)", .alwaysAllowSuperagent))
        }
      } else {
        lines.append(.text(c.superagent.map { MPSuperagentText.unavailable($0.why).lowercased() } ?? "your agent can’t answer this here", .tx2))
      }
      m.lines = lines
      // §16.2 (A-N4): „answer yourself” stoi przed zgodą (bez agenta, tylko kursor) — przy usłudze z odpowiadającym
      // (pole `superagent`); starsza usługa przyjmuje `answer` tylko po „nie wiem”.
      let selfKey: [MPKey] = c.superagent == nil ? [] : [MPKey.click("answer yourself", .armSelfAnswer)]
      m.keys = agentKeys + selfKey + [decline, later]
      if r.saving { m.sentence = ("saving…", .dim) }
    }
  }

  /// Odmowa usługi na karcie prośby do agenta → jedna linia (nil = bez interfejsu, tylko dziennik).
  public static func refusalText(status: Int?, code: String?, name: String) -> (String, MPTone)? {
    guard let status else { return ("the service didn’t answer · try again", .amber) }
    switch code {
    case "not-saved": return ("not saved · nothing ran", .red)
    case "content-changed": return ("the request changed · read it again", .amber)
    // §10.2: `send` przy „nie wiem” (tylko `answer {text}`) i zgoda na wykonawcę sprzed 2.10.
    case "needs-text": return ("your agent doesn’t know · answer yourself", .amber)
    case "executor-retired": return ("update modularOS to answer this · nothing ran", .amber)
    case "expired": return ("expired · nothing was sent", .dim)
    case "state-changed": return ("the request changed · read it again", .amber)
    case "bad-project": return ("that project is gone · choose again", .amber)
    case "busy": return ("a Codex task already runs · try later", .amber)
    case "secret-in-reason": return ("reason looks like a secret · remove it", .red)
    case "in-progress": return ("still saving · try again in a moment", .dim)
    case "unknown-task": return (MultiplayerPane.fit("\(name)’s request is no longer here", "this request is no longer here", max: 40), .dim)
    case "not-in-beta": return ("not in this beta", .dim)
    case "not-accepting": return ("requests from people are off · nothing ran", .amber)
    case "app-only", "agent-caller", "unidentified-caller": return nil
    default: return ("refused by the service · \(code ?? String(status))", .amber)
    }
  }
}
