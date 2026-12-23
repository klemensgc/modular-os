// Sesje przykładowe trybu dopasowania (WP-NOTCH-DOPASOWANIE §8.7, decyzja 6a): dziewięć sesji z prototypu B, które
// prawdziwe wcięcie pokazuje w miejscu sesji usługi, liczone tą samą drogą (`WidgetModel` → `WidgetViewState.make` →
// `WidgetLines.body` z `NotchLayout`: kolejność, „Others” tylko dla cichych, filtr silnika, części wiersza). Bez usługi,
// bez sieci, bez `start()`/`send()`; stały zegar. Nazwy neutralne (projekty i zadania z prototypu), nic o prawdziwych
// sesjach na tym Macu. Tu też geometria panelu obok wcięcia (`CustomizeNotchLayout.place`).
import CoreGraphics
import Foundation

public enum CustomizeNotchDemo {
  /// Sesja demo (wiek w minutach od ostatniego ruchu).
  public struct Session: Equatable, Sendable {
    public enum State: String, Equatable, Sendable { case working, waiting, done }

    public var id: String
    public var engine: WidgetEngine
    public var project: String
    public var task: String
    public var state: State
    public var status: String
    public var ask: String?
    public var ageMinutes: Double
    public var pinned: Bool
  }

  /// Wiek rozłożony tak, żeby każda odpowiedź „Quiet after” (1, 4, 12 godzin, nigdy) zmieniała listę.
  public static let sessions: [Session] = [
    Session(id: "a", engine: .codex, project: "billing-api", task: "Refund webhook", state: .working, status: "Testing",
            ask: nil, ageMinutes: 1, pinned: false),
    Session(id: "b", engine: .claude, project: "landing", task: "Hero copy", state: .working, status: "Thinking",
            ask: nil, ageMinutes: 3, pinned: false),
    Session(id: "c", engine: .codex, project: "mobile-app", task: "Offline sync", state: .waiting, status: "",
            ask: "SQLite or plain files for the local cache?", ageMinutes: 6, pinned: true),
    Session(id: "d", engine: .claude, project: "research", task: "Pricing survey", state: .done, status: "42 replies summarised",
            ask: nil, ageMinutes: 12, pinned: true),
    Session(id: "e", engine: .claude, project: "landing", task: "Footer links", state: .waiting, status: "",
            ask: "Three links fixed. Push to main?", ageMinutes: 18, pinned: false),
    Session(id: "f", engine: .codex, project: "billing-api", task: "Invoice PDF", state: .done, status: "Tax line added",
            ask: nil, ageMinutes: 150, pinned: false),
    Session(id: "g", engine: .claude, project: "research", task: "Competitor notes", state: .done, status: "Notes saved",
            ask: nil, ageMinutes: 370, pinned: false),
    Session(id: "h", engine: .codex, project: "mobile-app", task: "Icon set", state: .done, status: "Exported 24 icons",
            ask: nil, ageMinutes: 790, pinned: false),
    Session(id: "i", engine: .claude, project: "landing", task: "Old A/B test", state: .done, status: "Removed variant C",
            ask: nil, ageMinutes: 1_560, pinned: false),
  ]

  /// Stały zegar demo (ms).
  static let now: Double = 1_765_872_000_000

  static func agent(_ s: Session) -> WidgetAgent {
    let group: String
    switch s.state {
    case .working: group = "working"
    case .waiting: group = "needs"
    case .done: group = "done"
    }
    var a = WidgetAgent(id: s.id, name: s.task, group: group, detailKind: s.state == .waiting ? "asked" : "doing",
                        detailText: s.state == .waiting ? s.ask : s.status, lastActive: now - s.ageMinutes * 60_000,
                        inPlugin: false)
    a.project = WidgetProjectRef(id: "demo:" + s.project, label: s.project)
    a.provider = s.engine == .codex ? "codex" : "claude"
    if let q = s.ask {
      a.question = WidgetAgentQuestion(text: q, options: [WidgetQuestionOption(label: "Yes"), WidgetQuestionOption(label: "No")])
    }
    return a
  }

  /// Migawka jak z `GET /api/agents?monitor=1` (bez usługi).
  public static func snapshot() -> AgentsSnapshot {
    let agents = sessions.map(agent)
    var s = AgentsSnapshot(now: now, agents: agents)
    var pins: [String: WidgetPin] = [:]
    for x in sessions where x.pinned { pins[x.id] = WidgetPin(pinned: true, bell: false) }
    s.mine = WidgetMine(visible: sessions.map(\.id), others: [], pins: pins)
    s.mine?.unseenKnown = true
    s.glauka = false
    s.plannerAvailable = false
    s.alarmSound = false
    s.spawnAvailable = false
    return s
  }

  /// Lista sesji przykładowych liczona prawdziwą logiką wcięcia przy ustawieniach `layout` (szuflada „Others”
  /// rozwinięta albo nie).
  public static func body(_ layout: NotchLayout, drawerOpen: Bool = false) -> WidgetLinesBody {
    viewState(layout, drawerOpen: drawerOpen).body?.lines ?? WidgetLinesBody(mode: .lines)
  }

  /// Cały stan prawdziwego wcięcia w trybie dopasowania: rozwinięte, sesje przykładowe tą samą drogą co sesje usługi
  /// (`WidgetViewState.make` → `WidgetLines.body` z `NotchLayout`, pas z tych samych sesji), „+” w pasie wg pytania 4.
  /// Z `fit` (kontekst prawdziwego wcięcia) bierze wyłącznie miary ekranu i strony pasa: `sides`, `bandHeight`,
  /// `ceiling`, `listWidth`, `cellWidth` — nic o prawdziwych sesjach (skupienie, śledzone, notki, ukryte) nie przechodzi.
  public static func viewState(_ layout: NotchLayout, drawerOpen: Bool = false,
                               fit: WidgetR3Context = WidgetR3Context()) -> WidgetViewState {
    let m = WidgetModel(snapshot: snapshot())
    var i = WidgetInteraction()
    i.mode = .lines
    i.othersOpen = drawerOpen
    var r3 = WidgetR3Context()
    r3.layout = layout
    r3.sides = fit.sides
    r3.bandHeight = fit.bandHeight
    r3.ceiling = fit.ceiling
    r3.listWidth = fit.listWidth
    r3.cellWidth = fit.cellWidth
    r3.keyHints = false
    r3.inlineCards = false
    r3.glaukaCharacter = false
    return WidgetViewState.make(model: m, reason: .hover, flow: AlarmFlow(), link: .up, interaction: i, r3: r3)
      .withPlus(layout.plus != .off, visible: true)
  }

  /// Sesja cicha przy wybranym czasie (wiersz liczy się do „Others” przy podświetleniu pytania 3).
  public static func quiet(_ id: String, after: NotchLayout.QuietAfter = .standard) -> Bool {
    guard let s = sessions.first(where: { $0.id == id }) else { return false }
    return s.state == .done && !s.pinned && after.passed(now: now, lastActive: now - s.ageMinutes * 60_000)
  }

  /// Identyfikatory cichych sesji na liście i w szufladzie (pierścień i najechanie pytania 3).
  public static func quietIds(_ b: WidgetLinesBody, after: NotchLayout.QuietAfter = .standard) -> Set<String> {
    Set((b.lines + b.drawer).map(\.id).filter { quiet($0, after: after) })
  }
}

/// Geometria trybu dopasowania (pt): panel obok rozwiniętego wcięcia i podpis „Sample sessions” pod wierszami.
public enum CustomizeNotchLayout {
  /// Panel z pytaniami (dawna prawa część okna 820 − 400 pt).
  public static let panelWidth: CGFloat = 420
  /// Nagłówek panelu: tytuł i „×”.
  public static let header: CGFloat = 30
  /// Pytania ze stopką: pięć po 86 pt, drugi rząd pytania 3, pytanie 6 ze wskazówką o zmianie nazwy (86 + 16), stopka.
  public static let questions: CGFloat = 594 + secondRow
  /// Drugi rząd przycisków w pytaniu („Quiet after”): odstęp i przycisk.
  public static let secondRow: CGFloat = 4 + option
  /// Linia „N need you — Done to see them” nad stopką.
  public static let waitingLine: CGFloat = 22
  /// Odstęp panelu od skorupy wcięcia.
  public static let gap: CGFloat = 10
  /// Promień rogów panelu (jak dolne rogi rozwiniętego wcięcia).
  public static let radius: CGFloat = 14
  /// Podpis „Sample sessions” pod wierszami przykładowymi w prawdziwym wcięciu.
  public static let sampleCaption: CGFloat = 22
  /// Pytania: przyciski odpowiedzi, pigułka, stopka.
  public static let option: CGFloat = 25
  public static let menuRow: CGFloat = 28
  public static let footer: CGFloat = 28
  /// Sekcja „Visible in the notch”: tytuł, przyciski i (przy wyłączonym dodatku Other Macs) zdanie.
  public static func visibleSection(note: Bool) -> CGFloat { 7 + 17 + 7 + option + (note ? 22 : 0) + 9 }

  /// Rozmiar panelu: nagłówek, pytania ze stopką, sekcja „Visible in the notch” (0 = bez niej) i linia
  /// czekających (gdy prawdziwy agent czeka na człowieka).
  public static func panelSize(visible: CGFloat, waiting: Bool) -> CGSize {
    CGSize(width: panelWidth, height: header + questions + visible + (waiting ? waitingLine : 0))
  }

  /// Strona panelu względem wcięcia.
  public enum Side: String, Equatable, Sendable { case right, left, below }

  /// Ramka panelu w układzie ekranu AppKit (y w górę). Domyślnie po prawej skorupy, górna krawędź na górze skorupy;
  /// gdy po prawej brak miejsca w `visible` (obszar ekranu bez paska menu i Docka) — po lewej; gdy z boku nie mieści
  /// się nigdzie — pod skorupą (cały panel, bez nachodzenia na wiersze przykładowe); gdy i tam nie — po stronie
  /// z większym miejscem (najmniejsze nachodzenie). Zawsze w `visible`: góra nie wyżej niż jego góra (pod paskiem
  /// menu), dół nie niżej niż jego dół, szerokość i wysokość najwyżej jego rozmiar.
  public static func place(size: CGSize, shell: CGRect, visible: CGRect, gap: CGFloat = gap) -> (frame: CGRect, side: Side) {
    let w = min(size.width, visible.width)
    let h = min(size.height, visible.height)
    let top = min(shell.maxY, visible.maxY)
    let y = max(visible.minY, top - h)
    let right = shell.maxX + gap
    let left = shell.minX - gap - w
    let side: Side
    var x: CGFloat
    if right + w <= visible.maxX {
      (side, x) = (.right, right)
    } else if left >= visible.minX {
      (side, x) = (.left, left)
    } else if shell.minY - gap - h >= visible.minY, h == size.height {
      let bx = min(max(shell.midX - w / 2, visible.minX), visible.maxX - w)
      return (CGRect(x: bx, y: shell.minY - gap - h, width: w, height: h), .below)
    } else if visible.maxX - shell.maxX >= shell.minX - visible.minX {
      (side, x) = (.right, right)
    } else {
      (side, x) = (.left, left)
    }
    x = min(max(x, visible.minX), visible.maxX - w)
    return (CGRect(x: x, y: y, width: w, height: h), side)
  }
}
