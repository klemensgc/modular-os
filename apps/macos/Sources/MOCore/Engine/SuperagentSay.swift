// Los tekstu wysłanego do superagenta z sowy, mikrofonu, „+” i Look (`modularos app say`, WP-3.0 §7) i zdania dla
// człowieka. Do działającej rozmowy: jej jedno zdanie wraca w `app.json` (`said`) pod tym samym `id`. Do nowej
// rozmowy: odpowiedź jest tylko w niej, więc nie ma na co czekać.
import Foundation

public enum SuperagentSay: Equatable, Sendable {
  case running(id: String)
  case new
  /// Nic nie wyszło; tekst zostaje u nadawcy.
  case refused(String)

  /// Limit polecenia (jednostki UTF-16, jak `length` w silniku).
  public static let maxText = 4000

  public static let sent = "Sent to your superagent."
  public static let sentNew = "It's in a new conversation. If it waits there, press Enter."
  public static let tooLong = "That's too long. Keep it under 4,000 characters."
  /// Odpowiedź na pytanie osoby idzie wprost do niej, z limitem jej silnika.
  public static let maxAnswer = 8000
  public static let answerTooLong = "That's too long. Keep it under 8,000 characters."
  public static let settled = "That one is already settled."
  public static let tooMany = "That's a lot for one hour. Go on in your superagent's conversation."
  public static let notReady = "Your superagent isn't ready yet. Try again in a moment."
  public static let notSetUp = "Set up your superagent first. It's in Settings."
  public static let noClient = "Open Claude Code or Codex and start your superagent there."
  public static let failed = "That didn't work. Open your superagent and try there."

  /// Zdanie po przyjęciu; nil = odmowa.
  public var sentence: String? {
    switch self {
    case .running: return Self.sent
    case .new: return Self.sentNew
    case .refused: return nil
    }
  }

  public static func refusal(_ code: String) -> SuperagentSay {
    switch code {
    case "too-long": return .refused(tooLong)
    case "unknown-id": return .refused(settled)
    case "rate-limited": return .refused(tooMany)
    case "no-client": return .refused(noClient)
    default: return .refused(failed)
    }
  }

  /// Look: obraz idzie osobno, tekst z ekranu tylko wtedy, gdy obrazu nie ma.
  public static func lookText(_ look: GlaukaLookPayload) -> String {
    let ask = "Look at my screen."
    let seen = look.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard look.noImage || look.shot == nil, !seen.isEmpty else { return ask }
    let head = ask + " Only its text, no picture:\n\n"
    let text = seen as NSString, room = maxText - head.utf16.count
    // Cięcie na granicy znaku (emoji i litery z akcentem w całości).
    return head + (text.length <= room ? seen : text.substring(to: text.rangeOfComposedCharacterSequence(at: room).location))
  }
}
