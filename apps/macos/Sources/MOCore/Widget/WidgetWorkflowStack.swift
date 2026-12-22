// Kilka workflowów w jednym terminalu. Demon niesie wszystkie przebiegi wiersza (`agents[].workflows[]`: id, name,
// state, phases, total/done, startedAt/updatedAt, outcome/endedAt), a księga końców (`workflowEnds`) ma ten sam `id`.
// W pasie są to ODCINKI (nie mikro-wiersze): jedna
// kreska 3 pt na workflow, w jednym rzędzie, bez liczb.
//
// Tu (czysta logika, testy bez AppKit):
//   · `minis` — przebiegi jednego agenta w kolejności STARTU (najwcześniej uruchomiony pierwszy, nic nie skacze);
//   · `visible` — które przebiegi się mieszczą: biegnące i nieobejrzane końce przed obejrzanymi końcami, wynik
//     znowu w kolejności startu, reszta jako „+N” (pas: 6, lista: 3);
//   · `segments` / `WidgetSegmentLayout` — odcinki pasa (postęp, stan) i ich wymiary;
//   · `fit` — treść stosu listy w zadanej liczbie wierszy (zamrożenie trzyma liczbę wierszy);
//   · podpis pod skrzydłem i zdanie linii samoczynnej końca jednego z kilku.
// Jeden przebieg (albo stary demon) = wszystko jak przy jednym przebiegu: te funkcje zwracają wtedy „brak stosu”.
import CoreGraphics
import Foundation

/// Jeden przebieg w stosie (pas, podpis, lista).
public struct WidgetWorkflowMini: Equatable, Sendable {
  public enum Status: String, Equatable, Sendable { case running, completed, failed }

  public var id: String
  public var name: String
  public var status: Status
  /// Koniec obejrzany (księga demona); biegnący zawsze false.
  public var seen: Bool
  /// „1/3”: skończeni z uruchomionych agentów, jak w Claude Code; nil = bez liczby.
  public var label: String?
  /// Udział pod-agentów (biegnący) 0…1. Mini-pasek listy rysuje `segment` (ta sama miara co odcinek w pasie).
  public var fraction: Double
  /// Wypełnienie odcinka w pasie 0…1: fazy (bieżąca / wszystkie — biegnąca ostatnia faza = pełny), bez faz
  /// pod-agenci, bez miary 0 (pusty tor); koniec 1.
  public var segment: Double
  /// Ostatni ruch (biegnący) albo koniec (zakończony), ms demona.
  public var at: Double
  public var startedAt: Double?
  /// Czas przy mini-wierszu listy („12m”); liczy budowa linii z zegarem demona.
  public var clock: String?
  /// Słowo przy liczbie; „phases” tylko dla końca, którego księga nie zna agentów.
  public var unit = "agents"
  /// Suma tokenów przebiegu; nil = nie wiadomo.
  public var tokens: Int?
  /// Agenci przebiegu pod jego wierszem (tylko biegnący przebieg w liście).
  public var agents: [WidgetAgentRow] = []

  /// Wiersz listy za nazwą: „0/3 agents · 4m · 777k tokens” (tylko to, co wiadomo).
  public var facts: [String] {
    [label.map { "\($0) \(unit)" }, clock, tokens.map(WidgetTokenCount.text)].compactMap { $0 }
  }

  public init(id: String, name: String = "", status: Status = .running, seen: Bool = false, label: String? = nil,
              fraction: Double = 0, segment: Double? = nil, at: Double = 0, startedAt: Double? = nil) {
    self.id = id
    self.name = name
    self.status = status
    self.seen = seen
    self.label = label
    self.fraction = fraction
    self.segment = segment ?? (status == .running ? fraction : 1)
    self.at = at
    self.startedAt = startedAt
  }

  public var isRunning: Bool { status == .running }
  public var failed: Bool { status == .failed }
  public var hue: WidgetHue { status == .running ? .cu : (failed ? .red : .green) }
  /// Pierwszeństwo przy braku miejsca: biegnący i nieobejrzany koniec 0, obejrzany koniec 1.
  public var priority: Int { !isRunning && seen ? 1 : 0 }

  /// Krótka nazwa (≤ 18 znaków, cięta na granicy słowa); pusta = „Workflow”.
  public var shortName: String {
    let n = WidgetLineText.flatten(name)
    return n.isEmpty ? "Workflow" : WidgetLineText.name(n, max: WidgetWorkflowStack.nameMax)
  }

  /// Pozycja podpisu pod skrzydłem: biegnący „build 3/3” (bez liczby: sama nazwa), nieobejrzany koniec „review ✓”,
  /// błąd „review ✕”.
  public var caption: String {
    if isRunning { return shortName + (label.map { " \($0)" } ?? "") }
    return shortName + (failed ? " ✕" : " ✓")
  }
}

/// Wiersze stosu do narysowania: przebiegi, agenci i „+N” (ukryte).
public struct WidgetWorkflowFit: Equatable, Sendable {
  public var shown: [WidgetWorkflowMini]
  public var more: Int
  /// Puste wiersze (zamrożony stos, w którym ubyło przebiegów).
  public var blanks: Int
  /// Wszystkie wiersze w kolejności rysowania (razem z „+N” i pustymi).
  public var rows: [WidgetStackRow] = []
}

/// Jeden odcinek pasa: kreska 3 pt wypełniona postępem swojego workflowu.
public struct WidgetWorkflowSegment: Equatable, Sendable {
  public enum State: String, Equatable, Sendable {
    /// Biegnie: miedź, wypełnienie = postęp.
    case running
    /// Skończony, nieobejrzany: cały zielony.
    case done
    /// Błąd, nieobejrzany: cały czerwony.
    case failed
    /// Koniec obejrzany: cały, przygaszony (zostaje na swoim miejscu, ustępuje pierwszy przy braku miejsca).
    case seen
    // Odcinki faz JEDNEGO biegnącego workflowu (`WidgetWorkflowPhases`): jeden odcinek na fazę.
    /// Faza domknięta: cała, zielona.
    case phaseDone
    /// Faza bieżąca („tu teraz”): miedź, wypełnienie = udział domkniętych pod-agentów fazy, oddycha.
    case phaseNow
    /// Faza przyszła: sam przygaszony tor.
    case phaseNext
  }

  public var id: String
  public var fraction: Double
  public var state: State

  public init(id: String, fraction: Double, state: State) {
    self.id = id
    self.fraction = min(1, max(0, fraction))
    self.state = state
  }

  public init(_ m: WidgetWorkflowMini) {
    let st: State = m.isRunning ? .running : (m.seen ? .seen : (m.failed ? .failed : .done))
    self.init(id: m.id, fraction: m.isRunning ? m.segment : 1, state: st)
  }
}

/// Wymiary odcinków: wysokość 3 pt, zaokrąglone; 2–4 odcinki po 16 pt
/// z odstępem 4 pt, 5–6 po 11 pt z odstępem 3 pt; „+N” mono 12 pt za odcinkami.
public enum WidgetSegmentLayout {
  public static let height: CGFloat = 3
  /// Najwięcej odcinków w rzędzie; reszta jako „+N”.
  public static let max = 6

  public static func width(count n: Int) -> CGFloat { n <= 4 ? 16 : 11 }
  public static func gap(count n: Int) -> CGFloat { n <= 4 ? 4 : 3 }

  /// Szerokość samych odcinków.
  public static func strip(count n: Int) -> CGFloat {
    guard n > 0 else { return 0 }
    return CGFloat(n) * width(count: n) + CGFloat(n - 1) * gap(count: n)
  }
}

/// Biegnący workflow z fazami jako pasek podzielony na odcinki: jeden odcinek na fazę, te same wymiary co odcinki
/// kilku workflowów (`WidgetSegmentLayout`), liczba mono obok bez zmian. Bez faz, z jedną fazą albo z więcej niż
/// `WidgetSegmentLayout.max` fazami zostaje linia.
public enum WidgetWorkflowPhases {
  public static func segments(_ w: WidgetWorkflow) -> [WidgetWorkflowSegment]? {
    guard w.isRunning, (2...WidgetSegmentLayout.max).contains(w.phases.count) else { return nil }
    // Bieżące są wszystkie fazy z pracującym agentem (fazy bywają równoległe); gdy nie pracuje żadna, jedna:
    // ostatnia domknięta, a przed pierwszą domkniętą pierwsza.
    let parallel = w.phases.contains { $0.running > 0 }
    let cur = Swift.max(0, (w.currentPhase ?? 1) - 1)
    let base = w.id ?? "wf"
    return w.phases.enumerated().map { i, p in
      let id = "\(base)#\(i)"
      if parallel {
        if p.running > 0 {
          return WidgetWorkflowSegment(id: id, fraction: p.total > 0 ? Double(p.done) / Double(p.total) : 0, state: .phaseNow)
        }
        let closed = p.total > 0 && (i < cur || p.done >= p.total)
        return WidgetWorkflowSegment(id: id, fraction: closed ? 1 : 0, state: closed ? .phaseDone : .phaseNext)
      }
      if i < cur { return WidgetWorkflowSegment(id: id, fraction: 1, state: .phaseDone) }
      if i > cur { return WidgetWorkflowSegment(id: id, fraction: 0, state: .phaseNext) }
      let f = p.total > 0 ? Double(p.done) / Double(p.total) : 0
      return WidgetWorkflowSegment(id: id, fraction: f, state: .phaseNow)
    }
  }
}

/// Znak workflowu w pasie, który człowiek zdjął (dwuklik albo „Dismiss”). Biegnący przebieg znika z pasa lokalnie do
/// swojego końca (nic nie idzie do usługi ani do agenta); koniec dostaje zwykłe potwierdzenie obejrzenia i znika.
public enum WidgetWorkflowSign: Equatable, Sendable {
  /// Koniec workflowu (znak „✓ 2/2” / „✕ 1/3”).
  case end(String)
  /// Wiersz strony śledzonych z biegnącymi przebiegami (`runs`) i nieobejrzanymi końcami w odcinkach (`ends`).
  case running(rowId: String, runs: [String], ends: [String])
}

/// Słowo zdjęcia znaku workflowu z pasa (menu prawego kliku).
public enum WidgetWorkflowCopy {
  public static let dismiss = "Dismiss"
}

/// Znaki zdjęte z pasa (stan aplikacji, nie usługi).
public struct WidgetHiddenWorkflows: Equatable, Sendable {
  public var runs: Set<String>
  public var ends: Set<String>

  public init(runs: Set<String> = [], ends: Set<String> = []) {
    self.runs = runs
    self.ends = ends
  }

  public var isEmpty: Bool { runs.isEmpty && ends.isEmpty }

  public mutating func hide(_ s: WidgetWorkflowSign) {
    switch s {
    case let .end(id): ends.insert(id)
    case let .running(_, r, e):
      runs.formUnion(r)
      ends.formUnion(e)
    }
  }

  /// Zostawia to, co jeszcze trwa: przebieg, który przestał biec, wraca do pasa jako znak końca; wpis, który zniknął
  /// z księgi, nie jest już potrzebny. Bez księgi (stary demon) końce zostają.
  public mutating func prune(_ m: WidgetModel) {
    var running = Set<String>()
    for a in m.rows.values {
      for w in a.workflowRuns + (a.workflow.map { [$0] } ?? []) where w.isRunning { if let id = w.id { running.insert(id) } }
      running.formUnion(a.runningSubagents.map(\.id))
    }
    runs.formIntersection(running)
    if let e = m.workflowEnds { ends.formIntersection(Set(e.map(\.id))) }
  }

  public func visible(_ e: [WidgetWorkflowEnd]) -> [WidgetWorkflowEnd] {
    ends.isEmpty ? e : e.filter { !ends.contains($0.id) }
  }

  public func visible(_ m: [WidgetWorkflowMini]) -> [WidgetWorkflowMini] {
    guard !isEmpty else { return m }
    return m.filter { $0.isRunning ? !runs.contains($0.id) : !ends.contains($0.id) }
  }
}

public enum WidgetWorkflowStack {
  public static let nameMax = 18
  /// Wiersz mini w liście (pt).
  public static let listRow: CGFloat = 18
  /// Najwięcej przebiegów w stosie listy (bez „+N”).
  public static let listMax = 3

  // MARK: przebiegi agenta

  /// Liczba przy przebiegu: skończeni z uruchomionych agentów („0/3”), tak samo jak w Claude Code. Fazy pokazują
  /// tylko odcinki paska: przy fazach równoległych „bieżąca faza” nie ma sensu.
  static func label(_ w: WidgetWorkflow) -> String? { w.total > 0 ? "\(w.done)/\(w.total)" : nil }

  /// Wypełnienie odcinka biegnącego: faza bieżąca / wszystkie (ostatnia faza = pełny), bez faz pod-agenci, bez miary 0.
  static func segment(_ w: WidgetWorkflow) -> Double {
    if let c = w.currentPhase, !w.phases.isEmpty { return min(1, Double(c) / Double(w.phases.count)) }
    return w.total > 0 ? w.agentFraction : 0
  }

  /// Przebiegi wiersza w kolejności startu. Zakończony przebieg bez wpisu w księdze (krótki, < 60 s) liczy się jak
  /// obejrzany; nieobejrzany wpis księgi, którego przebieg zniknął już z `workflows[]`, dochodzi z księgi. Koniec,
  /// po którym ruszył nowy, wciąż biegnący przebieg, ustępuje mu od razu.
  public static func minis(_ a: WidgetAgent, ends: [WidgetWorkflowEnd]?, now: Double? = nil) -> [WidgetWorkflowMini] {
    let ledger = (ends ?? []).filter { $0.rowId == a.id }
    var out: [WidgetWorkflowMini] = []
    var ids = Set<String>()
    for w in a.workflowRuns {
      let id = w.id ?? "wf#\(out.count)"
      guard !ids.contains(id) else { continue }
      ids.insert(id)
      if w.isRunning {
        var m = WidgetWorkflowMini(id: id, name: w.name, status: .running, label: label(w), fraction: w.fraction,
                                   segment: segment(w), at: w.updatedAt ?? w.startedAt ?? 0, startedAt: w.startedAt)
        m.tokens = w.tokens
        m.agents = WidgetAgentRow.rows(w.agents, now: now)
        out.append(m)
      } else {
        let e = ledger.first { $0.id == id }
        var m = WidgetWorkflowMini(id: id, name: w.name.isEmpty ? (e?.name ?? "") : w.name,
                                   status: w.failed ? .failed : .completed, seen: e.map(\.seen) ?? true,
                                   label: e?.bandLabel ?? label(w), fraction: 1,
                                   at: w.endedAt ?? e?.endedAt ?? w.updatedAt ?? 0, startedAt: w.startedAt ?? e.flatMap { $0.startedAt > 0 ? $0.startedAt : nil })
        m.tokens = w.tokens
        if let e, e.bandLabel != nil { m.unit = e.bandUnit }
        out.append(m)
      }
    }
    for e in ledger where !e.seen && !ids.contains(e.id) {
      var m = WidgetWorkflowMini(id: e.id, name: e.name, status: e.failed ? .failed : .completed, seen: false,
                                 label: e.bandLabel, fraction: 1, at: e.endedAt, startedAt: e.startedAt > 0 ? e.startedAt : nil)
      m.unit = e.bandUnit
      out.append(m)
    }
    return byStart(out.filter { $0.isRunning || !WidgetWorkflowEnds.superseded(at: $0.at, id: $0.id, row: a) })
  }

  /// Kolejność startu: najwcześniej uruchomiony pierwszy. Przebieg bez `startedAt` (stary
  /// demon) staje za tymi z czasem; remis = kolejność demona (stabilnie). Nic nie zamienia się miejscami, gdy przebiegi
  /// pracują naraz, a skończony zostaje na swoim miejscu.
  public static func byStart(_ m: [WidgetWorkflowMini]) -> [WidgetWorkflowMini] {
    m.enumerated().sorted { l, r in
      let a = l.element.startedAt ?? .infinity, b = r.element.startedAt ?? .infinity
      if a != b { return a < b }
      return l.offset < r.offset
    }.map(\.element)
  }

  /// Które przebiegi się mieszczą w `max` miejscach: gdy wszystkie się mieszczą — wszystkie; inaczej
  /// pierwszeństwo mają biegnące i nieobejrzane końce (wśród nich najwcześniej uruchomione), obejrzane końce
  /// ustępują pierwsze (najstarsze start pierwsze się mieszczą). Wynik w kolejności startu, reszta = „+N”.
  public static func visible(_ m: [WidgetWorkflowMini], max: Int) -> (shown: [WidgetWorkflowMini], more: Int) {
    guard max > 0 else { return ([], m.count) }
    guard m.count > max else { return (m, 0) }
    let order = m.enumerated().sorted { l, r in
      l.element.priority != r.element.priority ? l.element.priority < r.element.priority : l.offset < r.offset
    }
    let keep = Set(order.prefix(max).map(\.offset))
    return (m.enumerated().filter { keep.contains($0.offset) }.map(\.element), m.count - max)
  }

  /// Stos dla wiersza: przebiegi, gdy jest ich co najmniej dwa; inaczej nil.
  /// `hidden`: przebiegi i końce zdjęte z pasa nie liczą się do stosu.
  public static func stack(_ a: WidgetAgent?, ends: [WidgetWorkflowEnd]?,
                           hidden: WidgetHiddenWorkflows = WidgetHiddenWorkflows()) -> [WidgetWorkflowMini]? {
    guard let a else { return nil }
    let m = hidden.visible(minis(a, ends: ends))
    return m.count >= 2 ? m : nil
  }

  /// Wiersze pod rozmową w rozwiniętej karcie: przebiegi z agentami i agenci w tle. Zawsze, gdy coś biegnie; samych
  /// końców dwa i więcej tylko u śledzonej, jak dotąd. Jeden przebieg bez nazwy i bez agentów (stary demon) = nic.
  public static func listed(_ a: WidgetAgent, ends: [WidgetWorkflowEnd]?, followed: Bool,
                            now: Double?) -> (minis: [WidgetWorkflowMini], crew: [WidgetAgentRow]) {
    let crew = WidgetAgentRow.rows(a.subagents, now: now)
    var m = minis(a, ends: ends, now: now).map { x in var y = x; y.clock = clock(x, now: now); return y }
    let running = m.contains(where: \.isRunning)
    if !running, !(followed && m.count >= 2) { m = [] }
    if m.count == 1, m[0].name.isEmpty, m[0].agents.isEmpty { m = [] }
    return (m, crew)
  }

  /// Biegnący przebieg pozycji śledzonej z postępem workflowu (agent albo członkowie grupy; ten sam `id` co postęp).
  public static func run(_ it: WidgetFollowItem, model m: WidgetModel) -> WidgetWorkflow? {
    guard let p = it.progress, p.kind == .workflow else { return nil }
    let ids = it.kind == .agent ? [it.id] : ((it.urgentId.map { [$0] } ?? []) + it.agents)
    for id in ids {
      guard let a = m.rows[id] else { continue }
      if let w = (a.workflowRuns + (a.workflow.map { [$0] } ?? [])).first(where: { $0.isRunning && (p.id == nil || $0.id == p.id) }) {
        return w
      }
    }
    return nil
  }

  /// Wiersz śledzonych z jego znakiem workflowu: odcinki faz jednego biegnącego przebiegu, identyfikatory do zdjęcia
  /// znaku; przebieg zdjęty z pasa = sama kropka pozycji (jak bezczynna, bez linii i liczby). Agenci w tle bez
  /// workflowu = linia bez miary (Claude Code też nie podaje przy nich liczby). `live` = pozycja nieśledzona.
  public static func decorate(_ l: WidgetFollowLine, item it: WidgetFollowItem, stack: [WidgetWorkflowMini]?,
                              model m: WidgetModel, hidden: WidgetHiddenWorkflows, live: Bool = false) -> WidgetFollowLine {
    var out = l
    out.live = live
    let crew = WidgetLiveWork.crew(it, model: m, hidden: hidden).map(\.id)
    if l.segments != nil, let st = stack {
      out.runIds = st.filter(\.isRunning).map(\.id) + crew
      out.endIds = st.filter { !$0.isRunning && !$0.seen }.map(\.id)
      return out
    }
    guard l.line, let w = run(it, model: m), let id = w.id else {
      if !crew.isEmpty, live || !l.line {
        out.line = true
        out.dimmed = false
        out.runIds = crew
      }
      return out
    }
    // Liczba z przebiegu, nie z postępu pozycji: starszy demon podaje tam fazy.
    out.label = label(w)
    out.fraction = w.fraction
    if hidden.runs.contains(id) {
      out.line = false
      out.label = nil
      out.fraction = nil
      return out
    }
    out.runIds = [id] + crew
    out.phases = WidgetWorkflowPhases.segments(w)
    return out
  }

  /// Przebieg z najświeższym ruchem (biegnący, `updatedAt`) — mini-pasek linii listy z „×N”.
  public static func freshest(_ m: [WidgetWorkflowMini]) -> WidgetWorkflowMini? {
    m.filter(\.isRunning).enumerated().max { l, r in
      l.element.at != r.element.at ? l.element.at < r.element.at : l.offset > r.offset
    }?.element
  }

  // MARK: pas

  /// Odcinki pasa dla przebiegów jednego terminala (≥ 2): najwyżej `WidgetSegmentLayout.max` według `visible`,
  /// w kolejności startu, i „+N” (0 = brak).
  public static func segments(_ m: [WidgetWorkflowMini]) -> (segments: [WidgetWorkflowSegment], more: Int) {
    let v = visible(m, max: WidgetSegmentLayout.max)
    return (v.shown.map(WidgetWorkflowSegment.init), v.more)
  }

  /// Wiersze strony śledzonych: jeden rząd na terminal. Gdy któryś z pokazanych ma odcinki, rzędów jest
  /// najwyżej `WidgetFollowLayout.maxRowsSegments` (2), reszta śledzonych odchodzi do kropek na zewnętrznym końcu.
  /// `lines[i]` = wiersz pozycji jak przy jednym przebiegu; `stacks[i]` = przebiegi (nil = bez odcinków).
  public static func bandRows(_ lines: [WidgetFollowLine], stacks: [[WidgetWorkflowMini]?]) -> [WidgetFollowLine] {
    let anySeg = stacks.contains { $0 != nil }
    let n = anySeg ? Swift.min(lines.count, WidgetFollowLayout.maxRowsSegments) : lines.count
    return lines.prefix(n).enumerated().map { i, l in
      guard i < stacks.count, let m = stacks[i] else { return l }
      var out = l
      let s = segments(m)
      out.segments = s.segments
      out.more = s.more > 0 ? s.more : nil
      out.line = false
      out.label = nil
      out.fraction = nil
      out.dimmed = false
      return out
    }
  }

  /// Ile śledzonych pozycji mieści strona (3 bez odcinków, 2 z odcinkami).
  public static func rowsFor(_ stacks: [[WidgetWorkflowMini]?]) -> Int {
    stacks.contains { $0 != nil } ? WidgetFollowLayout.maxRowsSegments : WidgetFollowLayout.maxRows
  }

  // MARK: teksty

  /// Podpis pod skrzydłem: nazwa terminala, biegnące („build 3/3”), potem nieobejrzane końce („review ✓”,
  /// „lint ✕”); obejrzane końce pomijane. Za długi = ucięty po pełnej pozycji i zakończony „+N” (N = pominięte
  /// pozycje); `max` = znaki dostępnej szerokości.
  public static func caption(agent name: String, minis m: [WidgetWorkflowMini], max: Int = WidgetWingLabel.max) -> String {
    let items = m.filter(\.isRunning).map(\.caption) + m.filter { !$0.isRunning && !$0.seen }.map(\.caption)
    let sep = " · "
    func text(_ k: Int) -> String {
      let rest = items.count - k
      return ([name] + items.prefix(k) + (rest > 0 ? ["+\(rest)"] : [])).joined(separator: sep)
    }
    var k = items.count
    while k > 0, text(k).count > max { k -= 1 }
    let s = text(k)
    return s.count > max ? WidgetLineText.clip(s, max: max) : s
  }

  /// Zdanie linii samoczynnej, gdy kończy się jeden z kilku przebiegów agenta: „review finished 6/6 agents” / „build
  /// failed 2/3 agents”; nil = agent nie ma innego biegnącego przebiegu.
  public static func endSentence(_ e: WidgetWorkflowEnd, row: WidgetAgent?) -> String? {
    guard let row, row.workflowRuns.contains(where: { $0.isRunning && $0.id != e.id }) else { return nil }
    let n = WidgetWorkflowMini(id: e.id, name: e.name).shortName
    return n + (e.failed ? " failed" : " finished") + (e.countText.map { " \($0)" } ?? "")
  }

  /// Czas przy mini-wierszu listy: biegnący — od startu, zakończony — trwanie.
  public static func clock(_ x: WidgetWorkflowMini, now: Double?) -> String? {
    guard let s = x.startedAt, s > 0 else { return nil }
    let end = x.isRunning ? now : (x.at > 0 ? x.at : nil)
    guard let e = end, e >= s else { return nil }
    return WidgetShortClock.text(ms: e - s)
  }
}
