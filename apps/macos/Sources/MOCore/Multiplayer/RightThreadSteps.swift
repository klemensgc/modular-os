// WP-MP6 (S5): kroki agenta pod dymkiem roboczym w rozmowie People. „Show steps” rozwija listę, „Hide steps” ją
// zwija. Odczyt `GET inbox/{id}/agent-log?after=<n>` idzie tylko dla rozwiniętych wpisów (`poll` co tyknięcie
// powierzchni); `after` = ostatnie widziane `n` (kontrakt §3.6: usługa zwraca linie z `n > after`); po `done: true`
// odczyty stają. Linie trzymane tylko w pamięci, najwyżej
// `keep` ostatnich; zwinięcie je porzuca.
import Foundation

public final class RightThreadSteps {
  public static let keep = 12

  private let client: MultiplayerClient
  public var changed: () -> Void = {}

  public private(set) var open: Set<String> = []
  private var lines: [String: [MPAgentLog.Line]] = [:]
  /// Ostatnie widziane `n` wpisu (wartość `after` następnego odczytu).
  private var after: [String: Int] = [:]
  private var done: Set<String> = []
  private var reading: Set<String> = []

  public init(client: MultiplayerClient) { self.client = client }

  public func isOpen(_ id: String) -> Bool { open.contains(id) }

  /// Linie do pokazania (najstarsza u góry), oczyszczone i przycięte do jednej linii.
  public func shown(_ id: String) -> [String] {
    (lines[id] ?? []).map { String(MultiplayerPane.clean($0.text).trimmingCharacters(in: .whitespaces).prefix(120)) }
      .filter { !$0.isEmpty }
  }

  /// „Show steps” / „Hide steps”.
  public func toggle(_ id: String) {
    if open.remove(id) != nil {
      drop(id)
    } else {
      open.insert(id)
      read(id)
    }
    changed()
  }

  /// Tyknięcie: rozwinięte i niezakończone czytają dalej.
  public func poll() {
    for id in open where !done.contains(id) { read(id) }
  }

  /// Wpisy, które nadal pracują w rozmowie; reszta zwija się sama.
  public func sync(working ids: Set<String>) {
    let gone = open.subtracting(ids)
    guard !gone.isEmpty else { return }
    for id in gone { open.remove(id); drop(id) }
    changed()
  }

  public func clear() {
    guard !open.isEmpty else { return }
    for id in open { drop(id) }
    open = []
    changed()
  }

  private func drop(_ id: String) {
    lines[id] = nil; after[id] = nil; done.remove(id)
  }

  private func read(_ id: String) {
    guard !reading.contains(id) else { return }
    reading.insert(id)
    client.agentLog(id: id, after: after[id] ?? 0) { [weak self] r in
      guard let self else { return }
      self.reading.remove(id)
      guard self.open.contains(id), case let .success(log) = r else { return }
      let known = Set((self.lines[id] ?? []).map(\.n))
      let fresh = log.lines.filter { !known.contains($0.n) }
      self.lines[id] = Array(((self.lines[id] ?? []) + fresh).suffix(Self.keep))
      // `next` to numer następnej linii, więc ostatnia widziana to `next - 1` (także gdy starsze wypadły z okna usługi).
      self.after[id] = max(self.after[id] ?? 0, log.lines.map(\.n).max() ?? 0, log.next - 1)
      if log.done { self.done.insert(id) }
      if !fresh.isEmpty || log.done { self.changed() }
    }
  }
}
