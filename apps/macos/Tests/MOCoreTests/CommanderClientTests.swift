// Start agenta z „+” (`CommanderClient.spawn`, `POST /api/spawn`): nagłówki i ciało żądania zawsze z `confirm:true`,
// `from:"plus"` tylko z „+”, odpowiedzi i kody błędów usługi, bez ponawiania po odmowie.
import Foundation
import Testing
@testable import MOCore

/// Atrapa transportu: zapisuje żądania, odpowiada z kolejki (synchronicznie).
private final class FakePoster: DaemonPoster, @unchecked Sendable {
  struct Call { let path: String; let body: [String: Any]; let timeoutMs: Int }
  private let lock = NSLock()
  private var queue: [LocalHTTPResult]
  private(set) var calls: [Call] = []
  init(_ replies: [LocalHTTPResult]) { queue = replies }
  func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
    lock.lock()
    calls.append(Call(path: path, body: (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:], timeoutMs: timeoutMs))
    let r = queue.isEmpty ? LocalHTTPResult.failed(timeout: false) : queue.removeFirst()
    lock.unlock()
    completion(r)
  }
}

private func json(_ status: Int, _ s: String) -> LocalHTTPResult { .response(status: status, body: Data(s.utf8)) }

/// Wynik wywołania z atrapą (transport synchroniczny → wynik od razu).
private final class Box<T>: @unchecked Sendable { var v: T?; init() {} }
private func run<T>(_ f: (@escaping @Sendable (T) -> Void) -> Void) -> T? {
  let box = Box<T>()
  f { box.v = $0 }
  return box.v
}

struct CommanderClientTests {
  private let site = CommanderSpawn(project: "p_1", projectLabel: "repo", prompt: "Hi", provider: "claude")

  @Test func odmowaBezPonawiania() {
    for (reply, want) in [(json(403, #"{"ok":false,"error":"agent-caller"}"#), CommanderFailure.noPermission("agent-caller")),
                          (.response(status: 403, body: Data("Forbidden".utf8)), .forbidden),
                          (.failed(timeout: true), .timeout), (.failed(timeout: false), .unreachable)] {
      let p = FakePoster([reply, json(200, #"{"ok":true}"#)])
      let r = run { CommanderClient(poster: p).spawn(site, completion: $0) }
      #expect(r == .failure(want) && p.calls.count == 1)
    }
  }

  @Test func kodyHTTP() {
    func fail(_ status: Int, _ body: String) -> CommanderFailure {
      CommanderClient.failure(status: status, json: (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any])
    }
    #expect(fail(409, #"{"ok":false,"error":"no-host"}"#) == .conflict("no-host"))
    #expect(fail(429, #"{"ok":false,"error":"rate-limit","retryAfterMs":41000}"#) == .rateLimited(retryAfterMs: 41000))
    #expect(fail(501, #"{"ok":false,"error":"spawn-unavailable"}"#) == .unavailable)
    #expect(fail(400, #"{"ok":false,"error":"bad-request","field":"prompt"}"#) == .badRequest("bad-request:prompt"))
    #expect(fail(404, #"{"ok":false,"error":"unknown-project"}"#) == .notFound("unknown-project"))
    #expect(fail(502, #"{"ok":false,"error":"host-error"}"#) == .badResponse)
    #expect(fail(500, #"{"ok":false,"error":"Internal error"}"#) == .status(500))
  }

  /// Każda przyczyna ma jedno zdanie bez żargonu usługi.
  @Test func zdaniaOdmowy() {
    #expect(CommanderFailure.rateLimited(retryAfterMs: 12_000).spawnText == "Too many new agents. Try again in 12 s.")
    #expect(CommanderFailure.conflict("no-host").spawnText == "Open Obsidian to start agents there.")
    #expect(CommanderFailure.badResponse.spawnText.contains("Automation"))
    #expect(CommanderFailure.status(500).spawnText == "Couldn't start the agent.")
  }

  @Test func spawnZawszeZPotwierdzeniem() throws {
    // Wzorzec `core/packages/daemon/src/core/fixtures/api-spawn.json` → ok.
    let ok = #"{"ok":true,"spawnId":"s_3f2a1b0c","provider":"claude","sessionId":"8c1e2d3f-4a5b-4c6d-8e7f-0123456789ab","target":"obsidian","id":"p:0:7","project":{"id":"p_1a2b3c4d","label":"repo"}}"#
    let p = FakePoster([json(200, ok)])
    let s = CommanderSpawn(project: "p_1a2b3c4d", projectLabel: "repo", prompt: "Fix the README links", provider: "claude")
    let r = try #require(run { CommanderClient(poster: p).spawn(s, completion: $0) }).get()
    #expect(r == SpawnReply(spawnId: "s_3f2a1b0c", provider: "claude", target: "obsidian", id: "p:0:7", projectLabel: "repo"))
    let b = p.calls[0].body
    #expect(p.calls[0].path == "/api/spawn")
    #expect(b["confirm"] as? Bool == true && b["project"] as? String == "p_1a2b3c4d" && b["provider"] as? String == "claude")
    #expect(b["prompt"] as? String == "Fix the README links" && b["target"] as? String == "auto")
    // Terminal.app: bez wiersza tablicy.
    let term = #"{"ok":true,"spawnId":"s_77aa88bb","provider":"codex","sessionId":null,"target":"terminal","id":null,"project":{"id":"g_9e8d7c6b","label":"Quarterly"}}"#
    let t = try #require(run { CommanderClient(poster: FakePoster([json(200, term)])).spawn(s, completion: $0) }).get()
    #expect(t.id == nil && t.target == "terminal" && t.projectLabel == "Quarterly")
    // Pusty prompt nie jest wysyłany.
    let p2 = FakePoster([json(200, ok)])
    _ = run { CommanderClient(poster: p2).spawn(CommanderSpawn(project: "p_1a2b3c4d", projectLabel: "", prompt: "", provider: "codex"), completion: $0) }
    #expect(p2.calls[0].body["prompt"] == nil && p2.calls[0].body["confirm"] as? Bool == true)
  }

  /// Start z pola „+” niesie `from:"plus"` (tryb wybiera usługa); inne drogi pola `from` nie mają.
  /// Tryb uprawnień (`permissionMode`) nigdy nie idzie od aplikacji.
  @Test func fromPlusTylkoZPolaPlus() throws {
    let ok = #"{"ok":true,"spawnId":"s_3f2a1b0c","provider":"claude","sessionId":null,"target":"terminal","id":null,"project":{"id":"p_1a2b3c4d","label":"repo"}}"#
    let p = FakePoster([json(200, ok), json(200, ok)])
    let plus = CommanderSpawn(project: "p_1a2b3c4d", projectLabel: "repo", prompt: "Fix it", provider: "claude",
                              from: CommanderSpawn.fromPlus)
    _ = run { CommanderClient(poster: p).spawn(plus, completion: $0) }
    let other = CommanderSpawn(project: "p_1a2b3c4d", projectLabel: "repo", prompt: "Fix it", provider: "codex")
    _ = run { CommanderClient(poster: p).spawn(other, completion: $0) }
    #expect(p.calls.count == 2)
    #expect(p.calls[0].body["from"] as? String == "plus" && p.calls[0].body["confirm"] as? Bool == true)
    #expect(p.calls[1].body["from"] == nil)
    for c in p.calls { #expect(c.body["permissionMode"] == nil && c.body["mode"] == nil) }
    // Inna wartość `from` nie wychodzi (usługa zna tylko `plus`).
    let odd = CommanderSpawn(project: "p_1a2b3c4d", projectLabel: "repo", prompt: "x", provider: "claude", from: "voice")
    #expect(CommanderClient.spawnBody(odd)["from"] == nil)
  }

  @Test func naglowkiAplikacjiBezOrigin() {
    #expect(LocalDaemonPoster.headers == ["X-MC-Dock": "1", "Content-Type": "application/json"])
  }
}
