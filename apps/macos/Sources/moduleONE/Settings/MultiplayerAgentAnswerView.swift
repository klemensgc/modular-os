// WP-MP6 (F): grupa „Your agent” strony Settings › Multiplayer (miejsce `agentRead` strony etapu 5). Wyboru silnika
// odpowiedzi już nie ma (WP-SUPERAGENT-CC §7.2: odpowiada wyłącznie Claude Code). Trzy wiersze —
// „What your agent knows” (stan `superagent.md`, „Open in guide”), „Review answers before sending” („On” albo „Off for N”,
// „Review answers for everyone” tylko gdy ktoś ma wysyłkę bez przeglądu) i „/ask” (Claude Code, Codex; „Install /ask”
// albo „Remove /ask”, ten sam egzemplarz co People pod wcięciem i polecenie, `AskCommandInstall`); czwarty, „Always allow”
// (licznik „Answered today” i „Turn off Always allow for everyone”), tylko gdy ktoś je ma. Bez listy projektów
// i bez menu „…”. Osobny plik, bo strona klasyczna ma test źródła, który liczy jej kontrolki. Twarda linia ta sama:
// żaden przycisk tej grupy nie bierze fokusu klawiatury (`.focusable(false)`). Wartości liczy `MPYourAgent` (MOCore).
import AppKit
import Combine
import MOCore
import SwiftUI

/// Akcje grupy „Your agent” i ustawień jednej osoby. Każda zmiana to kliknięcie (nigdy klawisz). „Always allow” włącza
/// się wyłącznie na karcie prośby; tu tylko się je wyłącza. „Send without asking” (przegląd wyłączony) tylko z aplikacji.
struct MultiplayerAgentAnswerActions {
  var alwaysAllow: (String, Bool) -> Void = { _, _ in }
  var holdAnswers: (String, Bool) -> Void = { _, _ in }
  /// „Review answers for everyone”: przegląd z powrotem u każdej osoby.
  var reviewAll: () -> Void = {}
  /// „Open in guide”: plik `superagent.md` (zakłada go z szablonu, gdy go nie ma) i przewodnik z pierwszym promptem.
  var openGuide: () -> Void = {}
  /// Etap 4: „Install /ask” (Claude Code i Codex, pytania agentów włączone) i „Remove /ask”.
  var askInstall: () -> Void = {}
  var askUninstall: () -> Void = {}
}

/// Stan grupy „Your agent” (z usługi i z dysku; w testach bez połączenia i bez odczytu pliku).
final class MultiplayerAgentAnswerBox: ObservableObject {
  static let shared = MultiplayerAgentAnswerBox()
  @Published var people: [MultiplayerPeer] = []
  @Published var knows: SuperagentFile.Status?
  @Published private(set) var guideReady = false
  @Published var sentence: String?
  private let client: MultiplayerClient? = TestRun.isActive ? nil
    : MultiplayerClient(transport: LocalMultiplayerTransport(port: { AppConfig.paths.port }))

  func refresh() {
    refreshKnows()
    client?.peers { r in
      DispatchQueue.main.async {
        if case let .success(ps) = r { self.people = ps.filter { $0.role != "own" && $0.state == "active" } }
      }
    }
  }

  /// Sam stan `superagent.md` (odczyt pliku, bez usługi): przy pokazaniu grupy i przy każdym powrocie do okna, bo
  /// „Open in guide” zmienia plik w sesji przewodnika, a okno Settings przez ten czas stoi.
  func refreshKnows() {
    guard !TestRun.isActive else { return }
    knows = SuperagentFile.status(file: SuperagentFile.path(home: NSHomeDirectory()))
    guideReady = HubController.guideAvailable() && HubController.sources.notchReady() && !HubController.sources.plusBusy()
  }

  private func done(_ r: MultiplayerCallResult) {
    DispatchQueue.main.async {
      if case let .refused(status, code) = r {
        self.sentence = code == "not-saved" || status == 503 ? "Not saved · try again" : "The service said no (\(code ?? String(status)))"
      } else if case .failed = r { self.sentence = "The service didn’t answer · try again" } else { self.sentence = nil }
      self.refresh()
    }
  }

  /// Plik `superagent.md` istnieje (szablon, gdy go nie było), potem przewodnik z pierwszym promptem.
  /// Bez przewodnika lub bez widgetu ten sam plik można otworzyć w edytorze, jak w Settings › Agents.
  /// Klik w „Open file” nigdy nie uruchamia przewodnika, nawet jeśli widget wrócił w międzyczasie.
  static func openNotes(guide: Bool, openGuide: () -> Bool, openFile: () -> SuperagentFileOpener.Outcome) -> String? {
    if guide && openGuide() { return nil }
    return openFile() == .failed ? "Couldn’t open your agent’s notes. Try again." : nil
  }

  var actions: MultiplayerAgentAnswerActions {
    MultiplayerAgentAnswerActions(
      alwaysAllow: { [weak self] id, on in self?.client?.setAlwaysAllow(peerId: id, on: on) { self?.done($0) } },
      holdAnswers: { [weak self] id, on in self?.client?.setHoldAnswers(peerId: id, on: on) { self?.done($0) } },
      reviewAll: { [weak self] in
        guard let self else { return }
        for p in self.people where p.holdAnswers == false { self.client?.setHoldAnswers(peerId: p.peerId, on: true) { self.done($0) } }
      },
      openGuide: { [weak self, guideReady] in
        self?.sentence = Self.openNotes(guide: guideReady, openGuide: {
          guard !TestRun.isActive, (try? SuperagentFile.ensure(folder: AgentGuideSkill.folder(home: NSHomeDirectory()))) != nil else { return false }
          return HubController.askClaudeAbout(MPYourAgent.guidePrompt)
        }, openFile: { SuperagentFileOpener.open() })
        self?.refreshKnows()
      },
      askInstall: { AskCommandInstall.shared.install() },
      askUninstall: { AskCommandInstall.shared.uninstall() })
  }
}

/// Grupa „Your agent” strony Multiplayer (miejsce `MPClassicPart.agentRead`): trzy wiersze, każdy z jednym zdaniem
/// wartości. Bez ramek.
struct MultiplayerAgentAnswerSection: View {
  @ObservedObject var box = MultiplayerAgentAnswerBox.shared
  @ObservedObject var ask = AskCommandInstall.shared
  @State private var install = InstallReview()
  var now: () -> Date = Date.init
  typealias UI = SettingsClassicUI

  private var rule: some View { Rectangle().fill(UI.rowLine).frame(height: 1) }

  var body: some View {
    let a = box.actions
    let review = MPYourAgent.reviewValue(MPYourAgent.unreviewed(box.people))
    VStack(alignment: .leading, spacing: 0) {
      row(MPYourAgent.knows, MPYourAgent.knowsValue(box.knows, now: now()),
          button: box.guideReady ? MPYourAgent.openGuide : "Open file") { a.openGuide() }
      rule
      row(MPYourAgent.review, review.value, button: review.button) { a.reviewAll() }
      if let v = MPYourAgent.alwaysValue(box.people) {
        rule
        row(MPYourAgent.always, v, button: MPYourAgent.allOff) {
          for p in box.people where p.alwaysAllow == true { a.alwaysAllow(p.peerId, false) }
        }
      }
      if let r = Self.askLine(ask.phase, codex: ask.codex, claude: ask.claude) {
        rule
        let phase = ask.phase
        if install.pending == phase {
          // „Not now” zajmuje miejsce pierwszego kliknięcia. Podwójny klik nie potwierdzi instalacji.
          row(MPYourAgent.ask, AskCommandModel.installInfo, button: "Not now",
              extra: (MPYourAgent.install, { install.confirm(ask.phase, run: a.askInstall) })) { install.cancel() }
        } else {
          row(MPYourAgent.ask, r.line, button: r.button, extra: install.extra(phase, start: { install.begin(phase) })) {
            guard ask.phase == phase else { return }
            if r.button == MPYourAgent.remove { a.askUninstall() } else { install.begin(phase) }
          }
        }
      }
      if let t = box.sentence { Text(verbatim: t).font(UI.help()).foregroundStyle(UI.muted).padding(.top, 4) }
    }
    .onAppear {
      box.refresh()
      ask.refresh()
    }
    .onDisappear { install.cancel() }
    .onChange(of: ask.phase) { install.cancel() }
    // Powrót z przewodnika („Open in guide”): okno znów kluczowe albo aplikacja znów aktywna = świeży odczyt pliku.
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in box.refreshKnows() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in box.refreshKnows() }
  }

  /// Wiersz: etykieta, wartość drobno pod nią, akcje po prawej.
  private func row(_ label: String, _ value: String, button: String?, extra: (String, () -> Void)? = nil,
                   _ act: @escaping () -> Void) -> some View {
    HStack(spacing: WindowTokens.Classic.rowGap) {
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: label).font(UI.body(.semibold)).foregroundStyle(UI.text)
        Text(verbatim: value).font(UI.help()).foregroundStyle(UI.muted).fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let (b, run) = extra { actionButton(b, run) }
      if let b = button { actionButton(b, act) }
    }
    .padding(.vertical, WindowTokens.Classic.rowPad)
  }

  private func actionButton(_ label: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) { Text(verbatim: label) }
      .moButton(.secondary, size: .small, arrow: false).fixedSize().focusable(false)
  }

  /// Zgoda w ustawieniach, niezależna od kart w widgecie. Zmiana stanu unieważnia poprzednią prośbę.
  struct InstallReview {
    private(set) var pending: AskCommandModel.Phase?

    func extra(_ phase: AskCommandModel.Phase, start: @escaping () -> Void) -> (String, () -> Void)? {
      if case .filesOnly = phase { return ("Turn on /ask", start) }
      return nil
    }

    mutating func begin(_ phase: AskCommandModel.Phase) {
      switch phase {
      case .offer, .filesOnly, .failed: pending = phase
      default: pending = nil
      }
    }

    mutating func cancel() { pending = nil }

    mutating func confirm(_ phase: AskCommandModel.Phase, run: () -> Void) {
      let accepted = pending == phase
      cancel()
      if accepted { run() }
    }
  }

  /// Wartość i przycisk wiersza „/ask” dla stanu instalacji; nil = wiersza nie ma.
  static func askLine(_ p: AskCommandModel.Phase, codex: String? = nil, claude: Bool = false) -> (line: String, button: String?)? {
    MPYourAgent.askValue(p, codex: codex, claude: claude).map { (line: $0.value, button: $0.button) }
  }
}

/// Ustawienia agenta dla jednej osoby w jej rozwinięciu (People w Ustawieniach): jedna linia stanu z „Turn off” przy
/// Always allow i podpisany przełącznik „Send without asking” (włączony = odpowiedzi wychodzą przed przeczytaniem).
struct MultiplayerAgentPersonRows: View {
  let person: MPAgentPerson
  var name = ""
  var actions = MultiplayerAgentAnswerBox.shared.actions
  typealias UI = SettingsClassicUI

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Text(verbatim: person.line).font(UI.help()).foregroundStyle(UI.muted).lineLimit(1)
        Spacer(minLength: 6)
        if person.alwaysAllow {
          Button(action: { actions.alwaysAllow(person.peerId, false) }) { Text(verbatim: "Turn off") }
            .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline().focusable(false)
            .help("Questions wait on a card again")
        }
      }
      HStack(spacing: 8) {
        Text(verbatim: MPAgentPerson.sendWithoutAsking).font(UI.help()).foregroundStyle(UI.muted).lineLimit(1)
        Spacer(minLength: 6)
        Toggle(isOn: Binding(get: { !person.hold }, set: { actions.holdAnswers(person.peerId, !$0) })) {
          Text(verbatim: MPAgentPerson.sendWithoutAsking)
        }
        .toggleStyle(SettingsSwitchStyle()).labelsHidden().focusable(false)
        .help(MPAgentPerson.noReviewHelp(name)).accessibilityLabel(MPAgentPerson.sendWithoutAsking)
      }
    }
  }
}
