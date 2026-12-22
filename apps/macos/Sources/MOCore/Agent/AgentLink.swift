// Polecenie `modularos-app` i notka dla Claude: wywołania `dockd agent-link …` tym samym CLI usługi co hooki. Dokument
// ma kształt dokumentu hooków (`HooksDocument`).
import Foundation

/// `dockd agent-link …` (polecenie `modularos-app` w `~/.local/bin` i notka dla Claude).
public enum AgentLinkCall: Equatable, Sendable {
  case install(dryRun: Bool, expect: String?)
  case uninstall(dryRun: Bool, expect: String?)
  case status

  public var writes: Bool {
    switch self {
    case let .install(d, _), let .uninstall(d, _): return !d
    case .status: return false
    }
  }

  /// Klasa do logu.
  public var logClass: String {
    switch self {
    case let .install(d, _): return d ? "link-preview" : "link-install"
    case let .uninstall(d, _): return d ? "link-uninstall-preview" : "link-uninstall"
    case .status: return "link-status"
    }
  }
}

/// Odświeżenie ścieżki aplikacji w `~/.local/bin/modularos-app` przy każdym starcie (usługa zmienia tylko własny plik),
/// byle nie z tymczasowej kopii App Translocation.
public enum AgentLinkRefresh {
  public static func shouldRun(appPath: String) -> Bool {
    appPath.hasPrefix("/") && appPath.hasSuffix(".app") && !appPath.contains("/AppTranslocation/")
  }
}

/// Stan polecenia i notki z `agent-link status --json` (`files[].state`): `installed`, `outdated`, `missing`,
/// `foreign`, `not-needed`.
public struct AgentLinkState: Equatable, Sendable {
  public var result: HooksResult
  public var command: String
  public var note: String
  public var commandPath: String?
  public var notePath: String?

  public init(result: HooksResult, command: String, note: String, commandPath: String? = nil, notePath: String? = nil) {
    self.result = result
    self.command = command
    self.note = note
    self.commandPath = commandPath
    self.notePath = notePath
  }

  /// Oba zainstalowane (notka niepotrzebna bez katalogu Claude).
  public var installed: Bool { result == .ok }

  public static func from(_ data: Data) throws -> AgentLinkState {
    let d = try HooksDocument.decode(data)
    guard d.command == .status else { throw DaemonJSONError.badValue("command") }
    let raw = try DaemonJSON.rootObject(data)
    var states: [String: (String, String?)] = [:]
    for case let f as [String: Any] in raw["files"] as? [Any] ?? [] {
      if let t = f["target"] as? String, let st = f["state"] as? String { states[t] = (st, f["path"] as? String) }
    }
    return AgentLinkState(result: d.result, command: states["command"]?.0 ?? "missing", note: states["note"]?.0 ?? "missing",
                          commandPath: states["command"]?.1, notePath: states["note"]?.1)
  }
}

extension DaemonCLI {
  /// Argumenty po `dockd.cjs`. Pakiet aplikacji (pierwszy kandydat skryptu) bierze usługa z miejsca `dockd.cjs`.
  public func arguments(_ call: AgentLinkCall) throws -> [String] {
    func expectArgs(_ e: String?) throws -> [String] {
      guard let e else { return [] }
      guard DaemonJSON.isSha256Hex(e) else { throw DaemonCLIFailure.badInput("expect") }
      return ["--expect", e]
    }
    switch call {
    case let .install(dryRun, expect):
      return ["agent-link", "install", "--json"] + (dryRun ? ["--dry-run"] : []) + (try expectArgs(expect))
    case let .uninstall(dryRun, expect):
      return ["agent-link", "uninstall", "--json"] + (dryRun ? ["--dry-run"] : []) + (try expectArgs(expect))
    case .status:
      return ["agent-link", "status", "--json"]
    }
  }

  /// Wywołanie blokuje do 15 s — nie z wątku głównego. Wynik: dokument i bajty stdout (stan z `files[].state`).
  public func agentLinkRaw(_ call: AgentLinkCall, codexOnly: Bool = false) -> Result<(HooksDocument, Data), DaemonCLIFailure> {
    let args: [String]
    if codexOnly, case .uninstall = call { return .failure(.badInput("codex-only")) }
    do { args = try arguments(call) + (codexOnly ? ["--codex-only"] : []) }
    catch { return .failure(error as? DaemonCLIFailure ?? .badInput("argv")) }
    let r = runner.run(executable: location.node, arguments: [location.dockd] + args, environment: environment,
                       cwd: cwd, timeoutMs: timeoutMs, maxBytes: maxBytes)
    if let e = r.error { return .failure(.launchFailed(e)) }
    if r.timedOut { return .failure(.timeout) }
    if r.truncated { return .failure(.tooBig) }
    guard let exit = r.exit else { return .failure(.noExit) }
    let code: Int32
    switch exit {
    case let .code(c): code = c
    case let .signal(s): return .failure(.signal(s))
    }
    let doc: HooksDocument
    do {
      doc = try HooksDocument.decode(r.stdout)
      let sub = HooksCommand(rawValue: args[1])
      if let c = doc.command, c != sub { throw DaemonJSONError.badValue("command") }
    } catch {
      return .failure(.decode(error as? DaemonJSONError ?? .notJSON, exit: code))
    }
    guard doc.exitCode == Int(code) else { return .failure(.exitMismatch(json: doc.exitCode, process: code)) }
    return .success((doc, r.stdout))
  }

  public func agentLink(_ call: AgentLinkCall, codexOnly: Bool = false) -> Result<HooksDocument, DaemonCLIFailure> {
    agentLinkRaw(call, codexOnly: codexOnly).map(\.0)
  }

  /// `dockd agent-link refresh --json --app <abs>`: pierwszy kandydat w naszym skrypcie = ten pakiet (tylko własny
  /// plik, bez zakładania czegokolwiek). Wynik: pole `result` (`refreshed`, `unchanged`, `not-installed`, `skipped`).
  /// Blokuje — tylko poza wątkiem głównym.
  public func agentLinkRefresh(app: String) -> Result<String, DaemonCLIFailure> {
    guard app.hasPrefix("/"), !app.contains("\0"), !app.contains("\n") else { return .failure(.badInput("app")) }
    let r = runner.run(executable: location.node, arguments: [location.dockd, "agent-link", "refresh", "--json", "--app", app],
                       environment: environment, cwd: cwd, timeoutMs: timeoutMs, maxBytes: maxBytes)
    if let e = r.error { return .failure(.launchFailed(e)) }
    if r.timedOut { return .failure(.timeout) }
    if r.truncated { return .failure(.tooBig) }
    guard let exit = r.exit else { return .failure(.noExit) }
    let code: Int32
    switch exit {
    case let .code(c): code = c
    case let .signal(s): return .failure(.signal(s))
    }
    guard let root = try? DaemonJSON.rootObject(r.stdout), root["command"] as? String == "refresh",
          let result = root["result"] as? String else { return .failure(.decode(.notJSON, exit: code)) }
    guard (root["exitCode"] as? Int).map({ $0 == Int(code) }) == true else {
      return .failure(.exitMismatch(json: root["exitCode"] as? Int ?? -1, process: code))
    }
    return .success(result)
  }
}
