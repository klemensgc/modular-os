// Sterownik „+” (nowy agent albo wiadomość do superagenta z wcięcia): trzyma automat `WidgetPlus` (MOCore) i wykonuje
// jego efekty — tekst do superagenta (`EngineLink.say`) albo sama rozmowa; bez silnika na Macu zaczyna jego ustawienie,
// start agenta w folderze (`CommanderClient.spawn`, `POST /api/spawn` z `confirm:true` i `from:"plus"`, wyłącznie
// z efektu `.spawn`, który daje tylko kliknięcie „Start”) i dodanie folderu (systemowy wybór folderu,
// `POST /api/projects/add`). Wyniki wracają na wątek główny z tym samym `token`. Gdzie otworzy się agent, decyduje
// usługa jak dotąd (wtyczka Obsidiana, inaczej okno Terminala); tryb startu (auto) też wybiera usługa.
// Dziennik: tylko klasy (`plus.*`), bez tekstu, nazw i ścieżek.
import AppKit
import MOCore

final class PlusAgentDriver {
  private(set) var state = WidgetPlus()
  /// Zmiana stanu (kontroler przelicza widok i ramkę).
  var onChange: (() -> Void)?
  /// Port usługi; podmiana transportu w testach (`poster`).
  var port: () -> Int = { AppConfig.paths.port }
  var poster: (() -> DaemonPoster)?
  /// Systemowy wybór folderu (ścieżka albo nil); podmiana w testach.
  var pickFolder: (_ done: @escaping (String?) -> Void) -> Void = PlusAgentDriver.openPanel
  /// Wyraźne wyłączenie dodatku ma pierwszeństwo. Wykrycie pochodzi z migawki (także Codex tylko w PATH).
  var codexOn: () -> Bool = { CodexChoice.selected(storage: UserDefaults.standard, detected: true) }
  /// Powrót wyniku na wątek główny; w testach od razu.
  var deliver: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

  /// Styk z silnikiem superagenta i otwarcie rozmowy (podaje kontroler wcięcia; testy podmieniają).
  var engine: () -> EngineLink = { .shared }
  var openSuperagent: (_ done: @escaping (String?) -> Void) -> Void = { EngineLink.shared.open(nil, from: .plus, done: $0) }
  /// Ustawienie silnika, gdy go nie ma: nil = Claude Code otwarty z tekstem instalacji, inaczej zdanie.
  var installEngine: () -> String? = { TestRun.isActive ? SuperagentSay.notSetUp : SetupReader.installEngine() }
  /// Zdanie po zamknięciu pola (notka przy wcięciu).
  var onSay: ((String) -> Void)?

  /// Licznik wywołań (testy i diagnostyka): ile razy poszło `POST /api/spawn`.
  private(set) var spawnCalls = 0

  /// Tekst, który sam stanął w polu, przez chwilę nie wychodzi (`WidgetPlus.unseen`).
  private var shown: Int?
  private func changed() {
    if let n = state.unseen, n != shown {
      shown = n
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(WidgetPlusLayout.unseenMs)) { [weak self] in self?.mutate { $0.seen(n) } }
    }
    onChange?()
  }

  // MARK: wejścia z kontrolera

  /// Migawka usługi: foldery z `canSpawn` domyślny folder, Codex, okno Terminala.
  func snapshot(_ s: AgentsSnapshot) {
    let rows = (s.projects ?? []).filter(\.canSpawn)
    let folders = rows.map { WidgetPlusFolder.from($0) }
    let def = WidgetPlus.defaultFolder(agents: s.agents, mine: s.mine.map { $0.visible + $0.others } ?? [], folders: folders)
    // Brak pola w starszej usłudze nie oznacza pustej listy. Tylko wtedy sprawdzamy Codexa lokalnie.
    let available = s.spawnAvailable != false
    let claude = available && (s.spawnProviders?.contains("claude") ?? true)
    let codex = available && codexOn() && (s.spawnProviders?.contains("codex") ?? Plugins.detectCodex())
    let before = state
    state.update(folders: folders, defaultId: def, claude: claude, codex: codex, opensTerminal: s.spawnOpensTerminal == true)
    if state != before, state.open { onChange?() }
  }

  /// Usługa przestała odpowiadać: pole znika.
  func linkLost() {
    perform(state.linkLost())
  }

  // MARK: akcje widoku

  /// Klik w „+”: pole z celem z ustawienia albo zamknięcie.
  func toggle(_ target: NotchLayout.Plus, engine: WidgetEngine = .claude) {
    perform(state.toggle(target, engine: engine))
  }
  /// Klik w osobę: rozmowa z nią albo zamknięcie.
  func toggle(_ p: WidgetPlusPerson) { perform(state.toggle(p)) }
  func update(person p: WidgetPlusPerson) { mutate { $0.update(person: p) } }
  func note(_ sentence: String?) { mutate { $0.note(sentence) } }
  /// „Draft it”: szkic odpowiedzi od superagenta.
  func askDraft() { perform(state.askDraft()) }
  /// Enter w polu: wysyłka do superagenta (cel „Superagent”); przy folderze samo zdanie.
  func submit() { perform(state.submit()) }
  func type(_ t: String) { mutate { $0.type(t) } }
  func pickSuperagent() { mutate { $0.pickSuperagent() } }
  func pickFolderId(_ id: String) { mutate { $0.pickFolder(id) } }
  func pickProvider(_ p: WidgetPlusProvider) { mutate { $0.pickProvider(p) } }
  func chooseFolder() { perform(state.chooseFolder()) }
  func cancel() { perform(state.cancel()) }
  /// „Send” albo „Open” (kliknięcie przy celu „Superagent”).
  func send() { perform(state.send()) }
  /// „Start” (kliknięcie) — jedyna droga do `POST /api/spawn`.
  func start() { perform(state.start()) }

  private func mutate(_ f: (inout WidgetPlus) -> Void) {
    let before = state
    f(&state)
    if state != before { changed() }
  }

  // MARK: efekty

  func perform(_ effects: [WidgetPlusEffect]) {
    for e in effects {
      switch e {
      case let .askSuperagent(token, text):
        guard !engine().absent else {
          perform(state.sent(token: token, .refused(installEngine() ?? WidgetPlusCopy.setUpFirst)))
          break
        }
        engine().say(text, from: .menu) { [weak self] r in self?.sent(token, r) }
      case let .askPerson(token, slug, text):
        engine().say(text, to: slug) { [weak self] r in self?.sent(token, r) }
      case let .draftAnswer(token, slug, question, text):
        engine().say(text, to: slug, re: question) { [weak self] r in self?.sent(token, r) }
      case let .answerPerson(token, question, text):
        engine().answer(question, text) { [weak self] no in self?.sent(token, no.map { .refused($0) } ?? .running(id: question)) }
      case let .openSuperagent(token):
        guard !engine().absent else {
          mutate { $0.opened(token: token, installEngine() ?? WidgetPlusCopy.setUpFirst) }
          break
        }
        openSuperagent { [weak self] note in self?.mutate { $0.opened(token: token, note) } }
      case let .say(text):
        onSay?(text)
      case let .spawn(token, s):
        spawnCalls += 1
        CommanderClient(poster: poster?() ?? LocalDaemonPoster(port: port())).spawn(s) { [weak self] r in
          self?.deliver {
            guard let self else { return }
            self.perform(self.state.started(token: token, r))
          }
        }
      case .chooseFolder:
        pickFolder { [weak self] path in
          guard let self, let path else { return }
          self.addFolder(path)
        }
      case let .log(c):
        log(c)
      }
    }
    changed()
  }

  private func sent(_ token: Int, _ r: SuperagentSay) { perform(state.sent(token: token, r)) }

  /// `POST /api/projects/add {cwd}` (ścieżka bezwzględna, bez znaków sterujących); wynik = folder wybrany od razu.
  private func addFolder(_ path: String) {
    Self.addProject(path, poster: poster?() ?? LocalDaemonPoster(port: port())) { [weak self] folder in
      self?.deliver { self?.mutate { $0.folderAdded(folder) } }
    }
  }

  /// Folder wybrany w systemowym oknie jako projekt (`POST /api/projects/add {cwd}`); wynik na dowolnym wątku, nil =
  /// odmowa albo usługa niedostępna. Ta sama droga dla „Choose folder…” i `modularos show add-folder`.
  static func addProject(_ path: String, poster: DaemonPoster, done: @escaping (WidgetPlusFolder?) -> Void) {
    guard path.hasPrefix("/"), !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
          let body = try? JSONSerialization.data(withJSONObject: ["cwd": path]) else { return done(nil) }
    log("plus.folder add")
    poster.postJSON(path: "/api/projects/add", body: body, timeoutMs: 10_000) { r in
      done(PlusAgentDriver.addedFolder(r, path: path))
    }
  }

  /// Odpowiedź `projects/add` → folder (`project.id` + nazwa); nil = odmowa albo usługa niedostępna.
  static func addedFolder(_ r: LocalHTTPResult, path: String) -> WidgetPlusFolder? {
    guard case let .response(status, body) = r, status == 200,
          let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
          let p = o["project"] as? [String: Any], let id = p["id"] as? String, isProjectID(id) else { return nil }
    let label = (p["name"] as? String) ?? (p["label"] as? String) ?? (path as NSString).lastPathComponent
    return WidgetPlusFolder.from(WidgetProjectRow(id: id, label: label, kind: "folder", cwd: path))
  }

  /// Identyfikator projektu z usługi: `p_` albo `g_` i 8 znaków szesnastkowych.
  static func isProjectID(_ id: String) -> Bool {
    id.range(of: "^[pg]_[0-9a-f]{8}$", options: .regularExpression) != nil
  }

  /// Systemowy wybór jednego folderu (aplikacja na chwilę z przodu, bo panel wcięcia nie aktywuje aplikacji; okno
  /// przez `WindowRegistry.front`, czyli nad oknami innych aplikacji, gdy wybór przyszedł z kliknięcia).
  static func openPanel(_ done: @escaping (String?) -> Void) {
    openPanel(message: "Choose a folder for the new agent.", done)
  }

  /// To samo okno z własnym zdaniem (`modularos show add-folder`: folder staje się projektem).
  static func openPanel(message: String, _ done: @escaping (String?) -> Void) {
    let p = NSOpenPanel()
    p.canChooseFiles = false
    p.canChooseDirectories = true
    p.allowsMultipleSelection = false
    p.canCreateDirectories = true
    p.prompt = "Choose"
    p.message = message
    p.begin { resp in done(resp == .OK ? p.url?.path : nil) }
    WindowRegistry.shared.front(p)
  }
}
