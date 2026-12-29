// Karty oprowadzenia (WP-ONBOARDING-WCIECIE §3–§5): stan tego Maca → gotowa karta. Jedyne miejsce ze zdaniami; karta mówi
// tylko to, co na tym Macu jest prawdą. Teksty po angielsku (K0-130).
import Foundation

/// Karty oprowadzenia po kolei.
public enum TourStep: String, Equatable, Sendable, CaseIterable {
  case dots, skills, tailscale, owl, base

  /// Bez silnika polecenia i sowy jeszcze nie działają, więc zostają kropki i zaproszenie do ustawienia.
  public static func list(engineAbsent: Bool) -> [TourStep] { engineAbsent ? [.dots, .base] : allCases }
}

/// Co o tym Macu wiedzą karty.
public struct TourContext: Equatable, Sendable {
  public var engineAbsent = false
  public var client = "claude"
  public var notchOn = true
  public var network = TourNetwork.unknown
  /// Zgoda na powiadomienia silnika: pytanie przyjdzie też jako powiadomienie.
  public var notifies = false
  /// Claude Code tylko w aplikacji Claude: bazę buduje rozmowa w niej.
  public var onlyClaudeApp = false
  public var base = TourBase.legacy
  /// „Stop” kliknięte, silnik kończy bieżącą część.
  public var stopping = false

  public init() {}

  /// `state` = ostatni znany stan silnika (nil, gdy milczy albo go nie ma).
  public init(engineAbsent: Bool, state: EngineState?, notchOn: Bool) {
    self.engineAbsent = engineAbsent
    self.notchOn = notchOn
    base = engineAbsent ? .noEngine : state.map(TourBase.init) ?? .legacy
    guard let state else { return }
    client = state.superagent.client == "codex" ? "codex" : "claude"
    switch state.network {
    case "ok": network = state.alone ? .alone : .on
    case "no-tailscale": network = .missing
    case "signed-out": network = .signedOut
    case "needs-approval": network = .needsApproval
    default: network = .unknown
    }
    notifies = ["banner", "alert"].contains(state.alertStyle)
    onlyClaudeApp = state.superagent.onlyClaudeApp
  }

  var owl: TourOwl { notchOn ? .notch : notifies ? .notification : .superagentOnly }
}

extension TourBase {
  public init(_ s: EngineState) {
    // Starszy silnik nie odróżnia kart osób od notatek z analizy, więc karta nie mówi, że zna Twoją pracę.
    guard let b = s.build else { self = .legacy; return }
    switch b.state {
    case .idle: self = .idle
    case .building: self = .building(done: b.done, total: b.total)
    case .ready: self = b.done < b.total ? .paused(done: b.done, total: b.total) : .ready
    case .needs: self = .needs(b.need ?? .failed, saved: b.done > 0)
    }
  }
}

public enum TourCopy {
  /// Menu paska i Settings › General.
  public static let again = "See how it works"
  public static let againHelp = "A few short cards at the top of your screen."
  public static let next = "Next", keep = "Keep them", notNow = "Not now", done = "Done", stop = "Stop", resume = "Continue"
  public static let buildBase = "Build my knowledge base", openSuperagent = "Open my superagent", leaveOut = "Leave something out"
  /// „Set up” otworzyło aplikację Claude z wpisanym zdaniem.
  public static let pressEnter = "Press Enter in the Claude app. This card changes when it is ready."
  public static let stopping = "Stopping after this part. The notes so far are safe."

  public static func card(_ step: TourStep, _ c: TourContext, note: String? = nil) -> TourCard {
    let steps = TourStep.list(engineAbsent: c.engineAbsent)
    var card = self.card(step, c)
    card.client = c.client
    card.step = steps.firstIndex(of: step)
    card.steps = steps.count
    if let note { card.note = note }
    return card
  }

  private static func card(_ step: TourStep, _ c: TourContext) -> TourCard {
    let codex = c.client == "codex", key = codex ? "$" : "/"
    let nextButton = TourButton(next, .next)
    switch step {
    case .dots:
      guard c.notchOn else {
        let back = "Turn the dots on any time in Settings, Notch."
        return TourCard(kind: .dots(on: false), title: "The dots are off",
                        text: c.engineAbsent ? back : "Questions still wait in your superagent. " + back,
                        buttons: [nextButton, TourButton("Turn on", .widget(true), .quiet)])
      }
      return TourCard(kind: .dots(on: true), title: "Your agents live up here",
                      text: "The dots are your agents: orange is working, yellow needs you, green is done. Keep them here?",
                      buttons: [TourButton(keep, .next), TourButton(notNow, .widget(false), .quiet)])
    case .skills:
      return TourCard(kind: .skills, title: "Three things to type",
                      text: "Each is a skill you type in \(codex ? "Codex" : "Claude Code"): ask a teammate, send them a file, or open your own superagent.",
                      buttons: [nextButton])
    case .tailscale:
      let now: String?
      switch c.network {
      case .on: now = "It is on here; a teammate needs it and modularOS too."
      case .alone: now = "It is on here, but no teammate’s Mac is in your network yet."
      case .missing: now = "It is not on this Mac yet; a teammate needs it too."
      case .signedOut: now = "It is off on this Mac: turn it on in the Tailscale app to ask your team."
      case .needsApproval: now = "This Mac is waiting for approval. Ask whoever runs your team’s Tailscale."
      case .unknown: now = nil
      }
      return TourCard(kind: .tailscale(c.network), title: "A private line between Macs",
                      text: ["Tailscale puts your team’s Macs on one private network, with no server of ours in between.", now]
                        .compactMap { $0 }.joined(separator: " "),
                      buttons: [nextButton] + (c.network == .missing ? [TourButton("Get Tailscale", .getTailscale, .quiet)] : []))
    case .owl:
      let title: String, text: String
      switch c.owl {
      case .notch:
        title = "An owl means a question"
        text = "When a teammate asks, their owl appears here. Click it to answer."
      case .notification:
        title = "A notification means a question"
        text = "When a teammate asks, macOS tells you. Click the notification and your superagent helps you answer."
      case .superagentOnly:
        title = "Questions wait for you"
        text = "When a teammate asks, the question waits in your superagent. Type \(key)superagent to answer."
      }
      return TourCard(kind: .owl(c.owl), title: title, text: text, buttons: [nextButton])
    case .base: return base(c, codex: codex, key: key)
    }
  }

  /// Pierwszy klik, który otworzyłby nową rozmowę, zanim padł wybór.
  public static let whereToOpen = TourCard(kind: .whereToOpen, title: "Where should it open?",
                                           text: "Terminal starts by itself. In the Claude app you press Enter.",
                                           buttons: [TourButton("Terminal", .open(.terminal), .secondary), TourButton("Claude app", .open(.claude), .secondary)])

  private static func base(_ c: TourContext, codex: Bool, key: String) -> TourCard {
    let who = codex ? "Codex" : "Claude"
    func card(_ title: String, _ text: String, note: String? = nil, _ buttons: [TourButton]) -> TourCard {
      TourCard(kind: .base(c.base), title: title, text: text, note: note, buttons: buttons)
    }
    let about = "\(key)superagent is a skill that works from notes about you, kept on this Mac. To write them, \(who) reads your past prompts and uses some of your limit."
    let later = TourButton(notNow, .close, .quiet), finish = TourButton(done, .close)
    switch c.base {
    case .idle where c.onlyClaudeApp:
      return card("A superagent that knows you", about, note: "It opens in the Claude app: press Enter there to start.",
                  [TourButton(buildBase, .openSuperagent), later])
    case .idle:
      return card("A superagent that knows you", about, note: "It also connects you with teammates who have modularOS.",
                  [TourButton(buildBase, .build), TourButton(leaveOut, .openSuperagent, .quiet), later])
    case .legacy:
      return card("A superagent that knows you", about, [TourButton(openSuperagent, .openSuperagent), later])
    case let .building(done, total):
      return card("Building your knowledge base",
                  (total > 0 ? "\(done) of \(total) projects are ready." : "Reading your past prompts.") + " You can close this and keep working.",
                  note: c.stopping ? stopping : nil, [finish] + (c.stopping ? [] : [TourButton(stop, .stopBuild, .quiet)]))
    case .ready:
      return card("Your superagent knows your work", "Your notes are on this Mac. Type \(key)superagent to use them.", [finish])
    case let .paused(done, total):
      return card("Your knowledge base is paused", (done > 0 ? "\(done) of \(total) projects are ready." : "The first notes are ready.") + " Continue any time.",
                  [TourButton(resume, .build), TourButton(self.done, .close, .quiet)])
    case let .needs(n, saved):
      let b = button(n)
      return card(n == .noPrompts ? "Nothing to read yet" : needsTitle, sentence(n, codex: codex, saved: saved, onlyClaudeApp: c.onlyClaudeApp),
                  [b] + ([.failed, .signIn, .oldClient].contains(n) ? [TourButton(openSuperagent, .openSuperagent, .quiet)] : []) + (b.action == .close ? [] : [later]))
    case .noEngine:
      return card(NotchSetup.askTeam.title, "One short setup adds /ask, /send-file and your superagent.", [TourButton("Set up", .setUpEngine), later])
    }
  }

  // MARK: baza czeka na człowieka (karta 5d, Settings, wiersz przy wcięciu)

  public static let needsTitle = "Your knowledge base needs you"

  /// `saved`: coś już powstało. `onlyClaudeApp`: Terminal nie zna Claude Code.
  public static func sentence(_ n: TourNeed, codex: Bool, saved: Bool = false, onlyClaudeApp: Bool = false) -> String {
    let who = codex ? "Codex" : "Claude", tool = codex ? "Codex" : "Claude Code", command = codex ? "codex" : "claude"
    switch n {
    case .signIn: return "\(tool) in Terminal is not signed in. Type \(command) there, sign in, then try again."
    case .limit: return "Your \(who) limit is used up for now. " + (saved ? "The notes so far are safe; continue later." : "Continue later.")
    case .noClient where onlyClaudeApp: return "Claude Code is not in Terminal on this Mac. Your superagent can write the notes in the Claude app."
    case .noClient: return "modularOS did not find \(tool) on this Mac."
    case .oldClient: return "This needs a newer \(tool). Type \(command) update in Terminal, then try again."
    case .noPrompts: return "Your knowledge base grows from past prompts, and there are none yet. Try again after a few days of work."
    case .failed: return saved ? "Something went wrong. The notes so far are safe." : "Something went wrong. Try again, or build it with your superagent."
    }
  }

  public static func button(_ n: TourNeed) -> TourButton {
    switch n {
    case .signIn, .oldClient, .failed: return TourButton("Try again", .build)
    case .limit: return TourButton(resume, .build)
    case .noClient: return TourButton(openSuperagent, .openSuperagent)
    case .noPrompts: return TourButton(done, .close)
    }
  }
}
