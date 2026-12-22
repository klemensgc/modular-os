// Settings › Agents: podłączenie Claude Code i Codexa (hooki) oraz polecenia aplikacji i notki dla Claude. Automat bez
// efektów: „Connect” najpierw pokazuje podgląd (`--dry-run`), dopiero drugie kliknięcie zapisuje i tylko to, co stało
// w podglądzie (`--expect`). „Undo” zdejmuje wyłącznie własne wpisy, także najpierw przez podgląd. Efekty wykonuje
// `HooksConnectController`; pliki zmienia CLI usługi.
import Foundation

public enum CodexChoice {
  /// Wybór dodatku Codex; brak = domyślnie „wykryty”.
  public static let key = "hooks.codexSelected"

  /// Codex jest na Macu: katalog `~/.codex` albo `codex` w PATH powłoki logowania.
  public static func detected(codexDirExists: Bool, codexOnPath: Bool) -> Bool { codexDirExists || codexOnPath }

  /// Zapisany wybór, a bez niego = wykryty.
  public static func selected(storage: FlagStorage, detected: Bool) -> Bool { storage.object(forKey: key) as? Bool ?? detected }

  public static func save(_ on: Bool, storage: FlagStorage) { storage.set(on, forKey: key) }

  /// `codex` w którymś katalogu PATH (`exists` podaje wołający).
  public static func onPath(_ path: String?, exists: (String) -> Bool) -> Bool {
    guard let path else { return false }
    return path.split(separator: ":").contains { dir in !dir.isEmpty && exists(String(dir) + "/codex") }
  }
}

/// Podgląd zapisu: jedno zdanie na plik i pełna treść zmian do rozwinięcia.
public struct HooksPreview: Equatable, Sendable {
  public var lines: [String]
  public var diff: String
  /// `--expect` hooków i polecenia; zapis innego stanu niż pokazany jest niemożliwy.
  public var hooksExpect: String
  public var linkExpect: String

  /// nil = któryś podgląd nie dał kompletnej odpowiedzi.
  public init?(hooks: HooksDocument, link: HooksDocument, home: String = NSHomeDirectory()) {
    for d in [hooks, link] {
      guard d.result == .preview || d.result == .unchanged, d.expect.map(DaemonJSON.isSha256Hex) == true else { return nil }
    }
    hooksExpect = hooks.expect ?? ""
    linkExpect = link.expect ?? ""
    let changed = { (d: HooksDocument) in d.files.filter { $0.status == .new || $0.status == .change } }
    lines = changed(hooks).map { f in
      let n = (f.changes?.added.count ?? 0) + (f.changes?.replaced.count ?? 0)
      let own = f.changes?.foreignKept ?? 0
      return "\(Self.tilde(f.path, home: home)): \(n == 1 ? "1 entry" : "\(n) entries")\(own > 0 ? ", your own hooks stay" : "")"
    } + changed(link).map { f in
      "\(Self.tilde(f.path, home: home)): \(f.target == "command" ? "the modularos-app command" : "a short note for Claude")"
    }
    diff = Self.tildeHeaders((hooks.files + link.files).compactMap(\.diff).filter { !$0.isEmpty }.joined(separator: "\n"), home: home)
  }

  public var isEmpty: Bool { lines.isEmpty }

  /// `/Users/x/...` → `~/...` (tylko do wyświetlenia).
  public static func tilde(_ p: String, home: String) -> String {
    guard !home.isEmpty, p == home || p.hasPrefix(home + "/") else { return p }
    return "~" + p.dropFirst(home.count)
  }

  static func tildeHeaders(_ diff: String, home: String) -> String {
    diff.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      line.hasPrefix("=== ") && !home.isEmpty ? line.replacingOccurrences(of: home + "/", with: "~/") : String(line)
    }.joined(separator: "\n")
  }
}

/// Automat „Connect · podgląd · Undo”.
public struct HooksConnectFlow: Equatable, Sendable {
  public typealias Output = Result<HooksDocument, DaemonCLIFailure>

  public enum Phase: Equatable, Sendable {
    case idle
    case previewing
    case preview(HooksPreview)
    case connecting(HooksPreview)
    case undoing
    /// Zakończone: jedno zdanie, co się stało.
    case done(String)
    case failed(String)
  }

  public enum Event: Equatable, Sendable {
    case connect
    case previewed(hooks: Output, link: Output)
    case confirm
    case cancel
    case hooksInstalled(Output)
    case linkInstalled(Output)
    case undo
    case undone(hooks: Output, link: Output)
  }

  public enum Effect: Equatable, Sendable {
    case preview
    case installHooks(expect: String)
    case installLink(expect: String)
    case uninstall
    /// Znacznik „polecenie założone kliknięciem” (`AgentSwitch.installedByGesture`).
    case gesture(Bool)
    case recheck
  }

  public private(set) var phase: Phase = .idle
  public init() {}

  public var busy: Bool {
    switch phase {
    case .previewing, .connecting, .undoing: return true
    default: return false
    }
  }

  public mutating func handle(_ e: Event) -> [Effect] {
    switch (e, phase) {
    case (.connect, _) where !busy:
      phase = .previewing
      return [.preview]
    case let (.previewed(h, l), .previewing):
      switch (h, l) {
      case let (.success(hd), .success(ld)):
        guard let p = HooksPreview(hooks: hd, link: ld) else {
          phase = .failed(Self.refusal(hd.error == nil && Self.fine(hd) ? ld : hd))
          return []
        }
        if p.isEmpty { phase = .done(Copy.inPlace); return [.gesture(true), .recheck] }
        phase = .preview(p)
      case let (.failure(f), _), let (_, .failure(f)): phase = .failed(Self.failure(f))
      }
      return []
    case let (.confirm, .preview(p)):
      phase = .connecting(p)
      return [.installHooks(expect: p.hooksExpect)]
    case (.cancel, .preview):
      phase = .idle
      return []
    case let (.hooksInstalled(r), .connecting(p)):
      if let s = Self.problem(r) { phase = .failed(s); return [.recheck] }
      return [.installLink(expect: p.linkExpect), .recheck]
    case let (.linkInstalled(r), .connecting):
      if let s = Self.problem(r) { phase = .failed(Copy.linkMissing + " " + s); return [.recheck] }
      phase = .done(Copy.connected)
      return [.gesture(true), .recheck]
    case (.undo, _) where !busy:
      phase = .undoing
      return [.uninstall]
    case let (.undone(h, l), .undoing):
      let problem = Self.problem(l) ?? Self.problem(h)
      phase = problem.map(Phase.failed) ?? .done(Copy.removed)
      return (Self.problem(l) == nil ? [.gesture(false)] : []) + [.recheck]
    default:
      return []
    }
  }

  static func fine(_ d: HooksDocument) -> Bool {
    switch d.result {
    case .installed, .unchanged, .uninstalled, .nothingToRemove, .preview, .ok: return true
    default: return false
    }
  }

  static func problem(_ r: Output) -> String? {
    switch r {
    case let .success(d): return fine(d) ? nil : refusal(d)
    case let .failure(f): return failure(f)
    }
  }

  static func refusal(_ d: HooksDocument) -> String {
    d.error?.code == "changed-since-preview" ? Copy.changed : Copy.refused
  }

  static func failure(_ f: DaemonCLIFailure) -> String {
    switch f {
    case .timeout: return "The agents service did not answer in time. Check again before you try once more."
    case .launchFailed: return "The agents service is not available yet. Wait a moment, then try again."
    case .decode, .exitMismatch: return "This app and its agents service do not match. Update modularOS, then try again."
    default: return Copy.refused
    }
  }

  public enum Copy {
    public static let title = "Claude Code and Codex"
    public static let connect = "Connect"
    public static let undo = "Undo"
    public static let cancel = "Cancel"
    public static let tryAgain = "Try again"
    public static let notConnected = "Connect so every agent shows up in the notch and its questions reach you."
    public static let connectedHelp = "Every new session reports to the notch."
    public static let connected = "Connected. Restart running sessions to see them live."
    public static let inPlace = "Everything is already in place."
    public static let removed = "Removed. Your own hooks stay as they were."
    public static let willChange = "Connect adds this to your Mac. A copy of each file is kept, and Undo takes it out."
    public static let previewing = "Checking your files…"
    public static let connecting = "Connecting…"
    public static let undoing = "Removing…"
    public static let changed = "The files changed after the preview. Connect again to see the current state."
    public static let refused = "modularOS could not change these files. Nothing was lost; try again."
    public static let linkMissing = "Your agents are connected, but the modularos-app command was not added."
  }
}
