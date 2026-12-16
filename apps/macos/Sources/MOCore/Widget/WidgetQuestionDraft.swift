// Pytanie wieloczęściowe z karty pod wcięciem (AskUserQuestion z kilkoma pytaniami naraz): karta prowadzi przez każdą
// część („1 of 2” → „2 of 2”), wybór w części zapisuje się w szkicu, „Back” wraca do poprzedniej, a dopiero wybór
// w ostatniej wysyła komplet jedną decyzją (`POST /api/answer {answers: […]}`, wartość na każde pytanie w kolejności
// usługi). Szkic należy do jednej decyzji (`requestId`): inna decyzja tego agenta = szkic nieważny, nic z niego nie
// idzie. Czysta logika; stan trzyma `WidgetInteraction.drafts`, wysyła `WidgetController`.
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

/// Szkic odpowiedzi na pytanie wieloczęściowe jednej decyzji.
public struct WidgetQuestionDraft: Equatable, Sendable {
  public let requestId: String
  public let steps: Int
  /// Część na karcie (od 0).
  public private(set) var step = 0
  /// Odpowiedzi części (nil = jeszcze bez odpowiedzi).
  public private(set) var values: [WidgetAnswerValue?]

  /// Szkic dla pytania, na które karta odpowiada sama (`multiPart`); inaczej nil.
  public init?(question q: WidgetAgentQuestion) {
    guard q.multiPart, let rid = q.requestId else { return nil }
    requestId = rid
    steps = q.steps
    values = Array(repeating: nil, count: q.steps)
  }

  /// Szkic należy do tej decyzji (ta sama decyzja i liczba części).
  public func matches(_ q: WidgetAgentQuestion) -> Bool {
    q.multiPart && q.requestId == requestId && q.steps == steps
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

  /// „Send” w ostatniej części (kliknięcie): komplet, gdy karta stoi na ostatniej części (`at`) i każda część ma
  /// odpowiedź; inaczej nil.
  public func submit(at: Int) -> [WidgetAnswerValue]? {
    guard at == step, step == steps - 1, complete else { return nil }
    return values.compactMap { $0 }
  }

  /// „Send” kompletu w ostatniej części (karta): każda część ma odpowiedź w szkicu, a ostatnia przyszła słowami albo
  /// jednym wyborem, którego wysyłka się nie udała. Wybór wielokrotny z zaznaczeniem ma własny przycisk „Send”.
  public static func sendsParts(_ q: WidgetAgentQuestion) -> Bool {
    guard q.multiPart, q.lastStep, q.draftComplete, let a = q.stepAnswer else { return false }
    if q.multi, case .options = a { return false }
    return true
  }

  /// Odpowiedź słowami zapisana w części (w miejscu „Say your answer”), w cudzysłowie.
  public static func saidLine(_ q: WidgetAgentQuestion) -> String? {
    guard q.multiPart, case let .text(t)? = q.stepAnswer else { return nil }
    return "“\(t)”"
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
    guard q.multiPart, let rid = requestId, rid == q.requestId else { return .stale }
    guard var d = draft.flatMap({ $0.matches(q) ? $0 : nil }) ?? WidgetQuestionDraft(question: q) else { return .stale }
    guard at == d.step else { return .moved }
    guard q.parts.indices.contains(at), let v = value(q.parts[at]), let out = d.answer(v, at: at, send: send) else {
      return .invalid
    }
    if case let .complete(all) = out { return .send(d, all) }
    return .keep(d)
  }

  /// „Send” kliknięty w części `at` pytania `q`: komplet ze szkicu tej decyzji.
  public static func submit(_ q: WidgetAgentQuestion, draft: WidgetQuestionDraft?, requestId: String?, at: Int) -> Step {
    guard q.multiPart, let rid = requestId, rid == q.requestId else { return .stale }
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
  /// Pytanie innej decyzji wraca bez zmian.
  public func shown(_ q: WidgetAgentQuestion) -> WidgetAgentQuestion {
    guard matches(q), q.parts.indices.contains(step) else { return q }
    var out = WidgetQuestionDraft.at(q, step: step, answer: values[step])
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
