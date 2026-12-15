// Etap 4, `/ask` z terminala: „Install /ask” w People pod wcięciem. Jeden klik zakłada polecenie `modularos` (gdy go
// nie ma, `dockd agent-link install`), skill `/ask` i hook dla Claude Code (`dockd ask-link install`) i włącza pytania
// agentów tego Maca (`POST agent/settings {agentAsks:true}`); „Undo” cofa skill, hook i przełącznik (polecenie
// `modularos` zostaje: zakłada je też Connect). Czysta logika bez AppKit: wywołania CLI i usługi są wstrzykiwane
// (testy: atrapy, bez procesów, bez prawdziwego HOME).
import Foundation

/// Wynik `dockd ask-link … --json`.
public struct AskLinkState: Equatable, Sendable {
  /// `installed`, `unchanged`, `uninstalled`, `nothing-to-remove`, `ok`, `not-installed`, `partial`, `refused`, `error`.
  public var result: String
  /// Skill: `installed`, `outdated`, `missing`, `edited`, `foreign`.
  public var skill: String?
  /// Hook: `installed`, `missing`, `not-supported`.
  public var hook: String?
  /// WP-MP6 §3.9: skill Codexa — `installed`, `outdated`, `missing`, `edited`, `foreign`, `not-needed` (brak katalogu
  /// Codexa); nil = błąd albo starsza usługa.
  public var codex: String?
  public init(result: String, skill: String?, hook: String?, codex: String? = nil) {
    self.result = result; self.skill = skill; self.hook = hook; self.codex = codex
  }

  public static func decode(_ data: Data) throws -> AskLinkState {
    guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any], o["schema"] as? Int == 1,
          let r = o["result"] as? String else { throw DaemonJSONError.notJSON }
    return AskLinkState(result: r, skill: o["skill"] as? String, hook: o["hook"] as? String, codex: o["codex"] as? String)
  }

  /// Część Claude Code jest na miejscu (skill nasz i aktualny), nawet gdy Codexa brak (`partial`).
  public var claudeInstalled: Bool { skill == "installed" }

  /// `/ask` działa (skill nasz i aktualny; hook jest albo ten Claude Code go nie zna).
  public var installed: Bool {
    ["ok", "installed", "unchanged"].contains(result) && (claudeInstalled || codex == "installed")
  }

  /// Obcy lub zmieniony plik nie może włączyć pytań. Na Macu z samym Codexem obecność dawnego skilla
  /// Claude Code nie świadczy o powodzeniu tej operacji.
  func ready(codexOnly: Bool) -> Bool {
    if codexOnly { return installed && codex == "installed" }
    guard hook != "missing" else { return false }
    return installed || (result == "partial" && claudeInstalled && (codex == "foreign" || codex == "edited"))
  }

  /// Wartość `ask.command` polecenia `modularos` z odczytu `status`: `installed`, `not installed` albo `partial`
  /// (część brakuje albo zmieniona ręcznie); inny wynik (odmowa, błąd) = nil, bez zgadywania.
  public var commandWord: String? {
    switch result {
    case "ok": return "installed"
    case "not-installed": return "not installed"
    case "partial": return "partial"
    default: return nil
    }
  }
}

public enum AskLinkCommand: String, Sendable { case install, uninstall, status }

extension DaemonCLI {
  /// `dockd ask-link <install|uninstall|status> --json`. Blokuje — tylko poza wątkiem głównym.
  public func askLink(_ c: AskLinkCommand, codexOnly: Bool = false) -> Result<AskLinkState, DaemonCLIFailure> {
    let args = [location.dockd, "ask-link", c.rawValue, "--json"] + (codexOnly ? ["--codex-only"] : [])
    let r = runner.run(executable: location.node, arguments: args,
                       environment: environment, cwd: cwd, timeoutMs: timeoutMs, maxBytes: maxBytes)
    if let e = r.error { return .failure(.launchFailed(e)) }
    if r.timedOut { return .failure(.timeout) }
    if r.truncated { return .failure(.tooBig) }
    guard let exit = r.exit else { return .failure(.noExit) }
    let code: Int32
    switch exit {
    case let .code(x): code = x
    case let .signal(s): return .failure(.signal(s))
    }
    do {
      guard let doc = try JSONSerialization.jsonObject(with: r.stdout) as? [String: Any],
            doc["command"] as? String == c.rawValue, let exitCode = doc["exitCode"] as? Int else {
        return .failure(.decode(.badValue("command/exitCode"), exit: code))
      }
      guard exitCode == Int(code) else { return .failure(.exitMismatch(json: exitCode, process: code)) }
      let state = try AskLinkState.decode(r.stdout)
      guard c == .status || code == 0 || state.result == "refused" || state.result == "error" else {
        return .failure(.decode(.badValue("result"), exit: code))
      }
      return .success(state)
    } catch { return .failure(.decode(.notJSON, exit: code)) }
  }
}

/// Wiersz „/ask” w People: co pokazać i co robi klik.
public final class AskCommandModel {
  public enum Phase: Equatable, Sendable {
    /// Stan jeszcze nieznany (nic nie stoi).
    case unknown
    /// Nie zainstalowane: „Install /ask” i jedno zdanie.
    case offer
    case working, removing
    /// Po instalacji w tej sesji powierzchni: zdanie i „Undo”.
    case done
    /// Zainstalowane wcześniej: nic nie stoi.
    case installed
    case failed(String)
    case removalFailed(String)
    /// Pliki są. Usługa potwierdziła wyłączenie albo nie odpowiedziała.
    case filesOnly(String)

    var busy: Bool { self == .working || self == .removing }
    public var retryRemoval: Bool {
      if case .removalFailed = self { return true }
      return false
    }
  }

  public static let button = "Install /ask"
  public static let offerLine = "Ask paired people. Codex waits for Send. A typed /ask in Claude Code can go out immediately."
  public static let installInfo = "Enables questions to people you’ve paired with. In Codex, $ask always waits for Send in People. In Claude Code, a question you type with /ask can go out immediately."
  public static let doneLine = "/ask is on. Claude Code: /ask NAME question. Codex: $ask NAME question."
  /// Po instalacji bez skilla Codexa (brak katalogu Codexa albo obcy / zmieniony ręcznie plik): bez obietnicy `$ask`.
  public static let doneLineClaude = "/ask is on. Claude Code: /ask NAME question."
  /// Zdanie po instalacji według części Codexa z ostatniego `ask-link` (`codex == "installed"` = obie części).
  public static func doneSentence(codex: String?, claude: Bool = true) -> String {
    if !claude { return codex == "installed" ? "Codex is ready. Use $ask NAME question." : failedLine }
    return codex == "installed" ? doneLine : doneLineClaude
  }
  public static let working = "Installing /ask…"
  public static let undo = "Undo"
  public static let removing = "Removing /ask…"
  public static let settingsFailed = "Couldn’t confirm that agent questions are off. Try removing /ask again."
  public static let removalFailed = "Agent questions are off. Couldn’t remove /ask files."
  public static let activationFailed = "/ask files are in place. Couldn’t turn on agent questions."
  public static let failedLine = "/ask didn’t install. Try again in a moment."
  public static let refusedLine = "A file named ask in your Claude settings isn’t from modularOS, so /ask stayed off."
  /// Pierwszy start Multiplayera: „Turn on” instaluje też `/ask` (WP-MP6 S9).
  public static let turnOnLine = "Adds $ask in Codex and /ask in Claude Code when available. Codex waits for Send in People. A typed /ask can go out immediately."
  public static let codexConflict = "Couldn’t install $ask in Codex. Existing skill files were left unchanged."

  public struct Deps {
    /// `ask-link` (nil = brak CLI usługi). Blokuje.
    public var codexOnly: () -> Bool
    public var askLink: (AskLinkCommand, Bool) -> Result<AskLinkState, DaemonCLIFailure>?
    /// Polecenie `modularos` jest (`agent-link status`); nil = nieznane. Blokuje.
    public var commandInstalled: (Bool) -> Bool?
    /// `agent-link install`; true = jest. Blokuje.
    public var installCommand: (Bool) -> Bool
    /// `POST agent/settings {agentAsks}`; done(true) = zapisane.
    public var agentAsks: (Bool, @escaping (Bool) -> Void) -> Void
    public var readAgentAsks: ((@escaping (Bool?) -> Void) -> Void)?
    public var background: (@escaping () -> Void) -> Void
    public var main: (@escaping () -> Void) -> Void
    public init(askLink: @escaping (AskLinkCommand) -> Result<AskLinkState, DaemonCLIFailure>?, commandInstalled: @escaping () -> Bool?,
                installCommand: @escaping () -> Bool, agentAsks: @escaping (Bool, @escaping (Bool) -> Void) -> Void,
                readAgentAsks: ((@escaping (Bool?) -> Void) -> Void)? = nil,
                background: @escaping (@escaping () -> Void) -> Void, main: @escaping (@escaping () -> Void) -> Void) {
      self.init(codexOnly: { false }, askLink: { c, _ in askLink(c) }, commandInstalled: { _ in commandInstalled() },
                installCommand: { _ in installCommand() }, agentAsks: agentAsks, readAgentAsks: readAgentAsks,
                background: background, main: main)
    }

    public init(codexOnly: @escaping () -> Bool, askLink: @escaping (AskLinkCommand, Bool) -> Result<AskLinkState, DaemonCLIFailure>?,
                commandInstalled: @escaping (Bool) -> Bool?, installCommand: @escaping (Bool) -> Bool,
                agentAsks: @escaping (Bool, @escaping (Bool) -> Void) -> Void,
                readAgentAsks: ((@escaping (Bool?) -> Void) -> Void)? = nil,
                background: @escaping (@escaping () -> Void) -> Void, main: @escaping (@escaping () -> Void) -> Void) {
      self.codexOnly = codexOnly
      self.askLink = askLink; self.commandInstalled = commandInstalled; self.installCommand = installCommand
      self.readAgentAsks = readAgentAsks
      self.agentAsks = agentAsks; self.background = background; self.main = main
    }
  }

  public private(set) var phase: Phase = .unknown
  /// Ostatni odczyt `ask-link`: część Codexa i czy część Claude Code jest na miejscu (wiersz `/ask` w ustawieniach).
  public private(set) var codex: String?
  public private(set) var claude = false
  public var changed: () -> Void = {}
  private let deps: Deps
  /// Wynik odczytu rozpoczętego przed operacją nie może przykryć jej błędu ani przywrócić starej oferty.
  private var revision = 0
  /// Undo nie może rozszerzyć poprzedniej operacji na pliki Claude, gdy w międzyczasie zainstalowano Claude Code.
  private var lastCodexOnly = false

  public init(deps: Deps) { self.deps = deps }

  /// Odczyt stanu (People otwarte): `ask-link status`; nic nie zapisuje.
  public func refresh() {
    switch phase {
    case .unknown, .offer, .installed, .filesOnly: break
    default: return
    }
    revision &+= 1
    let read = revision
    deps.background { [deps] in
      let only = deps.codexOnly()
      let r = deps.askLink(.status, only)
      deps.main { [weak self] in
        guard let self, self.revision == read else { return }
        switch r {
        case let .success(s)?:
          // `partial` (np. stara instalacja bez Codexa) = znów „Install /ask”, bez cichego zapisu (WP-MP6 §3.9). Obcy
          // albo ręcznie zmieniony skill Codexa instalacja i tak zostawia: część Claude Code jest = zainstalowane
          // (starsza usługa podawała wtedy `partial`, nowa `ok`), bez pętli „Install /ask”.
          let filesReady = s.ready(codexOnly: only)
          self.lastCodexOnly = only
          self.codex = s.codex
          self.claude = !only && s.claudeInstalled
          if filesReady, let check = self.deps.readAgentAsks {
            check { [weak self] on in
              guard let self, self.revision == read else { return }
              if on == true { self.phase = .installed }
              else { self.phase = .filesOnly(on == false ? "/ask files installed. Agent questions are off." : "/ask files installed. Agent status unknown.") }
              self.changed()
            }
            return
          }
          if only && (s.codex == "foreign" || s.codex == "edited") {
            self.phase = .failed(Self.codexConflict)
          } else {
            self.phase = filesReady ? .installed : .offer
          }
        default: self.phase = .unknown
        }
        self.changed()
      }
    }
  }

  /// Klik „Install /ask” (People, Settings › Multiplayer) albo „Install /ask” na karcie `do ask.install`: polecenie (gdy
  /// go nie ma), skill i hook, potem przełącznik pytań agentów. `done(true)` = zainstalowane i włączone; w toku inna
  /// instalacja = `done(false)` od razu, bez drugiego przebiegu.
  public func install(done: ((Bool) -> Void)? = nil) {
    guard !phase.busy else { done?(false); return }
    revision &+= 1
    phase = .working
    changed()
    deps.background { [deps, lastCodexOnly] in
      // Jedna decyzja dla obu instalatorów. Żaden nie dopisze notki ani hooków drugiego narzędzia.
      let only = lastCodexOnly || deps.codexOnly()
      if deps.commandInstalled(only) != true, !deps.installCommand(only) {
        deps.main { [weak self] in self?.finish(.failed(Self.failedLine), done, false) }
        return
      }
      let r = deps.askLink(.install, only)
      deps.main { [weak self] in
        guard let self else { return }
        self.lastCodexOnly = only
        if case let .success(s)? = r { self.codex = s.codex; self.claude = !only && s.claudeInstalled }
        switch r {
        // `partial` po instalacji: część Claude Code jest, Codex ma obcy plik (ostrzeżenie `foreign`, §3.9).
        case let .success(s)? where s.ready(codexOnly: only):
          self.deps.agentAsks(true) { [weak self] ok in self?.finish(ok ? .done : .failed(Self.activationFailed), done, ok) }
        case let .success(s)? where only && (s.result == "refused" || s.codex == "foreign" || s.codex == "edited"):
          self.finish(.failed(Self.codexConflict), done, false)
        case let .success(s)? where !only && s.result == "refused": self.finish(.failed(Self.refusedLine), done, false)
        default: self.finish(.failed(Self.failedLine), done, false)
        }
      }
    }
  }

  /// „Undo” w People, „Remove /ask” w Settings › Multiplayer albo `do ask.uninstall`: przełącznik wyłączony od razu,
  /// potem skill i hook zdjęte. Z polecenia (`force`) także wtedy, gdy ten widok nie zna jeszcze stanu (np. People nigdy
  /// nie otwarte) albo instalacja jest częściowa; `ask-link uninstall` bez naszych plików to `nothing-to-remove`.
  public func uninstall(force: Bool = false, done: ((Bool) -> Void)? = nil) {
    guard !phase.busy else { done?(false); return }
    switch phase {
    case .installed, .done, .removalFailed, .filesOnly: break
    default: guard force else { done?(false); return }
    }
    revision &+= 1
    phase = .removing
    changed()
    deps.agentAsks(false) { [weak self] saved in
      guard let self else { return }
      guard saved else { self.finish(.removalFailed(Self.settingsFailed), done, false); return }
      self.deps.background { [deps = self.deps, lastCodexOnly = self.lastCodexOnly] in
        let only = lastCodexOnly || deps.codexOnly()
        let r = deps.askLink(.uninstall, only)
        deps.main { [weak self] in
          guard let self else { return }
          guard case let .success(state)? = r,
                state.result == "uninstalled" || state.result == "nothing-to-remove",
                state.codex != "installed", only || (!state.claudeInstalled && state.hook != "installed") else {
            self.finish(.removalFailed(Self.removalFailed), done, false)
            return
          }
          self.codex = state.codex
          self.lastCodexOnly = false
          self.claude = false
          self.finish(.offer, done, true)
        }
      }
    }
  }

  /// Odczyt `ask.command` dla polecenia `modularos` (`ask-link status`, w tle); nil = nie wiadomo. Stanu wiersza nie
  /// zmienia.
  public func commandWord(_ done: @escaping (String?) -> Void) {
    deps.background { [deps] in
      let w: String?
      if case let .success(s)? = deps.askLink(.status, deps.codexOnly()) { w = s.commandWord } else { w = nil }
      deps.main { done(w) }
    }
  }

  private func finish(_ p: Phase, _ done: ((Bool) -> Void)? = nil, _ ok: Bool = false) {
    phase = p
    changed()
    done?(ok)
  }
}
