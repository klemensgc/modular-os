// Ustawienia wcięcia z prototypu B (WP-NOTCH-DOPASOWANIE §7): jakie silniki widać, co stoi pierwsze, co z cichymi
// sesjami, co robi „+” i co pokazuje wiersz. Jedno miejsce prawdy dla trybu „Customize your notch”, menu sygnetu
// i listy przy wcięciu. Czysta wartość i mały magazyn w ustawieniach aplikacji (`UserDefaults`, klucz `notch.layout`,
// JSON v1), bez AppKit. To wyłącznie widok przy wcięciu: niczego nie zamyka, nie przerywa, nie zmienia usługi ani
// hooków; ukryta sesja dalej pracuje.
//
// Klucze `notch.hiddenMacs` i `notch.peopleHidden` (`NotchVisibilityStore`) zostają bez zmian i bez kopiowania —
// ukryty Mac i ukryta sowa People przeżywają aktualizację 1:1.
import Foundation

/// Ustawienia wcięcia. Brak klucza albo zły JSON = wszystkie domyślne.
public struct NotchLayout: Equatable, Sendable, Codable {
  /// „Which agents?”: sesje którego silnika stoją przy wcięciu.
  public enum Agents: String, Equatable, Sendable, Codable, CaseIterable {
    case claude, codex, both
  }

  /// „What comes first?”: najświeższa sesja u góry albo najpierw czekające na Ciebie.
  public enum Order: String, Equatable, Sendable, Codable, CaseIterable {
    case newest, needs
  }

  /// „What about quiet sessions?”: ciche (bez ruchu dłużej niż `QuietAfter`) pod „Others · N”, na dole listy albo wcale.
  public enum Quiet: String, Equatable, Sendable, Codable, CaseIterable {
    case fold, keep, hide
  }

  /// „Quiet after” (K0-135): po jakim czasie bez ruchu skończony agent uchodzi za cichego. Zapis pod kluczem
  /// `quietAfter`: stary zapis bez pola i nieznana wartość = `standard`, starsza aplikacja pole pomija.
  public enum QuietAfter: String, Equatable, Sendable, Codable, CaseIterable {
    case hour1 = "1h", hours4 = "4h", hours12 = "12h", never

    /// Wartość domyślna całej aplikacji: jedyne miejsce, w którym się ją zmienia.
    public static let standard = QuietAfter.hours4

    /// Próg w ms; nil = nikt nie jest cichy.
    public var ms: Double? {
      switch self {
      case .hour1: return 3_600_000
      case .hours4: return 4 * 3_600_000
      case .hours12: return 12 * 3_600_000
      case .never: return nil
      }
    }

    /// Od ostatniego ruchu minął próg (bez danych: nie).
    public func passed(now: Double?, lastActive: Double?) -> Bool {
      guard let ms, let now, let at = lastActive else { return false }
      return now - at >= ms
    }
  }

  /// „What should + do?”: rozmowa z Superagentem, nowy agent w projekcie (domyślnie) albo brak „+”.
  public enum Plus: String, Equatable, Sendable, Codable, CaseIterable {
    case superagent, project, off
  }

  /// Części wiersza („What does a row show?”). Project i Task nigdy nie są wyłączone naraz.
  public struct Row: Equatable, Sendable, Codable {
    public var logo: Bool
    public var project: Bool
    public var task: Bool
    public var status: Bool
    public var age: Bool
    public var question: Bool

    public init(logo: Bool = true, project: Bool = true, task: Bool = true, status: Bool = false, age: Bool = true,
                question: Bool = true) {
      self.logo = logo
      self.project = project
      self.task = task
      self.status = status
      self.age = age
      self.question = question
    }

    public static let `default` = Row()

    /// Części pytania 5 (logo, status, wiek, linia pytania) jak domyślne; nazwa (Project/Task) się nie liczy.
    public var partsDefault: Bool {
      let d = Row.default
      return logo == d.logo && status == d.status && age == d.age && question == d.question
    }

    /// Project albo Task zawsze włączone: oba wyłączone = oba włączone z powrotem (Project).
    public var normalized: Row {
      var r = self
      if !r.project && !r.task { r.project = true }
      return r
    }

    /// Przełączenie części jak w prototypie: wyłączenie ostatniego z pary Project/Task włącza drugi.
    public func toggling(_ part: Part) -> Row {
      var r = self
      switch part {
      case .logo: r.logo.toggle()
      case .project:
        r.project.toggle()
        if !r.project && !r.task { r.task = true }
      case .task:
        r.task.toggle()
        if !r.project && !r.task { r.project = true }
      case .status: r.status.toggle()
      case .age: r.age.toggle()
      case .question: r.question.toggle()
      }
      return r
    }

    public func shows(_ part: Part) -> Bool {
      switch part {
      case .logo: return logo
      case .project: return project
      case .task: return task
      case .status: return status
      case .age: return age
      case .question: return question
      }
    }

    private enum CodingKeys: String, CodingKey { case logo, project, task, status, age, question }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      let d = Row.default
      self.init(logo: (try? c.decodeIfPresent(Bool.self, forKey: .logo)) ?? d.logo,
                project: (try? c.decodeIfPresent(Bool.self, forKey: .project)) ?? d.project,
                task: (try? c.decodeIfPresent(Bool.self, forKey: .task)) ?? d.task,
                status: (try? c.decodeIfPresent(Bool.self, forKey: .status)) ?? d.status,
                age: (try? c.decodeIfPresent(Bool.self, forKey: .age)) ?? d.age,
                question: (try? c.decodeIfPresent(Bool.self, forKey: .question)) ?? d.question)
      self = normalized
    }
  }

  /// Część wiersza (kolejność z prototypu). Project i Task od 2.14.1 ustawia pytanie 6 („How are agents named?”,
  /// `Naming`); przełączniki pytania 5 to pozostałe części.
  public enum Part: String, Equatable, Sendable, CaseIterable {
    case logo, project, task, status, age, question
  }

  /// „How are agents named?” (2.14.1): projekt i zadanie, samo zadanie albo sam projekt. Bez własnego
  /// pola w zapisie: to te same `row.project` i `row.task` (jedno źródło prawdy), więc stary JSON czyta się bez straty
  /// i starsza aplikacja po cofnięciu wersji widzi to samo.
  public enum Naming: String, Equatable, Sendable, CaseIterable {
    case projectTask, task, project
  }

  /// Nazwa wiersza z części Project/Task (oba wyłączone nie istnieją: `normalized`).
  public var naming: Naming {
    get {
      let r = row.normalized
      if r.project && r.task { return .projectTask }
      return r.task ? .task : .project
    }
    set {
      switch newValue {
      case .projectTask: row.project = true; row.task = true
      case .task: row.project = false; row.task = true
      case .project: row.project = true; row.task = false
      }
    }
  }

  public var agents: Agents
  public var order: Order
  public var quiet: Quiet
  public var quietAfter: QuietAfter
  public var plus: Plus
  /// Silnik „New agent in a project”; Superagent zawsze na Claude Code (decyzja 5).
  public var plusEngine: WidgetEngine
  public var row: Row

  public init(agents: Agents = .both, order: Order = .newest, quiet: Quiet = .fold,
              quietAfter: QuietAfter = .standard, plus: Plus = .project, plusEngine: WidgetEngine = .claude,
              row: Row = .default) {
    self.agents = agents
    self.order = order
    self.quiet = quiet
    self.quietAfter = quietAfter
    self.plus = plus
    self.plusEngine = plusEngine
    self.row = row.normalized
  }

  public static let `default` = NotchLayout()

  /// Wersja zapisu JSON.
  public static let version = 1

  /// Sesja tego silnika stoi przy wcięciu (lista, „Others”, kropki śledzonych, samootwierające się karty).
  public func shows(_ e: WidgetEngine) -> Bool {
    switch agents {
    case .both: return true
    case .claude: return e == .claude
    case .codex: return e == .codex
    }
  }

  /// Wiersz demona (bez wiersza = widać: nic nie znika po cichu z powodu braku danych).
  public func shows(_ a: WidgetAgent?) -> Bool {
    guard let a else { return true }
    return shows(WidgetEngine.of(a))
  }

  private enum CodingKeys: String, CodingKey { case v, agents, order, quiet, quietAfter, plus, plusEngine, row }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    func value<T: RawRepresentable>(_ k: CodingKeys, _ d: T) -> T where T.RawValue == String {
      ((try? c.decodeIfPresent(String.self, forKey: k)) ?? nil).flatMap(T.init(rawValue:)) ?? d
    }
    let d = NotchLayout.default
    self.init(agents: value(.agents, d.agents), order: value(.order, d.order), quiet: value(.quiet, d.quiet),
              quietAfter: value(.quietAfter, d.quietAfter),
              plus: value(.plus, d.plus), plusEngine: value(.plusEngine, d.plusEngine),
              row: ((try? c.decodeIfPresent(Row.self, forKey: .row)) ?? nil) ?? d.row)
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(NotchLayout.version, forKey: .v)
    try c.encode(agents.rawValue, forKey: .agents)
    try c.encode(order.rawValue, forKey: .order)
    try c.encode(quiet.rawValue, forKey: .quiet)
    try c.encode(quietAfter.rawValue, forKey: .quietAfter)
    try c.encode(plus.rawValue, forKey: .plus)
    try c.encode(plusEngine.rawValue, forKey: .plusEngine)
    try c.encode(row, forKey: .row)
  }

  /// JSON zapisu (klucze posortowane: ten sam stan = ten sam tekst).
  public var json: String {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys]
    return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
  }

  /// Odczyt zapisu: nil, zły JSON albo inny kształt = domyślne (bez wyjątku); brakujące pola = domyślne.
  public static func decode(_ s: String?) -> NotchLayout {
    guard let s, let d = s.data(using: .utf8) else { return .default }
    return (try? JSONDecoder().decode(NotchLayout.self, from: d)) ?? .default
  }
}

/// Zapis w ustawieniach aplikacji (`UserDefaults`); `storage` nil = tylko w pamięci (testy kontrolera). Wątek główny.
public final class NotchLayoutStore {
  public static let layoutKey = "notch.layout"
  public static let shared = NotchLayoutStore(storage: .standard)

  private let storage: UserDefaults?
  private var observers: [UUID: () -> Void] = [:]

  public private(set) var value: NotchLayout

  public init(storage: UserDefaults?) {
    self.storage = storage
    value = NotchLayout.decode(storage?.string(forKey: Self.layoutKey))
  }

  /// Zmiana stanu (wcięcie przelicza się od razu).
  @discardableResult
  public func observe(_ f: @escaping () -> Void) -> UUID {
    let id = UUID()
    observers[id] = f
    return id
  }

  public func removeObserver(_ id: UUID) { observers[id] = nil }

  /// Nowe ustawienia (Project/Task normalizowane); ten sam stan nic nie zapisuje i nikogo nie budzi.
  public func set(_ v: NotchLayout) {
    var n = v
    n.row = n.row.normalized
    guard n != value else { return }
    value = n
    storage?.set(n.json, forKey: Self.layoutKey)
    for o in observers.values { o() }
  }

  /// Zmiana jednego pola.
  public func update(_ f: (inout NotchLayout) -> Void) {
    var v = value
    f(&v)
    set(v)
  }

  /// „Reset”: domyślne (nie rusza „Visible in the notch”).
  public func reset() { set(.default) }
}
