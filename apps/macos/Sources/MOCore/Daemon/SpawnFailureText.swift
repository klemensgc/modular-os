// Zdanie dla człowieka i klasa do logu, gdy agent z „+” nie wystartował.
import Foundation

extension CommanderFailure {
  public var spawnText: String {
    switch self {
    case .badResponse:
      return "The agent didn't start. Try again. If it fails again, allow modularOS to control Terminal in System Settings › Privacy & Security › Automation."
    case .unavailable: return "Starting agents isn't available right now. Nothing was started."
    case .needsClaude: return "Claude Code isn't on this Mac, so the agent didn't start."
    case .noPermission: return "No permission. Start modularOS from Finder, not from an agent's terminal."
    case .forbidden: return "modularOS can't talk to the board. Update the app."
    case .unreachable: return "The board isn't running."
    case .timeout: return "The board didn't answer in time."
    case let .rateLimited(ms):
      if let ms { return "Too many new agents. Try again in \(max(1, (ms + 999) / 1000)) s." }
      return "Too many new agents. Try again later."
    case .conflict("provider-unavailable"): return "That agent isn't installed on this Mac."
    case .conflict("no-host"): return "Open Obsidian to start agents there."
    case .conflict("superagent-folder"): return "That's your superagent's folder. Choose another one."
    case .conflict("limit"): return "Too many agents are running."
    case .notFound: return "That project is gone."
    default: return "Couldn't start the agent."
    }
  }

  /// Klasa błędu do logu.
  var logCode: String {
    switch self {
    case let .noPermission(c): return "403-\(c)"
    case .forbidden: return "403"
    case let .conflict(c): return "409-\(c ?? "?")"
    case .rateLimited: return "429"
    case .unavailable: return "503"
    case .needsClaude: return "503-no-claude"
    case .badRequest: return "400"
    case .notFound: return "404"
    case .badResponse: return "502"
    case .unreachable: return "unreachable"
    case .timeout: return "timeout"
    case let .status(n): return "\(n)"
    }
  }
}
