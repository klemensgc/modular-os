// Strona `GET /window` usługi w pełnym widoku (WP-OKNO.md, punkty 3.6 i 8; ROZSTRZYGNIECIA 46). Stoi wewnątrz czarnej
// skorupy przy wcięciu, pod pasem; kształt, ramkę, klawiaturę i zamykanie prowadzi `WidgetController`. Otwiera ją
// wyłącznie człowiek, ikoną w prawym dolnym rogu listy. Raz załadowana żyje do końca aplikacji: zaczęte słowa, miejsce
// przewinięcia i otwarta osoba zostają. Schowany widok jest dla strony niewidoczny (`document.hidden`), a sama aplikacja
// niczego wtedy nie ponawia.
//
// O kod prosi aplikacja (strona go nie dostanie, bo niesie `Origin`); kod działa raz i nie trafia do dziennika. Gdy strona
// straci ciasteczko (usługa ruszyła od nowa), idzie pod `/window/enter`: aplikacja zatrzymuje to wejście i ładuje stronę z
// nowym kodem. Tak samo `/window/folder` = „Choose folder…”: ścieżkę zna tylko aplikacja, strona dostaje numer projektu
// (`__moFolder`).
//
// Strona wie, że stoi w skorupie, z `data-shell="notch"`, i mówi dwie rzeczy (`messageHandlers.notch`): `{field}` przy
// wejściu do pola tekstowego i wyjściu z niego oraz `{close: true}`, gdy panel ma się zamknąć. Aplikacja prosi ją o dwie
// (`__moDo`): Escape, gdy klawisze idą gdzie indziej, i osobę klikniętą w pasie.
//
// Strona, która się zacięła, nie odpowie i sama nie zniknie, więc każde otwarcie sprawdza, czy żyje; bez odpowiedzi staje
// nowa w tym samym miejscu.
import Cocoa
import MOCore
import WebKit

final class FullViewPage: NSObject, WKNavigationDelegate, WKUIDelegate {
  static let handler = "notch"
  static let shellScript = "document.documentElement.dataset.shell = \"notch\";"

  // MARK: reguły bez widoku (testy)

  enum Step: Equatable { case page, newCode, folder, outside(URL), nothing }

  /// Stoi tu tylko strona usługi; `/window/enter` to prośba o nowy kod, `/window/folder` o wybór folderu, kliknięty link
  /// idzie do przeglądarki.
  static func step(_ url: URL?, clicked: Bool, origin: OriginRule = BoardWebConfig.origin) -> Step {
    guard let url else { return .nothing }
    if url.absoluteString == "about:blank" { return .page }
    if origin.matches(url: url) { return ["/window": .page, "/window/enter": .newCode, "/window/folder": .folder][url.path] ?? .nothing }
    return clicked && ["http", "https"].contains(url.scheme?.lowercased() ?? "") ? .outside(url) : .nothing
  }

  /// `load` w adresie zmienia się co ładowanie: przy samym nowym `#kod` WebKit zostałby na stronie, którą ma.
  static func address(code: String, load: Int, base: URL = AppConfig.pageURL) -> URL? {
    URL(string: "/window?\(load)#\(code)", relativeTo: base)?.absoluteURL
  }

  /// Kiedy folder na liście sam się zwija: jak „Quiet after” przy wcięciu, „Never” = nigdy.
  static func listScript(_ quiet: NotchLayout.QuietAfter) -> String {
    "window.__moList={\"quietAfterMs\":\(quiet.ms.map { String(Int($0)) } ?? "null")};"
  }

  static func code(from r: LocalHTTPResult) -> String? {
    guard case let .response(200, body) = r, let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
    return o["code"] as? String
  }

  enum Message: Equatable { case field(Bool), close }

  static func message(_ body: Any) -> Message? {
    guard let o = body as? [String: Any] else { return nil }
    if let on = o["field"] as? Bool { return .field(on) }
    return o["close"] as? Bool == true ? .close : nil
  }

  static let silent = "<body style=\"background:#000;color:#b9b1a8;font:13px -apple-system;margin:14px;-webkit-user-select:none;cursor:default\">"
    + "modularOS isn't answering. Trying again."

  // MARK: strona

  /// To, co stoi w skorupie: strona na czarnym tle.
  let view: FullViewHost
  var web: WKWebView { view.web }
  var onMessage: ((Message) -> Void)?
  /// Strona zaczęła się ładować od nowa (pole tekstowe z niej zniknęło) albo jej proces się skończył.
  var onReload: ((_ died: Bool) -> Void)?
  /// Człowiek właśnie wybrał plik albo folder: strona może wrócić do pola tekstowego.
  var onPicked: (() -> Void)?
  /// Stoi okno wyboru pliku albo folderu (albo zdanie po nim); klik w nim nie jest klikiem poza panelem.
  var asks: Bool { choice != nil || alerting }
  var onAsks: (() -> Void)?
  /// Ile czekać na znak życia zacięcia (s) i ile na odpowiedź na prośbę (testy skracają).
  var patience: TimeInterval = 5
  static let answerWait: TimeInterval = 0.6
  /// Pokazuje okno wyboru (testy odpowiadają, zamiast je pokazywać).
  var pick: (NSOpenPanel, @escaping (URL?) -> Void) -> Void = { p, done in Modals.open(p) { done($0 == .OK ? p.url : nil) } }

  private let daemon: DaemonPoster
  private var loads = 0
  private var asking = false
  /// Próba odłożona, bo strona jest schowana: ruszy przy otwarciu. Na starcie = pierwsze ładowanie.
  private var due = true
  private var open = false
  private var choice: (panel: NSOpenPanel, done: (URL?) -> Void)? { didSet { onAsks?() } }
  private var alerting = false { didSet { onAsks?() } }
  /// Strona z kodem jest w drodze i jeszcze nie stanęła.
  private var loading = false
  /// Numer pytania o życie; odpowiedź albo nowa strona go zmienia.
  private var probe = 0
  /// Aplikacja, w której człowiek był przed wyborem.
  private var before: NSRunningApplication?

  init(daemon: DaemonPoster = LocalDaemonPoster(port: AppConfig.paths.port)) {
    self.daemon = daemon
    view = FullViewHost(web: Self.makeWeb())
    super.init()
    wire()
  }

  private static func makeWeb() -> WKWebView {
    let cfg = WKWebViewConfiguration()
    cfg.websiteDataStore = .nonPersistent()             // ciasteczko nie miesza się z tablicą i znika z aplikacją
    return FullViewWeb(frame: .zero, configuration: cfg)
  }

  private func wire() {
    web.configuration.userContentController.add(Ear(page: self), name: Self.handler)
    web.navigationDelegate = self
    web.uiDelegate = self
  }

  /// Człowiek otworzył pełny widok.
  func shown() {
    open = true
    if due { load() } else { web.evaluateJavaScript(Self.listScript(NotchLayoutStore.shared.value.quietAfter)) }
    probe += 1
    let mine = probe
    web.evaluateJavaScript("1") { [weak self] _, _ in if let self, self.probe == mine { self.probe += 1 } }
    DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [weak self] in
      guard let self, self.open, self.probe == mine else { return }
      self.replace()
    }
  }

  /// Prośba do strony (`__moDo` w `app.ts`). `false` = nie umie, nie ma czego zrobić albo nie odpowiada: aplikacja robi to
  /// wtedy po swojemu.
  func ask(_ what: String, _ who: String? = nil, _ done: @escaping (Bool) -> Void) {
    let args = (try? JSONEncoder().encode([what] + (who.map { [$0] } ?? []))).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    var waits = true
    let end = { (ok: Bool) in
      guard waits else { return }
      waits = false
      done(ok)
    }
    web.evaluateJavaScript("window.__moDo?.(...\(args)) === true") { r, _ in end(r as? Bool == true) }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.answerWait) { end(false) }
  }

  /// Nowa strona na miejscu tej, która nie odpowiada. Jej słowa przepadły razem z nią.
  private func replace() {
    log("pełny widok: strona nie odpowiada, staje nowa")
    probe += 1
    loading = false
    if let p = choice?.panel { chosen(nil); p.cancel(nil) }
    let old = web
    old.navigationDelegate = nil
    old.uiDelegate = nil
    old.configuration.userContentController.removeScriptMessageHandler(forName: Self.handler)
    old.stopLoading()
    view.replace(with: Self.makeWeb())
    wire()
    onReload?(true)
    load()
  }

  /// Pełny widok się zamknął: okno wyboru znika bez odpowiedzi, a nieudane ładowanie czeka na następne otwarcie.
  func hidden() {
    open = false
    if let p = choice?.panel { chosen(nil); p.cancel(nil) }
  }

  /// Strona z nowym kodem, najwyżej jedna prośba naraz.
  func load(after delay: TimeInterval = 0) {
    due = true
    guard open, !asking else { return }
    asking = true
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self else { return }
      guard self.open else { self.asking = false; return }
      self.daemon.postJSON(path: "/api/window/code", body: Data(#"{"for":"window"}"#.utf8), timeoutMs: 5000) { r in
        DispatchQueue.main.async { [weak self] in self?.enter(Self.code(from: r)) }
      }
    }
  }

  private func enter(_ code: String?) {
    asking = false
    loads += 1
    guard let code, let url = Self.address(code: code, load: loads) else {
      web.loadHTMLString(Self.silent, baseURL: nil)
      return load(after: 2)
    }
    // Kod żyje 30 s, więc zamknięty w międzyczasie widok i tak ładuje stronę do końca.
    due = false
    let scripts = web.configuration.userContentController
    scripts.removeAllUserScripts()
    for s in [Self.shellScript, Self.listScript(NotchLayoutStore.shared.value.quietAfter)] {
      scripts.addUserScript(WKUserScript(source: s, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
    web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5))
    // Strona, która zacięła się przy ładowaniu, nigdy nie zgłosi końca.
    loading = true
    let mine = loads
    DispatchQueue.main.asyncAfter(deadline: .now() + 5 + patience) { [weak self] in
      guard let self, self.open, self.loading, self.loads == mine else { return }
      self.replace()
    }
  }

  // MARK: wybór pliku i folderu

  /// Jeden plik albo jeden folder; nil = rezygnacja. Odpowiedź pada dokładnie raz, także przy zamknięciu widoku (WebKit
  /// tego wymaga).
  private func choose(folder: Bool, _ done: @escaping (URL?) -> Void) {
    guard open, choice == nil else { return done(nil) }
    let p = NSOpenPanel()
    p.canChooseFiles = !folder
    p.canChooseDirectories = folder
    p.canCreateDirectories = folder
    p.allowsMultipleSelection = false
    p.prompt = "Choose"
    p.level = NSWindow.Level(NotchPanel.level.rawValue + 1)
    choice = (p, done)
    before = NSWorkspace.shared.frontmostApplication
    pick(p) { [weak self, weak p] url in
      // Spóźniona odpowiedź zamkniętego okna nie rozstrzyga następnego.
      if let self, self.choice?.panel === p { self.chosen(url) }
    }
  }

  private func chosen(_ url: URL?) {
    guard let done = choice?.done else { return }
    choice = nil
    if url != nil { onPicked?() }
    done(url)
  }

  /// Okno wyboru aktywuje modularOS. Bez oddania człowiek pisałby potem donikąd, bo tu żadne okno nie czeka na klawisze.
  private func giveBack() {
    guard let app = before else { return }
    before = nil
    guard !TestRun.isActive, NSApp.isActive, app.processIdentifier != getpid(), !app.isTerminated else { return }
    NSApp.yieldActivation(to: app)
    app.activate(options: [])
  }

  private func chooseFolder() {
    choose(folder: true) { [weak self] url in
      guard let self else { return }
      guard let url else { return self.giveBack() }
      PlusAgentDriver.addProject(url.standardizedFileURL.path, poster: self.daemon) { f in DispatchQueue.main.async { [weak self] in self?.added(f) } }
    }
  }

  private func added(_ folder: WidgetPlusFolder?) {
    defer { giveBack() }
    if let folder {
      onPicked?()
      return web.evaluateJavaScript("window.__moFolder?.(\"\(folder.id)\")")
    }
    alerting = true
    defer { alerting = false }
    let a = NSAlert()
    a.messageText = WidgetPlusCopy.folderFailed
    a.window.level = NSWindow.Level(NotchPanel.level.rawValue + 1)
    Modals.run(a, .folderFailed)
  }

  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
               completionHandler: @escaping ([URL]?) -> Void) {
    choose(folder: false) { [weak self] url in
      completionHandler(url.map { [$0] })
      self?.giveBack()
    }
  }

  // MARK: WebKit

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    switch Self.step(action.request.url, clicked: action.navigationType == .linkActivated) {
    case .page: return decisionHandler(.allow)
    case .newCode: load(after: 1)
    case .folder: chooseFolder()
    case let .outside(url): NSWorkspace.shared.open(url)
    case .nothing: break
    }
    decisionHandler(.cancel)
  }
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if case let .outside(url) = Self.step(action.request.url, clicked: action.navigationType == .linkActivated) { NSWorkspace.shared.open(url) }
    return nil
  }
  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { onReload?(false) }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loading = false
    view.ready = true
  }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
  /// Wejście pod `/window/enter`, które sami zatrzymaliśmy, też tu trafia: wtedy nowy kod jest już w drodze.
  private func failed(_ error: Error) {
    let e = error as NSError
    guard e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled else { return }
    loading = false
    log("pełny widok: brak strony (\(e.code)), ponawiam")
    load(after: 2)
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    loading = false
    view.ready = false                                  // pusty widok WebKit byłby biały
    onReload?(true)
    load(after: 1)
  }
  func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
               type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }

  /// Odbiór wiadomości: WebKit trzyma go mocno, więc strona wisi na nim słabo.
  private final class Ear: NSObject, WKScriptMessageHandler {
    weak var page: FullViewPage?
    init(page: FullViewPage) { self.page = page }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
      guard m.frameInfo.isMainFrame, BoardWebConfig.isBoard(m.frameInfo.securityOrigin), let what = FullViewPage.message(m.body) else { return }
      page?.onMessage?(what)
    }
  }
}

/// Pierwszy klik działa od razu, bez okna kluczowego: panel nie bierze klawiatury, dopóki człowiek nie wejdzie w pole.
final class FullViewWeb: WKWebView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Strona w skorupie. Dopóki nie jest gotowa i odsłonięta, jest przezroczysta i nie przyjmuje myszy: pod nią stoi czerń
/// skorupy, więc nic nie miga.
final class FullViewHost: NSView {
  static let fadeIn = 0.16, fadeOut = 0.09

  private(set) var web: WKWebView
  /// Pierwsza strona (albo zdanie o braku usługi) jest narysowana.
  var ready = false { didSet { if ready != oldValue { settle() } } }
  private(set) var revealed = false
  /// Plik niesiony nad stroną (`FileDropView`): sztuczny ruch myszy z `point` wszedłby jej w przeciąganie.
  var carriesFile = false
  private var still = false
  private var tracking: NSTrackingArea?

  init(web: WKWebView) {
    self.web = web
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = true
    alphaValue = 0
    isHidden = true
    put(web)
  }

  private func put(_ w: WKWebView) {
    w.underPageBackgroundColor = .black
    w.appearance = NSAppearance(named: .darkAqua)
    w.autoresizingMask = [.width, .height]
    w.frame = bounds
    addSubview(w)
  }

  /// Nowa strona na miejscu dawnej; do jej gotowości stoi czerń skorupy.
  func replace(with w: WKWebView) {
    ready = false
    web.removeFromSuperview()
    web = w
    put(w)
  }

  required init?(coder: NSCoder) { nil }

  /// Strona rusza (świeży stan z usługi), zanim ją widać.
  func wake() { isHidden = false }

  func reveal(still: Bool) {
    revealed = true
    self.still = still
    isHidden = false
    settle()
  }

  /// Gaśnie; `still` = od razu.
  func fade(still: Bool) {
    revealed = false
    self.still = still
    settle()
  }

  func sleep() {
    revealed = false
    still = true
    settle()
    isHidden = true
  }

  private func settle() {
    // `title` na stronie ma działać także, gdy pracuje inna aplikacja (domyślnie nie działa). Tylko tu: przy liście, która
    // odświeża się co chwilę, systemowe okienko potrafi zostać na ekranie, więc wiersz objaśnia się sam (`RowHint`).
    window?.allowsToolTipsWhenApplicationIsInactive = revealed
    let to: CGFloat = revealed && ready ? 1 : 0
    guard !still else {
      layer?.removeAllAnimations()
      alphaValue = to
      return
    }
    NSAnimationContext.runAnimationGroup { c in
      c.duration = to > 0 ? Self.fadeIn : Self.fadeOut
      c.timingFunction = CAMediaTimingFunction(name: to > 0 ? .easeOut : .easeIn)
      animator().alphaValue = to
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { revealed && ready ? super.hitTest(point) : nil }

  // MARK: najechanie bez okna kluczowego

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let t = tracking { removeTrackingArea(t) }
    let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
    addTrackingArea(t)
    tracking = t
  }

  /// WebKit śledzi ruch myszy tylko w oknie kluczowym, a i podany wprost pomija bez wciśniętego przycisku. Ten sam ruch
  /// jako przeciąganie dochodzi do strony jak zwykły `pointermove` z `buttons = 0`: nic nie zaznacza i nic nie klika.
  override func mouseMoved(with event: NSEvent) { point(event) }
  /// Wyjście: punkt poza stroną, więc podświetlenie z ostatniego miejsca schodzi.
  override func mouseExited(with event: NSEvent) { point(event) }

  private func point(_ event: NSEvent) {
    guard revealed, ready, !carriesFile, let w = window, !w.isKeyWindow, let e = Self.hover(event) else { return }
    web.mouseDragged(with: e)
  }

  static func hover(_ e: NSEvent) -> NSEvent? {
    NSEvent.mouseEvent(with: .leftMouseDragged, location: e.locationInWindow, modifierFlags: e.modifierFlags, timestamp: e.timestamp,
                       windowNumber: e.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
  }
}
