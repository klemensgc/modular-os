// Pod-agenci rozmowy (WP-3.0-OBSERWACJA): agenci przebiegu workflowu (`workflows[].agents[]`) i agenci w tle, czyli
// narzędzia Agent (`agents[].subagents[]`). Liczby, czasy i nazwy są takie jak w Claude Code; brak danych = brak pola.
//
// Tu (czysta logika, testy bez AppKit):
//   · dekoder obu list (pobłażliwy: wpis bez `id` albo z nieznanym stanem pominięty, zły typ pola = brak pola);
//   · wiersz agenta w rozwiniętej karcie: podpis, co teraz robi, od jak dawna; cisza ≥ 5 minut zamiast czynności;
//   · układ wierszy pod rozmową (`WidgetWorkflowStack.fit`): agenci w tle, potem przebieg i jego agenci, „+N”;
//   · `WidgetLiveWork`: rozmowy z biegnącą pracą, które zajmują stronę śledzonych, gdy nikt śledzony jej nie zajmuje.
import CoreGraphics
import Foundation

public struct WidgetSubagent: Equatable, Sendable {
  public enum State: String, Equatable, Sendable { case running, done, failed }

  public var id: String
  /// Podpis z Claude Code (co ma zrobić); pusty, gdy brak.
  public var label: String
  /// Faza przebiegu; agent w tle jej nie ma.
  public var phase: String?
  /// Rodzaj agenta w tle („general-purpose”).
  public var type: String?
  public var state: State
  public var startedAt: Double?
  public var endedAt: Double?
  /// Ostatni ruch w zapisie agenta (ms demona).
  public var movedAt: Double?
  /// Co teraz robi: opis narzędzia, nazwa pliku albo narzędzia.
  public var action: String?
  public var tokens: Int?
  public var model: String?

  public init(id: String, label: String = "", phase: String? = nil, type: String? = nil, state: State = .running,
              startedAt: Double? = nil, endedAt: Double? = nil, movedAt: Double? = nil, action: String? = nil,
              tokens: Int? = nil, model: String? = nil) {
    self.id = id
    self.label = label
    self.phase = phase
    self.type = type
    self.state = state
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.movedAt = movedAt
    self.action = action
    self.tokens = tokens
    self.model = model
  }

  public var isRunning: Bool { state == .running }

  /// Podpis wiersza: podpis agenta, bez niego rodzaj.
  public var title: String {
    if !label.isEmpty { return label }
    return type ?? "Agent"
  }

  /// Czynność do wiersza: sama nazwa narzędzia tym samym zdaniem co w wierszu rozmowy („Bash” → „Running a command”).
  public var doing: String? {
    guard let action, action.allSatisfy(WidgetToolPhrase.isToolChar) else { return action }
    return WidgetToolPhrase.phrase(action) ?? action
  }

  /// Tyle bez ruchu to cisza (długie polecenie też jest ciszą, więc bez alarmu).
  public static let quietAfterMs: Double = 300_000

  /// Czas ciszy pracującego agenta; nil = rusza się albo nie wiadomo.
  public func quietMs(now: Double?) -> Double? {
    guard isRunning, let now, let at = movedAt, now - at >= WidgetSubagent.quietAfterMs else { return nil }
    return now - at
  }
}

/// Tokeny jak w Claude Code: „940 tokens”, „777k tokens”, „1.2M tokens”.
public enum WidgetTokenCount {
  public static func text(_ n: Int) -> String {
    if n < 1_000 { return "\(max(0, n)) tokens" }
    let k = Int((Double(n) / 1_000).rounded())
    if k < 1_000 { return "\(k)k tokens" }
    let tenths = Int((Double(n) / 100_000).rounded())
    return (tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)") + "M tokens"
  }
}

/// Wiersz jednego agenta pod rozmową.
public struct WidgetAgentRow: Equatable, Sendable {
  public enum Tone: Equatable, Sendable { case action, quiet, failed }

  public var id: String
  public var label: String
  /// Czynność, „quiet 7m” albo „failed”; nil = nie wiadomo, co robi.
  public var note: String?
  public var tone: Tone
  /// Od jak dawna pracuje.
  public var clock: String?

  public init(id: String, label: String, note: String? = nil, tone: Tone = .action, clock: String? = nil) {
    self.id = id
    self.label = label
    self.note = note
    self.tone = tone
    self.clock = clock
  }

  /// Wiersze agentów: pracujący i nieudani w kolejności demona; skończeni znikają.
  public static func rows(_ agents: [WidgetSubagent], now: Double?) -> [WidgetAgentRow] {
    agents.compactMap { a in
      switch a.state {
      case .done: return nil
      case .failed: return WidgetAgentRow(id: a.id, label: a.title, note: "failed", tone: .failed)
      case .running:
        let quiet = a.quietMs(now: now)
        let clock = a.startedAt.flatMap { s in now.map { WidgetShortClock.text(ms: $0 - s) } }
        return WidgetAgentRow(id: a.id, label: a.title, note: quiet.map { "quiet " + WidgetShortClock.text(ms: $0) } ?? a.doing,
                              tone: quiet == nil ? .action : .quiet, clock: clock)
      }
    }
  }

  /// Przy braku miejsca pierwsi zostają ci, na których warto spojrzeć (cisza, porażka).
  var priority: Int { tone == .action ? 1 : 0 }
}

/// Wiersz pod rozmową w rozwiniętej karcie (17 pt).
public enum WidgetStackRow: Equatable, Sendable {
  /// Agent w tle, spoza workflowu.
  case agent(WidgetAgentRow)
  /// Przebieg: „build · 0/3 agents · 4m · 777k tokens”.
  case run(WidgetWorkflowMini)
  /// Agent przebiegu z wiersza nad nim.
  case step(WidgetAgentRow)
  case more(Int)
  case blank
}

public extension WidgetWorkflowStack {
  /// Najwięcej wierszy agentów pod jedną rozmową (bez „+N”).
  static let agentMax = 4

  /// Wiersze na starcie: do `listMax` przebiegów, do `agentMax` agentów i „+N”, gdy coś się nie zmieściło.
  static func rowCount(_ m: [WidgetWorkflowMini], crew: [WidgetAgentRow]) -> Int {
    layout(m, crew: crew, runs: listMax, agents: agentMax).rows.count
  }

  /// Treść dokładnie `rows` wierszy: najpierw ubywa agentów, potem przebiegów; wolne miejsce to puste wiersze, żeby
  /// karta nie skakała, gdy w trakcie najechania zmienia się liczba agentów.
  static func fit(_ m: [WidgetWorkflowMini], crew: [WidgetAgentRow] = [], rows n: Int) -> WidgetWorkflowFit {
    let total = m.count + crew.count + m.reduce(0) { $0 + $1.agents.count }
    guard n > 0 else { return WidgetWorkflowFit(shown: [], more: total, blanks: 0) }
    // Same przebiegi: wszystkie, które mieszczą się w wierszach; z agentami najwyżej `listMax`.
    var runs = total == m.count ? Swift.min(m.count, n) : Swift.min(m.count, listMax)
    var agents = agentMax
    var out = layout(m, crew: crew, runs: runs, agents: agents)
    while out.rows.count > n {
      // W jednym wierszu zostaje treść (przebieg albo agent), nie samo „+N”.
      if n == 1, runs + agents <= 1 { break }
      if agents > 0 { agents -= 1 } else { runs -= 1 }
      out = layout(m, crew: crew, runs: runs, agents: agents)
    }
    out.rows = Array(out.rows.prefix(n))
    out.blanks = n - out.rows.count
    out.rows += Array(repeating: .blank, count: out.blanks)
    return out
  }

  private static func layout(_ m: [WidgetWorkflowMini], crew: [WidgetAgentRow], runs: Int, agents: Int) -> WidgetWorkflowFit {
    let v = visible(m, max: runs)
    let pool = crew + v.shown.flatMap(\.agents)
    let order = pool.indices.sorted { pool[$0].priority != pool[$1].priority ? pool[$0].priority < pool[$1].priority : $0 < $1 }
    let keep = Set(order.prefix(agents))
    var rows: [WidgetStackRow] = []
    for (i, a) in crew.enumerated() where keep.contains(i) { rows.append(.agent(a)) }
    var at = crew.count
    for r in v.shown {
      rows.append(.run(r))
      for a in r.agents {
        if keep.contains(at) { rows.append(.step(a)) }
        at += 1
      }
    }
    let total = m.count + crew.count + m.reduce(0) { $0 + $1.agents.count }
    let more = total - rows.count
    // „+N” samych agentów stoi pod ostatnim pokazanym, nie pod skończonym przebiegiem niżej.
    if more > 0 {
      let after = v.more == 0 ? rows.lastIndex { if case .step = $0 { return true }; return false } : nil
      rows.insert(.more(more), at: after.map { $0 + 1 } ?? rows.count)
    }
    return WidgetWorkflowFit(shown: v.shown, more: more, blanks: 0, rows: rows)
  }
}

public extension WidgetAgent {
  /// Pracujący agenci w tle.
  var runningSubagents: [WidgetSubagent] { subagents.filter(\.isRunning) }
}

/// Rozmowy z biegnącym workflowem albo agentami w tle, których nikt nie śledzi: zajmują stronę śledzonych, gdy nic
/// śledzonego jej nie zajmuje. Dotyczy tylko pasa; baner, dźwięk i linia samoczynna dalej tylko dla śledzonych.
public enum WidgetLiveWork {
  /// Pozycja pasa dla rozmowy; nil = nic w niej nie biegnie (albo wszystko zdjęto z pasa).
  public static func item(_ a: WidgetAgent?, hidden: WidgetHiddenWorkflows = WidgetHiddenWorkflows()) -> WidgetFollowItem? {
    guard let a else { return nil }
    let run = a.workflowRuns.first { w in w.isRunning && !(w.id.map(hidden.runs.contains) ?? false) }
    guard run != nil || a.runningSubagents.contains(where: { !hidden.runs.contains($0.id) }) else { return nil }
    let state: WidgetTabState = a.group == "needs" ? (WidgetModel.isFailure(a) ? .stuck : .needs) : .working
    return WidgetFollowItem(key: "live:\(a.id)", kind: .agent, id: a.id, name: a.name, state: state, urgentId: a.id,
                            agents: [a.id], progress: run.map {
                              WidgetFollowProgress(kind: .workflow, id: $0.id, label: WidgetWorkflowStack.label($0),
                                                   fraction: $0.fraction)
                            })
  }

  /// Wszystkie takie rozmowy w kolejności startu pracy (stała: ruch agentów niczego nie przestawia).
  public static func items(_ m: WidgetModel, layout: NotchLayout = .default, hiddenAgents: Set<String> = [],
                           hidden: WidgetHiddenWorkflows = WidgetHiddenWorkflows()) -> [WidgetFollowItem] {
    guard let mn = m.mine else { return [] }
    var seen = Set<String>()
    let ids = (mn.visible + mn.others).filter { seen.insert($0).inserted && !hiddenAgents.contains($0) }
    func start(_ a: WidgetAgent) -> Double {
      (a.workflowRuns.filter(\.isRunning).compactMap(\.startedAt) + a.runningSubagents.compactMap(\.startedAt)).min() ?? .infinity
    }
    return ids.enumerated().compactMap { i, id -> (item: WidgetFollowItem, at: Double, i: Int)? in
      guard let a = m.rows[id], layout.shows(a), let it = item(a, hidden: hidden) else { return nil }
      return (it, start(a), i)
    }
    .sorted { $0.at != $1.at ? $0.at < $1.at : $0.i < $1.i }
    .map(\.item)
  }

  /// Pracujący agenci w tle pozycji (agent albo członkowie grupy), bez zdjętych z pasa.
  static func crew(_ it: WidgetFollowItem, model m: WidgetModel,
                   hidden: WidgetHiddenWorkflows = WidgetHiddenWorkflows()) -> [WidgetSubagent] {
    let ids = it.kind == .agent ? [it.id] : it.agents
    return ids.flatMap { m.rows[$0]?.runningSubagents ?? [] }.filter { !hidden.runs.contains($0.id) }
  }
}

extension AgentsSnapshot {
  static func decodeSubagents(_ r: JSONFields, _ key: String) -> [WidgetSubagent] {
    lenientObjects(r, key).compactMap { o in
      func text(_ k: String) -> String? {
        // Jedna linia; bez reguł nazw wiersza, bo nazwa pliku („__init__.py”) ma zostać cała.
        ((try? o.optString(k)) ?? nil).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
          .flatMap { $0.isEmpty ? nil : $0 }
      }
      func ms(_ k: String) -> Double? { ((try? o.optDouble(k)) ?? nil).flatMap { $0 > 0 ? $0 : nil } }
      guard let id = text("id"), let state = text("state").flatMap(WidgetSubagent.State.init(rawValue:)) else { return nil }
      return WidgetSubagent(id: id, label: text("label") ?? "", phase: text("phase"), type: text("type"), state: state,
                            startedAt: ms("startedAt"), endedAt: ms("endedAt"), movedAt: ms("movedAt"), action: text("action"),
                            tokens: decodeTokens(o), model: text("model"))
    }
  }

  static func decodeTokens(_ r: JSONFields) -> Int? { ((try? r.optInt("tokens")) ?? nil).flatMap { $0 > 0 ? $0 : nil } }
}
