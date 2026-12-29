// Settings › Plugins › Other Macs: części strony z `MultiplayerSettingsClassic` (MOCore) w palecie i komponentach
// innych stron okna. Kolejność: Status (zdanie, jeden przełącznik i jedna linia zdrowia wejścia ze strażnika
// `MultiplayerServeGuard`), Waiting for you (karty decyzji widoczne bez fokusu; nowy klucz to jedna linia i „Trust new
// key” albo „Compare code”, Remove w menu „…”), Your other Macs (stan słowem i przełącznik „Let this Mac send prompts
// here”; klik w wiersz rozwija przyciski), Pair a Mac (Maki tej samej sieci Tailscale i Twojego konta, sprawdzone przez
// usługę), Details (zwinięte: kod i adres tego Maca, Mac po adresie, klucz, prośby nowych Maców). Krój maszynowy tylko
// dla kodu, adresu i polecenia. Żaden przycisk zgody ani przełącznik nie bierze fokusu klawiatury (`mpControl`,
// decyzja: `MultiplayerSettingsClassic.takesKeyboardFocus`), więc Enter i spacja ich nie uruchomią.
// Widok niczego nie robi sam: kliknięcia idą do `MultiplayerSettingsActions` (`MultiplayerPanel`), lista Maców sieci
// z `MultiplayerNearbyBox` (odczyt `tailscale status --json` i `peers/nearby`).
import AppKit
import MOCore
import SwiftUI

/// Maki tej samej sieci Tailscale dla „Pair a Mac”. Odczyt `tailscale status --json` poza wątkiem głównym (ten
/// sam jedyny odczyt co strażnik wejścia), potem `peers/nearby` w usłudze (które z nich odpowiadają jako modularOS). Tylko
/// po kliknięciu „Pair a Mac”. W przebiegu testów nic się nie uruchamia (uprząż wpisuje `rows` sama).
final class MultiplayerNearbyBox: ObservableObject {
  static var shared = MultiplayerNearbyBox()
  /// nil = bez odczytów (testy).
  static var probe: TailscaleProbe? = TestRun.isActive ? nil : TailscaleProbe(runner: ProcessTailscaleRunner(),
    pathEnv: ProcessInfo.processInfo.environment["PATH"])
  static var client: MultiplayerClient? = TestRun.isActive ? nil
    : MultiplayerClient(transport: LocalMultiplayerTransport(port: { AppConfig.paths.port }))

  @Published var open = false
  @Published var looking = false
  @Published var rows: [MultiplayerNearby.Row] = []
  @Published var macs: [MPNearbyMac] = []
  /// Lista była czytana choć raz (`multiplayer.nearby` ma wartość dopiero wtedy).
  var looked = false

  /// Klik „Pair a Mac”: otwiera albo zamyka listę; przy otwarciu czyta ją od nowa.
  func openOrClose(paired: Set<String>) {
    open.toggle()
    if open { look(paired: paired) }
  }

  func look(paired: Set<String>) {
    guard let probe = Self.probe, let client = Self.client, !looking else { return }
    looking = true
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let macs = probe.statusJSON().map(MultiplayerNearby.candidates(fromStatusJSON:)) ?? []
      DispatchQueue.main.async {
        guard let self else { return }
        self.macs = macs
        guard !macs.isEmpty else { self.rows = []; self.looking = false; return }
        client.nearby(addresses: macs.map(\.address)) { [weak self] r in
          guard let self else { return }
          self.looking = false
          self.looked = true
          self.rows = MultiplayerNearby.rows(macs, answers: (try? r.get()) ?? [], paired: paired)
        }
      }
    }
  }

  /// Loginy z `tailscale whois` dla adresów par czekających na „Trust new key” albo „Pair” (tylko przy fladze
  /// tożsamości). Czytane w tle przy otwartej stronie; panel bierze z pamięci, nigdy nie czeka na Tailscale.
  @Published var whoisLogins: [String: String] = [:]
  private var resolving: Set<String> = []

  func resolve(_ addresses: [String]) {
    guard let probe = Self.probe else { return }
    let todo = addresses.filter { whoisLogins[$0] == nil && !resolving.contains($0) }
    guard !todo.isEmpty else { return }
    resolving.formUnion(todo)
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let macs = probe.statusJSON().map(MultiplayerNearby.candidates(fromStatusJSON:)) ?? []
      var got: [String: String] = [:]
      for a in todo { if let ip = macs.first(where: { $0.address == a })?.ip, let l = probe.whoisLogin(ip: ip) { got[a] = l } }
      DispatchQueue.main.async {
        guard let self else { return }
        self.resolving.subtract(todo)
        self.whoisLogins.merge(got) { _, n in n }
      }
    }
  }

  /// Login z `whois` dla adresu pary, gdy zgadza się z loginem pary (inaczej nil: usługa i tak by odmówiła).
  func login(for peer: MultiplayerPeer) -> String? {
    guard let l = whoisLogins[peer.address], TailscaleWhois.same(l, peer.login) else { return nil }
    return l
  }
}

/// Wejście tego Maca (`tailscale serve`): linia zdrowia ze strażnika. W przebiegu testów Tailscale się nie uruchamia.
final class EntranceBox: ObservableObject {
  static var shared = EntranceBox()
  @Published private(set) var rev = 0
  let entrance: MultiplayerServeGuard

  init(entrance: MultiplayerServeGuard = EntranceBox.live()) {
    self.entrance = entrance
    entrance.onChange = { [weak self] in self?.rev += 1 }
  }

  /// Strażnik aplikacji; w przebiegu testów osobny, na atrapie.
  static func live() -> MultiplayerServeGuard { TestRun.isActive ? refusing() : MultiplayerWiring.shared.entrance }

  static func refusing(isEnabled: @escaping () -> Bool = { false }) -> MultiplayerServeGuard {
    MultiplayerServeGuard(runner: NoTailscale(), isExecutable: { _ in false }, isEnabled: isEnabled)
  }
}

/// Atrapa procesu: Tailscale nigdy się nie uruchamia.
struct NoTailscale: TailscaleRunner {
  func run(path: String, args: [String], env: [String: String], timeout: TimeInterval) -> (status: Int32, out: Data)? { nil }
}

/// „Install Tailscale” przy linii zdrowia, gdy programu nie ma na tym Macu: oficjalna paczka, dalej prowadzi Instalator macOS.
struct TailscaleInstallRow: View {
  @ObservedObject var installer = AppInstaller.tailscale

  static var absent: Bool {
    TailscaleProbe.install(pathEnv: (ProcessInfo.processInfo.environment["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin") == .none
  }

  /// Zdanie obok przycisku; nil = samo „Install Tailscale”.
  static func text(_ s: AppInstallState) -> String? {
    switch s {
    case .idle: return nil
    case let .downloading(p): return "Downloading… \(p)%"
    case .verifying, .installing: return "Checking the download…"
    case .cancelling: return "Stopping…"
    case .done: return "Finish in the installer window."
    case .failed: return "The download didn’t work."
    }
  }

  var body: some View {
    if let t = Self.text(installer.state) { Text(verbatim: t).font(SettingsClassicUI.help()).foregroundStyle(MPSurface.tx2).lineLimit(1) }
    if case .done = installer.state {} else {
      Button { installer.state.isActive ? installer.cancel() : installer.install() } label: {
        Text(verbatim: installer.state.isActive ? "Cancel" : "Install Tailscale")
      }
      .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
      .mpControl(.tailscale)
    }
  }
}

struct MultiplayerClassicView: View {
  let model: MultiplayerPaneModel
  var actions = MultiplayerSettingsActions()
  /// Zdanie stanu mówi `$ask` zamiast `/ask`.
  var codex = false
  @ObservedObject var box = EntranceBox.shared
  @ObservedObject var nearby = MultiplayerNearbyBox.shared
  typealias UI = SettingsClassicUI

  /// Klik w przycisk części: `esc` idzie drogą klawisza (najpierw zdejmuje zdanie stanu), reszta to akcja pozycji.
  static func click(_ k: MPKey, _ actions: MultiplayerSettingsActions) {
    if k.stroke == .esc { actions.press(.esc) } else { actions.perform(k.action) }
  }

  /// Klik w przełącznik: pozycja modelu (`turn on` / `turn off`) i ten sam gest dla wejścia.
  static func switchClicked(_ k: MPKey, _ box: EntranceBox, _ actions: MultiplayerSettingsActions) {
    click(k, actions)
    if k.action == .turnOn { box.entrance.switched(true) }
    if k.action == .turnOff { box.entrance.switched(false) }
  }

  /// „Pair a Mac” przy Macu z listy sieci: przy fladze tożsamości z kontem z `tailscale status`, inaczej zwykłe
  /// zaproszenie (porównanie kodu). Szturcha strażnika wejścia, bo odpowiedź musi tu dojść.
  static func inviteNearby(_ m: MPNearbyMac, _ actions: MultiplayerSettingsActions,
                           identity: Bool = MultiplayerFlags.identityOn(UserDefaults.standard)) {
    actions.inviteNearby(m, identity ? m.login : nil)
    EntranceBox.shared.entrance.kick()
  }

  /// Polecenie wejścia z modelu panelu (nil = model go nie niesie; wtedy forma z `tailscale`).
  static func serveCommand(_ m: MultiplayerPaneModel) -> String? {
    for l in m.lines { if case let .command(c) = l { return c } }
    return nil
  }

  private var page: MPClassicPage { MultiplayerSettingsClassic.page(model, codex: codex) }
  /// „Details” rozwinięte kliknięciem (domyślnie zwinięte; samo, gdy coś w nim czeka: pole adresu, parowanie kodem).
  @State private var detailsOpen = false
  /// „Show details” przy nieudanej naprawie wejścia.
  @State private var healthOpen = false
  /// Karty nowego klucza rozwinięte przez „Compare code” (kod i jedno zdanie, potem „Trust new key”); tylko widok.
  @State var comparing: Set<String> = []

  var body: some View {
    let p = page
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(p.groups.enumerated()), id: \.element.part) { i, g in group(g, p, first: i == 0) }
    }
    .onAppear { resolveIdentity(p) }
    .onChange(of: model.focusOrder) { resolveIdentity(page) }
  }

  /// Przy fladze tożsamości: konta Tailscale par, które czekają na „Trust new key” albo „Pair” (odczyt w tle).
  private func resolveIdentity(_ p: MPClassicPage) {
    guard MultiplayerSettingsClassic.tailscaleIdentity, let l = p.lists else { return }
    nearby.resolve(l.waiting.map(\.address).filter { !$0.isEmpty })
  }

  // MARK: części

  @ViewBuilder private func group(_ g: MPClassicGroup, _ p: MPClassicPage, first: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      switch g.part {
      case .status: statusPart(g, p)
      case .waiting:
        heading(g.title, first: first)
        waitingPart(g, p)
      case .connected:
        heading(g.title, first: first)
        connectedPart(g, p)
      case .invite:
        heading(g.title, first: first)
        invitePart(g, p)
      case .connection: connectionPart(g, p)
      }
    }
  }

  /// Nagłówek części: jak nagłówki sekcji innych stron okna.
  private func heading(_ t: String, first: Bool) -> some View {
    Text(verbatim: t).font(UI.body(.semibold)).foregroundStyle(UI.muted)
      .padding(.top, first ? 4 : 22).padding(.bottom, 2)
  }

  /// Wiersz w stylu stron okna: nazwa (semibold), opis zawsze widoczny, przyciski i przełącznik po prawej.
  private func row<Trailing: View>(_ title: String, help lines: [String], tone: MPTone = .dim,
                                   @ViewBuilder trailing: () -> Trailing) -> some View {
    HStack(alignment: .center, spacing: WindowTokens.Classic.rowGap) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: title).font(UI.body(.semibold)).foregroundStyle(UI.text).fixedSize(horizontal: false, vertical: true)
        ForEach(Array(lines.enumerated()), id: \.offset) { _, h in
          Text(verbatim: h).font(UI.help()).foregroundStyle(tone == .dim ? UI.muted : color(tone))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      trailing()
    }
    .padding(.vertical, WindowTokens.Classic.rowPad)
  }

  private var rule: some View { Rectangle().fill(UI.rowLine).frame(height: 1) }

  /// Przełącznik okna (ten sam co na innych stronach); zmiana to kliknięcie, nigdy klawisz.
  private func toggle(_ label: String, _ control: MPControl, on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
    Toggle(isOn: Binding(get: { on }, set: { set($0) })) { Text(verbatim: label) }
      .toggleStyle(SettingsSwitchStyle())
      .labelsHidden()
      .mpControl(control)
      .accessibilityLabel(label)
  }

  // MARK: Status

  @ViewBuilder private func statusPart(_ g: MPClassicGroup, _ p: MPClassicPage) -> some View {
    let others = g.keys.filter { $0.action != .turnOn && $0.action != .turnOff }
    row(g.title, help: g.intro, tone: p.lists == nil && p.state != "experimental · off" ? .amber : .dim) {
      buttonViews(others, focus: .title)
      if let on = p.switchOn {
        toggle(g.title, .multiplayerSwitch, on: on) { v in
          if let k = g.keys.first(where: { $0.action == (v ? .turnOn : .turnOff) }) { Self.switchClicked(k, box, actions) }
        }
      }
    }
    .padding(.top, 2)
    if let s = g.sentence { sentenceView(s) }
    if p.switchOn == true { healthLine }
  }

  /// Jedna linia zdrowia wejścia ze strażnika (zawsze z odczytu, nigdy z pamięci). Przy nieudanej naprawie „Show
  /// details” rozwija przyczynę i polecenie do skopiowania; przy zamknięciu poleceniem `modularos` „Open” je zdejmuje.
  @ViewBuilder private var healthLine: some View {
    let _ = box.rev
    let h = box.entrance.health
    if let t = h.text {
      HStack(spacing: 8) {
        Text(verbatim: t).font(help).foregroundStyle(color(h.tone)).lineLimit(1)
        if case .failed = h {
          Button { healthOpen.toggle() } label: {
            Text(verbatim: MPEntranceHealth.Copy.details).font(help).foregroundStyle(MPSurface.tx2).underline()
          }
          .buttonStyle(.plain)
          .mpControl(.disclosure)
        }
        if h == .closed {
          Button { box.entrance.hold(closed: false) } label: { Text(verbatim: MPEntranceHealth.Copy.open) }
            .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
            .mpControl(.openEntrance)
        }
        if h == .tailscaleMissing, TailscaleInstallRow.absent { TailscaleInstallRow() }
        Spacer(minLength: 0)
      }
      .padding(.top, 2).padding(.bottom, 2)
      if case let .failed(why) = h, healthOpen {
        Text(verbatim: why).font(help).foregroundStyle(UI.muted).fixedSize(horizontal: false, vertical: true)
          .padding(.top, 4)
        commandBox(Self.serveCommand(model) ?? MultiplayerPane.command("tailscale"))
      }
    }
  }

  private func sentenceView(_ s: MPSide) -> some View {
    Text(verbatim: MultiplayerSettingsClassic.sentence(s.text)).font(UI.help()).foregroundStyle(color(s.tone))
      .fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 4)
  }

  // MARK: Waiting for you

  @ViewBuilder private func waitingPart(_ g: MPClassicGroup, _ p: MPClassicPage) -> some View {
    let list = p.lists?.waiting ?? []
    ForEach(Array(list.enumerated()), id: \.element.peerId) { i, e in
      if i > 0 { rule }
      card(e, g)
    }
  }

  /// Karta decyzji: kto, zdania, kod do porównania i przyciski. Widoczna cała bez fokusu. Karta nowego klucza ma jedną
  /// linię: „Trust new key” od razu, gdy Tailscale potwierdza tę samą osobę (`trustInOneClick`), inaczej „Compare code”
  /// rozwija kod i jedno zdanie, a dopiero pod nimi stoi „Trust new key”. Remove takiej karty stoi w menu „…”.
  private func card(_ e: MPClassicEntry, _ g: MPClassicGroup) -> some View {
    let direct = e.compare.isEmpty || MultiplayerSettingsClassic.trustInOneClick(e, whois: nearby.whoisLogins[e.address])
    let open = direct || comparing.contains(e.peerId)
    // Karta nowego klucza przed porównaniem to dosłownie jedna linia: tytuł, przycisk i „…”.
    let inline = !e.compare.isEmpty && (direct || !open)
    let keys = e.keys + (e.focused ? g.keys.filter { !e.keys.contains($0) && !e.more.contains($0) } : [])
    return VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 8) {
        mark(e)
        Text(verbatim: e.title).font(UI.body(.semibold)).foregroundStyle(UI.text).fixedSize(horizontal: false, vertical: true)
          .layoutPriority(1)
        Spacer(minLength: 8)
        if !e.state.isEmpty { Text(verbatim: e.state).font(UI.help()).foregroundStyle(color(e.tone)).lineLimit(1) }
        if inline {
          if open { buttonViews(keys, focus: e.focus) } else { compareButton(e) }
        }
        if !e.more.isEmpty { moreButton(e) }
      }
      if !inline || !e.notes.isEmpty || (e.focused && g.sentence != nil) {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(e.notes.enumerated()), id: \.offset) { _, n in note(n) }
          if !direct && open { ForEach(Array(e.compare.enumerated()), id: \.offset) { _, n in note(n) } }
          if e.focused, let s = g.sentence { sentenceView(s) }
          if !inline { buttonsRow(keys, focus: e).padding(.top, 4) }
        }
        .padding(.leading, 30)
      }
    }
    .padding(.vertical, 10)
  }

  /// „Compare code” na karcie nowego klucza: tylko rozwija kod i jedno zdanie (niczego nie zmienia).
  private func compareButton(_ e: MPClassicEntry) -> some View {
    Button { comparing.insert(e.peerId) } label: { Text(verbatim: MultiplayerSettingsClassic.Copy.compareCode) }
      .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
      .mpControl(.disclosure)
  }

  /// „…” karty: pozycje (Remove) w zwykłym menu macOS pod kursorem; wybór idzie tą samą drogą co przycisk.
  private func moreButton(_ e: MPClassicEntry) -> some View {
    Button {
      if model.focus != e.focus { actions.focus(e.focus) }
      MPMoreMenu.show(e.more.map { k in (MultiplayerSettingsClassic.word(k), { Self.click(k, actions) }) })
    } label: { Text(verbatim: "…") }
      .moButton(.quiet, size: .small, arrow: false).fixedSize()
      .mpControl(.more)
      .help("More")
      .accessibilityLabel("More")
  }

  // MARK: Connected

  /// Twoje Maki. Przy każdym jeden przełącznik „Let this Mac send prompts here” (jeden gest; prompty z własnych Maków
  /// włączają się w tym samym geście, gdy trzeba: `MultiplayerPanel.macPrompts`).
  @ViewBuilder private func connectedPart(_ g: MPClassicGroup, _ p: MPClassicPage) -> some View {
    if let l = p.lists {
      ForEach(Array(l.macs.enumerated()), id: \.element.peerId) { i, e in
        if i > 0 { rule }
        entryRow(e, g)
      }
      if model.focus == .ownControl, let s = g.sentence { sentenceView(s) }
      if l.macs.isEmpty {
        Text(verbatim: MultiplayerSettingsClassic.Copy.noOne).font(UI.help()).foregroundStyle(UI.muted).padding(.top, 4)
      }
    }
  }

  /// Wiersz Maca: klik rozwija szczegóły i przyciski. Pod nazwą przełącznik promptów; pozycji roli (`allow prompts`,
  /// `turn off`) w rozwinięciu wtedy nie ma, bo robi to przełącznik.
  private func entryRow(_ e: MPClassicEntry, _ g: MPClassicGroup) -> some View {
    let keys = (e.focused ? g.keys : e.keys).filter { e.prompts == nil || !MultiplayerSettingsClassic.isRoleKey($0) }
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        mark(e)
        Text(verbatim: e.name).font(UI.body(.semibold)).foregroundStyle(e.dimmed ? UI.muted : UI.text).lineLimit(1)
          .layoutPriority(1)
        Spacer(minLength: 6)
        Text(verbatim: e.state).font(UI.help()).foregroundStyle(color(e.tone)).lineLimit(1).layoutPriority(2)
        // Naprawa pary jednym kliknięciem bez rozwijania (w rozwinięciu stoi w rzędzie przycisków).
        if let f = e.fix, !e.focused { buttonViews([f], focus: e.focus) }
        Image(systemName: e.focused ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
          .foregroundStyle(UI.muted).frame(width: 10)
      }
      .padding(.vertical, WindowTokens.Classic.rowPad)
      .contentShape(Rectangle())
      .onTapGesture { if !e.focused { actions.focus(e.focus) } }
      if let on = e.prompts {
        HStack(spacing: 8) {
          Text(verbatim: MultiplayerSettingsClassic.Copy.macPrompts).font(UI.help()).foregroundStyle(UI.muted).lineLimit(1)
          Spacer(minLength: 6)
          toggle(MultiplayerSettingsClassic.Copy.macPrompts, .macPromptsSwitch, on: on) { v in
            if model.focus != e.focus { actions.focus(e.focus) }
            actions.macPrompts(e.peerId, v)
          }
        }
        .padding(.leading, 30).padding(.top, -6).padding(.bottom, e.focused ? 0 : 6)
      }
      if e.focused {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(e.notes.enumerated()), id: \.offset) { _, n in note(n) }
          if let s = g.sentence { sentenceView(s) }
          buttonsRow(keys, focus: e).padding(.top, 2)
        }
        .padding(.leading, 30).padding(.bottom, 10)
      }
    }
  }

  /// Znak maszyny z nazwy Maca.
  private func mark(_ e: MPClassicEntry) -> some View {
    MachineMark(label: String(e.name.prefix(1)).uppercased(), dimmed: e.dimmed).frame(width: 22, height: 18)
  }

  @ViewBuilder private func note(_ n: MPClassicNote) -> some View {
    switch n.style {
    case .text:
      Text(verbatim: n.text).font(UI.help()).foregroundStyle(n.tone == .dim ? UI.muted : color(n.tone))
        .fixedSize(horizontal: false, vertical: true)
    case .warning:
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(systemName: "exclamationmark.triangle").font(.system(size: 10, weight: .semibold)).foregroundStyle(MPSurface.amber)
        Text(verbatim: n.text).font(UI.help()).foregroundStyle(MPSurface.amber).fixedSize(horizontal: false, vertical: true)
      }
    case .code, .value:
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text(verbatim: n.label ?? "").font(UI.help()).foregroundStyle(UI.muted).frame(width: 100, alignment: .leading)
        Text(verbatim: n.text)
          .font(n.style == .code ? MPSurface.mono(15, .semibold) : UI.help())
          .foregroundStyle(color(n.tone))
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 6)
      }
      .padding(.vertical, n.style == .value ? 0 : 2)
    }
  }

  // MARK: Invite

  /// Maki tej samej sieci Tailscale i Twojego konta bez pary tutaj, każdy z jednym przyciskiem.
  @ViewBuilder private func invitePart(_ g: MPClassicGroup, _ p: MPClassicPage) -> some View {
    let paired = Set((p.lists?.all ?? []).map(\.address))
    HStack(spacing: 8) {
      Button { nearby.openOrClose(paired: paired) } label: { Text(verbatim: "Look for my Macs") }
        .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
        .mpControl(.disclosure)
      if nearby.looking {
        Text(verbatim: MultiplayerSettingsClassic.Copy.nearbyLooking).font(help).foregroundStyle(UI.muted).lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(.top, 4)
    if nearby.open {
      let rows = nearby.rows.filter { !paired.contains($0.mac.address) }
      VStack(alignment: .leading, spacing: 0) {
        if !nearby.looking && rows.isEmpty {
          Text(verbatim: MultiplayerSettingsClassic.Copy.nearbyEmpty).font(help).foregroundStyle(UI.muted)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
        }
        ForEach(Array(rows.enumerated()), id: \.element.mac.address) { i, r in
          if i > 0 { rule }
          nearbyRow(r)
        }
      }
      .padding(.top, 6)
    }
  }

  private func nearbyRow(_ r: MultiplayerNearby.Row) -> some View {
    HStack(spacing: 8) {
      MachineMark(label: String(r.mac.macName.prefix(1)).uppercased(), dimmed: false).frame(width: 22, height: 18)
      Text(verbatim: r.mac.macName).font(UI.body(.semibold)).foregroundStyle(UI.text).lineLimit(1).layoutPriority(1)
      Spacer(minLength: 6)
      switch r.state {
      case .ready:
        Button { Self.inviteNearby(r.mac, actions) } label: { Text(verbatim: MultiplayerSettingsClassic.Copy.pair) }
          .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
          .mpControl(.inviteNearby)
      case .older:
        Text(verbatim: MultiplayerSettingsClassic.Copy.nearbyOlder).font(help).foregroundStyle(UI.muted).lineLimit(1)
      }
    }
    .padding(.vertical, WindowTokens.Classic.rowPad)
  }

  // MARK: Connection details

  @ViewBuilder private func connectionPart(_ g: MPClassicGroup, _ p: MPClassicPage) -> some View {
    let open = detailsOpen || model.focus == .field
    Button { detailsOpen = !open } label: {
      HStack(spacing: 6) {
        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
          .foregroundStyle(UI.muted).frame(width: 12)
        Text(verbatim: g.title).font(UI.body(.semibold)).foregroundStyle(UI.muted)
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .mpControl(.disclosure)
    .padding(.top, 22).padding(.bottom, 2)
    .accessibilityLabel(g.title)
    if open {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(g.lines.enumerated()), id: \.offset) { _, l in
          if case .field = l { EmptyView() } else { line(l) }
        }
        if p.lists?.newKey == true {
          Text(verbatim: "This Mac has a new key. Paired Macs will ask you to compare the code again.").font(UI.help())
            .foregroundStyle(MPSurface.amber).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
        buttonsRow(g.keys, focus: nil).padding(.top, 8)
        HStack(spacing: 0) {
          Text(verbatim: MultiplayerSettingsClassic.Copy.identity).font(help).foregroundStyle(UI.muted)
            .frame(width: 180, alignment: .leading)
          Text(verbatim: MultiplayerSettingsClassic.tailscaleIdentity ? "on" : "off").font(help).foregroundStyle(MPSurface.tx2)
          Spacer(minLength: 0)
        }
        .padding(.top, 8)
        if let accept = p.lists?.acceptRequests {
          HStack(spacing: 8) {
            Text(verbatim: MultiplayerSettingsClassic.Copy.acceptRequests).font(help).foregroundStyle(UI.muted)
            Spacer(minLength: 6)
            toggle(MultiplayerSettingsClassic.Copy.acceptRequests, .acceptRequestsSwitch, on: accept) { actions.perform(.acceptRequests($0)) }
          }
          .padding(.top, 8)
        }
        addressPath(g).padding(.top, 14)
      }
      .padding(.leading, 18)
    }
  }

  /// Mac po adresie, gdy lista sieci go nie pokazuje.
  @ViewBuilder private func addressPath(_ g: MPClassicGroup) -> some View {
    let field = g.lines.first { if case .field = $0 { return true } else { return false } }
    if let field, case let .field(text, _) = field {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: MultiplayerSettingsClassic.Copy.addMac).font(UI.body(.semibold)).foregroundStyle(UI.text)
        Text(verbatim: MultiplayerSettingsClassic.Copy.addMacHelp).font(UI.help()).foregroundStyle(UI.muted)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
          line(field)
          Button { if model.focus != .field { actions.focus(.field) }; actions.perform(.invite) } label: { Text(verbatim: "Pair") }
            .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
            .mpControl(.key(.invite))
            .disabled(MultiplayerPane.normalizeAddress(text) == nil)
        }
        if model.focus == .field, let s = g.sentence { sentenceView(s) }
      }
    }
  }

  // MARK: polecenie wejścia (droga awaryjna pod „Show details”)

  private func commandBox(_ c: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Text(verbatim: c).font(code()).foregroundStyle(MPSurface.tx2).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(WindowTokens.Classic.control.color))
      Button { actions.perform(.copyCommand) } label: { Text(verbatim: "Copy") }
        .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
        .mpControl(.copy)
        .accessibilityLabel("Copy command")
      Spacer(minLength: 0)
    }
    .padding(.vertical, 4)
  }

  /// Przyciski w wierszu: wycofania ciche, reszta z obrysem; zgoda nie bierze fokusu klawiatury.
  private func buttonViews(_ keys: [MPKey], focus: MPFocus?) -> some View {
    ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
      Button {
        if let focus, model.focus != focus { actions.focus(focus) }
        Self.click(k, actions)
      } label: { Text(verbatim: MultiplayerSettingsClassic.word(k)) }
        .moButton(k.withdraws || k.stroke == .esc ? .quiet : .secondary, size: .small, arrow: false)
        .fixedSize()
        .fullOutline(!(k.withdraws || k.stroke == .esc))
        .mpControl(.key(k.action))
        .help(MultiplayerSettingsClassic.word(k))
        .accessibilityLabel(MultiplayerSettingsClassic.word(k))
    }
  }

  /// Rząd przycisków karty albo rozwinięcia; klik najpierw stawia fokus na wierszu pary (jak klik w wiersz), więc zdanie
  /// stanu i `retry` stoją przy tej parze.
  private func buttonsRow(_ keys: [MPKey], focus e: MPClassicEntry?) -> some View {
    HStack(spacing: 8) {
      buttonViews(keys, focus: e?.focus)
      Spacer(minLength: 0)
    }
  }

  // MARK: wiersze

  private func color(_ t: MPTone) -> Color {
    switch t {
    case .tx: return UI.text
    case .tx2: return MPSurface.tx2
    case .dim: return UI.muted
    case .amber: return MPSurface.amber
    case .red: return MPSurface.red
    case .copper: return MPSurface.copper
    }
  }

  private func code(_ w: Font.Weight = .regular) -> Font { MPSurface.mono(12, w) }
  private var help: Font { UI.help() }

  /// Wiersze szczegółów (`MultiplayerSettingsClassic.isDetail`).
  @ViewBuilder private func line(_ l: MPLine) -> some View {
    switch l {
    case let .kv(key, value, strong):
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text(verbatim: MultiplayerSettingsClassic.stateWord(key)).font(help).foregroundStyle(UI.muted)
          .frame(width: 110, alignment: .leading)
        Text(verbatim: value).font(key == "code" ? code(strong ? .semibold : .regular) : UI.body())
          .foregroundStyle(strong ? UI.text : MPSurface.tx2).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
      }
      .padding(.vertical, 3)
    case let .address(key, value):
      HStack(alignment: .top, spacing: 0) {
        Text(verbatim: MultiplayerSettingsClassic.stateWord(key)).font(help).foregroundStyle(UI.muted)
          .frame(width: 110, alignment: .leading)
        Text(verbatim: value).font(code()).foregroundStyle(MPSurface.tx2).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Button { actions.perform(.copyAddress) } label: { Text(verbatim: "Copy") }
          .moButton(.secondary, size: .small, arrow: false).fixedSize().fullOutline()
          .mpControl(.key(.copyAddress))
          .help("Copy the full address with its port")
          .accessibilityLabel("Copy address")
      }
      .padding(.vertical, 3)
    case let .field(text, focused):
      inputRow(text, placeholder: MultiplayerPane.placeholder, focused: focused, focus: .field)
    default: EmptyView()
    }
  }

  /// Pole jednego wiersza (adres osoby albo Maca, nazwa): klik stawia fokus, pisze się klawiaturą jak dotąd.
  private func inputRow(_ text: String, placeholder: String, focused: Bool, focus: MPFocus) -> some View {
    HStack(spacing: 0) {
      if text.isEmpty {
        if focused { caret }
        Text(verbatim: placeholder).font(help).foregroundStyle(UI.muted).lineLimit(1)
      } else {
        Text(verbatim: text).font(code()).foregroundStyle(UI.text).lineLimit(1).truncationMode(.head)
        if focused { caret }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 8).frame(height: 26)
    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(WindowTokens.Classic.control.color))
    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
      .strokeBorder(focused ? UI.muted : WindowTokens.Classic.controlLine.color, lineWidth: 1))
    .contentShape(Rectangle())
    .onTapGesture { actions.focus(focus) }
    .padding(.vertical, 4)
  }

  private var caret: some View { Rectangle().fill(UI.text).frame(width: 1.5, height: 15) }

}

/// Obsługa klawiatury przycisku strony Other Macs: przycisk zgody, podniesienia zaufania albo zmiany pary nie bierze
/// fokusu (Tab do niego nie prowadzi, więc spacja ani Enter go nie uruchomią); czytnik ekranu naciska go jak zwykły
/// przycisk. Decyzja wyłącznie w `MultiplayerSettingsClassic.takesKeyboardFocus`.
struct MPKeysModifier: ViewModifier {
  let takes: Bool

  @ViewBuilder func body(content: Content) -> some View {
    if takes { content } else { content.focusable(false) }
  }
}

extension View {
  /// Każda kontrolka strony: fokus klawiatury z jedynej decyzji `MultiplayerSettingsClassic.takesKeyboardFocus`.
  func mpControl(_ c: MPControl) -> some View {
    modifier(MPKeysModifier(takes: MultiplayerSettingsClassic.takesKeyboardFocus(c)))
  }
}

/// Menu „…” karty strony Other Macs: zwykłe menu macOS pod kursorem (bez fokusu na stronie). Pozycja robi to samo co
/// przycisk tej pozycji; samo otwarcie niczego nie zmienia.
final class MPMoreMenu: NSObject {
  private var runs: [() -> Void] = []
  /// Testy podmieniają pokazanie (menu nigdy nie wychodzi na ekran w przebiegu testów).
  static var present: (NSMenu) -> Void = { m in
    if TestRun.isActive { return }
    m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }

  static func show(_ items: [(String, () -> Void)]) {
    let target = MPMoreMenu()
    let menu = NSMenu()
    menu.autoenablesItems = false
    for (i, (title, run)) in items.enumerated() {
      target.runs.append(run)
      let item = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
      item.target = target
      item.tag = i
      menu.addItem(item)
    }
    // Menu trzyma cel tak długo, jak samo żyje.
    objc_setAssociatedObject(menu, &MPMoreMenu.key, target, .OBJC_ASSOCIATION_RETAIN)
    present(menu)
  }

  private static var key = 0
  @objc private func pick(_ sender: NSMenuItem) { if runs.indices.contains(sender.tag) { runs[sender.tag]() } }
}

