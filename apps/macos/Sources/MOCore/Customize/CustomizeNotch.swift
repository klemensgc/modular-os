// Tryb dopasowania wcięcia „Customize your notch” (WP-NOTCH-DOPASOWANIE §8, decyzja 6a): prawdziwe wcięcie pokazuje
// sesje przykładowe, a obok niego stoi panel z pytaniami. Tu: pytania, odpowiedzi i ich teksty (dosłownie z prototypu
// B, §9), podpowiedzi zależne od wyboru, dwa tryby (z menu: 6 pytań; onboarding: 4 kroki), wspólny stan powiązania
// wcięcie ↔ pytanie (`hlOf` i `pvOf` z prototypu). Czysta logika bez AppKit: wcięcie i panel tylko rysują. Zapis idzie
// wyłącznie do `NotchLayoutStore` (widok przy wcięciu) — nic nie startuje, nic się nie zamyka, usługa i hooki zostają
// bez zmian. Superagent działa zawsze na Claude Code (decyzja 5: Codex „Soon”).
import Foundation

/// Teksty panelu, onboardingu, kroku „Get started” i menu sygnetu.
public enum CustomizeNotchCopy {
  /// Tytuł panelu obok wcięcia.
  public static let title = "Customize your notch"
  /// Cichy podpis pod sesjami przykładowymi w prawdziwym wcięciu (nikt nie weźmie ich za prawdziwe).
  public static let sample = "Sample sessions"
  /// Małe „×” w panelu (VoiceOver, podpowiedź): kończy tryb jak „Done”.
  public static let close = "Close"
  /// Linia panelu, gdy prawdziwy agent czeka na człowieka w czasie dopasowania (nic nie ginie, nic nie otwiera się samo).
  public static func waiting(_ n: Int) -> String? {
    guard n > 0 else { return nil }
    return (n == 1 ? "1 needs you" : "\(n) need you") + " — Done to see them"
  }
  public static let applies = "Changes apply right away."
  public static let reset = "Reset"
  public static let done = "Done"
  public static let onboardingNote = "You can change this later from the menu bar."
  public static let back = "Back"
  public static let next = "Next"
  public static let finishTitle = "Your notch is set."
  public static let finishText = "Change it any time: click the modularOS icon in the menu bar, then Customize notch… There you can also choose what a row shows and how agents are named."
  /// „Step 2 of 4”.
  public static func step(_ i: Int, of n: Int) -> String { "Step \(i + 1) of \(n)" }
  /// Pozycja menu sygnetu i przełączniki pod nią.
  public static let menuItem = "Customize notch…"
  /// Krok listy „Get started”, pozycja „What's new” i ich przycisk.
  public static let stepTitle = "Customize your notch"
  public static let button = "Customize"
  public static let whatsNew = "Pick which agents show, what comes first and what + does. Newest sessions now sit on top."
  /// Settings › Notch: wiersz włączający tryb dopasowania.
  public static let settingsLabel = "agent list"
  public static let settingsButton = "customize notch…"
  public static let settingsHelp = "Which agents show, what comes first, quiet sessions, +, what a row shows and how agents are named."
  /// Wskazówka pod pytaniem 6: własna nazwa sesji (ołówek po najechaniu wiersza w prawdziwym wcięciu).
  public static let renameTip = "Hover a row and click ✎ to rename it."
  /// Sekcja panelu (dawne podmenu w menu sygnetu).
  public static let visibleTitle = NotchVisibilityCopy.menuTitle
  /// Dopisek przy Codexie jako silniku Superagenta (decyzja 5).
  public static let soon = WidgetPlusCopy.soon
}

/// Tryb panelu: z menu sygnetu (6 pytań i sekcja „Visible in the notch”) albo onboarding (4 kroki, bez pytań 5 i 6).
public enum CustomizeMode: String, Equatable, Sendable {
  case full, onboarding

  public var questions: [CustomizeQuestion] {
    self == .full ? CustomizeQuestion.allCases : CustomizeQuestion.allCases.filter { $0 != .row && $0 != .name }
  }

  /// Wysokość pytań ze stopką w panelu (pt; bez nagłówka, sekcji „Visible in the notch” i linii czekających). Tryb
  /// z menu: pięć pytań po 86 pt, pytanie 6 ze wskazówką o zmianie nazwy (86 + 16), stopka.
  public var bodyHeight: Double { self == .full ? 594 : 408 }
}

/// Odpowiedź pytania wyboru: wartość zapisu, etykieta przycisku i opis (onboarding, podpowiedź).
public struct CustomizeOption: Equatable, Sendable, Identifiable {
  public var value: String
  public var label: String
  public var detail: String
  public var id: String { value }

  public init(_ value: String, _ label: String, _ detail: String) {
    self.value = value
    self.label = label
    self.detail = detail
  }
}

/// Pytanie panelu (numer = `rawValue`).
public enum CustomizeQuestion: Int, CaseIterable, Equatable, Sendable, Identifiable {
  case agents = 1, order, quiet, plus, row, name

  public var id: Int { rawValue }

  public var title: String {
    switch self {
    case .agents: return "Which agents?"
    case .order: return "What comes first?"
    case .quiet: return "What about quiet sessions?"
    case .plus: return "What should + do?"
    case .row: return "What does a row show?"
    case .name: return "How are agents named?"
    }
  }

  /// Etykieta przełącznika w menu sygnetu („Agents”, „First”); nil = pytanie bez przełącznika w menu.
  public var menuLabel: String? {
    switch self {
    case .agents: return "Agents"
    case .order: return "First"
    default: return nil
    }
  }

  /// Odpowiedzi pytania wyboru (pytanie 5 to przełączniki części wiersza: `CustomizeNotch.parts`). Opis = podpowiedź
  /// pod pytaniem (1–3, 6) i opis odpowiedzi w onboardingu (1–4).
  public var options: [CustomizeOption] {
    switch self {
    case .agents:
      return [CustomizeOption("claude", "Claude Code", "Only Claude Code sessions. Codex keeps working, unseen."),
              CustomizeOption("codex", "Codex", "Only Codex sessions. Claude Code keeps working, unseen."),
              CustomizeOption("both", "Both", "Both in one list. The small logo tells them apart.")]
    case .order:
      return [CustomizeOption("newest", "Newest", "The session that moved last sits on top."),
              CustomizeOption("needs", "Needs you", "Sessions waiting for your answer go first, then newest.")]
    case .quiet:
      return [CustomizeOption("fold", "Fold into Others", "Finished over an hour ago: one line at the bottom."),
              CustomizeOption("keep", "Keep in the list", "Everything stays in view, oldest at the bottom."),
              CustomizeOption("hide", "Hide", "Quiet sessions leave the notch. Nothing gets closed.")]
    case .plus:
      return [CustomizeOption("superagent", "Talk to Superagent", "Your Superagent knows your sessions and takes over."),
              CustomizeOption("project", "New agent in a project", "Pick a project. A new agent starts right away."),
              CustomizeOption("off", "Off", "No + in the notch.")]
    case .row:
      return []
    case .name:
      return [CustomizeOption(NotchLayout.Naming.projectTask.rawValue, "Project · task", "The project first, then what the agent works on."),
              CustomizeOption(NotchLayout.Naming.task.rawValue, "Task only", "Just what the agent works on. Longer names fit."),
              CustomizeOption(NotchLayout.Naming.project.rawValue, "Project only", "Just the project or folder the agent works in.")]
    }
  }

  /// Odpowiedzi tego pytania mają część powiązania (`CustomizeLink.part`): najechanie na nie pokazuje je we wcięciu
  /// (pytanie 2 i 6 — na próbę, zanim padnie wybór).
  public var linksOptions: Bool { self == .order || self == .name }

  /// Wybrana odpowiedź w ustawieniach (pytanie 5: nil).
  public func selected(_ l: NotchLayout) -> String? {
    switch self {
    case .agents: return l.agents.rawValue
    case .order: return l.order.rawValue
    case .quiet: return l.quiet.rawValue
    case .plus: return l.plus.rawValue
    case .row: return nil
    case .name: return l.naming.rawValue
    }
  }

  /// Ustawienia po wyborze odpowiedzi (nieznana wartość = bez zmian).
  public func choosing(_ value: String, in l: NotchLayout) -> NotchLayout {
    var n = l
    switch self {
    case .agents: if let v = NotchLayout.Agents(rawValue: value) { n.agents = v }
    case .order: if let v = NotchLayout.Order(rawValue: value) { n.order = v }
    case .quiet: if let v = NotchLayout.Quiet(rawValue: value) { n.quiet = v }
    case .plus: if let v = NotchLayout.Plus(rawValue: value) { n.plus = v }
    case .row: break
    case .name: if let v = NotchLayout.Naming(rawValue: value) { n.naming = v }
    }
    return n
  }

  /// Etykieta wybranej odpowiedzi (ekran końcowy onboardingu, zwinięte pytania).
  public func answer(_ l: NotchLayout) -> String {
    guard let v = selected(l) else { return "" }
    return options.first { $0.value == v }?.label ?? ""
  }
}

/// Element wcięcia, który pytanie zmienia (pierścień podświetlenia) albo który wskazuje pytanie (najechanie we wcięciu).
/// `row` = cały pierwszy wiersz (pytanie 5 bez wskazanej części); `name` = nazwa wiersza (projekt · zadanie albo
/// własna nazwa, pytanie 6).
public enum CustomizeMark: String, Equatable, Sendable, CaseIterable {
  case dot, logo, name, status, age, ask, others, plus, row

  /// Odstępy pierścienia wokół elementu (pt, poziomo i pionowo; prototyp `placeRings`). Ujemny = węższy.
  public var ringInset: (x: Double, y: Double) {
    switch self {
    case .logo: return (3, 8)
    case .dot: return (4, 11)
    case .age: return (3, 8)
    case .name: return (4, 6)
    case .status: return (4, 3)
    case .ask: return (5, 3)
    case .others: return (-7, -1)
    case .plus: return (3, 3)
    case .row: return (0, 0)
    }
  }

  /// Pierścień wokół każdego elementu osobno (nazwa, status, linia pytania); reszta — jeden wokół wszystkich naraz
  /// (kolumna kropek, logo, wieku; „Others” z cichymi wierszami).
  public var ringEach: Bool { self == .name || self == .status || self == .ask }

  /// Powiązanie z pytaniem przy najechaniu na element wcięcia (kropka stanu i wiek: pytanie 2 z odpowiedzią).
  public var link: CustomizeLink {
    switch self {
    case .dot: return CustomizeLink(.order, part: NotchLayout.Order.needs.rawValue, from: .notch)
    case .age: return CustomizeLink(.order, part: NotchLayout.Order.newest.rawValue, from: .notch)
    case .logo: return CustomizeLink(.agents, from: .notch)
    case .others: return CustomizeLink(.quiet, from: .notch)
    case .plus: return CustomizeLink(.plus, from: .notch)
    case .name: return CustomizeLink(.name, from: .notch)
    case .status: return CustomizeLink(.row, part: NotchLayout.Part.status.rawValue, from: .notch)
    case .ask: return CustomizeLink(.row, part: NotchLayout.Part.question.rawValue, from: .notch)
    case .row: return CustomizeLink(.row, from: .notch)
    }
  }
}

/// Powiązanie wcięcie ↔ pytanie: które pytanie (i która odpowiedź albo część) jest wskazane i skąd przyszło wskazanie
/// (`pane` = panel z pytaniami, `notch` = element prawdziwego wcięcia z sesjami przykładowymi).
public struct CustomizeLink: Equatable, Sendable {
  public enum Source: String, Equatable, Sendable { case pane, notch }

  public var q: CustomizeQuestion
  /// Odpowiedź pytania 2 („newest”/„needs”) albo 6 (`NotchLayout.Naming`), albo część wiersza pytania 5
  /// (`NotchLayout.Part`); nil = całe pytanie.
  public var part: String?
  public var source: Source

  public init(_ q: CustomizeQuestion, part: String? = nil, from source: Source = .pane) {
    self.q = q
    self.part = part
    self.source = source
  }

  /// To samo wskazanie bez względu na źródło.
  public func same(_ o: CustomizeLink?) -> Bool { o.map { $0.q == q && $0.part == part } ?? false }

  /// Pierścień we wcięciu (prototyp `hlOf`): q1 → logo; q2 → kropki stanu dla „needs”, wiek dla „newest” (bez części:
  /// za bieżącą kolejnością); q3 → „Others” i ciche; q4 → „+”; q5 → część wiersza, bez części pierwszy wiersz;
  /// q6 → nazwa wiersza.
  public func mark(order: NotchLayout.Order) -> CustomizeMark {
    switch q {
    case .agents: return .logo
    case .order: return (part ?? order.rawValue) == NotchLayout.Order.needs.rawValue ? .dot : .age
    case .quiet: return .others
    case .plus: return .plus
    case .name: return .name
    case .row:
      switch part.flatMap(NotchLayout.Part.init(rawValue:)) {
      case .logo?: return .logo
      case .project?, .task?: return .name
      case .status?: return .status
      case .age?: return .age
      case .question?: return .ask
      case nil: return .row
      }
    }
  }
}

/// Stan trybu dopasowania: tryb, bieżące wskazanie (najechanie), podgląd na próbę, krok onboardingu, szuflada „Others”
/// sesji przykładowych.
public struct CustomizeState: Equatable, Sendable {
  public enum Effect: Equatable, Sendable {
    /// Zapis `notch.customize.onboarded = true` („Done” w kroku 4).
    case markOnboarded
    /// Koniec trybu: wcięcie wraca do prawdziwych sesji, panel znika („Done” z menu albo ekranu końcowego, „×”).
    case close
  }

  public private(set) var mode: CustomizeMode
  /// Wskazanie spod kursora (nil = kursor nie stoi na pytaniu ani na elemencie wcięcia).
  public private(set) var link: CustomizeLink?
  /// Klik przełącznika pytania 5 wyłącza podgląd na próbę do następnego ruchu kursora.
  public private(set) var noPreview = false
  /// Bieżący krok onboardingu (0…3) i ekran końcowy.
  public private(set) var step = 0
  public private(set) var finished = false
  /// Szuflada „Others · N” sesji przykładowych rozwinięta.
  public var drawerOpen = false

  public init(mode: CustomizeMode) { self.mode = mode }

  public static let onboardingSteps = 4

  /// Ponowne wejście w tryb w innym trybie panelu (onboarding od pierwszego kroku).
  public mutating func open(_ m: CustomizeMode) {
    guard m != mode else { return }
    self = CustomizeState(mode: m)
  }

  // MARK: najechanie

  /// Kursor wskazał pytanie, odpowiedź albo element wcięcia (nil = nic). Zmiana wskazania przywraca podgląd na próbę.
  /// false = nic się nie zmieniło.
  @discardableResult
  public mutating func hover(_ l: CustomizeLink?) -> Bool {
    if l == link { return false }
    link = l
    noPreview = false
    return true
  }

  /// Kursor zszedł z elementu `l`: zdejmuje wskazanie tylko wtedy, gdy to wciąż ono (inny element mógł już wejść).
  /// `parent` = wskazanie zawierającego pytania (wyjście z odpowiedzi do tła pytania).
  public mutating func leave(_ l: CustomizeLink, parent: CustomizeLink? = nil) {
    guard link == l else { return }
    link = parent
    noPreview = false
  }

  /// Kursor wyszedł z panelu i wcięcia: wszystko zdjęte.
  public mutating func leaveAll() {
    link = nil
    noPreview = false
  }

  /// Klik przełącznika części wiersza (pytanie 5): bez podglądu na próbę, dopóki kursor się nie ruszy.
  public mutating func toggled() { noPreview = true }

  /// Wskazanie stałe onboardingu: bieżący krok (w kroku 2 z bieżącą kolejnością).
  public func base(_ l: NotchLayout) -> CustomizeLink? {
    guard mode == .onboarding, !finished else { return nil }
    let q = CustomizeQuestion(rawValue: step + 1) ?? .agents
    return CustomizeLink(q, part: q == .order ? l.order.rawValue : nil)
  }

  /// Wskazanie, które rysują panel i wcięcie: spod kursora albo stałe onboardingu.
  public func shown(_ l: NotchLayout) -> CustomizeLink? { link ?? base(l) }

  /// Pierścień we wcięciu (nil = bez podświetlenia, wcięcie w pełnej jasności).
  public func mark(_ l: NotchLayout) -> CustomizeMark? { shown(l)?.mark(order: l.order) }

  /// Podgląd na próbę (prototyp `pvOf`): tylko gdy kursor stoi po stronie pytań — od strony wcięcia nie, żeby wiersze
  /// nie skakały pod kursorem. Pytanie 2: kolejność wskazanej odpowiedzi; pytanie 5: wskazana część włączona;
  /// pytanie 6: nazwa wskazanej odpowiedzi.
  public func preview(_ l: NotchLayout) -> NotchLayout {
    guard let s = shown(l), let part = s.part, !noPreview else { return l }
    if let k = link, k.source != .pane { return l }
    var p = l
    switch s.q {
    case .order: if let o = NotchLayout.Order(rawValue: part) { p.order = o }
    case .name: if let n = NotchLayout.Naming(rawValue: part) { p.naming = n }
    case .row:
      if let x = NotchLayout.Part(rawValue: part), !p.row.shows(x) { p.row = p.row.toggling(x) }
    default: break
    }
    return p
  }

  /// Podgląd na próbę działa teraz (podpowiedź pod pytaniem idzie za odpowiedzią pokazywaną na próbę).
  public var previewing: Bool { link?.source == .pane && link?.part != nil && !noPreview }

  /// Pytanie zaznaczone (`.on`: tło i numer w akcencie).
  public func on(_ q: CustomizeQuestion, _ l: NotchLayout) -> Bool { shown(l)?.q == q }

  /// Odpowiedź albo część wskazana z wcięcia (`.lit`: obwódka w akcencie).
  public func lit(_ q: CustomizeQuestion, part: String, _ l: NotchLayout) -> Bool {
    guard let s = shown(l) else { return false }
    return s.q == q && s.part == part
  }

  // MARK: podpowiedzi

  /// Zdanie pod pytaniem: za wyborem (pytanie 2, 5 i 6 — także za podglądem na próbę).
  public func hint(_ q: CustomizeQuestion, _ l: NotchLayout) -> String {
    let trial = previewing && link?.q == q ? link?.part : nil
    return CustomizeNotch.hint(q, l, trial: trial)
  }

  // MARK: onboarding

  /// „Next” (kroki 1–3) albo „Done” (krok 4: zapis znacznika i ekran końcowy).
  public mutating func next() -> [Effect] {
    guard mode == .onboarding, !finished else { return [] }
    link = nil
    if step >= Self.onboardingSteps - 1 {
      finished = true
      return [.markOnboarded]
    }
    step += 1
    return []
  }

  public mutating func back() {
    guard mode == .onboarding, !finished, step > 0 else { return }
    step -= 1
    link = nil
  }

  /// Klik w zwinięte pytanie: powrót (albo skok) do kroku.
  public mutating func go(to s: Int) {
    guard mode == .onboarding, !finished, (0..<Self.onboardingSteps).contains(s) else { return }
    step = s
    link = nil
  }

  /// Główny przycisk stopki: „Next”, w kroku 4 „Done”; tryb z menu i ekran końcowy — „Done” (kończy tryb).
  public var primary: String {
    mode == .onboarding && !finished && step < Self.onboardingSteps - 1 ? CustomizeNotchCopy.next : CustomizeNotchCopy.done
  }

  /// Klik głównego przycisku stopki.
  public mutating func primaryTap() -> [Effect] {
    if mode == .full || finished { return [.close] }
    return next()
  }

  /// „Back” w stopce (od kroku 2, nie na ekranie końcowym).
  public var showsBack: Bool { mode == .onboarding && !finished && step > 0 }
}

/// Logika panelu niezależna od stanu: podpowiedzi, części wiersza, ekran końcowy.
public enum CustomizeNotch {
  /// Przełączniki pytania 5 w kolejności prototypu. Project i Task ustawia od 2.14.1 pytanie 6 (decyzja z 2.14.1: jeden
  /// przełącznik jednej rzeczy).
  public static let parts: [(part: NotchLayout.Part, label: String)] = [
    (.logo, "Logo"), (.status, "Status"), (.age, "Age"), (.question, "Question line"),
  ]

  public static let statusOn = "With status on, long rows get cut at the end."
  public static let rowDefault = "Status is off: the dot already says it, so nothing gets cut."
  public static let rowChanged = "Click a part to show or hide it."

  /// Silnik Superagenta: zawsze Claude Code (decyzja 5).
  public static let superagentEngine = WidgetEngine.claude

  /// Silnik pigułki w nagłówku pytania 4 (nil = „+” wyłączony, bez pigułki).
  public static func engine(_ l: NotchLayout) -> WidgetEngine? {
    switch l.plus {
    case .superagent: return superagentEngine
    case .project: return l.plusEngine
    case .off: return nil
    }
  }

  /// Zdanie pod pytaniem. `trial` = odpowiedź albo część pokazywana na próbę (pytanie 2, 5 i 6).
  public static func hint(_ q: CustomizeQuestion, _ l: NotchLayout, trial: String? = nil) -> String {
    switch q {
    case .agents, .quiet:
      let v = q.selected(l)
      return q.options.first { $0.value == v }?.detail ?? ""
    case .order:
      let v = trial ?? l.order.rawValue
      return q.options.first { $0.value == v }?.detail ?? ""
    case .name:
      let v = trial ?? l.naming.rawValue
      return q.options.first { $0.value == v }?.detail ?? ""
    case .plus:
      switch l.plus {
      case .superagent: return "Your Superagent runs on \(superagentEngine.title) and knows your sessions."
      case .project: return "Pick a project. A new \(l.plusEngine.title) agent starts right away."
      case .off: return "No + in the notch."
      }
    case .row:
      if l.row.status || trial == NotchLayout.Part.status.rawValue { return statusOn }
      return l.row.partsDefault ? rowDefault : rowChanged
    }
  }

  /// Wiersz ekranu końcowego: odpowiedź, przy pytaniu 4 z silnikiem („Talk to Superagent · Claude Code”), gdy „+” nie
  /// jest wyłączony.
  public static func finishAnswer(_ q: CustomizeQuestion, _ l: NotchLayout) -> String {
    let a = q.answer(l)
    if q == .plus, let e = engine(l) { return a + " · " + e.title }
    return a
  }

  /// Pozycje menu silnika w pigułce pytania 4: przy Superagencie Claude Code (wybrany) i Codex „Soon” niewybieralny
  /// (decyzja 5); przy projekcie dostępne silniki (Codex tylko, gdy jest na Macu) z wyborem `plusEngine`.
  public static func engineMenu(_ l: NotchLayout, codex: Bool) -> [(engine: WidgetEngine, enabled: Bool, on: Bool)] {
    switch l.plus {
    case .superagent: return [(.claude, true, true), (.codex, false, false)]
    case .project:
      let list: [WidgetEngine] = codex ? [.claude, .codex] : [.claude]
      return list.map { ($0, true, $0 == l.plusEngine || (list.count == 1 && $0 == .claude)) }
    case .off: return []
    }
  }

  /// Wybór silnika z menu pigułki: zapisuje `plusEngine` tylko przy „New agent in a project”.
  public static func pickEngine(_ e: WidgetEngine, in l: NotchLayout) -> NotchLayout {
    guard l.plus == .project else { return l }
    var n = l
    n.plusEngine = e
    return n
  }
}
