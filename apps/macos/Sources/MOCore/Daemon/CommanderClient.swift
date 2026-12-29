// Start agenta z „+” (`POST /api/spawn`, zawsze `confirm:true`, wołane dopiero po kliknięciu „Start”) i wspólny `POST`
// aplikacji do usługi. Nagłówki `X-MC-Dock: 1` + `Content-Type: application/json`, bez `Origin` (usługa rozpoznaje proces
// aplikacji jako człowieka; agent-caller = 403). Błędy usługi po polsku nie trafiają do interfejsu: klient zamienia kod
// HTTP i krótki kod `error` na `CommanderFailure`, a zdania daje `SpawnFailureText`. Klient nigdy nie ponawia żądań sam.
// Bez AppKit; transport wstrzykiwany (atrapa w testach).
import Foundation

// MARK: - modele

/// Propozycja nowego agenta (K0-62): tylko po kliknięciu „Start”. Tryb uprawnień nigdy nie idzie od aplikacji.
public struct CommanderSpawn: Equatable, Sendable {
  public let project: String
  public let projectLabel: String
  public let prompt: String
  /// `claude` | `codex`.
  public let provider: String
  /// Nazwa agenta przy wcięciu (`name` w `POST /api/spawn`, usługa przyjmuje do 48 znaków); nil = bez nazwy.
  public let name: String?
  /// Skąd start (`from` w `POST /api/spawn`): wyłącznie `plus` (pole „+”, WP-SUPERAGENT-CC §21). Tryb startu (auto
  /// Claude Code, piaskownica Codexa) wybiera wtedy usługa, nie aplikacja; nil = inne drogi (głos, budowniczy) bez pola.
  public let from: String?

  /// Jedyna wartość `from` (pole „+”).
  public static let fromPlus = "plus"

  public init(project: String, projectLabel: String, prompt: String, provider: String, name: String? = nil,
              from: String? = nil) {
    self.project = project
    self.projectLabel = projectLabel
    self.prompt = prompt
    self.provider = provider
    self.name = name
    self.from = from
  }
}

/// `POST /api/spawn` → `{ok, spawnId, provider, sessionId, target, id, project:{id,label}}`.
public struct SpawnReply: Equatable, Sendable {
  public let spawnId: String
  public let provider: String
  /// `obsidian` | `terminal`.
  public let target: String?
  /// Wiersz tablicy (`p:<view>:<n>`); nil przy Terminal.app.
  public let id: String?
  public let projectLabel: String?

  public init(spawnId: String, provider: String, target: String? = nil, id: String? = nil, projectLabel: String? = nil) {
    self.spawnId = spawnId
    self.provider = provider
    self.target = target
    self.id = id
    self.projectLabel = projectLabel
  }
}

/// Błąd startu agenta. Klient nie ponawia żadnego z nich.
public enum CommanderFailure: Error, Equatable, Sendable {
  /// 403 z JSON `{error:"agent-caller"|"peer-unknown"}`: peer guard nie uznał procesu za człowieka (np. aplikacja
  /// uruchomiona z powłoki agenta). Bez ponawiania.
  case noPermission(String)
  /// 403 zwykłym tekstem: brak `X-MC-Dock`/zły `Content-Type`/obcy `Origin` — kontrakt aplikacji zepsuty.
  case forbidden
  /// 409 z kodem (`limit`, `provider-unavailable`, `no-host`, `needs-confirm`…).
  case conflict(String?)
  /// 429 `rate-limit` (spawn 3/min, 20/h).
  case rateLimited(retryAfterMs: Int?)
  /// 501/503: trasa niedostępna.
  case unavailable
  /// 503 z przyczyną `no-claude`: na tym Macu nie ma Claude Code, nic nie wyszło.
  case needsClaude
  /// 400 z kodem albo polem.
  case badRequest(String?)
  /// 404 (`unknown`, `unknown-project`, `no-process`).
  case notFound(String?)
  /// 502 albo odpowiedź nie do odczytania.
  case badResponse
  /// Demon nie odpowiada (brak połączenia).
  case unreachable
  /// Usługa nie odpowiedziała w limicie trasy .
  case timeout
  case status(Int)
}

// MARK: - transport

/// `POST` do demona na 127.0.0.1 z nagłówkami aplikacji. Wynik raz, na dowolnej kolejce.
public protocol DaemonPoster: Sendable {
  func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void)
}

/// `DaemonPoster` przez `LocalHTTP` (`X-MC-Dock: 1`, JSON, bez `Origin`).
public struct LocalDaemonPoster: DaemonPoster {
  public static let headers = ["X-MC-Dock": "1", "Content-Type": "application/json"]
  public let port: Int
  let http: LocalHTTP

  public init(port: Int, http: LocalHTTP = .shared) {
    self.port = port
    self.http = http
  }

  public func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
    http.request(method: "POST", port: port, path: path, headers: LocalDaemonPoster.headers, body: body,
                 timeoutMs: timeoutMs, completion: completion)
  }

}

// MARK: - klient

public struct CommanderClient: Sendable {
  public static let spawnPath = "/api/spawn"
  public let poster: DaemonPoster

  public init(poster: DaemonPoster) { self.poster = poster }

  /// Pierwszy prompt nowego agenta po regułach usługi (`normalizeSpawnPrompt`): nowe linie → spacja, przycięty,
  /// niepusty, ≤ 2000 punktów kodowych, bez znaków sterujących i znaków kierunku, nie od „-”. nil = usługa by go odrzuciła.
  public static func spawnPrompt(_ raw: String) -> String? {
    let v = raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ").trimmingCharacters(in: .whitespaces)
    guard !v.isEmpty, !v.hasPrefix("-"), v.unicodeScalars.count <= 2000 else { return nil }
    let unsafe: Set<UInt32> = [0x2028, 0x2029, 0x061c, 0x200e, 0x200f, 0x202a, 0x202b, 0x202c, 0x202d, 0x202e,
                               0x2066, 0x2067, 0x2068, 0x2069]
    if v.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || unsafe.contains($0.value) }) {
      return nil
    }
    return v
  }

  /// Nowy agent po jawnym „Start” (K0-62): zawsze `confirm:true`, `target:"auto"`.
  public func spawn(_ s: CommanderSpawn, completion: @escaping @Sendable (Result<SpawnReply, CommanderFailure>) -> Void) {
    guard let data = try? JSONSerialization.data(withJSONObject: Self.spawnBody(s), options: [.sortedKeys]) else {
      return completion(.failure(.badRequest(nil)))
    }
    poster.postJSON(path: Self.spawnPath, body: data, timeoutMs: 10_000) { completion(Self.interpret($0)) }
  }

  static func spawnBody(_ s: CommanderSpawn) -> [String: Any] {
    var body: [String: Any] = ["project": s.project, "provider": s.provider, "target": "auto", "confirm": true]
    if !s.prompt.isEmpty { body["prompt"] = s.prompt }
    if let n = s.name, !n.isEmpty { body["name"] = n }
    if s.from == CommanderSpawn.fromPlus { body["from"] = CommanderSpawn.fromPlus }
    return body
  }

  /// Wynik HTTP → odpowiedź albo błąd (bez ponawiania).
  static func interpret(_ r: LocalHTTPResult) -> Result<SpawnReply, CommanderFailure> {
    switch r {
    case let .failed(timeout, _):
      return .failure(timeout ? .timeout : .unreachable)
    case let .response(status, body):
      let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
      guard status == 200 else { return .failure(failure(status: status, json: json)) }
      guard let o = json, jsonBool(o["ok"]) != false, let v = try? decodeSpawn(o) else { return .failure(.badResponse) }
      return .success(v)
    }
  }

  /// Kod HTTP i krótki kod `error` → `CommanderFailure`. Długie komunikaty demona (po polsku) nie są kodami.
  static func failure(status: Int, json: [String: Any]?) -> CommanderFailure {
    let raw = json?["error"] as? String
    let code = raw.flatMap { s -> String? in
      s.count <= 40 && !s.isEmpty && s.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || $0 == "-" }) ? s : nil
    }
    switch status {
    case 403:
      if let c = code, c == "agent-caller" || c == "peer-unknown" { return .noPermission(c) }
      return json == nil ? .forbidden : .noPermission(code ?? "forbidden")
    case 400:
      return .badRequest(code == "bad-request" ? (json?["field"] as? String).map { "bad-request:\($0)" } ?? code : code)
    case 404:
      return .notFound(code)
    case 409:
      return .conflict(code)
    case 429:
      return .rateLimited(retryAfterMs: jsonInt(json?["retryAfterMs"]))
    case 501, 503:
      return code == NeedsClaude.errorCode || json?["reason"] as? String == NeedsClaude.errorCode ? .needsClaude : .unavailable
    case 502:
      return .badResponse
    default:
      return .status(status)
    }
  }

  static func decodeSpawn(_ o: [String: Any]) throws -> SpawnReply {
    let r = JSONFields(o, path: "")
    return SpawnReply(spawnId: try r.string("spawnId"), provider: try r.optString("provider") ?? "claude",
                      target: try r.optString("target"), id: try r.optString("id"),
                      projectLabel: try r.optObject("project")?.optString("label"))
  }
}
