// Ścieżka „tylko Codex”: wiersz Codexa, który czeka, mówi „answer in Codex”; bez Claude Code zdania są spokojne.
import Foundation
import Testing
@testable import MOCore

private func agentJSON(_ o: [String: Any]) throws -> WidgetAgent {
  try AgentsSnapshot.decodeAgent(JSONFields(o, path: "agents[0]"))
}

private func row(_ state: WidgetRowState, status: String) -> WidgetListRow {
  WidgetListRow(id: "c:1", name: "Deck", state: state, status: status, card: .waiting(status))
}

@Suite struct CodexStanyTeksty {
  /// Sowa na pulpicie i karta agenta.
  @Test func sowaTeksty() {
    #expect(NeedsClaude.label == "needs Claude or Codex")
    #expect(GlaukaFloatFlags.pill(look: true, needsClaude: true).map(\.word) == ["needs Claude or Codex", "Hide"])
    #expect(NeedsClaude.bubble == "Your superagent needs Claude Code or Codex. Your agents still show at the notch.")
    #expect(NeedsClaude.install == "Install Claude Code")
    #expect(NeedsClaude.settings == "Your superagent needs Claude Code or Codex. These settings apply once one is installed.")
  }

  /// §2.8: wiersz Codexa, który czeka.
  @Test func codexCzekaTeksty() {
    #expect(WidgetLines.codexHint == "answer in Codex")
    #expect(WidgetWingLabel.stateWord(.needs, codex: true) == "waiting in Codex")
    #expect(WidgetViewState.waitingText(WidgetAgent(id: "c:1", group: "needs").withProvider("codex")) == "Waiting in Codex.")
    #expect(WidgetCommands.text(.unsupported, codex: true) == "Answer in Codex.")
  }
}

@Suite struct CodexStanyModel {
  // MARK: wykrywanie (ten sam fakt co `claude.available` w /api/onboarding)

  @Test func plannerAvailableZCapabilities() {
    let off = Data(#"{"ok":true,"commander":{"name":"Glauka","plannerAvailable":false,"directAvailable":true}}"#.utf8)
    let on = Data(#"{"ok":true,"commander":{"name":"Glauka","plannerAvailable":true,"directAvailable":true}}"#.utf8)
    let onBezDirect = Data(#"{"ok":true,"commander":{"name":"Glauka","plannerAvailable":true}}"#.utf8)
    let old = Data(#"{"ok":true,"commander":{"name":"Glauka"}}"#.utf8)
    #expect(NeedsClaude.fromCapabilities(off) == true)
    #expect(NeedsClaude.fromCapabilities(on) == false)
    #expect(NeedsClaude.fromCapabilities(onBezDirect) == false)
    #expect(NeedsClaude.fromCapabilities(old) == nil, "stara usługa: bez stanu, zachowanie jak dotąd")
    #expect(NeedsClaude.fromCapabilities(Data("x".utf8)) == nil)
  }

  /// Kształt `defaultCommanderCapabilities()` usługi: komendant jeszcze nie wstał albo jest zatrzymany.
  /// Nie rozstrzyga o Claude Code — bez tego osoba z Claude Code widziałaby „needs Claude” w oknie startu usługi.
  @Test func komendantNieDzialaToNieBrakClaude() {
    let start = Data(#"{"ok":true,"commander":{"name":"Glauka","plannerAvailable":false,"directAvailable":false,"transcription":false,"transcriptionWav":false,"maxMessageChars":4000,"maxTargets":8,"voice":{"backend":"off","language":"pl"}}}"#.utf8)
    let bezDirect = Data(#"{"ok":true,"commander":{"name":"Glauka","plannerAvailable":false}}"#.utf8)
    #expect(NeedsClaude.fromCapabilities(start) == nil)
    #expect(NeedsClaude.fromCapabilities(bezDirect) == nil)
  }

  @Test func glaukaBezClaudePigulkaIMenu() {
    #expect(GlaukaFloatFlags.pill(look: true, needsClaude: true) == [.needsClaude, .hide])
    #expect(GlaukaFloatFlags.pill(look: true) == [.type, .talk], "z Claude Code bez zmian")
    let menu = GlaukaFloatFlags.menu(muted: false, look: true)
    #expect(menu.filter { !$0.enabled(needsClaude: true) }.map(\.title) == ["Talk", "Look at my screen"])
    #expect(menu.allSatisfy { $0.enabled(needsClaude: false) })
  }

  @Test func startAgentaBezClaude() {
    #expect(CommanderClient.failure(status: 503, json: ["ok": false, "reason": "no-claude"]) == .needsClaude)
    #expect(CommanderFailure.needsClaude.spawnText.contains("isn't on this Mac"))
    #expect(CommanderClient.failure(status: 503, json: ["ok": false, "error": "x"]) == .unavailable, "inna awaria 503")
  }

  // MARK: „This Mac”: czas ostatniego zdarzenia Codexa z odpowiedzi /api/agents

  @Test func czasOstatniegoZdarzeniaSlowami() {
    let t = Date(timeIntervalSince1970: 0)
    #expect(CodexLastEvent(ageMs: 20_000, receivedAt: t).ago(now: t) == "just now")
    #expect(CodexLastEvent(ageMs: 61_000, receivedAt: t).ago(now: t) == "1 min ago")
    #expect(CodexLastEvent(ageMs: 7_200_000, receivedAt: t).ago(now: t) == "2 h ago")
    #expect(CodexLastEvent(ageMs: 2 * 86_400_000, receivedAt: t).ago(now: t) == "2 d ago")
    // Zegar usługi przed zdarzeniem (rozjazd) nie daje ujemnego wieku.
    #expect(CodexLastEvent(ageMs: -5_000, receivedAt: t).ago(now: t) == "just now")
  }

  // MARK: wiersz Codexa, który czeka

  @Test func wierszCodexaMowiAnswerInCodex() throws {
    let waiting = try agentJSON(["id": "c:1", "name": "Deck", "group": "needs", "provider": "codex",
                                 "pendingCodexAction": 1_700_000_000_000.0, "detail": ["kind": "confirm", "text": "allow Bash?"]])
    #expect(waiting.waitsInCodex && waiting.provider == "codex")
    #expect(WidgetLines.lineSentence(waiting, row(.waiting, status: "allow Bash?")) == "answer in Codex · allow Bash?")
    var blank = waiting; blank.detailText = "needs your input"
    #expect(WidgetLines.lineSentence(blank, row(.waiting, status: "needs your input")) == "answer in Codex")
    var q = waiting; q.detailKind = "answer"; q.detailText = "Which branch?"
    #expect(WidgetLines.lineSentence(q, row(.question, status: "Which branch?")) == "answer in Codex · Which branch?")
    var dl = waiting; dl.detailText = "check in Codex · pending download"
    #expect(WidgetLines.lineSentence(dl, row(.waiting, status: "check in Codex · pending download")) == "check in Codex · pending download")
    // Długie pytanie: wskazówka zostaje cała na początku, skraca się tylko treść.
    var long = waiting; long.detailText = String(repeating: "word ", count: 80)
    let line = WidgetLines.lineSentence(long, row(.question, status: long.detailText!))
    #expect(line.hasPrefix("answer in Codex · "))
    #expect(line.count <= WidgetLineText.fullMax + 4)
  }

  /// Zgoda Codexa z widgetu: wiersz z żywą decyzją (pole `permission` z usługi) ma kartę z Allow i Deny dla dokładnie
  /// tego polecenia i nie odsyła do Codexa; bez `permission` (hak oddany, Codex pyta w terminalu) karty nie ma.
  @Test func wierszCodexaZeZgodaMaKarteAllowDeny() throws {
    let live = try agentJSON(["id": "c:1", "name": "Deck", "group": "needs", "provider": "codex",
                              "detail": ["kind": "confirm", "text": "touch cx3-allow.txt"],
                              "permission": ["requestId": "r-1", "tool": "Bash", "command": "touch cx3-allow.txt",
                                             "description": "Create the probe file."]])
    #expect(!live.waitsInCodex)
    let card = WidgetList.row(live, pin: WidgetPin(), now: nil, send: nil, other: false)
    #expect(card.state == .permission)
    guard case let .permission(p) = card.card else { Issue.record("brak karty zgody"); return }
    #expect(p.command == "touch cx3-allow.txt" && p.requestId == "r-1")
    #expect(!WidgetLines.lineSentence(live, card).contains("answer in Codex"))
    let handedBack = try agentJSON(["id": "c:1", "name": "Deck", "group": "needs", "provider": "codex",
                                    "pendingCodexAction": 1_700_000_000_000.0, "detail": ["kind": "confirm", "text": "allow Bash?"]])
    let hint = WidgetList.row(handedBack, pin: WidgetPin(), now: nil, send: nil, other: false)
    #expect(hint.state != .permission)
    if case .permission = hint.card { Issue.record("karta zgody bez żywej decyzji") }
    #expect(WidgetLines.lineSentence(handedBack, hint).hasPrefix("answer in Codex"))
  }

  /// Karta zgody sesji z aplikacji Codex (klient `codex-app`, bez terminala): polecenie niepokazane w całości nie
  /// proponuje terminala, tylko Codex (ten sam przycisk otwiera rozmowę w aplikacji). Codex w terminalu i nieznany
  /// klient: jak dotąd.
  @Test func zgodaCodexaZAplikacjiBezTerminala() throws {
    // Znak, którego nie widać: karta nie daje Allow i odsyła tam, gdzie widać całość.
    let long = String(repeating: "mcp site data assets ", count: 30) + "\u{200B}"
    for (client, title) in [("codex-app", "Open Codex"), ("terminal", "Open terminal"), (nil, "Open terminal")] as [(String?, String)] {
      var fields: [String: Any] = ["id": "c:1", "name": "Site", "group": "needs", "provider": "codex",
                                   "detail": ["kind": "confirm", "text": "allow?"],
                                   "permission": ["requestId": "r-3", "tool": "mcp__codex_apps__site__data", "command": long]]
      if let client { fields["client"] = client }
      let a = try agentJSON(fields)
      guard case let .permission(p) = WidgetList.row(a, pin: WidgetPin(), now: nil, send: nil, other: false).card else {
        Issue.record("brak karty zgody"); return
      }
      let c = WidgetOpenCard.command(p, listWidth: 354)
      #expect(!c.fullyShown && WidgetOpenCard.approveAction(c) == .terminal)
      #expect(WidgetOpenCard.approveTitle(c) == title, "\(client ?? "brak klienta")")
    }
  }

  @Test func ucietePolecenieCodexaBezAllow() throws {
    let long = try agentJSON(["id": "c:1", "name": "Deck", "group": "needs", "provider": "codex",
                              "detail": ["kind": "confirm", "text": "echo x"],
                              "permission": ["requestId": "r-2", "tool": "Bash", "command": "echo xxx", "truncated": true]])
    guard case let .permission(p) = WidgetList.row(long, pin: WidgetPin(), now: nil, send: nil, other: false).card else {
      Issue.record("brak karty zgody"); return
    }
    #expect(!p.allowable && p.answerInCodex, "Allow tylko dla polecenia pokazanego w całości")
    #expect(WidgetPermission.tooLongCodexText == "Command too long to show, answer in Codex")
    // Odmowa usługi `truncated` mówi to samo zdanie, nie „Question changed”.
    let refused = WidgetCommands.outcome(status: 409, body: Data(#"{"ok":false,"error":"truncated"}"#.utf8),
                                         path: WidgetCommands.permissionPath)
    #expect(WidgetCommands.text(refused, codex: true) == WidgetPermission.tooLongCodexText)
    // Całe polecenie Codexa i ucięte polecenie Claude Code: Allow jak dotąd.
    for (provider, truncated) in [("codex", false), ("claude", true)] {
      let a = try agentJSON(["id": "c:1", "name": "Deck", "group": "needs", "provider": provider,
                             "permission": ["requestId": "r-3", "tool": "Bash", "command": "ls", "truncated": truncated]])
      guard case let .permission(q) = WidgetList.row(a, pin: WidgetPin(), now: nil, send: nil, other: false).card else {
        Issue.record("brak karty zgody \(provider)"); continue
      }
      #expect(q.allowable, "\(provider) truncated=\(truncated)")
    }
  }

  @Test func wierszClaudeBezZmian() throws {
    let claude = try agentJSON(["id": "a:1", "name": "Docs", "group": "needs", "detail": ["kind": "confirm", "text": "allow Bash?"]])
    #expect(!claude.waitsInCodex)
    #expect(!WidgetLines.lineSentence(claude, row(.waiting, status: "allow Bash?")).contains("Codex"))
    #expect(WidgetWingLabel.stateWord(.needs) == "waiting for you")
    #expect(WidgetViewState.waitingText(claude) == "Waiting for your answer.")
    #expect(WidgetCommands.text(.unsupported) == "Answer in the terminal.")
  }

  // MARK: menu paska
}

private extension WidgetAgent {
  func withProvider(_ p: String) -> WidgetAgent { var a = self; a.provider = p; return a }
}
