// Tryb dopasowania wcięcia „Customize your notch” (WP-NOTCH-DOPASOWANIE §8, decyzja 6a): prawdziwe wcięcie pokazuje
// sesje przykładowe, a obok niego stoi panel z pytaniami. Tu: pytania, odpowiedzi i ich teksty (dosłownie z prototypu
// B, §9), podpowiedzi zależne od wyboru, wspólny stan powiązania
// wcięcie ↔ pytanie (`hlOf` i `pvOf` z prototypu). Czysta logika bez AppKit: wcięcie i panel tylko rysują. Zapis idzie
// wyłącznie do `NotchLayoutStore` (widok przy wcięciu) — nic nie startuje, nic się nie zamyka, usługa i hooki zostają
// bez zmian.
import Foundation

/// Teksty panelu i menu sygnetu.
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
  /// Pozycja menu sygnetu i przełączniki pod nią.
  public static let menuItem = "Customize notch…"
  public static let button = "Customize"
  /// Settings › Notch: wiersz włączający tryb dopasowania.
  public static let settingsLabel = "agent list"
  public static let settingsButton = "customize notch…"
  public static let settingsHelp = "Which agents show, what comes first, quiet sessions, +, what a row shows and how agents are named."
  /// Wskazówka pod pytaniem 6: własna nazwa sesji (ołówek po najechaniu wiersza w prawdziwym wcięciu).
  public static let renameTip = "Hover a row and click ✎ to rename it."
  /// Drugi rząd pytania 3 (K0-135): po jakim czasie skończony agent uchodzi za cichego.
  public static let quietAfter = "Quiet after"
  /// Sekcja panelu (dawne podmenu w menu sygnetu).
  public static let visibleTitle = NotchVisibilityCopy.menuTitle
}

/// Odpowiedź pytania wyboru: wartość zapisu, etykieta przycisku i opis (podpowiedź).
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
  /// pod pytaniem.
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
      return [CustomizeOption("fold", "Fold into Others", "Quiet sessions share one line at the bottom."),
              CustomizeOption("keep", "Keep in the list", "Everything stays in view, oldest at the bottom."),
              CustomizeOption("hide", "Hide", "Quiet sessions leave the notch. Nothing gets closed.")]
    case .plus:
      return [CustomizeOption("superagent", "Talk to Superagent", "What you write goes to your superagent."),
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

/// Stan trybu dopasowania: bieżące wskazanie (najechanie), podgląd na próbę, szuflada „Others” sesji przykładowych.
public struct CustomizeState: Equatable, Sendable {
  /// Wskazanie spod kursora (nil = kursor nie stoi na pytaniu ani na elemencie wcięcia).
  public private(set) var link: CustomizeLink?
  /// Klik przełącznika pytania 5 wyłącza podgląd na próbę do następnego ruchu kursora.
  public private(set) var noPreview = false
  /// Szuflada „Others · N” sesji przykładowych rozwinięta.
  public var drawerOpen = false

  public init() {}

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

  /// Pierścień we wcięciu (nil = bez podświetlenia, wcięcie w pełnej jasności).
  public func mark(_ l: NotchLayout) -> CustomizeMark? { link?.mark(order: l.order) }

  /// Podgląd na próbę (prototyp `pvOf`): tylko gdy kursor stoi po stronie pytań — od strony wcięcia nie, żeby wiersze
  /// nie skakały pod kursorem. Pytanie 2: kolejność wskazanej odpowiedzi; pytanie 5: wskazana część włączona;
  /// pytanie 6: nazwa wskazanej odpowiedzi.
  public func preview(_ l: NotchLayout) -> NotchLayout {
    guard let s = link, let part = s.part, !noPreview, s.source == .pane else { return l }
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
  public func on(_ q: CustomizeQuestion) -> Bool { link?.q == q }

  /// Odpowiedź albo część wskazana z wcięcia (`.lit`: obwódka w akcencie).
  public func lit(_ q: CustomizeQuestion, part: String) -> Bool { link?.q == q && link?.part == part }

  // MARK: podpowiedzi

  /// Zdanie pod pytaniem: za wyborem (pytanie 2, 5 i 6 — także za podglądem na próbę).
  public func hint(_ q: CustomizeQuestion, _ l: NotchLayout) -> String {
    let trial = previewing && link?.q == q ? link?.part : nil
    return CustomizeNotch.hint(q, l, trial: trial)
  }
}

/// Logika panelu niezależna od stanu: podpowiedzi i części wiersza.
public enum CustomizeNotch {
  /// Przełączniki pytania 5 w kolejności prototypu. Project i Task ustawia od 2.14.1 pytanie 6 (decyzja z 2.14.1: jeden
  /// przełącznik jednej rzeczy).
  public static let parts: [(part: NotchLayout.Part, label: String)] = [
    (.logo, "Logo"), (.status, "Status"), (.age, "Age"), (.question, "Question line"),
  ]

  /// Odpowiedzi drugiego rzędu pytania 3.
  public static let quietAfter: [(after: NotchLayout.QuietAfter, label: String)] = [
    (.hour1, "1 hour"), (.hours4, "4 hours"), (.hours12, "12 hours"), (.never, "Never"),
  ]
  public static let neverQuiet = "Finished agents stay in the list."

  /// Zdanie pod pytaniem 3: przy „Fold into Others” podaje wybrany czas, przy „Never” nikt nie jest cichy.
  static func quietHint(_ l: NotchLayout) -> String {
    let time: String
    switch l.quietAfter {
    case .never: return neverQuiet
    case .hour1: time = "an hour"
    case .hours4: time = "4 hours"
    case .hours12: time = "12 hours"
    }
    if l.quiet == .fold { return "Finished over \(time) ago: one line at the bottom." }
    return CustomizeQuestion.quiet.options.first { $0.value == l.quiet.rawValue }?.detail ?? ""
  }

  public static let statusOn = "With status on, long rows get cut at the end."
  public static let rowDefault = "Status is off: the dot already says it, so nothing gets cut."
  public static let rowChanged = "Click a part to show or hide it."

  /// Silnik pigułki w nagłówku pytania 4 (tylko przy nowym agencie w projekcie).
  public static func engine(_ l: NotchLayout) -> WidgetEngine? {
    l.plus == .project ? l.plusEngine : nil
  }

  /// Ustawienia takie, jakie zadziałają na tym Macu: silnika, którego tu nie ma, „+” nie użyje i bierze dostępny.
  public static func onThisMac(_ l: NotchLayout, engines: [WidgetEngine]) -> NotchLayout {
    var n = l
    if !engines.contains(l.plusEngine), let e = engines.first { n.plusEngine = e }
    return n
  }

  /// Zdanie pod pytaniem. `trial` = odpowiedź albo część pokazywana na próbę (pytanie 2, 5 i 6).
  public static func hint(_ q: CustomizeQuestion, _ l: NotchLayout, trial: String? = nil) -> String {
    switch q {
    case .agents:
      let v = q.selected(l)
      return q.options.first { $0.value == v }?.detail ?? ""
    case .quiet: return quietHint(l)
    case .order:
      let v = trial ?? l.order.rawValue
      return q.options.first { $0.value == v }?.detail ?? ""
    case .name:
      let v = trial ?? l.naming.rawValue
      return q.options.first { $0.value == v }?.detail ?? ""
    case .plus:
      switch l.plus {
      case .superagent: return "What you write goes to your superagent."
      case .project: return "Pick a project. A new \(l.plusEngine.title) agent starts right away."
      case .off: return "No + in the notch."
      }
    case .row:
      if l.row.status || trial == NotchLayout.Part.status.rawValue { return statusOn }
      return l.row.partsDefault ? rowDefault : rowChanged
    }
  }

  /// Pozycje menu silnika w pigułce pytania 4: silniki, które są na tym Macu.
  public static func engineMenu(_ l: NotchLayout, engines list: [WidgetEngine]) -> [(engine: WidgetEngine, on: Bool)] {
    guard l.plus == .project else { return [] }
    return list.map { ($0, $0 == l.plusEngine || list.count == 1) }
  }

  /// Wybór silnika z menu pigułki: zapisuje `plusEngine` tylko przy „New agent in a project”.
  public static func pickEngine(_ e: WidgetEngine, in l: NotchLayout) -> NotchLayout {
    guard l.plus == .project else { return l }
    var n = l
    n.plusEngine = e
    return n
  }
}
