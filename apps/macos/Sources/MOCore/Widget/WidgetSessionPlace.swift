// Miejsce jednej sesji na liście przy wcięciu (`modularos get session.place`). Liczone z tego samego modelu, z którego
// rysuje się lista (`WidgetLines.body`: limit wierszy, linia superagenta, zamrożenie rozwiniętej listy, „Hide”, filtr
// projektu, szuflada „Others”), więc odpowiedź zgadza się z tym, co człowiek widzi. Wynik to zamknięta lista wartości
// bez nazw sesji, projektów i folderów.
//
// Kolejność rozstrzygania dla wierszy sesji (sesja może mieć kilka wierszy; wygrywa najlepsze miejsce):
//   · wiersz narysowany na liście (nie wyszarzony) → `on-list`;
//   · ukryty gestem „Hide” → `under-others/hidden`;
//   · wiersz w zbiorze „moich” usługi, ale nie na liście:
//       – silnik ukryty ustawieniem „Which agents?” → `not-listed`;
//       – przebieg pomocniczy w tle, którego nie da się otworzyć → `under-others/not-a-card`;
//       – filtr jednego projektu i wiersz spoza niego → `under-others/other-project`;
//       – cicha sesja (`WidgetQuiet`: skończona albo bezczynna, próg „Quiet after”) → `under-others/quiet` (przy `quiet = hide`
//         → `not-listed`);
//       – reszta stoi na liście; rozwinięta lista trzyma swoje wiersze (nowy wiersz w zamrożeniu) → `under-others/list-open`,
//         inaczej → `under-others/list-full`;
//   · wiersz zamknięty przez człowieka („Close”, „clear finished”) → `closed-by-person`;
//   · reszta (brak wiersza, sesja zagnieżdżona, zbyt stara) → `not-listed`.
import Foundation

/// Miejsce sesji (wartości klucza `session.place`).
public enum WidgetSessionPlace: String, CaseIterable, Equatable, Sendable {
  case onList = "on-list"
  case listFull = "under-others/list-full"
  case listOpen = "under-others/list-open"
  case hidden = "under-others/hidden"
  case quiet = "under-others/quiet"
  case notACard = "under-others/not-a-card"
  case otherProject = "under-others/other-project"
  case closedByPerson = "closed-by-person"
  case notListed = "not-listed"

  /// Etykieta klucza w liście operacji.
  public static let label = "Place in the list"

  /// Kolejność „lepszego” miejsca, gdy sesja ma kilka wierszy.
  var rank: Int { Self.allCases.firstIndex(of: self) ?? Self.allCases.count }
}

public enum WidgetSessionPlaces {
  /// Wiersze sesji `sid` w modelu (bez zamkniętych), w kolejności „moich” usługi, potem reszta.
  public static func rows(of sid: String, in m: WidgetModel) -> [String] {
    let ids = m.rows.values.filter { $0.sessionId == sid && !$0.closed }.map(\.id)
    let order = (m.mine?.visible ?? []) + (m.mine?.others ?? [])
    return ids.sorted { a, b in
      let x = order.firstIndex(of: a) ?? Int.max, y = order.firstIndex(of: b) ?? Int.max
      return x != y ? x < y : a < b
    }
  }

  /// Miejsce sesji `sid` na liście przy wcięciu. `closed` = sesje zamknięte przez człowieka gestem listy.
  public static func place(of sid: String, model m: WidgetModel, interaction i: WidgetInteraction,
                           follow: WidgetFollowState?, r3: WidgetR3Context, closed: Set<String> = []) -> WidgetSessionPlace {
    let ids = rows(of: sid, in: m)
    guard let mn = m.mine else { return ids.isEmpty ? .notListed : (closed.contains(sid) ? .closedByPerson : .notListed) }
    // Lista przy wcięciu tak, jak ją widać w spoczynku rozwinięcia: tryb linii, szuflada zwinięta, zamrożenie bez zmian.
    var li = i
    li.mode = .lines
    li.othersOpen = false
    li.hoverRow = nil
    let b = WidgetLines.body(model: m, interaction: li, link: .up, follow: follow, r3: r3, keepOpen: false)
    let drawn = Set(b.lines.filter { $0.kind == .agent && !$0.gone }.map(\.id))
    var best = closed.contains(sid) ? WidgetSessionPlace.closedByPerson : .notListed
    for id in ids {
      let p = one(id, model: m, mine: mn, interaction: i, r3: r3, drawn: drawn)
      if p.rank < best.rank { best = p }
    }
    return best
  }

  static func one(_ id: String, model m: WidgetModel, mine mn: WidgetMine, interaction i: WidgetInteraction,
                  r3: WidgetR3Context, drawn: Set<String>) -> WidgetSessionPlace {
    if drawn.contains(id) { return .onList }
    let listed = mn.visible.contains(id) || mn.others.contains(id)
    guard listed else { return i.dismissed.contains(id) ? .closedByPerson : .notListed }
    if i.dismissed.contains(id) { return .closedByPerson }
    let a = m.rows[id]
    // Silnik ukryty ustawieniem „Which agents?”: sesji nie ma przy wcięciu (ani na liście, ani w „Others”).
    if !r3.layout.shows(a) { return .notListed }
    if r3.hiddenAgents.contains(id) { return .hidden }
    // Przebieg pomocniczy (`claude -p`, sędzia, pod-agent) zawsze pod „Others”; rozmowa w tle stoi na liście jak każda.
    if a?.isHelperRun == true { return .notACard }
    if let f = m.filter, f.projectId == r3.filterProject, !(f.visible + f.others).contains(id) { return .otherProject }
    // Ta sama reguła co lista (`WidgetQuiet`): cicha sesja pod „Others” (albo wcale przy `quiet = hide`).
    if let a {
      let st = WidgetList.state(a)
      let pinned = mn.pin(id).pinned || m.follow?.contains(id) == true
      if WidgetQuiet.isQuiet(state: st, pinned: pinned, followed: pinned, decision: a.question != nil || a.permission != nil,
                             now: m.daemonNow, lastActive: a.lastActive, after: r3.layout.quietAfter) {
        return r3.layout.quiet == .hide ? .notListed : .quiet
      }
    }
    return i.freeze.lines != nil ? .listOpen : .listFull
  }
}
