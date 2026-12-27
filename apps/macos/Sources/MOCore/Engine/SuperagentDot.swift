// Superagent przy wcięciu ma jedną własną kropkę (K0-142), więc jego sesja znika z reszty: bez drugiej kropki, wiersza,
// alarmu i miejsca wśród przypiętych. Gdy czeka na człowieka, wraca na listę jako „Superagent”, żeby było co kliknąć.
import Foundation

public enum SuperagentDot {
  /// Stałe id kropki w pasie; usługa daje swoim kropkom przedrostki (`tab:`, `proj:`, `agent:`).
  public static let id = "superagent"
}

public extension WidgetAgent {
  /// Wiersz otwartej rozmowy o tej sesji. Zaraz po starcie w tle silnik zna tylko początek numeru (8 znaków).
  func runs(_ session: String) -> Bool {
    !closed && (sessionId == session || session.count == 8 && sessionId?.hasPrefix(session + "-") == true)
  }
}

public extension AgentsSnapshot {
  /// Wiersze rozmowy superagenta (`session` z `app.json`).
  func superagentRows(_ session: String?) -> [WidgetAgent] {
    session.map { sid in agents.filter { $0.runs(sid) } } ?? []
  }

  /// Superagent czeka na człowieka (pytanie albo zgoda, nie dawno porzucone).
  func superagentWaits(_ session: String?) -> Bool {
    let stale = Set(mine?.stale ?? [])
    return superagentRows(session).contains { $0.group == "needs" && !stale.contains($0.id) }
  }

  func withSuperagent(_ session: String?) -> AgentsSnapshot {
    let ids = Set(superagentRows(session).map(\.id))
    guard !ids.isEmpty else { return self }
    guard superagentWaits(session) else { return withHidden(ids).removing(ids) }
    var s = self
    s.groups?.items.removeAll { !$0.agents.isEmpty && $0.agents.allSatisfy(ids.contains) }
    s.follow?.items.removeAll { ids.contains($0.id) }
    for i in s.agents.indices where ids.contains(s.agents[i].id) {
      s.agents[i].autoName = s.agents[i].autoName ?? s.agents[i].name
      s.agents[i].name = WidgetPlusCopy.superagent
    }
    return s
  }
}
