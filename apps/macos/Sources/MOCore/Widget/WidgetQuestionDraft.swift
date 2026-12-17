// Pytanie wieloczęściowe z karty pod wcięciem (AskUserQuestion z kilkoma pytaniami naraz): karta prowadzi przez każdą
// część („1 of 2” → „2 of 2”), wybór w części zapisuje się w szkicu, „Back” wraca do poprzedniej, a dopiero wybór
// w ostatniej wysyła komplet jedną decyzją (`POST /api/answer {answers: […]}`, wartość na każde pytanie w kolejności
// usługi). Szkic należy do jednej decyzji (`requestId`): inna decyzja tego agenta = szkic nieważny, nic z niego nie
// idzie. Czysta logika; stan trzyma `WidgetInteraction.drafts`, wysyła `WidgetController`.
//
// Pole własnej odpowiedzi (decyzja 1, 2.13.0, WP-NOTCH-DOPASOWANIE §3): tekst z pola karty zapisuje się w części bez
// przejścia dalej (`hold`), także w pytaniu jednoczęściowym z `requestId` (szkic jednej części powstaje wyłącznie
// z tekstu z pola). Wysyła wyłącznie kliknięcie „Next”/„Send”; jednoczęściowe idzie jako `text`, nie `answers`.
import Foundation

/// Odpowiedź na jedną część: opcja (od 0), kilka opcji (wybór wielokrotny) albo własne słowa (dyktowanie).
public enum WidgetAnswerValue: Equatable, Sendable {
  case option(Int)
  case options([Int])
  case text(String)

  /// Wartość w ciele `answers[]`: liczba, tablica liczb (rosnąco, bez powtórek) albo tekst.
  var json: Any {
    switch self {
    case let .option(i): return i
    case let .options(a): return Array(Set(a)).sorted()
    case let .text(t): return t
    }
  }

  /// Opcje zaznaczone tą odpowiedzią (tekst: żadna).
  public var picked: Set<Int> {
    switch self {
    case let .option(i): return [i]
    case let .options(a): return Set(a)
    case .text: return []
    }
  }

  /// Najdłuższa odpowiedź własnymi słowami (jak `text` w `POST /api/answer`).
  public static let textMax = 8000

  /// Odpowiedź z kliknięcia w części `part`: jedna opcja w części z jednym wyborem, co najmniej jedna w części z wyborem
  /// wielokrotnym; indeksy poza opcjami albo kilka opcji w części z jednym wyborem = nil (nic się nie zapisuje).
  public static func choice(_ picked: [Int], part: WidgetQuestionPart) -> WidgetAnswerValue? {
    let set = Set(picked)
    guard !set.isEmpty, set.count == picked.count, set.allSatisfy({ $0 >= 0 && $0 < part.options.count }) else { return nil }
    if part.multi { return .options(set.sorted()) }
    return set.count == 1 ? .option(set.first!) : nil
  }

  /// Odpowiedź własnymi słowami: przycięta, niepusta, najwyżej `textMax` znaków; inaczej nil.
  public static func words(_ s: String) -> WidgetAnswerValue? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty || t.count > textMax ? nil : .text(t)
  }
}

/// Szkic odpowiedzi na pytanie wieloczęściowe jednej decyzji (albo na pytanie jednoczęściowe z tekstem z pola).
public struct WidgetQuestionDraft: Equatable, Sendable {
  public let requestId: String
  public let steps: Int
  /// Część na karcie (od 0).
  public private(set) var step = 0
  /// Odpowiedzi części (nil = jeszcze bez odpowiedzi).
  public private(set) var values: [WidgetAnswerValue?]

  /// Szkic dla pytania, na które karta odpowiada sama (`multiPart`, albo jednoczęściowe z polem: `draftable`);
  /// inaczej nil.
  public init?(question q: WidgetAgentQuestion) {
    guard q.draftable, let rid = q.requestId else { return nil }
    requestId = rid
    steps = max(1, q.steps)
    values = Array(repeating: nil, count: steps)
  }

  /// Szkic należy do tej decyzji (ta sama decyzja i liczba części).
  public func matches(_ q: WidgetAgentQuestion) -> Bool {
    q.draftable && q.requestId == requestId && max(1, q.steps) == steps
  }

  /// Co dalej po odpowiedzi na część.
  public enum Outcome: Equatable, Sendable {
    /// Karta przechodzi do części `step`.
    case next(step: Int)
    /// Ostatnia część ma odpowiedź z dyktowania: czeka na kliknięcie „Send” (`submit`).
    case saved
    /// Każda część ma odpowiedź, a ostatnią dano kliknięciem: komplet do wysłania (w kolejności części).
    case complete([WidgetAnswerValue])
  }

  /// Każda część ma odpowiedź.
  public var complete: Bool { !values.contains(nil) }

  /// Odpowiedź na część `at` (część, która stała na karcie, gdy człowiek ją dał). Inna niż bieżąca = nil, nic się nie
  /// zmienia (karta zdążyła przejść dalej albo wrócić — np. drugi klik podwójnego kliknięcia). `send` = odpowiedź
  /// kliknięciem: w ostatniej części kończy szkic kompletem. Bez kliknięcia (dyktowanie, także zatrzymane limitem
  /// czasu) ostatnia część tylko się zapisuje i czeka na „Send”. Komplet tylko wtedy, gdy każda część ma odpowiedź;
  /// inaczej karta wraca do pierwszej części bez odpowiedzi.
  public mutating func answer(_ v: WidgetAnswerValue, at: Int, send: Bool) -> Outcome? {
    guard at == step, values.indices.contains(at) else { return nil }
    values[at] = v
    if at < steps - 1 {
      step = at + 1
      return .next(step: step)
    }
    if let missing = values.firstIndex(where: { $0 == nil }) {
      step = missing
      return .next(step: step)
    }
    return send ? .complete(values.compactMap { $0 }) : .saved
  }

  /// Tekst z pola zapisany w części `at` BEZ przejścia dalej (koniec pisania: Esc, klik obok, zmiana karty).
  /// Niepusty tekst zastępuje wartość części; nil (pusty tekst) usuwa tylko tekstową wartość części — wybór z kafla
  /// zostaje. Inna część niż bieżąca = false, nic się nie zmienia.
  @discardableResult
  public mutating func hold(_ v: WidgetAnswerValue?, at: Int) -> Bool {
    guard at == step, values.indices.contains(at) else { return false }
    if let v {
      values[at] = v
    } else if case .text? = values[at] {
      values[at] = nil
    }
    return true
  }

  /// „Send” w ostatniej części (kliknięcie): komplet, gdy karta stoi na ostatniej części (`at`) i każda część ma
  /// odpowiedź; inaczej nil.
  public func submit(at: Int) -> [WidgetAnswerValue]? {
    guard at == step, step == steps - 1, complete else { return nil }
    return values.compactMap { $0 }
  }

  /// „Send” kompletu w ostatniej części (karta): każda część ma odpowiedź w szkicu, a ostatnia przyszła słowami albo
  /// jednym wyborem, którego wysyłka się nie udała. Wybór wielokrotny z zaznaczeniem ma własny przycisk „Send”.
  /// Pytanie jednoczęściowe: tylko z tekstem z pola zapisanym w szkicu.
  public static func sendsParts(_ q: WidgetAgentQuestion) -> Bool {
    guard q.draftable, q.lastStep, q.draftComplete, let a = q.stepAnswer else { return false }
    if !q.multiPart {
      if case .text = a { return true }
      return false
    }
    if q.multi, case .options = a { return false }
    return true
  }

  /// Odpowiedź słowami zapisana w części (w miejscu „Say your answer”), w cudzysłowie.
  public static func saidLine(_ q: WidgetAgentQuestion) -> String? {
    guard q.multiPart, case let .text(t)? = q.stepAnswer else { return nil }
    return "“\(t)”"
  }

  /// Przycisk przy tekście w polu (decyzja 1): „Next” w części nieostatniej, „Send” w ostatniej i w pytaniu
  /// jednoczęściowym; nil = pole bez tekstu (albo karty bez pola). Wysyła wyłącznie kliknięcie.
  public static func textButton(_ q: WidgetAgentQuestion) -> String? {
    guard q.fieldShown, q.fieldWords != nil else { return nil }
    return q.multiPart && !q.lastStep ? "Next" : "Send"
  }

  /// Zaznaczenia odłożone przez tekst w polu (wybór wielokrotny): część pytania (`partKey`) i jej kafle.
  public typealias PicksAside = (part: String, picks: Set<Int>)

  /// Klucz części pytania na karcie (decyzja + numer części) dla odłożonych zaznaczeń.
  public static func partKey(_ q: WidgetAgentQuestion) -> String { "\(q.requestId ?? "")#\(q.step)" }

  /// Wybór wielokrotny kontra tekst w polu (ostatnia czynność wygrywa): niepusty tekst odkłada zaznaczenia tej części
  /// (kafle gasną, wysyła tylko „Send” z tekstem), a skasowanie tekstu do pustego przywraca je, o ile w międzyczasie
  /// nic nie zaznaczono. Klik kafla zapomina odłożone (`aside = nil`). Zwraca nowe zaznaczenia.
  public static func picksAfterText(words: Bool, part: String, picked: Set<Int>, aside: inout PicksAside?) -> Set<Int> {
    if words {
      guard !picked.isEmpty else { return picked }
      aside = (part, picked)
      return []
    }
    guard let a = aside, a.part == part, picked.isEmpty else { return picked }
    aside = nil
    return a.picks
  }

  /// Zdanie na karcie, gdy tekst z dyktowania należał do części, której już nie ma na karcie.
  public static let otherPartText = "Your answer was for another part — nothing saved."

  /// Decyzja kontrolera dla odpowiedzi na część (czysta, bez stanu kontrolera).
  public enum Step: Equatable, Sendable {
    /// Odpowiedź na inną decyzję niż ta, którą usługa trzyma teraz: nic nie idzie.
    case stale
    /// Część z chwili kliknięcia albo startu dyktowania nie stoi już na karcie: nic się nie zapisuje.
    case moved
    /// Odpowiedź nie pasuje do części (zły wybór, pusty tekst) albo nie ma czego wysłać.
    case invalid
    /// Nowy szkic: karta na następnej części albo na ostatniej z zapisaną odpowiedzią (czeka na „Send”).
    case keep(WidgetQuestionDraft)
    /// Nowy szkic i komplet do wysłania jedną decyzją.
    case send(WidgetQuestionDraft, [WidgetAnswerValue])
  }

  /// Odpowiedź na część `at` pytania `q` (pytanie usługi, nie część z karty) z kartą wysłaną dla decyzji `requestId`.
  /// `send` = kliknięcie (kafel, „Next”/„Send” wyboru wielokrotnego), false = dyktowanie.
  public static func step(_ q: WidgetAgentQuestion, draft: WidgetQuestionDraft?, requestId: String?, at: Int, send: Bool,
                          value: (WidgetQuestionPart) -> WidgetAnswerValue?) -> Step {
    guard q.draftable, let rid = requestId, rid == q.requestId else { return .stale }
    guard var d = draft.flatMap({ $0.matches(q) ? $0 : nil }) ?? WidgetQuestionDraft(question: q) else { return .stale }
    guard at == d.step else { return .moved }
    let parts = q.multiPart ? q.parts : [WidgetQuestionPart(text: q.text, options: q.options, multi: q.multi)]
    guard parts.indices.contains(at), let v = value(parts[at]), let out = d.answer(v, at: at, send: send) else {
      return .invalid
    }
    if case let .complete(all) = out { return .send(d, all) }
    return .keep(d)
  }

  /// Koniec pisania w polu części `at` pytania `q` (decyzja `requestId` z chwili kliknięcia w pole): tekst w szkicu bez
  /// przejścia dalej. Pusty tekst = `.keep` bez tekstowej wartości części (bez szkicu: `.invalid`, nic do zapisania).
  public static func hold(_ q: WidgetAgentQuestion, draft: WidgetQuestionDraft?, requestId: String?, at: Int,
                          text: String) -> Step {
    guard q.draftable, let rid = requestId, rid == q.requestId else { return .stale }
    let words = WidgetAnswerValue.words(text)
    let existing = draft.flatMap { $0.matches(q) ? $0 : nil }
    if words == nil, existing == nil { return .invalid }
    guard var d = existing ?? WidgetQuestionDraft(question: q) else { return .stale }
    guard d.hold(words, at: at) else { return .moved }
    return .keep(d)
  }

  /// „Send” kliknięty w części `at` pytania `q`: komplet ze szkicu tej decyzji.
  public static func submit(_ q: WidgetAgentQuestion, draft: WidgetQuestionDraft?, requestId: String?, at: Int) -> Step {
    guard q.draftable, let rid = requestId, rid == q.requestId else { return .stale }
    guard let d = draft, d.matches(q) else { return .invalid }
    guard at == d.step else { return .moved }
    guard let all = d.submit(at: at) else { return .invalid }
    return .send(d, all)
  }

  /// „Back”: poprzednia część (jej odpowiedź zostaje zaznaczona). Na pierwszej części nic.
  @discardableResult
  public mutating func back() -> Bool {
    guard step > 0 else { return false }
    step -= 1
    return true
  }

  /// Pytanie tak, jak stoi na karcie: treść, opcje i wybór wielokrotny bieżącej części, numer części i jej odpowiedź.
  /// Pytanie innej decyzji wraca bez zmian. Pytanie jednoczęściowe: to samo pytanie z odpowiedzią ze szkicu.
  public func shown(_ q: WidgetAgentQuestion) -> WidgetAgentQuestion {
    guard matches(q) else { return q }
    var out: WidgetAgentQuestion
    if q.multiPart {
      guard q.parts.indices.contains(step) else { return q }
      out = WidgetQuestionDraft.at(q, step: step, answer: values[step])
    } else {
      out = q
      out.step = 0
      out.stepAnswer = values.first ?? nil
    }
    out.draftComplete = complete
    return out
  }

  /// Część `step` pytania wieloczęściowego na karcie (bez szkicu: pierwsza część, bez odpowiedzi).
  public static func at(_ q: WidgetAgentQuestion, step: Int, answer: WidgetAnswerValue? = nil) -> WidgetAgentQuestion {
    guard q.multiPart, q.parts.indices.contains(step) else { return q }
    var out = q
    let p = q.parts[step]
    out.text = p.text
    out.options = p.options
    out.multi = p.multi
    out.step = step
    out.stepAnswer = answer
    return out
  }
}
