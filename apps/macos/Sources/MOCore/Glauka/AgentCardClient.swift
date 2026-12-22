// Klient karty agenta: `POST /api/glauka/card` z `op` get albo refresh i identyfikatorem wiersza. Nagłówki jak
// `CommanderClient` (`X-MC-Dock: 1`, JSON, bez `Origin`; agent = 403). Bez ponawiania; transport wstrzykiwany (atrapa w
// testach i uprzęży kadrów). `get` nie woła modelu; `refresh` prosi usługę o czytanie na żądanie (rezerwa godzinowa).
import Foundation

public final class AgentCardClient: @unchecked Sendable {
  public static let path = "/api/glauka/card"
  let poster: DaemonPoster

  public init(poster: DaemonPoster) { self.poster = poster }

  public func get(id: String, completion: @escaping @Sendable (Result<AgentCardData, AgentCardFailure>) -> Void) {
    call(["op": "get", "id": id], completion: completion)
  }

  public func refresh(id: String, completion: @escaping @Sendable (Result<AgentCardData, AgentCardFailure>) -> Void) {
    call(["op": "refresh", "id": id], completion: completion)
  }

  private func call(_ body: [String: Any], completion: @escaping @Sendable (Result<AgentCardData, AgentCardFailure>) -> Void) {
    guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else {
      completion(.failure(.other(nil)))
      return
    }
    poster.postJSON(path: AgentCardClient.path, body: data, timeoutMs: 10_000) { r in
      completion(AgentCardClient.interpret(r))
    }
  }

  static func interpret(_ r: LocalHTTPResult) -> Result<AgentCardData, AgentCardFailure> {
    guard case let .response(status, body) = r else { return .failure(.unreachable) }
    let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    guard status == 200 else { return .failure(status == 404 || status == 501 ? .oldService : .other(json?["error"] as? String)) }
    guard let o = json, jsonBool(o["ok"]) != false, let v = AgentCardData.decode(o) else { return .failure(.other("shape")) }
    return .success(v)
  }
}

public enum AgentCardFailure: Error, Equatable, Sendable {
  case unreachable
  /// 404/501: usługa bez tej trasy.
  case oldService
  case other(String?)

  public var sentence: String {
    switch self {
    case .unreachable: return "The background service is not answering. Try again in a moment."
    case .oldService: return "Needs a newer modularOS background service."
    case .other: return "Couldn’t read this agent. Try again."
    }
  }
}
