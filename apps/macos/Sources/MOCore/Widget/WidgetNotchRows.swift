// Wiersze przy wcięciu według prototypu B (WP-NOTCH-DOPASOWANIE §6): silnik sesji (logo), wiek „Nm”/„Nh”, cicha
// sesja („Others” tylko dla bezczynnych), kolejność „Newest”/„Needs you” i części wiersza (projekt, zadanie, status,
// wiek, linia pytania). Czysta logika i geometria co do punktu; widok tylko rysuje. Etykiety po angielsku.
import CoreGraphics
import Foundation

/// Silnik sesji: Codex (`provider == "codex"` albo aplikacja Codexa), w każdym innym przypadku Claude Code (także
/// Superagent, aplikacja Claude i stara usługa bez pola).
public enum WidgetEngine: String, Equatable, Hashable, Sendable, Codable, CaseIterable {
  case claude, codex

  public static func of(provider: String?, client: String?) -> WidgetEngine {
    provider == "codex" || client == "codex-app" ? .codex : .claude
  }

  public static func of(_ a: WidgetAgent) -> WidgetEngine { of(provider: a.provider, client: a.client) }

  /// Nazwa silnika (podpowiedź logo, VoiceOver, menu silników).
  public var title: String { self == .claude ? "Claude Code" : "Codex" }
}

/// Wiek wiersza: czas od ostatniego ruchu sesji — `<1m`, `Nm` (< 60 min), `Nh` (pełne godziny, bez minut).
public enum WidgetRowAge {
  public static func text(ms: Double) -> String {
    let m = Int(max(0, ms) / 60_000)
    if m < 1 { return "<1m" }
    if m < 60 { return "\(m)m" }
    return "\(m / 60)h"
  }

  /// Wiek z zegara usługi; nil = nie wiadomo (bez wieku).
  public static func text(now: Double?, lastActive: Double?) -> String? {
    guard let now, let at = lastActive else { return nil }
    return text(ms: now - at)
  }

  /// Podpowiedź na wieku: `waits` = agent stoi, bo czeka na odpowiedź albo zgodę człowieka.
  public static func help(now: Double?, lastActive: Double?, waits: Bool) -> String? {
    guard let now, let at = lastActive else { return nil }
    let m = Int(max(0, now - at) / 60_000)
    if m < 1 { return waits ? "Waiting for less than a minute" : "Active just now" }
    let t = m < 60 ? "\(m) min" : "\(m / 60) h"
    return waits ? "Waiting for \(t)" : "Last activity \(t) ago"
  }
}

/// Cicha sesja: skończona albo bezczynna, nieprzypięta, nieśledzona wprost, bez czekającej decyzji, a od ostatniego
/// ruchu minął próg z „Quiet after” (`NotchLayout.QuietAfter`, przy „Never” nikt nie jest cichy). Pracująca, czekająca, z błędem i skończona przed
/// chwilą nigdy nie jest cicha — dlatego aktywna sesja (np. w Codexie) nie ląduje w „Others”.
public enum WidgetQuiet {
  /// Próg domyślny w ms (`NotchLayout.QuietAfter.standard`).
  public static let after: Double = NotchLayout.QuietAfter.standard.ms ?? .infinity

  public static func isQuiet(state: WidgetRowState, pinned: Bool, followed: Bool, decision: Bool, now: Double?,
                             lastActive: Double?, after: NotchLayout.QuietAfter = .standard) -> Bool {
    guard state == .done || state == .idle, !pinned, !followed, !decision else { return false }
    return after.passed(now: now, lastActive: lastActive)
  }
}

/// Kolejność listy głównej przy wcięciu („What comes first?”). `newest`: po ostatnim ruchu malejąco, remis =
/// przypięty, potem kolejność usługi. `needs`: najpierw czekające na Ciebie (pytanie, zgoda, czeka) po ostatnim ruchu
/// malejąco, potem reszta jak `newest`.
public enum WidgetLineOrder {
  public static func sorted(_ lines: [WidgetLine], order: NotchLayout.Order, lastActive: (String) -> Double?,
                            pinned: (String) -> Bool, demon: (String) -> Int) -> [WidgetLine] {
    lines.enumerated().sorted { l, r in
      let a = l.element, b = r.element
      if order == .needs {
        let wa = a.rank == 0, wb = b.rank == 0
        if wa != wb { return wa }
      }
      let ia = a.agentId ?? a.id, ib = b.agentId ?? b.id
      let ta = lastActive(ia) ?? -.infinity, tb = lastActive(ib) ?? -.infinity
      if ta != tb { return ta > tb }
      let pa = pinned(ia), pb = pinned(ib)
      if pa != pb { return pa }
      let oa = demon(ia), ob = demon(ib)
      if oa != ob { return oa < ob }
      return l.offset < r.offset
    }.map(\.element)
  }

  /// Ciche na dole listy (`quiet = keep`): najświeższe pierwsze, najstarsze na końcu.
  public static func oldestLast(_ lines: [WidgetLine], lastActive: (String) -> Double?) -> [WidgetLine] {
    sorted(lines, order: .newest, lastActive: lastActive, pinned: { _ in false }, demon: { _ in 0 })
  }
}

/// Twarz wiersza listy według prototypu B: `[kropka] [logo] [projekt · zadanie] [status] [pinezka] [wiek]` i dla
/// czekającej sesji druga linia z treścią pytania. Części wyłączone w ustawieniach są tu już nil.
public struct WidgetRowFace: Equatable, Sendable {
  public var engine: WidgetEngine
  /// Logo silnika (część „Logo”).
  public var logo: Bool
  /// Projekt (etykieta miejsca): nigdy nie ucinany.
  public var project: String?
  /// Zadanie (tytuł sesji albo nazwa karty wtyczki): ucina się wielokropkiem.
  public var task: String?
  /// Status (zdanie wiersza), `dim`; domyślnie wyłączony.
  public var status: String?
  /// Wiek („<1m”, „12m”, „2h”).
  public var age: String?
  /// Co wiek znaczy (`WidgetRowAge.help`).
  public var ageHelp: String?
  /// Linia pytania czekającej sesji (12.5 pt, `tx2`).
  public var ask: String?

  public init(engine: WidgetEngine, logo: Bool = true, project: String? = nil, task: String? = nil, status: String? = nil,
              age: String? = nil, ask: String? = nil) {
    self.engine = engine
    self.logo = logo
    self.project = project
    self.task = task
    self.status = status
    self.age = age
    self.ask = ask
  }

  /// Projekt i zadanie razem (separator „ · ” tylko przy obu).
  public var separator: Bool { project != nil && task != nil }

  /// Zadanie jest pierwszą częścią nazwy (bez projektu): półgrube jak projekt.
  public var taskLeads: Bool { project == nil }

  /// Twarz z wiersza demona i wiersza listy. `status` = zdanie wiersza; `ask` = treść pytania czekającej sesji.
  /// Własna nazwa sesji (2.14.1) zastępuje całą etykietę „projekt · zadanie”, niezależnie od pytania 6: stoi jako
  /// pierwsza część nazwy (półgruba) i ucina się wielokropkiem.
  public static func make(_ a: WidgetAgent, row r: WidgetListRow, status: String, now: Double?,
                          parts p: NotchLayout.Row) -> WidgetRowFace {
    let p = p.normalized
    let place = a.placeLabel.map(WidgetLineText.flatten).flatMap { $0.isEmpty ? nil : $0 }
    let title = WidgetLineText.flatten(a.name)
    let task: String? = title.isEmpty || title == place ? nil : title
    var project = p.project && !a.isRenamed ? place : nil
    var shownTask = p.task || a.isRenamed ? task : nil
    // Pusty wiersz (włączone części nie mają treści): to, co wiadomo, inaczej „Agent”.
    if a.isRenamed, !title.isEmpty {
      shownTask = title
    } else if project == nil && shownTask == nil {
      if p.project, let t = task { shownTask = t } else if p.task, let pl = place { project = pl }
      else { shownTask = place ?? task ?? "Agent" }
    }
    var f = WidgetRowFace(engine: .of(a), logo: p.logo, project: project, task: shownTask)
    let ask = askLine(r, status: status)
    if p.status {
      // Czekająca z linią pytania: treść pytania stoi pod spodem, status pusty; bez linii pytania pytanie w statusie.
      let s = r.state.waits && r.state != .failed ? (p.question && ask != nil ? nil : (ask ?? status)) : status
      f.status = s.flatMap { $0.isEmpty ? nil : $0 }
    }
    if p.age {
      f.age = WidgetRowAge.text(now: now, lastActive: a.lastActive)
      f.ageHelp = WidgetRowAge.help(now: now, lastActive: a.lastActive, waits: asksPerson(a, r.state))
    }
    if p.question { f.ask = ask }
    return f
  }

  /// Pytanie albo zgoda. Błąd, agent, który utknął, i rozmowa bez pierwszej wiadomości też stoją w „Needs you”, ale o nic
  /// nie pytają.
  static func asksPerson(_ a: WidgetAgent, _ state: WidgetRowState) -> Bool {
    state == .question || state == .permission || (state == .waiting && !["start", "stuck"].contains(a.detailKind))
  }

  /// Treść linii pytania: pytanie (część na karcie), zgoda (jej zdanie), czekanie (zdanie wiersza); błąd nie ma.
  public static func askLine(_ r: WidgetListRow, status: String) -> String? {
    let t: String
    switch r.state {
    case .question:
      if case let .question(q) = r.card { t = q.text } else { t = status }
    case .permission, .waiting:
      t = status
    default:
      return nil
    }
    let flat = WidgetLineText.flatten(t)
    return flat.isEmpty ? nil : flat
  }
}

/// Geometria wiersza z prototypu B (pt). Kolumny siatki: kropka 6 | logo 12 | tekst | akcje | wiek 28, odstęp 8.
public enum WidgetRowFaceLayout {
  public static let dot: CGFloat = 6
  public static let logo: CGFloat = 12
  /// Logo w pigułce „+”, w oknie Customize i w pozycjach menu silnika.
  public static let pillLogo: CGFloat = 11
  public static let gap: CGFloat = 8
  public static let age: CGFloat = 28
  /// Najwęższe zadanie i status (projekt nie ucina się nigdy; najpierw ustępuje status, potem zadanie).
  public static let taskMin: CGFloat = 30
  public static let statusMin: CGFloat = 46
  /// Rozmiary tekstu: nazwa 13 pt (projekt 600), linia pytania 12.5 pt, wiek mono 11.5 pt.
  public static let nameSize: CGFloat = 13
  public static let askSize: CGFloat = 12.5
  public static let ageSize: CGFloat = 11.5
  /// Wiersz czekającej sesji z linią pytania: górna część 30 pt, linia pytania 16 pt, dół 4 pt (razem 50 pt).
  public static let askHead: CGFloat = 30
  public static let askLine: CGFloat = 16
  public static let askBottom: CGFloat = 4
  public static var askRow: CGFloat { askHead + askLine + askBottom }
  /// Zanik dołu przewijanej listy pod sufitem.
  public static let fade: CGFloat = 34

  /// Kolumny siatki wiersza (nil = kolumna elastyczna: tekst i akcje). Tekst zawsze jest.
  public static func columns(_ p: NotchLayout.Row) -> [CGFloat?] {
    [dot] + (p.logo ? [logo] : []) + [nil, nil] + (p.age ? [age] : [])
  }

  /// Linia pytania zaczyna się w kolumnie tekstu: za kropką i logo.
  public static func askLead(withLogo: Bool) -> CGFloat { dot + gap + (withLogo ? logo + gap : 0) }
}
