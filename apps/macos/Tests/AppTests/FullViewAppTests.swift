// Pełny widok przy wcięciu (ROZSTRZYGNIECIA 46): ikona pod listą (wysokość liczona dokładnie, z wierszem „Others” i bez
// niego), strona usługi (adresy, kod, wybór pliku) i jej życie w skorupie: ruch, klawiatura, mysz, zamykanie. Panel testów
// jest przezroczysty, o klawiaturę tylko prosi (`TestRun`), a stronę rysuje prawdziwy WebKit.
import Cocoa
import Testing
@testable import MOCore
@testable import moduleONE

private typealias L = WidgetLineLayout
private let now: Double = 50_000_000

private func model(_ n: Int, quiet: Int = 0) -> WidgetModel {
  let agents = (0..<n + quiet).map {
    WidgetAgent(id: "a\($0)", name: "a\($0)", group: $0 < n ? "working" : "done",
                lastActive: now - ($0 < n ? Double($0) * 1000 : 2 * WidgetQuiet.after), inPlugin: true)
  }
  var s = AgentsSnapshot(now: now, agents: agents)
  s.mine = WidgetMine(visible: agents.map(\.id), others: [])
  s.mine?.unseenKnown = true
  return WidgetModel(snapshot: s)
}

private func body(_ m: WidgetModel, window: Bool, _ i: WidgetInteraction = WidgetInteraction(), link: AgentsLink = .up) -> WidgetLinesBody {
  var r3 = WidgetR3Context()
  r3.window = window
  return WidgetLines.body(model: m, interaction: i, link: link, follow: nil, r3: r3, keepOpen: false)
}

@Suite("Pełny widok · ikona pod listą")
struct OpenWindowIconTests {
  @Test func bezOthersMaSwojWiersz() {
    let was = body(model(3), window: false), b = body(model(3), window: true)
    #expect(b.window && b.ownWindowRow && !was.window && !was.ownWindowRow)
    #expect(b.height == was.height + L.windowRow && b.linesHeight == was.linesHeight)
    let rows: CGFloat = b.lines.map(\.height).reduce(0, +)
    let sum: CGFloat = L.listPadTop + rows + L.windowRow + L.listPadBottom
    #expect(b.height == sum)
  }

  @Test func przyOthersNieDodajeWysokosci() {
    let was = body(model(3, quiet: 2), window: false), b = body(model(3, quiet: 2), window: true)
    #expect(b.window && !b.ownWindowRow && b.more?.count == 2 && b.height == was.height)
    var i = WidgetInteraction()
    i.othersOpen = true
    #expect(body(model(3, quiet: 2), window: true, i).height == body(model(3, quiet: 2), window: false, i).height)
  }

  @Test func pustaIDlugaListaZostajePodSufitem() {
    #expect(body(model(0), window: true).height == body(model(0), window: false).height + L.windowRow)
    let long = body(model(40), window: true), max = L.bodyMax(band: WidgetR3Context().bandHeight)
    #expect(long.linesScrolls && long.height == max && long.linesHeight == max - L.listPadTop - L.listPadBottom - L.windowRow)
  }

  /// Ikona zależy od żywej usługi; nie ma jej też w rozłożonej linii ani w linii samoczynnej.
  @Test func bezUslugiNieMaIkony() {
    #expect(!body(model(3), window: true, link: .down(failures: 3)).window && !body(model(3), window: true, link: .connecting).window)
    #expect(body(model(3), window: true, link: .down(failures: 3)).height == body(model(3), window: false, link: .down(failures: 3)).height)
  }

  @MainActor @Test func wcieciePokazujeIkone() {
    let c = WidgetController()
    c.linkChanged(.up)
    var s = AgentsSnapshot(now: now, agents: [WidgetAgent(id: "a", name: "a", group: "working", lastActive: now, inPlugin: true)])
    s.mine = WidgetMine(visible: ["a"], others: [])
    s.glauka = false
    c.received(s)
    c.toggleKeepOpen()
    #expect(c.viewState.body?.lines?.window == true)
  }
}

private final class FakeDaemon: DaemonPoster, @unchecked Sendable {
  var asked: [String] = []
  /// Odpowiedź na dodanie folderu.
  var folder = #"{"ok":true,"existed":false,"project":{"id":"p_0123abcd","label":"launch"}}"#
  var reply = LocalHTTPResult.response(status: 200, body: Data(#"{"ok":true,"code":"abc_-1","ms":30000}"#.utf8))
  /// Usługa milczy: odpowiedź czeka tu, aż test ją odda.
  var held: [@Sendable (LocalHTTPResult) -> Void]?
  func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
    asked.append("\(path) \(String(decoding: body, as: UTF8.self))")
    if path == "/api/projects/add" { return completion(.response(status: folder.hasPrefix(#"{"ok":true"#) ? 200 : 400, body: Data(folder.utf8))) }
    if held != nil { held?.append(completion) } else { completion(reply) }
  }
}

@MainActor private func wait(_ what: Comment = "", _ ok: () async -> Bool) async throws {
  for _ in 0..<400 where !(await ok()) { try await Task.sleep(for: .milliseconds(20)) }
  try #require(await ok(), what)
}

/// Strona testu mówi do aplikacji tak samo jak prawdziwa (`messageHandlers.notch`).
private let notchPage = """
  <body style="margin:0;background:#000;color:#fff"><textarea id="t" style="position:absolute;left:20px;top:20px;width:300px;height:60px"></textarea>
  <button id="b" style="position:absolute;left:20px;top:120px;width:120px;height:40px">Open</button>
  <div id="s" style="position:absolute;left:20px;top:200px;width:300px;height:100px;overflow:auto"><div style="height:2000px"></div></div>
  <style>button:hover { color: rgb(1, 2, 3) }</style><script>
  window.keys = []; window.clicks = 0;
  const say = (m) => webkit.messageHandlers.notch.postMessage(m), t = document.querySelector('#t');
  const typing = () => setTimeout(() => say({ field: document.activeElement === t }));
  for (const k of ['focusin', 'focusout', 'click']) document.addEventListener(k, typing);
  document.querySelector('#b').onclick = () => { clicks++; t.blur(); };
  document.addEventListener('keydown', (e) => { keys.push(e.key); if (e.key === 'Escape') say({ close: true }); });
  window.ready = 1;
  </script>
  """

@MainActor
@Suite("Pełny widok · strona", .serialized)
struct FullViewPageTests {
  private let origin = OriginRule(scheme: "http", host: "127.0.0.1", port: 47823)

  @Test func tylkoStronaUslugi() throws {
    func step(_ s: String, clicked: Bool = false) -> FullViewPage.Step { FullViewPage.step(URL(string: s), clicked: clicked, origin: origin) }
    #expect(step("http://127.0.0.1:47823/window?3#kod") == .page && step("about:blank") == .page)
    #expect(step("http://127.0.0.1:47823/window/enter") == .newCode)
    #expect(step("http://127.0.0.1:47823/window/folder") == .folder && step("http://127.0.0.1:47823/window/folder/x") == .nothing)
    #expect(step("http://127.0.0.1:47823/", clicked: true) == .nothing, "tablica nie wchodzi do skorupy")
    #expect(step("https://example.com/x", clicked: true) == .outside(try #require(URL(string: "https://example.com/x"))))
    #expect(step("https://example.com/x") == .nothing, "sama strona nie otworzy przeglądarki")
    #expect(step("file:///etc/passwd", clicked: true) == .nothing && FullViewPage.step(nil, clicked: true, origin: origin) == .nothing)
  }

  @Test func adresUstawienieIWiadomosci() throws {
    let base = try #require(URL(string: "http://127.0.0.1:47823/"))
    #expect(FullViewPage.address(code: "abc_-1", load: 2, base: base)?.absoluteString == "http://127.0.0.1:47823/window?2#abc_-1")
    #expect(FullViewPage.listScript(.standard) == "window.__moList={\"quietAfterMs\":14400000};")
    #expect(FullViewPage.listScript(.never) == "window.__moList={\"quietAfterMs\":null};")
    #expect(FullViewPage.message(["field": true]) == .field(true) && FullViewPage.message(["field": false]) == .field(false))
    #expect(FullViewPage.message(["close": true]) == .close && FullViewPage.message(["close": false]) == nil && FullViewPage.message("close") == nil)
  }

  /// Druga strona umowy stoi w `app.ts` usługi: ten sam znacznik, ten sam odbiorca, te same wiadomości i ustawienie listy.
  @Test func stronaMowiTymiSamymiSlowami() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../core/packages/daemon/src/window-page/app.ts").standardizedFileURL
    let page = try String(contentsOf: file, encoding: .utf8)
    #expect(FullViewPage.shellScript == "document.documentElement.dataset.shell = \"notch\";" && page.contains("document.documentElement.dataset.shell === \"notch\""))
    #expect(page.contains("messageHandlers?.\(FullViewPage.handler)?.postMessage(message)") && page.contains("(message: { field: boolean } | { close: true })"))
    for name in ["__moList?.quietAfterMs", "__moFolder = ", "\"/window/enter\"", "\"/window/folder\"", "__moDo = ", "what === \"escape\"", "what !== \"person\""] { #expect(page.contains(name), "\(name)") }
  }

  @Test func kodTylkoZDobrejOdpowiedzi() {
    #expect(FullViewPage.code(from: FakeDaemon().reply) == "abc_-1")
    #expect(FullViewPage.code(from: .response(status: 403, body: Data(#"{"code":"x"}"#.utf8))) == nil)
    #expect(FullViewPage.code(from: .response(status: 200, body: Data("nie".utf8))) == nil)
    #expect(FullViewPage.code(from: .failed(timeout: true)) == nil)
  }

  /// Kod dopiero po otwarciu, jedna prośba naraz; schowana strona o nic nie prosi, a zaległa próba rusza przy otwarciu.
  @Test func schowanaNiczegoNiePonawia() async throws {
    let daemon = FakeDaemon()
    daemon.held = []
    let p = FullViewPage(daemon: daemon)
    #expect(!p.web.configuration.websiteDataStore.isPersistent)
    p.load()
    try await Task.sleep(for: .milliseconds(100))
    #expect(daemon.asked.isEmpty)
    p.shown(); p.load(); p.load()
    try await wait { !daemon.asked.isEmpty }
    p.load()
    try await Task.sleep(for: .milliseconds(100))
    #expect(daemon.asked == [#"/api/window/code {"for":"window"}"#])
    p.hidden()
    daemon.held?.removeFirst()(.failed(timeout: true))   // brak usługi, a widok już schowany
    try await Task.sleep(for: .milliseconds(2_400))
    #expect(daemon.asked.count == 1)
    p.shown()
    try await wait { daemon.asked.count == 2 }
  }

  /// Strona testu w prawdziwym WebKit, bez sieci i bez ekranu: usługa nie oddaje kodu, a wybór odpowiada `pick`.
  private func page(_ html: String, _ daemon: FakeDaemon) async throws -> FullViewPage {
    daemon.held = []
    let p = FullViewPage(daemon: daemon)
    p.pick = { _, _ in Issue.record("wybór nie był spodziewany") }
    p.shown()
    p.web.loadHTMLString(html + "<script>window.ready = 1</script>", baseURL: AppConfig.pageURL.appendingPathComponent("window"))
    try await wait { (try? await p.web.evaluateJavaScript("window.ready")) as? Int == 1 }
    return p
  }

  private static let picker = """
    <input type="file" multiple><script>
    const i = document.querySelector('input'); window.got = [];
    i.onchange = async () => got.push(i.files.length + ' ' + i.files[0].name + ' ' + new Uint8Array(await i.files[0].arrayBuffer()));
    i.oncancel = () => got.push('cancel');
    window.__moFolder = (id) => got.push('folder ' + id);
    </script>
    """

  /// Prawdziwy WebKit: jeden plik, bez folderów, bajty na stronie; rezygnacja i zamknięcie w trakcie niczego nie psują.
  @Test func wyborPliku() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("mo-okno-\(UUID().uuidString).bin")
    try Data([0, 1, 255, 10]).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let w = try await page(Self.picker, FakeDaemon())
    func click() async throws { _ = try await w.web.evaluateJavaScript("i.click(); 1") }
    func got() async -> [String] { (try? await w.web.evaluateJavaScript("got")) as? [String] ?? [] }
    var asked: [NSOpenPanel] = [], answer: ((URL?) -> Void)?, picked = 0
    w.onPicked = { picked += 1 }
    w.pick = { p, done in
      #expect(p.canChooseFiles && !p.canChooseDirectories && !p.allowsMultipleSelection && p.level > NotchPanel.level)
      asked.append(p)
      answer = done
    }
    try await click()
    try await wait { asked.count == 1 }
    #expect(w.asks)
    answer?(nil)
    #expect(!w.asks && picked == 0)
    try await click()
    try await wait { asked.count == 2 }
    answer?(file)
    answer?(file)                                        // druga odpowiedź: nic (WebKit skończyłby aplikację)
    try await wait { await got().contains("1 \(file.lastPathComponent) 0,1,255,10") }
    #expect(picked == 1)
    try await click()
    try await wait { asked.count == 3 }
    let late = answer
    w.hidden()                                           // zamknięcie w trakcie wyboru: strona dostaje rezygnację
    #expect(!w.asks)
    w.shown()
    try await click()
    try await wait { asked.count == 4 }
    late?(file)                                          // odpowiedź zamkniętego wyboru nie rozstrzyga nowego
    #expect(w.asks && picked == 1)
    answer?(nil)
  }

  /// `/window/folder`: ścieżka idzie z aplikacji do usługi, na stronę wraca sam numer projektu.
  @Test func wyborFolderu() async throws {
    let daemon = FakeDaemon(), w = try await page(Self.picker, daemon), folder = URL(fileURLWithPath: "/private/tmp/mo-okno-folder")
    func ask() async throws { _ = try await w.web.evaluateJavaScript("location.assign('/window/folder'); 1") }
    func got() async -> [String] { (try? await w.web.evaluateJavaScript("got")) as? [String] ?? [] }
    let added = { daemon.asked.filter { $0.hasPrefix("/api/projects/add") } }
    var answers: [URL?] = [nil, folder, folder], asked = 0
    w.pick = { p, done in
      #expect(!p.canChooseFiles && p.canChooseDirectories && !p.allowsMultipleSelection)
      asked += 1
      done(answers.removeFirst())
    }
    try await ask()
    try await wait { asked == 1 }
    try await ask()
    try await wait { await got() == ["folder p_0123abcd"] }
    #expect(added() == [#"/api/projects/add {"cwd":"\/private\/tmp\/mo-okno-folder"}"#], "rezygnacja niczego nie dodaje")
    // Usługa odmawia: strona nic nie dostaje, a człowiek widzi zdanie.
    daemon.folder = #"{"ok":false,"error":"bad-path","reason":"sensitive"}"#
    let was = Modals.skipped.count
    try await ask()
    try await wait { Modals.skipped.count > was }
    #expect(Modals.skipped.last == .folderFailed && added().count == 2 && !w.asks)
    #expect(await got() == ["folder p_0123abcd"], "ta sama strona stoi dalej")
  }

  /// Wybór nie idzie przez pętlę modalną ani przez rejestr okien, więc nie stawia ikony w Docku.
  @Test func wyborBezOkna() {
    let was = Modals.skipped.count
    var answer: NSApplication.ModalResponse?
    Modals.open(NSOpenPanel()) { answer = $0 }
    #expect(answer == .abort && Modals.skipped.count == was + 1 && Modals.skipped.last == .openPanel)
  }

  /// Pełny widok otwiera tylko klik w ikonę i niesiony plik; żadnego osobnego okna.
  @Test func nieOtwieraSieSamo() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/moduleONE").standardizedFileURL
    let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
    func lines(_ what: String) throws -> [String] {
      try files.filter { $0.pathExtension == "swift" }.flatMap { f in
        try String(contentsOf: f, encoding: .utf8).split(separator: "\n").filter { $0.contains(what) }.map { "\(f.lastPathComponent):\($0.trimmingCharacters(in: .whitespaces))" }
      }
    }
    #expect(try lines("toggleFullView()") == ["WidgetController.swift:a.window = { [weak self] in self?.toggleFullView() }",
      "WidgetController.swift:private func toggleFullView() { machine.full ? closeFullView(toList: true) : openFullView() }"])
    #expect(try lines("openFullView()").count == 3 && lines("openForFile()").count == 3)
    #expect(try lines("AgentsWindow").isEmpty)
  }
}

@MainActor
@Suite("Pełny widok · w skorupie", .serialized)
struct FullViewNotchTests {
  /// Prawdziwy panel (przezroczysty, bez klawiatury: `TestRun`), kontroler i strona w WebKit; usługa milczy.
  @MainActor fileprivate final class Rig {
    let c = WidgetController(), panel = NotchPanel(), daemon = FakeDaemon()
    let g: NotchGeometry
    var page: FullViewPage { c.fullPage! }
    lazy var acts = c.makeActions()

    init(agents: Int = 3, still: Bool = true) throws {
      let s = NotchScreenInfo(displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                              auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32), auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32))
      g = try #require(NotchGeometry(screen: s))
      daemon.held = []
      c.makeFullPage = { [daemon] in FullViewPage(daemon: daemon) }
      c.reduceMotion = { still }
      c.linkChanged(.up)
      c.received(Self.snapshot(agents))
      panel.shell.contentHeight = 982
      panel.shell.install(content: WidgetHostingView(rootView: WidgetHostRoot(store: c.store, actions: c.makeActions())))
      c.useGeometryForTests(g, panel: panel)
    }

    static func snapshot(_ n: Int, asks: Bool = false) -> AgentsSnapshot {
      var list = (0..<n).map { WidgetAgent(id: "a\($0)", name: "a\($0)", group: "working", lastActive: now - Double($0) * 1000, inPlugin: true) }
      if asks {
        list[0].group = "needs"
        list[0].permission = WidgetPermission(tool: "Bash", command: "ls", requestId: "p1")
      }
      var s = AgentsSnapshot(now: now, agents: list)
      s.mine = WidgetMine(visible: list.map(\.id), others: [], pins: [:])
      s.asks = list.compactMap { a in a.permission.map { WidgetAsk(id: a.id, key: $0.requestId ?? a.id) } }
      s.glauka = false
      return s
    }

    func list() { if !c.machine.isPinned { c.toggleKeepOpen() } }
    var shell: CGRect { panel.shellOnScreen }

    /// Pełny widok ze stroną testu w środku.
    func open() async throws {
      acts.window()
      #expect(c.machine.reason == .full)
      page.web.loadHTMLString(notchPage, baseURL: AppConfig.pageURL.appendingPathComponent("window"))
      try await wait("strona wstała") { (try? await self.page.web.evaluateJavaScript("window.ready")) as? Int == 1 && self.page.view.ready }
    }

    func js(_ s: String) async throws -> Any? { try await page.web.evaluateJavaScript(s) }

    /// Mysz na stronie: punkt strony (y w dół) → okno.
    func inWindow(_ x: CGFloat, _ y: CGFloat) -> CGPoint { page.view.convert(CGPoint(x: x, y: page.view.bounds.height - y), to: nil) }
    func mouse(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
      NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                         context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0)!
    }
    func click(_ x: CGFloat, _ y: CGFloat) {
      panel.sendEvent(mouse(.leftMouseDown, inWindow(x, y)))
      panel.sendEvent(mouse(.leftMouseUp, inWindow(x, y)))
    }
    func key(_ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = [], held: Bool = false) -> NSEvent {
      NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                       context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: held, keyCode: code)!
    }
    /// Klik w pole strony, aż panel poprosi o klawiaturę.
    func type() async throws {
      click(60, 40)
      try await wait("pole ma klawiaturę") { self.panel.acceptsKeys }
    }
    func done() { panel.orderOut(nil) }
  }

  @Test func rosnieZListyIWraca() async throws {
    let r = try Rig()
    r.list()
    let list = r.shell, top = r.panel.frame, wings = r.c.store.canvas
    try await r.open()
    #expect(r.shell == r.g.fullShell(left: r.g.wingWidth(r.c.viewState.leftWing), right: r.g.wingWidth(r.c.viewState.rightWing)))
    #expect(r.shell.contains(list) && r.shell.maxY == list.maxY && r.panel.frame.minX == top.minX && r.panel.frame.width == top.width)
    let now = r.c.store.canvas
    #expect(now.leftWingX == wings.leftWingX && now.rightWingX == wings.rightWingX && now.rightWing == wings.rightWing, "pas stoi")
    #expect(r.page.view.superview === r.panel.shell && r.page.view.revealed && r.page.view.alphaValue == 1)
    #expect(r.page.view.frame.offsetBy(dx: r.panel.frame.minX, dy: r.panel.frame.minY) == r.g.fullPage(inShell: r.shell))
    #expect(r.c.store.full && r.c.viewState.body == nil && r.c.shownCard == nil)
    r.acts.window()                                      // ta sama ikona
    #expect(!r.c.machine.full && r.c.keepOpen && r.shell == list && r.page.view.isHidden && !r.c.store.full)
    #expect(r.c.viewState.body?.lines?.window == true)
  }

  /// Ruch: strona wchodzi dopiero na rozrośniętej skorupie i gaśnie, zanim ta zacznie się zwężać.
  @Test func stronaNieWystajePozaKsztalt() async throws {
    let r = try Rig(still: false)
    r.list()
    let list = r.shell
    r.acts.window()
    #expect(!r.page.view.revealed && r.page.view.alphaValue == 0 && !r.page.view.isHidden)
    r.page.web.loadHTMLString(notchPage, baseURL: AppConfig.pageURL.appendingPathComponent("window"))
    try await wait { r.page.view.revealed && r.page.view.ready && r.page.view.alphaValue == 1 }
    let full = r.shell
    r.acts.window()
    #expect(r.shell == full && !r.page.view.revealed, "najpierw gaśnie strona")
    r.acts.window()                                      // drugi klik w trakcie nic nie zmienia
    try await wait { !r.c.machine.full }
    #expect(r.page.view.isHidden && r.shell == list)
  }

  @Test func zyjeMiedzyOtwarciami() async throws {
    let r = try Rig()
    r.list()
    try await r.open()
    _ = try await r.js("t.value = 'zaczęte słowa'; document.querySelector('#s').scrollTop = 321; 1")
    let web = r.page.web
    r.acts.window()
    r.acts.window()
    #expect(r.page.web === web && r.page.view.revealed)
    #expect(try await r.js("t.value + document.querySelector('#s').scrollTop") as? String == "zaczęte słowa321")
    #expect(r.daemon.asked.count <= 1, "ponowne otwarcie nie ładuje strony od nowa")
  }

  @Test func schowanaJestNiewidocznaDlaStrony() async throws {
    let r = try Rig()
    r.panel.show()
    defer { r.done() }
    r.list()
    try await r.open()
    // Panel testów jest przezroczysty, więc system liczy go jako zasłonięty; test wyłącza tylko to jedno sprawdzenie.
    let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
    try #require(r.page.web.responds(to: occlusion))
    unsafeBitCast(r.page.web.method(for: occlusion), to: (@convention(c) (AnyObject, Selector, Bool) -> Void).self)(r.page.web, occlusion, false)
    (r.page.view.isHidden, r.page.view.isHidden) = (true, false)   // WebKit liczy stan od nowa
    try await wait("widoczna") { (try? await r.js("document.hidden")) as? Bool == false }
    #expect(try await r.js("document.documentElement.dataset.shell ?? '-'") as? String == "-", "znacznik daje skrypt przy ładowaniu z usługi")
    r.acts.window()
    try await wait("schowana") { (try? await r.js("document.hidden")) as? Bool == true }
  }

  // MARK: klawiatura

  @Test func otwarcieIKlikObokPolaNieBiorąKlawiatury() async throws {
    let r = try Rig()
    r.panel.show()
    defer { r.done() }
    r.list()
    try await r.open()
    _ = try await r.js("t.focus(); 1")                   // strona sama wchodzi w pole
    try await Task.sleep(for: .milliseconds(100))
    #expect(!r.panel.acceptsKeys)
    r.click(60, 140)                                     // przycisk
    try await wait { (try? await r.js("clicks")) as? Int == 1 }
    try await Task.sleep(for: .milliseconds(100))
    #expect(!r.panel.acceptsKeys && !r.panel.canBecomeKey)
  }

  @Test func klawiaturaTylkoNaCzasPolaIZawszeOddana() async throws {
    let r = try Rig()
    r.panel.show()
    defer { r.done() }
    r.list()
    try await r.open()
    try await r.type()
    #expect(r.panel.canBecomeKey && r.panel.firstResponder === r.page.web)

    r.panel.resignKey()                                  // klik w inną aplikację
    #expect(!r.panel.acceptsKeys && r.panel.firstResponder !== r.page.web && r.c.machine.full)
    _ = try await r.js("t.blur(); t.focus(); 1")
    try await Task.sleep(for: .milliseconds(100))
    try await r.type()

    r.click(60, 140)                                     // wyjście z pola: po chwili klawiatura wraca
    try await wait { !r.panel.acceptsKeys }

    try await r.type()
    r.c.pressedOutside(.leftMouseDown, at: CGPoint(x: 20, y: 20))
    #expect(!r.panel.acceptsKeys && r.c.machine.full, "samo wciśnięcie poza panelem już oddaje klawiaturę")

    try await r.type()
    r.acts.window()
    #expect(!r.panel.acceptsKeys && !r.c.machine.full)
  }

  @Test func klawiszeDochodzaDoPola() async throws {
    let r = try Rig()
    r.panel.show()
    defer { r.done() }
    r.list()
    try await r.open()
    try await r.type()
    r.panel.swallowsReturn = true                        // dawny stan karty nie może zjeść Entera strony
    for e in [r.key(0, "a"), r.key(0, "ą", .option), r.key(36, "\r"), r.key(36, "\r", held: true)] { r.panel.sendEvent(e) }
    try await wait("klawisze na stronie") { ((try? await r.js("keys")) as? [String])?.filter { $0 == "Enter" }.count == 2 }
    #expect(try await r.js("t.value") as? String == "aą\n\n")
    #expect(r.panel.performKeyEquivalent(with: r.key(0, "a", .command)))
    try await wait("⌘A") { (try? await r.js("t.selectionEnd - t.selectionStart")) as? Int == 4 }
    r.panel.sendEvent(r.key(7, "z"))
    try await wait("zaznaczenie zastąpione") { (try? await r.js("t.value")) as? String == "z" }
    #expect(r.panel.performKeyEquivalent(with: r.key(6, "z", .command)))
    try await wait("⌘Z") { (try? await r.js("t.value")) as? String == "aą\n\n" }
  }

  @Test func escapeZamykaGdyStronaNieMaNicWlasnego() async throws {
    let r = try Rig()
    r.panel.show()
    defer { r.done() }
    r.list()
    r.c.toggleKeepOpen()                                 // lista bez „Keep open”
    r.acts.window()
    r.page.web.loadHTMLString(notchPage, baseURL: AppConfig.pageURL.appendingPathComponent("window"))
    try await wait { r.page.view.ready }
    try await r.type()
    r.panel.sendEvent(r.key(53, "\u{1b}"))
    try await wait { !r.c.machine.full }
    #expect(r.c.viewState.presentation == .resting && !r.panel.acceptsKeys)
  }

  /// Bez pola tekstowego klawisze idą do innej aplikacji: Escape bierze cały system, ale tylko na ten czas. Test go nie
  /// rejestruje (`TestRun`), a naciśnięcie podaje wprost.
  @Test func escapeGdyKlawiszeIdaGdzieIndziej() async throws {
    let r = try Rig()
    r.panel.show()
    defer { r.done() }
    r.list()
    r.c.toggleKeepOpen()
    #expect(!r.c.takesEscape)
    try await r.open()
    #expect(r.c.takesEscape && !r.panel.acceptsKeys)
    try await r.type()
    #expect(!r.c.takesEscape, "człowiek pisze: klawisz jest strony")
    r.panel.resignKey()
    #expect(r.c.takesEscape)
    r.page.pick = { _, _ in }
    _ = try await r.js("location.assign('/window/folder'); 1")
    try await wait { r.page.asks }
    #expect(!r.c.takesEscape, "okno wyboru zamyka się swoim Escape")
    r.page.hidden()
    #expect(r.c.takesEscape)
    r.page.shown()
    // Strona cofa coś swojego: panel zostaje.
    _ = try await r.js("window.asked = []; window.__moDo = (...a) => { asked.push(a.join()); return true; }; 1")
    r.c.escapePressed()
    try await wait { ((try? await r.js("asked")) as? [String]) == ["escape"] }
    try await Task.sleep(for: .milliseconds(700))
    #expect(r.c.machine.full && r.c.takesEscape)
    // Strona nie umie: zamyka aplikacja.
    _ = try await r.js("delete window.__moDo; 1")
    r.c.escapePressed()
    try await wait { !r.c.machine.full }
    #expect(!r.c.takesEscape && r.c.viewState.presentation == .resting)
  }

  /// Zacięta strona nie zatrzymuje człowieka: Escape i tak zamyka, a następne otwarcie stawia nową.
  @Test func zacietaStronaUstepujeNowej() async throws {
    let r = try Rig()
    r.list()
    r.c.toggleKeepOpen()
    try await r.open()
    weak var old = r.page.web
    let pid = try #require(r.page.web.value(forKey: "_webProcessIdentifier") as? Int32)
    r.page.patience = 0.4
    r.page.web.evaluateJavaScript("for (;;) {}") { _, _ in }
    try await Task.sleep(for: .milliseconds(100))
    r.c.escapePressed()
    try await wait("Escape zamyka") { !r.c.machine.full }
    r.acts.window()
    #expect(r.page.web === old && r.page.view.ready)
    try await wait("nowa strona") { r.page.web !== old }
    #expect(r.page.web.superview === r.page.view && r.page.web.frame == r.page.view.bounds && old?.superview == nil && !r.page.view.ready)
    #expect(r.c.machine.full && r.c.takesEscape)
    // Nowa działa jak pierwsza, a żywa nie jest wymieniana przy następnym otwarciu.
    r.page.web.loadHTMLString(notchPage, baseURL: AppConfig.pageURL.appendingPathComponent("window"))
    try await wait("wstała") { (try? await r.js("window.ready")) as? Int == 1 && r.page.view.ready }
    let next = r.page.web
    r.acts.window()
    r.acts.window()
    try await Task.sleep(for: .milliseconds(700))
    #expect(r.page.web === next)
    for _ in 0..<40 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(500)) }
    #expect(kill(pid, 0) != 0 && old == nil, "zacięty proces nie zostaje i nie grzeje Maca")
  }

  // MARK: zdania pod stroną

  @Test func kartaAplikacjiINotkaPodStrona() async throws {
    let r = try Rig()
    r.c.appAskSchedule = { _ in }
    r.c.appAsks.canShow = { true }
    r.list()
    r.c.toggleKeepOpen()
    try await r.open()
    #expect(r.c.store.fullNote == nil)
    let ask = AppAsk(id: "a1", from: AppOpsCaller(sid8: "sess0001", agent: .claude, folder: "site"), spec: AgentOperations.spec(.remoteAccess))
    var got: [AppAskAnswer] = []
    r.c.ask(ask) { got.append($0) }
    #expect(r.c.machine.reason == .full && r.c.store.fullNote == FullViewNote(text: AgentCopy.caller(.claude), asks: true))
    r.acts.showFile("/private/tmp/mo-nie-ma-\(UUID().uuidString)")
    #expect(r.c.machine.full && r.c.store.fullNote == FullViewNote(text: EngineLink.fileGone), "powód po kliknięciu nie zamyka widoku")
    try await wait("notka znika, karta zostaje") { r.c.store.fullNote?.asks == true }
    r.acts.showAsk()
    #expect(!r.c.machine.full && r.c.store.fullNote == nil && got.isEmpty)
    #expect(r.c.viewState.body?.lines?.open != nil, "karta stoi na wcięciu")
    #expect(!r.c.appAsks.queue.armed(nowMs: r.c.appAsks.now()), "przycisk zgody uzbraja się od chwili, gdy kartę widać")
  }

  // MARK: mysz

  @Test func myszNaStronieIPozaKsztaltem() async throws {
    let r = try Rig()
    r.panel.show()
    defer { r.done() }
    r.list()
    try await r.open()
    var gestures = 0
    r.panel.onGesture = { _, _ in gestures += 1; return true }
    r.click(60, 140)
    try await wait("klik") { (try? await r.js("clicks")) as? Int == 1 }
    #expect(gestures == 0, "gesty pasa nie biorą zdarzeń strony")
    r.page.view.mouseMoved(with: r.mouse(.mouseMoved, r.inWindow(60, 140)))
    try await wait("najechanie") { (try? await r.js("getComputedStyle(document.querySelector('#b')).color")) as? String == "rgb(1, 2, 3)" }
    #expect(try await r.js("clicks") as? Int == 1)
    let out = try #require(NSEvent.enterExitEvent(with: .mouseExited, location: r.inWindow(60, -200), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: r.panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
    r.page.view.mouseExited(with: out)
    try await wait("zejście") { (try? await r.js("document.querySelector('button:hover') === null")) as? Bool == true }
    #expect(try await r.js("String(getSelection())") as? String == "", "przesuwanie niczego nie zaznacza")
    // Pas nad stroną dalej bierze gesty; rogi i miejsce poza skorupą przepuszczają kliknięcia.
    r.panel.sendEvent(r.mouse(.leftMouseDown, CGPoint(x: r.panel.frame.width / 2, y: r.panel.frame.height - 10)))
    #expect(gestures == 1)
    let s = r.shell
    #expect(!r.panel.mouseArea(contains: CGPoint(x: s.minX + 1, y: s.minY + 1)) && !r.panel.mouseArea(contains: CGPoint(x: s.minX - 5, y: s.midY)))
    #expect(!r.panel.shell.pageTakes(CGPoint(x: 1, y: r.panel.frame.height / 2)))
    #expect(r.panel.shell.pageTakes(r.inWindow(300, 300)))
  }

  @Test func klikPozaPanelemZamykaAPlikINajechanieNie() async throws {
    let r = try Rig()
    r.list()
    r.c.toggleKeepOpen()
    try await r.open()
    r.c.pressedOutside(.leftMouseDown, at: CGPoint(x: 20, y: 20))
    r.c.pressedOutside(.leftMouseUp, at: CGPoint(x: 700, y: 600))   // plik niesiony na stronę
    #expect(r.c.machine.full)
    let on = CGPoint(x: r.shell.midX, y: r.shell.midY)   // okienko systemu nad stroną
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp, .rightMouseDown] { r.c.pressedOutside(t, at: on) }
    #expect(r.c.machine.full)
    r.page.pick = { _, _ in }
    _ = try await r.js("location.assign('/window/folder'); 1")
    try await wait { r.page.asks }
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { r.c.pressedOutside(t, at: CGPoint(x: 20, y: 20)) }
    #expect(r.c.machine.full, "klik w oknie wyboru pliku nie zamyka")
    r.acts.window()
    #expect(!r.page.asks && !r.c.machine.full, "zamknięcie kończy też wybór")
    r.acts.window()
    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { r.c.pressedOutside(t, at: CGPoint(x: 20, y: 20)) }
    #expect(!r.c.machine.full && r.c.viewState.presentation == .resting)
  }

  // MARK: kolejność

  /// Pytanie, które przyszło w trakcie, nie podmienia pełnego widoku i czeka na jego zamknięcie.
  @Test func pytanieCzekaNaZamkniecie() async throws {
    let r = try Rig()
    r.c.received(Rig.snapshot(3))
    r.list()
    r.c.toggleKeepOpen()
    try await r.open()
    r.c.received(Rig.snapshot(3, asks: true))
    #expect(r.c.machine.reason == .full && r.c.viewState.body == nil && r.c.shownCard == nil && r.c.hasAutoLine)
    r.c.closeFullView(toList: false)
    #expect(!r.c.machine.full && r.c.viewState.body?.lines?.open?.row.id == "a0", "karta pokazuje się po zamknięciu")
  }

  /// Odpowiedź padła w pełnym widoku: po zamknięciu nic już nie wraca do tego pytania.
  @Test func odpowiedzWPelnymWidokuKonczyPytanie() async throws {
    let r = try Rig()
    r.list()
    r.c.toggleKeepOpen()
    try await r.open()
    r.c.received(Rig.snapshot(3, asks: true))
    #expect(r.c.hasAutoLine)
    r.c.received(Rig.snapshot(3))
    r.c.closeFullView(toList: false)
    #expect(!r.c.machine.full && r.c.viewState.presentation == .resting && !r.c.hasAutoLine)
  }

  @Test func otwarcieRozmowyIZmianaEkranuZamykaja() async throws {
    let r = try Rig()
    r.list()
    try await r.open()
    r.c.collapseAfterJumpPublic()
    #expect(!r.c.machine.full && r.c.keepOpen, "„Keep open” zostawia listę")
    r.acts.window()
    r.c.collapse()                                       // tą drogą idą też zniknięcie ekranu i wyłączone wcięcie
    #expect(!r.c.machine.full && r.page.view.isHidden && r.c.viewState.presentation == .resting)
  }

  /// Menu „Show agents” nie zamienia pełnego widoku na listę, a tryb dopasowania go zamyka.
  @Test func menuINastawyWciecia() async throws {
    let r = try Rig()
    r.list()
    try await r.open()
    r.c.showAgentsFromMenu()
    defer { r.done() }
    #expect(r.c.machine.full)
    let m = CustomizeNotchModel(store: NotchLayoutStore(storage: nil))
    #expect(r.c.enterCustomize(m) && !r.c.machine.full && r.page.view.isHidden && !r.c.store.full)
    r.c.exitCustomize()
  }
}

/// Przeciąganie podane wprost, bez myszy: punkt okna i schowek o własnej nazwie.
private final class FakeDrag: NSObject, NSDraggingInfo {
  let window: NSWindow
  let draggingPasteboard = NSPasteboard.withUniqueName()
  var draggingLocation: NSPoint = .zero
  init(_ w: NSWindow, _ what: [NSPasteboardWriting]) {
    window = w
    super.init()
    draggingPasteboard.clearContents()
    draggingPasteboard.writeObjects(what)
  }
  var draggingDestinationWindow: NSWindow? { window }
  let draggingSourceOperationMask: NSDragOperation = [.copy, .generic]
  var draggedImageLocation: NSPoint { draggingLocation }
  var draggedImage: NSImage? { nil }
  var draggingSource: Any? { nil }
  let draggingSequenceNumber = 7
  var draggingFormation: NSDraggingFormation = .default
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  var springLoadingHighlight: NSSpringLoadingHighlight { .none }
  func slideDraggedImage(to p: NSPoint) {}
  func resetSpringLoading() {}
  func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                              using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

private let dropPage = """
  <body style="margin:0;background:#000"><div id="ann" style="position:absolute;left:20px;top:20px;width:300px;height:60px"></div><script>
  window.said = []; const ann = document.querySelector('#ann');
  document.addEventListener('dragover', (e) => { e.preventDefault(); e.dataTransfer.dropEffect = ann.contains(e.target) ? 'copy' : 'none'; });
  ann.addEventListener('dragenter', () => said.push('enter')); ann.addEventListener('dragleave', () => said.push('leave'));
  document.addEventListener('drop', async (e) => { e.preventDefault(); const f = e.dataTransfer.files[0]; said.push('drop ' + e.dataTransfer.files.length + ' ' + f.name + ' ' + await f.text()); });
  window.ready = 1;
  </script>
  """

/// Plik niesiony na wcięcie (ROZSTRZYGNIECIA 49): prawdziwy panel, prawdziwy WebKit, cel wybiera AppKit.
@MainActor
@Suite("Pełny widok · niesiony plik", .serialized)
struct FullViewFileTests {
  @MainActor private final class Carry {
    let r: FullViewNotchTests.Rig, drag: FakeDrag, file: URL
    var files: FileDropView { r.panel.shell.files }
    var full: Bool { r.c.machine.full }

    init(_ r: FullViewNotchTests.Rig) throws {
      self.r = r
      r.c.tourUp = { false }
      file = FileManager.default.temporaryDirectory.appendingPathComponent("mo-plan-\(UUID().uuidString).txt")
      try Data("plan".utf8).write(to: file)
      drag = FakeDrag(r.panel, [file as NSURL])
      files.pressed = { false }
    }
    deinit { try? FileManager.default.removeItem(at: file) }

    /// Środek pasa, czyli wcięcie.
    var notch: CGPoint { CGPoint(x: r.shell.midX - r.panel.frame.minX, y: r.panel.frame.height - 10) }
    var outside: CGPoint { CGPoint(x: r.panel.frame.width / 2, y: -300) }

    /// AppKit szuka celu tak samo jak przy prawdziwym przeciąganiu.
    func target(_ d: FakeDrag? = nil) -> AnyObject? {
      let s = NSSelectorFromString("_findDragTargetFrom:")
      return unsafeBitCast(r.panel.method(for: s), to: (@convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?).self)(r.panel, s, d ?? drag)
    }

    func enter(_ p: CGPoint) { drag.draggingLocation = p; _ = files.draggingEntered(drag) }
    func move(_ p: CGPoint) -> NSDragOperation { drag.draggingLocation = p; return files.draggingUpdated(drag) }
    func leave() { drag.draggingLocation = outside; files.draggingExited(drag) }
    func end(_ p: CGPoint) { drag.draggingLocation = p; files.draggingEnded(drag) }

    /// Plik staje nad wcięciem i otwiera widok.
    func open() async throws {
      enter(notch)
      try await wait("widok dla pliku") { self.full }
    }
    func load() async throws {
      r.page.web.loadHTMLString(dropPage, baseURL: AppConfig.pageURL.appendingPathComponent("window"))
      try await wait("strona wstała") { (try? await self.r.js("window.ready")) as? Int == 1 && self.r.page.view.ready }
    }
    func said() async -> [String] { (try? await r.js("said")) as? [String] ?? [] }
  }

  @Test func plikMaJedenCelATekstIdzieDoStrony() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    r.panel.show()
    defer { r.done() }
    let text = FakeDrag(r.panel, ["plan" as NSString]), link = FakeDrag(r.panel, [URL(string: "https://example.com")! as NSURL])
    for d in [k.drag, text, link] { d.draggingLocation = k.notch }
    #expect(k.target() === k.files, "w spoczynku plik ma cel")
    #expect(k.target(text) == nil && k.target(link) == nil, "tekst i link niczego nie otwierają")
    try await k.open()
    try await k.load()
    let on = r.inWindow(60, 40)
    for d in [k.drag, text] { d.draggingLocation = on }
    #expect(k.target() === k.files && k.target(text) === r.page.web)
    #expect(r.panel.shell.hitTest(on)?.isDescendant(of: r.page.view) == true, "zwykła mysz omija cel pliku")
    k.end(k.outside)
  }

  /// Panel urósł pod nieruchomą myszą: strona dostaje plik z samego powtórzenia, a upuszczenie dochodzi z bajtami.
  @Test func plikBezRuchuDochodziNaStrone() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    r.panel.show()
    defer { r.done() }
    r.list()
    let still = CGPoint(x: r.shell.midX - 160, y: r.shell.maxY - r.g.bandHeight - 30)   // na liście, pod pasem
    k.enter(r.panel.convertPoint(fromScreen: still))
    #expect(k.move(r.panel.convertPoint(fromScreen: still)) == [])
    try await wait("widok") { k.full }
    try await k.load()
    _ = try await r.js("ann.style.cssText = 'position:absolute;inset:0 0 100px 0'; 1")
    let p = r.panel.convertPoint(fromScreen: still)
    try await wait("strona przyjmuje") { k.move(p) == .copy }
    #expect(await k.said() == ["enter"] && r.page.view.carriesFile)
    #expect(k.target() === k.files, "cel się nie zmienił, więc AppKit nie odrzuci upuszczenia")
    #expect(k.files.prepareForDragOperation(k.drag) && k.files.performDragOperation(k.drag))
    k.end(p)
    try await wait("plik na stronie") { await k.said().last == "drop 1 \(k.file.lastPathComponent) plan" }
    #expect(k.full && !r.page.view.carriesFile, "po upuszczeniu widok zostaje")
  }

  @Test func obokOsobyNicNiePrzyjmuje() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    r.panel.show()
    defer { r.done() }
    try await k.open()
    try await k.load()
    try await wait { k.move(r.inWindow(60, 40)) == .copy }
    try await wait { k.move(r.inWindow(60, 300)) == [] }
    try await wait { await k.said() == ["enter", "leave"] }
    try await wait { k.move(r.inWindow(60, 40)) == .copy }
    #expect(k.move(k.notch) == [], "pas niczego nie przyjmuje")
    try await wait("strona wie, że plik zjechał") { await k.said() == ["enter", "leave", "enter", "leave"] }
    k.leave()
    k.end(k.notch)
    #expect(k.full, "puszczony nad panelem obok osoby")
  }

  @Test func koniecPozaPanelemZamyka() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    try await k.open()
    k.leave()
    #expect(k.full, "samo wyjście jeszcze niczego nie kończy")
    k.end(k.outside)
    #expect(!k.full && r.c.viewState.presentation == .resting, "sesja nigdy nie weszła na stronę")

    try await k.open()                                   // Escape nad panelem: przycisk dalej wciśnięty
    k.files.pressed = { true }
    k.end(k.notch)
    #expect(!k.full)
    k.files.pressed = { false }

    try await k.open()                                   // puszczony przycisk przychodzi przed AppKit
    k.leave()
    r.c.pressedOutside(.leftMouseUp, at: CGPoint(x: 20, y: 20))
    #expect(!k.full)
    k.end(k.outside)

    try await k.open()
    r.c.pressedOutside(.leftMouseUp, at: CGPoint(x: r.shell.midX, y: r.shell.midY))
    k.end(k.outside)                                     // spóźniony sygnał AppKit, mysz już gdzie indziej
    #expect(k.full)
  }

  @Test func widokCzlowiekaZostaje() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    r.list()
    r.acts.window()
    #expect(k.full && r.c.takesEscape)
    k.enter(k.notch)
    #expect(!r.c.takesEscape, "Escape przerywa przeciąganie")
    k.leave()
    k.end(k.outside)
    #expect(k.full && r.c.takesEscape)
  }

  @Test func przejazdNieOtwiera() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    k.enter(k.notch)
    k.leave()
    try await Task.sleep(for: .milliseconds(WidgetEntryGate.dwellMs + 80))
    #expect(!k.full)
    k.end(k.outside)
  }

  /// Rzecz zaczęta przez człowieka wygrywa; brak usługi też.
  @Test func nieZamykaTegoCoCzlowiekZaczal() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    r.list()
    func stays(_ what: Comment) async throws {
      k.enter(k.notch)
      try await Task.sleep(for: .milliseconds(WidgetEntryGate.dwellMs + 80))
      #expect(!k.full, what)
      k.leave()
      k.end(k.outside)
    }
    r.c.appAskSchedule = { _ in }
    r.c.appAsks.canShow = { true }
    var got: [AppAskAnswer] = []
    r.c.ask(AppAsk(id: "a1", from: AppOpsCaller(sid8: "sess0001", agent: .claude, folder: "site"), spec: AgentOperations.spec(.remoteAccess))) { got.append($0) }
    try await stays("karta pytania aplikacji")
    #expect(got.isEmpty && r.c.appAsks.queue.current != nil)
    r.c.appAsks.drop(.noNotch)
    r.c.setMode(.open("a0"))
    try await stays("rozłożona karta")
    r.c.setMode(.lines)
    r.panel.gestureActive = true
    try await stays("gest")
    r.panel.gestureActive = false
    r.c.tourUp = { true }
    try await stays("oprowadzenie")
    r.c.tourUp = { false }
    r.c.linkChanged(.down(failures: 3))
    try await stays("brak usługi")
    r.c.linkChanged(.up)
    r.c.received(FullViewNotchTests.Rig.snapshot(3))
    try await k.open()
    k.end(k.outside)
  }

  /// Bez hosta SwiftUI: jego pole walczyłoby o fokus z polami innych testów, a liczy się tylko stan.
  @Test func pisanieZostaje() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    r.panel.shell.install(content: NSView())
    r.list()
    r.acts.renameBegin("a0")
    k.enter(k.notch)
    try await Task.sleep(for: .milliseconds(WidgetEntryGate.dwellMs + 80))
    #expect(!k.full && r.c.interaction.rename.editing == "a0")
    r.acts.renameCommit("a0")
    k.leave()
    try await k.open()
    k.end(k.outside)
  }

  /// Czekający agent stoi kartą w samej liście, więc nie może zamknąć drogi plikowi; karta wraca po zamknięciu.
  @Test func pytanieWLiscieNieBlokuje() async throws {
    let r = try FullViewNotchTests.Rig(), k = try Carry(r)
    r.list()
    r.c.received(FullViewNotchTests.Rig.snapshot(3, asks: true))
    r.c.setMode(.lines)
    try await k.open()
    k.end(k.outside)
    #expect(!k.full && r.c.viewState.body?.lines?.open?.row.id == "a0")
  }
}
