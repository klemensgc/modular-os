// Kontrakt rundy 2 widgetu (R2; kontrakt core ↔ widget): pola opcjonalne `GET /api/agents?monitor=1`,
// które demon liczy w JEDNYM miejscu dla listy, kropek, licznika i powiadomień (D7):
//   · `mine` na górze: `visible` (przypięci + żywi w terminalach pluginu, najpilniejszy pierwszy), `others` (reszta
//     żywych: Terminal.app, w tle, schowani po 4 h ciszy) i `pins` (`{pinned, bell}` po identyfikatorze agenta;
//     demon trzyma je po sessionId, więc przeżywają przeładowanie pluginu);
//   · per agent `question` (`{text, options:[{label, description?}], multi?}`) i `permission` (`{tool, command}`).
// Model sprzątania (`core/tidy.ts`): `mine.rules` (progi demona; obecność = gesty „×” i „Clear finished”),
// `mine.tidyable` (ile wierszy schowa „Clear finished”), `mine.stale` (stare pytania w „Recent”, wyszarzone) i `mine.unseen`.
// `others` to szuflada „Recent · N”. Stary demon bez `rules` → bez gestów, etykieta i wiersze jak dotąd.
// Stary demon bez pól → `mine == nil`, `question == nil`, `permission == nil` i widget działa jak przed R2.
// Dekodowanie pobłażliwe (jak reszta `AgentsSnapshot`): zły kształt pola = brak pola, wiersz zostaje.
import Foundation

/// Przypięcie i dzwonek agenta (D6): pinezka = widoczny w lewym skrzydle i na górze listy, dzwonek = może przerwać.
public struct WidgetPin: Equatable, Sendable {
  public var pinned: Bool
  public var bell: Bool

  public init(pinned: Bool = false, bell: Bool = false) {
    self.pinned = pinned
    self.bell = bell
  }
}

/// Zbiór „moich” agentów z demona (D7).
public struct WidgetMine: Equatable, Sendable {
  /// Przypięci + żywi w terminalach pluginu; kolejność z demona: najpilniejszy pierwszy.
  public var visible: [String]
  /// Reszta żywych (szuflada „Others · N”).
  public var others: [String]
  public var pins: [String: WidgetPin]
  /// Podzbiór `others` w grupie `needs`, najdłużej czekający pierwszy (R3 S6: bursztynowa kropka szuflady).
  public var othersWaiting: [String] = []
  /// Wiersze, którym dzwonek włączyło skupienie (R3 S1; widget rysuje dzwonek przygaszony-włączony).
  public var autoBell: [String] = []
  /// Sprzątanie (16.11): demon liczy model sprzątania (`mine.rules`) — widget pokazuje „×” i „Clear finished”.
  public var tidy = false
  /// Ile wierszy schowałoby „Clear finished”.
  public var tidyable = 0
  /// Podzbiór `others` i `older`: stare pytania (wyszarzone, bez bursztynowej kropki).
  public var stale: [String] = []
  /// K0-135: agenci pominięci w `others` tylko z wieku albo limitu usługi (`AgentsSnapshot.withOlder`).
  public var older: [String] = []
  /// Okno „Others” usługi w ms (`rules.recentWindowMs`): młodszy w `older` wypadł przez sam limit.
  public var recentWindowMs: Double = 12 * 3_600_000
  /// Wiersze `done`, których końca właściciel jeszcze nie obejrzał.
  public var unseen: [String] = []
  /// Demon podaje `unseen` (MINIMAL-A §3.2: bez pola każdy `done` bez wejścia liczy się jako nieobejrzany).
  public var unseenKnown = false
  /// FOLLOW: śledzeni wprost (najpilniejszy pierwszy); nil = stary demon.
  public var followed: [String]?

  public init(visible: [String] = [], others: [String] = [], pins: [String: WidgetPin] = [:],
              othersWaiting: [String] = [], autoBell: [String] = []) {
    self.visible = visible
    self.others = others
    self.pins = pins
    self.othersWaiting = othersWaiting
    self.autoBell = autoBell
  }

  public func pin(_ id: String) -> WidgetPin { pins[id] ?? WidgetPin() }
}

/// Opcja pytania agenta.
public struct WidgetQuestionOption: Equatable, Sendable {
  public var label: String
  public var description: String

  public init(label: String, description: String = "") {
    self.label = label
    self.description = description
  }
}

/// Jedna część pytania wieloczęściowego (`question.parts` usługi): treść, opcje i wybór wielokrotny tej części.
public struct WidgetQuestionPart: Equatable, Sendable {
  public var text: String
  public var options: [WidgetQuestionOption]
  public var multi: Bool

  public init(text: String, options: [WidgetQuestionOption], multi: Bool = false) {
    self.text = text
    self.options = options
    self.multi = multi
  }
}

/// Pytanie agenta z opcjami (AskUserQuestion; demon ma je już dla tablicy).
public struct WidgetAgentQuestion: Equatable, Sendable {
  /// Treść, opcje i wybór wielokrotny części na karcie: pierwszej z usługi, a w pytaniu wieloczęściowym tej, przy
  /// której jest szkic odpowiedzi (`WidgetQuestionDraft.shown`).
  public var text: String
  public var options: [WidgetQuestionOption]
  public var multi: Bool
  /// Identyfikator decyzji w demonie (odsyłany z odpowiedzią: nieaktualna nie zostanie wpisana).
  public var requestId: String?
  /// Liczba pytań w decyzji; ≥ 2 = pytanie wieloczęściowe.
  public var steps: Int
  /// Okno pytania stoi już tylko w terminalu agenta (`terminalQuestion` usługi): odpowiedź z karty do niego nie trafi.
  public var terminal: Bool
  /// Wszystkie części pytania wieloczęściowego (pierwsza = część z pól wyżej); puste przy jednym pytaniu i ze starej
  /// usługi (wtedy kilka pytań naraz zostaje do przeczytania z odesłaniem do terminala).
  public var parts: [WidgetQuestionPart] = []
  /// Część na karcie (od 0) i odpowiedź, którą już na niej wybrano (powrót przyciskiem „Back”).
  public var step = 0
  public var stepAnswer: WidgetAnswerValue?
  /// Każda część ma już odpowiedź w szkicu (ostatnia część po dyktowaniu: karta pokazuje „Send”).
  public var draftComplete = false
  /// Pole własnej odpowiedzi (decyzja 1, 2.13.0): tekst bieżącej części tak, jak stoi w polu (bufor pisania albo tekst
  /// zapisany w szkicu; nil = brak) i czy człowiek w nim teraz pisze. Ustawia `WidgetLines` z `WidgetInteraction`;
  /// nie wchodzi w tożsamość karty (pisanie nie uzbraja karty od nowa).
  public var fieldText: String?
  public var fieldEditing = false

  public init(text: String, options: [WidgetQuestionOption] = [], multi: Bool = false, requestId: String? = nil,
              steps: Int = 1, terminal: Bool = false, parts: [WidgetQuestionPart] = []) {
    self.text = text
    self.options = options
    self.multi = multi
    self.requestId = requestId
    self.steps = steps
    self.terminal = terminal
    self.parts = parts
  }

  /// Pytanie wieloczęściowe, na które karta odpowiada sama: usługa trzyma decyzję (`requestId`) i podała każdą część.
  public var multiPart: Bool { steps > 1 && parts.count == steps && !terminal && requestId != nil }
  /// Karta stoi na ostatniej części (jej wybór wysyła komplet odpowiedzi).
  public var lastStep: Bool { step >= steps - 1 }
  /// Da się odpowiedzieć z karty (opcje są, usługa wciąż trzyma decyzję; kilka pytań tylko z wszystkimi częściami).
  public var answerable: Bool { !options.isEmpty && !terminal && (steps <= 1 || multiPart) }
  /// Pytanie z opcjami, na które odpowiada się w terminalu (okno oddane przez usługę albo kilka pytań ze starej usługi,
  /// bez części): karta pokazuje je do przeczytania, opcje bez przycisków i jeden gest do terminala tej sesji.
  public var inTerminal: Bool { !options.isEmpty && (terminal || (steps > 1 && !multiPart)) }
  /// Karta ma pole „Type your own answer…”: da się odpowiedzieć z karty, a usługa trzyma decyzję (`requestId`) — każda
  /// część pytania wieloczęściowego i pytanie jednoczęściowe. Bez pola przy terminalu, zgodzie i starej usłudze.
  public var fieldShown: Bool { answerable && requestId != nil }
  /// Odpowiedź może czekać w szkicu (`WidgetQuestionDraft`): pytanie wieloczęściowe albo jednoczęściowe z polem.
  public var draftable: Bool { multiPart || (steps <= 1 && fieldShown) }
  /// Tekst z pola po przycięciu (pusty = nil).
  public var fieldWords: String? {
    guard let t = fieldText?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
  }
}

/// Prośba o pozwolenie (D9: „Allow / Deny” z pełnym poleceniem na widoku).
public struct WidgetPermission: Equatable, Sendable {
  public var tool: String
  public var command: String
  public var requestId: String?
  /// Demon przyciął polecenie (pełne w terminalu).
  public var truncated: Bool
  /// Opis słowami z wywołania narzędzia (`tool_input.description`, WIDGET-R4); nil = stary demon albo brak opisu.
  public var description: String?
  /// Zgoda Codexa dla polecenia, którego karta nie pokazuje w całości (`truncated`): bez Allow, tylko Deny i odpowiedź
  /// w Codexie (usługa i tak odrzuca takie Allow, 409 `truncated`).
  public var answerInCodex: Bool
  /// Sesja z aplikacji Codex (klient `codex-app`, bez terminala): karta nie proponuje terminala.
  public var inCodexApp = false

  /// Zdanie zamiast „Allow …?”, gdy Allow nie ma (`answerInCodex`); to samo przy odmowie `truncated` z usługi.
  public static let tooLongCodexText = "Command too long to show, answer in Codex"

  /// Karta rysuje Allow.
  public var allowable: Bool { !answerInCodex }

  public init(tool: String, command: String, requestId: String? = nil, truncated: Bool = false,
              description: String? = nil, answerInCodex: Bool = false) {
    self.tool = tool
    self.command = command
    self.requestId = requestId
    self.truncated = truncated
    self.description = description
    self.answerInCodex = answerInCodex
  }
}

extension AgentsSnapshot {
  /// `mine` (R2); nil przy braku pola albo złym kształcie (stary demon).
  static func decodeMine(_ r: JSONFields) -> WidgetMine? {
    guard let m = try? r.optObject("mine") else { return nil }
    var out = WidgetMine()
    out.visible = (try? m.optStrings("visible")) ?? []
    out.others = (try? m.optStrings("others")) ?? []
    if let p = try? m.optObject("pins") {
      for (id, v) in p.object {
        guard let o = v as? [String: Any] else { continue }
        let f = JSONFields(o, path: p.key(id))
        out.pins[id] = WidgetPin(pinned: (try? f.optBool("pinned")) ?? false, bell: (try? f.optBool("bell")) ?? false)
      }
    }
    // Agent w obu listach: zostaje w `visible` (jeden zbiór, D7).
    let vis = Set(out.visible)
    out.others = out.others.filter { !vis.contains($0) }
    // R3: tylko z `others` (kropka szuflady), dzwonek skupienia tylko informacyjnie.
    let oth = Set(out.others)
    out.othersWaiting = (((try? m.optStrings("othersWaiting")) ?? nil) ?? []).filter { oth.contains($0) }
    out.autoBell = ((try? m.optStrings("autoBell")) ?? nil) ?? []
    // Sprzątanie: gesty tylko przy `rules` (obiekt); liczby i listy pobłażliwie.
    let rules = (try? m.optObject("rules")) ?? nil
    out.tidy = rules != nil
    if let w = (try? rules?.optInt("recentWindowMs")) ?? nil, w > 0 { out.recentWindowMs = Double(w) }
    out.tidyable = max(0, ((try? m.optInt("tidyable")) ?? nil) ?? 0)
    out.older = (((try? m.optStrings("older")) ?? nil) ?? []).filter { !vis.contains($0) && !oth.contains($0) }
    let old = Set(out.older)
    out.stale = (((try? m.optStrings("stale")) ?? nil) ?? []).filter { oth.contains($0) || old.contains($0) }
    let unseen = (try? m.optStrings("unseen")) ?? nil
    out.unseen = unseen ?? []
    out.unseenKnown = unseen != nil
    out.followed = (try? m.optStrings("followed")) ?? nil
    return out
  }

  /// Migawka z agentami, których usługa pominęła z wieku albo limitu, a człowiek chce ich widzieć (K0-135): pracujący
  /// i czekający zawsze, przy „Keep in the list” wszyscy, inaczej ci, którzy przy „Quiet after” nie są jeszcze cisi. Przy
  /// „Fold into Others” także cisi odcięci samym limitem, żeby „Others” nie gubiło nikogo z okna usługi. Jedno miejsce,
  /// przed modelem, więc lista, menu, gesty i `session.place` widzą to samo.
  public func withOlder(_ layout: NotchLayout) -> AgentsSnapshot {
    let older = Set((mine?.older ?? []) + (filter?.older ?? []))
    guard !older.isEmpty else { return self }
    let after = layout.quiet == .keep ? .never : layout.quietAfter
    let stale = Set(mine?.stale ?? []), window = mine?.recentWindowMs ?? 0
    var back = Set<String>(), done = Set<String>(), waiting = Set<String>()
    for a in agents where older.contains(a.id) {
      let asks = a.group == "needs" && !stale.contains(a.id)
      let recent = now.flatMap { n in a.lastActive.map { n - $0 <= window } } ?? false
      guard a.group == "working" || asks || !after.passed(now: now, lastActive: a.lastActive)
        || (layout.quiet == .fold && recent) else { continue }
      back.insert(a.id)
      if a.group == "done" || a.group == "idle" { done.insert(a.id) }
      if asks { waiting.insert(a.id) }
    }
    guard !back.isEmpty else { return self }
    var s = self
    if var m = mine {
      let add = m.older.filter(back.contains)
      m.others += add
      m.othersWaiting += add.filter(waiting.contains)
      m.older.removeAll(where: back.contains)
      m.tidyable += add.filter(done.contains).count
      s.mine = m
    }
    if var f = filter {
      let add = f.older.filter(back.contains)
      f.others += add
      f.older.removeAll(where: back.contains)
      f.tidyable += add.filter(done.contains).count
      s.filter = f
    }
    return s
  }

  /// `question` wiersza, a bez niego `terminalQuestion` (pytanie do przeczytania, odpowiedź w terminalu); bez tekstu =
  /// brak. Opcje bez etykiety pomijane.
  static func decodeQuestion(_ a: JSONFields) -> WidgetAgentQuestion? {
    if let q = decodeQuestion(a, key: "question", terminal: false) { return q }
    return decodeQuestion(a, key: "terminalQuestion", terminal: true)
  }

  private static func decodeQuestion(_ a: JSONFields, key: String, terminal: Bool) -> WidgetAgentQuestion? {
    guard let q = try? a.optObject(key), let text = try? q.optString("text"),
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let opts: [WidgetQuestionOption] = (try? q.optObjects("options"))?.compactMap { o in
      guard let l = try? o.optString("label"), !l.isEmpty else { return nil }
      return WidgetQuestionOption(label: l, description: (try? o.optString("description")) ?? "")
    } ?? []
    let steps = max(1, (try? q.optInt("steps")) ?? 1)
    return WidgetAgentQuestion(text: text, options: opts, multi: (try? q.optBool("multi")) ?? false,
                               requestId: terminal ? nil : try? q.optString("requestId"),
                               steps: steps, terminal: terminal,
                               parts: terminal || steps < 2 ? [] : decodeParts(q, steps: steps, first: text))
  }

  /// `parts` pytania wieloczęściowego: każda część z treścią i co najmniej jedną opcją, tyle ile `steps`, pierwsza
  /// o treści pola `text`. Inaczej puste (karta zostaje do przeczytania): nigdy częściowa lista.
  private static func decodeParts(_ q: JSONFields, steps: Int, first: String) -> [WidgetQuestionPart] {
    guard let raw = try? q.optObjects("parts"), raw.count == steps else { return [] }
    var out: [WidgetQuestionPart] = []
    for p in raw {
      guard let t = try? p.optString("text"), !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let os = try? p.optObjects("options") else { return [] }
      let opts: [WidgetQuestionOption] = os.compactMap { o in
        guard let l = try? o.optString("label"), !l.isEmpty else { return nil }
        return WidgetQuestionOption(label: l, description: (try? o.optString("description")) ?? "")
      }
      guard !opts.isEmpty, opts.count == os.count else { return [] }
      out.append(WidgetQuestionPart(text: t, options: opts, multi: (try? p.optBool("multi")) ?? false))
    }
    // Treści części muszą być różne: odpowiedzi idą do Claude Code kluczowane treścią pytania.
    guard Set(out.map(\.text)).count == out.count else { return [] }
    return out.first?.text == first ? out : []
  }

  /// `permission` wiersza; bez polecenia = brak.
  static func decodePermission(_ a: JSONFields) -> WidgetPermission? {
    guard let p = try? a.optObject("permission"), let cmd = try? p.optString("command"),
          !cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return WidgetPermission(tool: (try? p.optString("tool")) ?? "", command: cmd, requestId: try? p.optString("requestId"),
                            truncated: (try? p.optBool("truncated")) ?? false,
                            description: ((try? p.optString("description")) ?? nil).flatMap {
                              let t = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                              return t.isEmpty ? nil : t
                            })
  }
}
