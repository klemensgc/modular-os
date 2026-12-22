// Settings › Agents › models: model i wysiłek czytania agentów (karty) i licznik wywołań według kategorii i budżetu
// dnia. Rozmowę prowadzi Claude Code albo Codex, więc jej modelu tu nie ma. Czysta logika: dane z usługi
// (`POST /api/glauka/models`), zdania pomocy i wybór; rysują wiersze `SettingsRows.models`.
//
// Wartości pochodzą z zamkniętej listy (`haiku · sonnet · opus`, `low · medium · high`), a usługa sprawdza je jeszcze raz
// przed zapisem i przed argv. Zmiana działa od następnego wywołania, bez przycisku zapisu. Widok pokazuje ją od razu;
// odpowiedź usługi (także błąd zapisu z poprzednimi wartościami) zastępuje ten stan, gdy żadna inna zmiana nie czeka.
import Foundation

public struct ModelsChoice: Equatable, Sendable {
  public var model: String
  public var effort: String
  public init(model: String, effort: String) { self.model = model; self.effort = effort }
}

/// Licznik wywołań z usługi (`calls` w `/api/glauka/prompt` i `/api/glauka/models`).
public struct ModelsCalls: Equatable, Sendable {
  public var hour: Int
  public var limit: Int
  public var day: Int
  public var dayLimit: Int
  public var categories: [String: Int]
  /// Samoczynne czytanie stoi: `hour` albo `day`; nil = czyta.
  public var readingBlocked: String?
  public var readingResumesAt: Double?
  public init(hour: Int, limit: Int, day: Int, dayLimit: Int, categories: [String: Int], readingBlocked: String? = nil, readingResumesAt: Double? = nil) {
    self.hour = hour; self.limit = limit; self.day = day; self.dayLimit = dayLimit; self.categories = categories
    self.readingBlocked = readingBlocked; self.readingResumesAt = readingResumesAt
  }

  static func decode(_ o: [String: Any]) -> ModelsCalls? {
    func n(_ k: String) -> Int? { (o[k] as? NSNumber).map { max(0, $0.intValue) } }
    guard let hour = n("hour"), let day = n("day") else { return nil }
    var cats: [String: Int] = [:]
    for (k, v) in (o["categories"] as? [String: Any]) ?? [:] { if let x = v as? NSNumber { cats[k] = max(0, x.intValue) } }
    let blocked = (o["readingBlocked"] as? String).flatMap { $0 == "hour" || $0 == "day" ? $0 : nil }
    return ModelsCalls(hour: hour, limit: n("limit") ?? 60, day: day, dayLimit: n("dayLimit") ?? 800, categories: cats,
                       readingBlocked: blocked, readingResumesAt: (o["readingResumesAt"] as? NSNumber)?.doubleValue)
  }
}

public struct ModelsSnapshot: Equatable, Sendable {
  public var reading: ModelsChoice
  public var rejectedReading = false
  public var calls: ModelsCalls?
  public var claude = true
  public init(reading: ModelsChoice, rejectedReading: Bool = false, calls: ModelsCalls? = nil, claude: Bool = true) {
    self.reading = reading; self.rejectedReading = rejectedReading; self.calls = calls; self.claude = claude
  }

  /// Ciało odpowiedzi trasy; wartość spoza listy = wartość domyślna grupy (usługa i tak takiej nie oddaje).
  public static func decode(_ data: Data) -> ModelsSnapshot? {
    guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let m = o["models"] as? [String: Any] else { return nil }
    let c = m["reading"] as? [String: Any] ?? [:], d = ModelsPane.defaultReading
    let model = (c["model"] as? String).flatMap { ModelsPane.models.contains($0) ? $0 : nil } ?? d.model
    let effort = (c["effort"] as? String).flatMap { ModelsPane.efforts.contains($0) ? $0 : nil } ?? d.effort
    return ModelsSnapshot(reading: ModelsChoice(model: model, effort: effort),
                          rejectedReading: ((o["rejected"] as? [String: Any])?["reading"] as? Bool) == true,
                          calls: (o["calls"] as? [String: Any]).flatMap(ModelsCalls.decode), claude: (o["claude"] as? Bool) ?? true)
  }
}

/// Zmiana modelu albo wysiłku czytania (ciało `POST /api/glauka/models`).
public struct ModelsPatch: Equatable, Sendable {
  public var model: String?
  public var effort: String?
  public init(model: String? = nil, effort: String? = nil) { self.model = model; self.effort = effort }
  public var json: [String: Any] {
    var g: [String: Any] = [:]
    if let model { g["model"] = model }
    if let effort { g["effort"] = effort }
    return ["op": "set", "reading": g]
  }
}

public struct ModelsPane: Equatable, Sendable {
  public static let models = ["haiku", "sonnet", "opus"]
  public static let efforts = ["low", "medium", "high"]
  public static let defaultReading = ModelsChoice(model: "sonnet", effort: "low")
  public static let oldService = "Needs a newer modularOS background service."

  public enum Row: Equatable, Sendable { case model, effort }
  /// Kategorie ekranu `calls`: słowo wiersza, klucz w `calls.categories`, zdanie pomocy.
  public static let categories: [(label: String, key: String, help: String)] = [
    ("agent cards", "card", "modularOS reading an agent when its turn ends."),
    ("quick checks", "light", "A short look after a small change: does the agent need you?"),
  ]
  public static let hourHelp = "Sixty calls an hour. Reading agents on its own uses at most half of them, so the rest stays for you."
  public static let budgetHelp = "Counted again from 05:00. One agent can use at most 120 of them."
  public var snapshot: ModelsSnapshot?
  /// Usługa bez trasy (stara wersja).
  public var serviceTooOld = false
  /// Zdanie błędu (zapis albo odczyt), jeden wiersz pod listą.
  public var failure: String?
  /// Chwila ostatniego udanego odczytu.
  public private(set) var readAt: Date?
  /// Odczyt po udanym nie powiódł się: widok pokazuje dane z `readAt`.
  public private(set) var stale = false
  /// Ekran licznika wywołań („Details”).
  public var showsCalls = false
  /// Zmiany wysłane, na które usługa jeszcze nie odpowiedziała.
  public private(set) var inFlight = 0
  /// Ostatni stan potwierdzony przez usługę: do niego wraca widok, gdy zapis się nie udał i usługa nie oddała wartości.
  public private(set) var confirmed: ModelsSnapshot?
  public var timeZone: TimeZone = .current

  public init(snapshot: ModelsSnapshot? = nil) { self.snapshot = snapshot; confirmed = snapshot }

  public var disabled: Bool { serviceTooOld || snapshot?.claude == false || snapshot == nil }

  private var reading: ModelsChoice { snapshot?.reading ?? Self.defaultReading }
  public func options(_ row: Row) -> [String] { row == .model ? Self.models : Self.efforts }
  public func current(_ row: Row) -> String { row == .model ? reading.model : reading.effort }

  /// Zdanie limitu z godziną wznowienia (ta sama co na karcie agenta).
  public var limitNotice: String? {
    guard let c = snapshot?.calls, let b = c.readingBlocked else { return nil }
    let at = c.readingResumesAt.map { Self.hhmm($0, timeZone) } ?? (b == "day" ? "05:00" : "the next hour")
    // Usługa wstrzymuje samo czytanie już przy 80% dnia; budżet jest zużyty dopiero przy dayLimit.
    if b == "day" && c.day < c.dayLimit {
      return "modularOS is saving the rest of today’s budget. It reads agents on its own again at \(at)."
    }
    // Tak samo w godzinie (2.10.2): samoczynne czytanie staje przy połowie limitu godziny, reszta zostaje na rozmowę,
    // doradców i notatki. „Used” tylko przy pełnym limicie (wcześniej „30 of 60” i „calls are used” naraz).
    if b == "hour" && c.hour < c.limit {
      return "modularOS read agents enough for this hour. It reads them on its own again at \(at). The rest of the hour stays for you."
    }
    return b == "day" ? "Today’s budget is used. modularOS reads agents again at \(at). Agent rows show what the code knows."
      : "This hour’s calls are used. modularOS reads agents again at \(at)."
  }

  static func hhmm(_ ms: Double, _ tz: TimeZone) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    let d = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: ms / 1000))
    return String(format: "%02d:%02d", d.hour ?? 0, d.minute ?? 0)
  }

  /// Zdanie pod wierszem.
  public func help(_ row: Row) -> String {
    if serviceTooOld { return Self.oldService }
    if snapshot?.claude == false { return NeedsClaude.settings }
    if row == .model { return "modularOS reads an agent with it when a turn ends." }
    if snapshot?.rejectedReading == true {
      let m = reading.model
      return "\(m.prefix(1).uppercased() + m.dropFirst()) did not take this effort level. modularOS answered without it. Pick another level."
    }
    return "Low keeps the cards current. Higher is slower and uses more of your plan."
  }

  /// Wybór z listy; nil = nic do zapisania (ta sama wartość, spoza listy, bez usługi albo bez Claude Code).
  public mutating func pick(_ row: Row, _ word: String) -> ModelsPatch? {
    guard !disabled, options(row).contains(word), current(row) != word else { return nil }
    if row == .model { snapshot?.reading.model = word } else { snapshot?.reading.effort = word }
    failure = nil
    inFlight += 1
    return row == .model ? ModelsPatch(model: word) : ModelsPatch(effort: word)
  }

  /// Zdanie, gdy usługa nie odpowiedziała na odczyt, a danych jeszcze nie ma.
  public static let noAnswer = "The background service did not answer."

  /// Zdanie pod listą, gdy widok pokazuje dane z ostatniego udanego odczytu.
  public var staleNotice: String? {
    guard stale, let at = readAt else { return nil }
    return "Showing values from \(Self.hhmm(at.timeIntervalSince1970 * 1000, timeZone)). The background service is not answering."
  }

  /// Odczyt z usługi się nie udał (brak odpowiedzi albo błąd). Bez danych = zdanie błędu; z danymi = oznaczone czasem
  /// ostatniego udanego odczytu.
  public mutating func readFailed() {
    if snapshot == nil { failure = Self.noAnswer } else { stale = true }
  }

  /// Odczyt z usługi (wejście w sekcję, odświeżenie). Gdy zmiana czeka na odpowiedź, wybory zostają, liczniki się zmieniają.
  /// Udany odczyt zdejmuje zdanie o braku odpowiedzi i oznaczenie starych danych (błąd zapisu zostaje).
  public mutating func loaded(_ s: ModelsSnapshot?, tooOld: Bool = false, at now: Date = Date()) {
    serviceTooOld = tooOld
    guard let s else { return }
    if failure == Self.noAnswer { failure = nil }
    stale = false
    readAt = now
    confirmed = s
    if inFlight > 0, let cur = snapshot {
      var merged = s
      merged.reading = cur.reading
      snapshot = merged
    } else { snapshot = s }
  }

  /// Odpowiedź na zapis: `snapshot` z ciała (przy błędzie zapisu to poprzednie wartości usługi), `ok` = 200.
  public mutating func saved(_ s: ModelsSnapshot?, ok: Bool) {
    inFlight = max(0, inFlight - 1)
    if !ok { failure = "modularOS could not save this. The usual model stays." }
    if let s { confirmed = s }
    // Bez odpowiedzi usługi (błąd sieci) widok wraca do ostatniego potwierdzonego stanu, nie zostaje przy niezapisanym.
    if inFlight == 0, let c = s ?? (ok ? nil : confirmed) { snapshot = c }
  }
}
