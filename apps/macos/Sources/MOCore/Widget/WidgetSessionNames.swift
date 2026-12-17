// Własne nazwy sesji (2.14.1, WP-NOTCH-DOPASOWANIE §15): ołówek po najechaniu wiersza przy
// wcięciu zamienia nazwę w pole, a zapisana nazwa zastępuje całą etykietę „projekt · zadanie”. Stan lokalny tej
// aplikacji, kluczowany sesją agenta tak jak „Hide” (`s:<sessionId>`, a bez sesji `r:<id wiersza>`, który przechodzi
// na sesję, gdy ta się pojawi), zapisany w pliku obok ustawień widgetu (`session-names.json`, 0600).
//
// Jedno źródło prawdy: nazwa wchodzi do migawki (`AgentsSnapshot.withNames`) zaraz po filtrze dodatków, zanim powstanie
// model wcięcia, więc ta sama nazwa stoi w wierszu, na karcie, w kropkach, w Follow i w menu sygnetu. Nazwa od usługi
// zostaje w `WidgetAgent.autoName` (dopasowanie do nazw, które przychodzą z usługi, np. karta Multiplayera).
//
// Nic nie wychodzi z tego Maca: nazwa nie idzie do usługi, do agenta (żadnego `/rename` w terminalu), do drugiej
// osoby w Multiplayerze ani do telemetrii (dziennik dostaje tylko klasę zdarzenia, `WidgetSessionNames.logClass`).
// Wpis sesji, której nie widać w migawkach dłużej niż `forgetAfterMs` (30 dni), znika, żeby plik nie rósł.
import Foundation

/// Słowa i reguły nazwy.
public enum WidgetSessionName {
  /// Najdłuższa nazwa (znaki).
  public static let max = 60
  /// Ołówek pod kursorem (podpowiedź, VoiceOver).
  public static let rename = "Rename"
  /// Podpowiedź pustego pola: pusta nazwa = nazwa automatyczna.
  public static let placeholder = "Name this session"

  /// Nazwa do zapisu: bez znaków sterujących i formatujących (także zmiany kierunku pisma), białe znaki zwinięte do
  /// jednej spacji, przycięta do `max` znaków. nil = pusta (powrót do nazwy automatycznej).
  public static func clean(_ s: String) -> String? {
    var out = String.UnicodeScalarView()
    var space = false
    for u in s.unicodeScalars {
      if CharacterSet.whitespacesAndNewlines.contains(u) {
        space = !out.isEmpty
        continue
      }
      if CharacterSet.controlCharacters.contains(u) || u.properties.generalCategory == .format { continue }
      if space { out.append(" ") }
      space = false
      out.append(u)
    }
    let t = String(String(out).prefix(max))
    let trimmed = t.trimmingCharacters(in: .whitespaces)
    return trimmed.isEmpty ? nil : trimmed
  }
}

/// Zapis: klucz sesji → nazwa i ostatnie zobaczenie w migawce (ms epoch, zegar ścienny).
public struct WidgetSessionNames: Equatable, Sendable, Codable {
  public struct Entry: Equatable, Sendable, Codable {
    public var name: String
    public var seen: Double

    public init(name: String, seen: Double) {
      self.name = name
      self.seen = seen
    }
  }

  public var entries: [String: Entry] = [:]

  public init(entries: [String: Entry] = [:]) { self.entries = entries }

  public var isEmpty: Bool { entries.isEmpty }

  /// Klucz wiersza (ten sam co ukrycie: `s:<sessionId>`, bez sesji `r:<id wiersza>`).
  public static func key(_ a: WidgetAgent) -> String { WidgetHiddenAgents.key(a) }

  /// Własna nazwa wiersza (nil = automatyczna).
  public func name(for a: WidgetAgent) -> String? { entries[Self.key(a)]?.name }

  /// Klasa zdarzenia do dziennika: nigdy treść nazwy.
  public static func logClass(_ name: String?) -> String { name == nil ? "cleared" : "named" }
}

public extension AgentsSnapshot {
  /// Migawka z własnymi nazwami sesji: `name` = własna nazwa, `autoName` = nazwa od usługi. Też nazwa pozycji Follow
  /// agenta i kropki-grupy jednego agenta. Bez wpisów migawka bez zmian.
  func withNames(_ n: WidgetSessionNames) -> AgentsSnapshot {
    guard !n.isEmpty else { return self }
    var s = self
    var renamed: [String: String] = [:]
    for i in s.agents.indices {
      guard let custom = n.name(for: s.agents[i]) else { continue }
      if s.agents[i].autoName == nil { s.agents[i].autoName = s.agents[i].name }
      s.agents[i].name = custom
      renamed[s.agents[i].id] = custom
    }
    guard !renamed.isEmpty else { return s }
    if var f = s.follow {
      for i in f.items.indices where f.items[i].kind == .agent {
        if let c = renamed[f.items[i].id] { f.items[i].name = c }
      }
      s.follow = f
    }
    if var g = s.groups {
      for i in g.items.indices where g.items[i].kind == .agent && g.items[i].agents.count == 1 {
        if let c = renamed[g.items[i].agents[0]] { g.items[i].name = c }
      }
      s.groups = g
    }
    return s
  }
}

/// Własne nazwy z zapisem i porządkiem. Wołać z jednego wątku (w aplikacji: główny). `path` nil = tylko w pamięci
/// (testy).
public final class WidgetSessionNamesStore {
  public static let fileName = "session-names.json"
  /// Wpis sesji niewidzianej dłużej niż 30 dni znika.
  public static let forgetAfterMs: Double = 30 * 24 * 3_600_000
  /// Ostatnie zobaczenie zapisuje się na dysk najwyżej raz na dobę na wpis (migawki przychodzą co sekundę).
  public static let seenWriteMs: Double = 24 * 3_600_000

  public let path: String?
  public private(set) var value: WidgetSessionNames
  private var observers: [UUID: () -> Void] = [:]

  public static func path(inDockDir dir: String) -> String { (dir as NSString).appendingPathComponent(fileName) }

  public init(path: String?, nowMs: Double) {
    self.path = path
    let data = path.flatMap { FileManager.default.contents(atPath: $0) }
    value = data.flatMap { try? JSONDecoder().decode(WidgetSessionNames.self, from: $0) } ?? WidgetSessionNames()
    // Zapis z ręki albo z innej wersji: nazwy przechodzą przez te same reguły co pole.
    var clean = WidgetSessionNames()
    for (k, e) in value.entries {
      guard let n = WidgetSessionName.clean(e.name), nowMs - e.seen <= Self.forgetAfterMs else { continue }
      clean.entries[k] = WidgetSessionNames.Entry(name: n, seen: e.seen)
    }
    if clean != value {
      value = clean
      write()
    }
  }

  /// Zmiana nazw (wcięcie i menu przeliczają się od razu).
  @discardableResult
  public func observe(_ f: @escaping () -> Void) -> UUID {
    let id = UUID()
    observers[id] = f
    return id
  }

  public func removeObserver(_ id: UUID) { observers[id] = nil }

  /// Własna nazwa wiersza `rowId` z migawki `s` (przed `withNames`); nil albo pusta = powrót do nazwy automatycznej.
  /// Nazwa równa automatycznej też wraca do automatycznej, chyba że pole startowało od innej etykiety (`shown`, np.
  /// „projekt · zadanie”): wtedy człowiek świadomie zostawił samo zadanie i dostaje dokładnie to, co wpisał.
  /// false = brak wiersza albo bez zmian.
  @discardableResult
  public func set(rowId: String, in s: AgentsSnapshot, name raw: String?, shown: String? = nil, nowMs: Double) -> Bool {
    guard let a = s.agents.first(where: { $0.id == rowId }) else { return false }
    let k = WidgetSessionNames.key(a)
    let auto = WidgetLineText.flatten(a.autoName ?? a.name)
    var n = raw.flatMap(WidgetSessionName.clean)
    if n == auto, (shown.flatMap(WidgetSessionName.clean) ?? auto) == auto { n = nil }
    return change { v in
      if let n { v.entries[k] = WidgetSessionNames.Entry(name: n, seen: nowMs) } else { v.entries[k] = nil }
    }
  }

  /// Migawka z usługi (przed `withNames`): klucz wiersza przechodzi na sesję, gdy ta się pojawi; obecne wpisy
  /// odświeżają ostatnie zobaczenie (na dysk najwyżej raz na dobę); niewidziane dłużej niż 30 dni znikają.
  /// true = zbiór nazw się zmienił.
  @discardableResult
  public func observe(_ s: AgentsSnapshot, nowMs: Double) -> Bool {
    guard !value.isEmpty else { return false }
    var next = value
    for k in Array(next.entries.keys) where k.hasPrefix("r:") {
      guard let a = s.agents.first(where: { $0.id == String(k.dropFirst(2)) }), let sid = a.sessionId,
            let e = next.entries.removeValue(forKey: k) else { continue }
      if next.entries["s:\(sid)"] == nil { next.entries["s:\(sid)"] = e }
    }
    let present = Set(s.agents.map(WidgetSessionNames.key))
    var stamp = false
    for (k, e) in next.entries {
      if present.contains(k) {
        if nowMs - e.seen >= Self.seenWriteMs {
          next.entries[k]?.seen = nowMs
          stamp = true
        }
      } else if nowMs - e.seen > Self.forgetAfterMs {
        next.entries[k] = nil
      }
    }
    let namesChanged = next.entries.mapValues(\.name) != value.entries.mapValues(\.name)
    if namesChanged || stamp { change { $0 = next } }
    return namesChanged
  }

  @discardableResult
  private func change(_ f: (inout WidgetSessionNames) -> Void) -> Bool {
    var next = value
    f(&next)
    guard next != value else { return false }
    let names = next.entries.mapValues(\.name) != value.entries.mapValues(\.name)
    value = next
    write()
    if names { for o in observers.values { o() } }
    return true
  }

  /// Zapis atomowy, plik 0600, katalog 0700 (jak `widget-hidden.json`).
  private func write() {
    guard let path, let data = try? JSONEncoder().encode(value) else { return }
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(atPath: url.deletingLastPathComponent().path,
                                             withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try? data.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
  }
}
