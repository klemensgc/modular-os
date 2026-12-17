// Odczyt agentów dla widgetu (WP-DESKTOP DT-5; R1): `GET /api/agents?monitor=1` co 2 s w spoczynku i co 1 s po
// rozwinięciu, wykładniczy odstęp przy martwym demonie (do 30 s), stan „demon nie działa” po dwóch porażkach z rzędu.
// Jedno żądanie naraz; wynik po `stop()` jest odrzucany (pokolenie). Zero AppKit i zero timerów tutaj: HTTP i zegar
// są wstrzykiwane (`Fetch`, `Schedule`), więc testy jadą na atrapie bez sieci i bez czekania. Aplikacja podaje
// `LocalHTTP` i `DispatchQueue.main` (`AgentsPoller.live`), a wszystkie wywołania idą z jednego wątku (głównego).
//
// Bez nagłówka `X-MC-Dock` (zwykły GET, jak `StatusModel`); `monitor=1` zawsze (bez niego demon liczy odczyt jako
// widza tablicy i wycisza banery macOS) — ścieżka tylko z `AgentsSnapshot.path`.
import Foundation

/// Rytm odczytów.
public struct AgentsPollSchedule: Equatable, Sendable {
  public var restingMs: Int = 2_000
  public var expandedMs: Int = 1_000
  /// Odstępy po kolejnych porażkach (ostatni powtarzany).
  public var backoffMs: [Int] = [2_000, 4_000, 8_000, 15_000, 30_000]
  /// Limit jednego żądania.
  public var timeoutMs: Int = 1_500
  /// Ile porażek z rzędu oznacza „demon nie działa” (pierwsza bywa chwilowa: restart demona przez nadzorcę).
  public var downAfterFailures: Int = 2

  public init() {}

  /// Odstęp do następnego odczytu.
  public func delayMs(expanded: Bool, failures: Int) -> Int {
    guard failures > 0, !backoffMs.isEmpty else { return expanded ? expandedMs : restingMs }
    return backoffMs[min(failures - 1, backoffMs.count - 1)]
  }
}

/// Łączność widgetu z demonem.
public enum AgentsLink: Equatable, Sendable {
  /// Przed pierwszą odpowiedzią.
  case connecting
  case up
  /// Demon nie odpowiada (albo odpowiada nie tym kontraktem) od `failures` odczytów.
  case down(failures: Int)
}

/// Dlaczego odczyt się nie udał (do jednej linii logu, bez treści).
public enum AgentsPollFailure: Equatable, Sendable {
  case unreachable
  case timeout
  case status(Int)
  case tooLarge
  case badJSON

  public var logName: String {
    switch self {
    case .unreachable: return "unreachable"
    case .timeout: return "timeout"
    case .status(let s): return "http-\(s)"
    case .tooLarge: return "too-large"
    case .badJSON: return "bad-json"
    }
  }
}

/// Jeden odczyt JSON dla pasa, Glauki, People i głosu. Słownik Foundation nie opuszcza kolejki odczytu.
public struct AgentsPollSnapshot: Equatable, Sendable {
  public let agents: AgentsSnapshot
  public let pet: GlaukaPetSnapshot
  public let runs: [MPRunLine]
  public let session: SuperagentSessionView?
}

public final class AgentsPoller {
  public typealias Response = Result<AgentsPollSnapshot, AgentsPollFailure>
  /// Żądanie GET: ścieżka, limit ms, rozkodowany wynik raz na kolejce sterownika.
  public typealias Fetch = (_ path: String, _ timeoutMs: Int, _ done: @escaping (Response) -> Void) -> Void
  /// Odroczenie: po `delayMs` wołaj `fire`; zwraca anulowanie.
  public typealias Schedule = (_ delayMs: Int, _ fire: @escaping () -> Void) -> () -> Void

  public let schedule: AgentsPollSchedule
  private let fetch: Fetch
  private let after: Schedule

  public private(set) var link: AgentsLink = .connecting
  public private(set) var failures = 0
  public private(set) var lastFailure: AgentsPollFailure?
  public private(set) var running = false
  /// Rozwinięty widget czyta częściej; zmiana na `true` odczytuje od razu.
  public var expanded = false {
    didSet {
      guard running, expanded != oldValue else { return }
      if expanded, failures == 0 { pollNow() } else { reschedule() }
    }
  }

  /// FOLLOW §4: filtr projektu (stan widoku; demon go nie pamięta). Zmiana = odczyt od razu, odpowiedź w locie ze
  /// starym filtrem jest odrzucana (pokolenie).
  public var filter: String? {
    didSet {
      guard filter != oldValue, running else { return }
      generation += 1
      inFlight = false
      pollNow()
    }
  }

  /// Ścieżka bieżącego odczytu (`monitor=1` zawsze).
  public var path: String { AgentsSnapshot.path(filter: filter) }

  /// Każda poprawna migawka (także identyczna z poprzednią; porównanie robi odbiorca).
  public var onSnapshot: ((AgentsPollSnapshot) -> Void)?
  /// Zmiana `link` (bez powtórek).
  public var onLinkChange: ((AgentsLink) -> Void)?

  private var generation = 0
  private var inFlight = false
  private var cancelTimer: (() -> Void)?

  public init(schedule: AgentsPollSchedule = AgentsPollSchedule(), fetch: @escaping Fetch, after: @escaping Schedule) {
    self.schedule = schedule
    self.fetch = fetch
    self.after = after
  }

  /// Start (idempotentny): pierwszy odczyt od razu.
  public func start() {
    guard !running else { return }
    running = true
    generation += 1
    pollNow()
  }

  /// Stop: anuluje zegar, odrzuca odpowiedź w locie; `link` wraca do `.connecting`.
  public func stop() {
    guard running else { return }
    running = false
    generation += 1
    inFlight = false
    cancelTimer?()
    cancelTimer = nil
    failures = 0
    setLink(.connecting)
  }

  /// Odczyt teraz (jeśli żaden nie trwa).
  public func pollNow() {
    guard running, !inFlight else { return }
    cancelTimer?()
    cancelTimer = nil
    inFlight = true
    let gen = generation
    fetch(path, schedule.timeoutMs) { [weak self] result in
      self?.finish(result, generation: gen)
    }
  }

  private func finish(_ result: Response, generation gen: Int) {
    guard gen == generation, running else { return }
    inFlight = false
    switch result {
    case .success(let snap):
      failures = 0
      lastFailure = nil
      setLink(.up)
      guard gen == generation, running else { return } // onLinkChange mógł zmienić filtr lub zatrzymać odczyt
      onSnapshot?(snap)
    case .failure(let f):
      failures += 1
      lastFailure = f
      if failures >= schedule.downAfterFailures { setLink(.down(failures: failures)) }
    }
    reschedule()
  }

  private func reschedule() {
    guard running, !inFlight else { return }
    cancelTimer?()
    let gen = generation
    cancelTimer = after(schedule.delayMs(expanded: expanded, failures: failures)) { [weak self] in
      guard let self, gen == self.generation else { return }
      self.cancelTimer = nil
      self.pollNow()
    }
  }

  private func setLink(_ l: AgentsLink) {
    guard l != link else { return }
    // `.down` z rosnącą liczbą porażek to ta sama informacja dla widoku: zgłaszamy tylko wejście w `.down`.
    if case .down = l, case .down = link { link = l; return }
    link = l
    onLinkChange?(l)
  }

  /// Wynik HTTP → migawka albo klasa porażki.
  public static func interpret(_ r: LocalHTTPResult) -> Response {
    switch r {
    case .failed(let timeout):
      return .failure(timeout ? .timeout : .unreachable)
    case .response(let status, let body):
      guard status == 200 else { return .failure(.status(status)) }
      guard body.count <= LocalHTTP.maxBody else { return .failure(.tooLarge) }
      guard let root = try? DaemonJSON.rootObject(body) else { return .failure(.badJSON) }
      return .success(AgentsPollSnapshot(agents: AgentsSnapshot.decode(root: root),
                                         pet: GlaukaPetSnapshot.decode(root: root),
                                         runs: MPRunLine.decode(root["mpRuns"]),
                                         session: SuperagentSessionClient.view(root["superagentSession"])))
    }
  }
}

extension AgentsPollFailure: Error {}

public extension AgentsPoller {
  /// Poller aplikacji: `LocalHTTP` na `127.0.0.1:<port>`, wyniki i zegar na wątku głównym.
  static func live(port: @escaping () -> Int, schedule: AgentsPollSchedule = AgentsPollSchedule(),
                   http: LocalHTTP = .shared) -> AgentsPoller {
    AgentsPoller(schedule: schedule, fetch: { path, timeoutMs, done in
      http.get(port: port(), path: path, timeoutMs: timeoutMs) { r in
        // Nie blokuj ani AppKit, ani kolejki odpowiedzi współdzielonej sesji HTTP.
        DispatchQueue.global(qos: .utility).async {
          let result = AgentsPoller.interpret(r)
          DispatchQueue.main.async { done(result) }
        }
      }
    }, after: { delayMs, fire in
      let item = DispatchWorkItem(block: fire)
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs), execute: item)
      return { item.cancel() }
    })
  }
}
