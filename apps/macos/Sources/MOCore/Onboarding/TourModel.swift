// Krótkie oprowadzenie przy wcięciu (WP-ONBOARDING-WCIECIE §7, K0-130): styk logiki i widoków. Karta to gotowe dane:
// widok rysuje obrazek z `kind`, teksty i przyciski, i nie ma własnych zdań. Teksty powstają w `TourCopy`.
import Foundation

public enum TourCardKind: Equatable, Sendable { case dots(on: Bool), skills, tailscale(TourNetwork), owl(TourOwl), base(TourBase), whereToOpen }
/// Tailscale na tym Macu; `unknown` = silnik nie działa albo nic nie mówi.
/// `alone` = działa, ale w sieci nie ma Maca nikogo innego.
public enum TourNetwork: Equatable, Sendable { case on, alone, missing, signedOut, needsApproval, unknown }
/// Skąd człowiek dowie się o pytaniu: głowa przy wcięciu, powiadomienie macOS albo sama rozmowa superagenta.
public enum TourOwl: Equatable, Sendable { case notch, notification, superagentOnly }
/// Baza wiedzy. `legacy` = silnik bez budowy w tle (albo chwilowo milczy): bazę buduje pierwsza rozmowa.
public enum TourBase: Equatable, Sendable { 
  case idle, legacy, building(done: Int, total: Int), ready
  /// „Stop”: część projektów została i czeka na kliknięcie.
  case paused(done: Int, total: Int)
  /// `saved` = coś już powstało, więc karta może to powiedzieć.
  case needs(TourNeed, saved: Bool)
  case noEngine
}
public enum TourNeed: String, Sendable, CaseIterable {
  case signIn = "sign-in", limit, noClient = "no-client", oldClient = "old-client", noPrompts = "no-prompts", failed
}

public enum TourAction: Equatable, Sendable {
  case next, close, widget(Bool), getTailscale, open(TourPlace), build, stopBuild, openSuperagent, setUpEngine
}
/// Gdzie otwiera się nowa rozmowa superagenta (K0-132).
public enum TourPlace: String, Sendable, CaseIterable { case terminal, claude }

public struct TourButton: Equatable, Sendable {
  public var title: String
  public var action: TourAction
  public var style: TourButtonStyle

  public init(_ title: String, _ action: TourAction, _ style: TourButtonStyle = .primary) {
    self.title = title
    self.action = action
    self.style = style
  }
}

/// Widok zamienia na `MOButtonRole`.
public enum TourButtonStyle: Sendable { case primary, secondary, quiet }

public struct TourCard: Equatable, Sendable {
  public var kind: TourCardKind
  /// `claude` albo `codex`.
  public var client: String
  public var title: String
  public var text: String
  /// Jedna cicha linia przy przyciskach: to, czego nie wolno przemilczeć, albo zdanie o nieudanym kliknięciu.
  public var note: String?
  /// Główny pierwszy; widok stawia główny po prawej, ciche po lewej.
  public var buttons: [TourButton]
  /// Od 0; nil = pojedyncza karta bez kropek postępu.
  public var step: Int?
  public var steps: Int

  public init(kind: TourCardKind, client: String = "claude", title: String, text: String, note: String? = nil,
              buttons: [TourButton], step: Int? = nil, steps: Int = 0) {
    self.kind = kind
    self.client = client
    self.title = title
    self.text = text
    self.note = note
    self.buttons = buttons
    self.step = step
    self.steps = steps
  }
}
