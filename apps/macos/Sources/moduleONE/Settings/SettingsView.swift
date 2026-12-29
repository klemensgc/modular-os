// Ustawienia modularOS: pasek boczny stron bez ikon (Notch, Notifications, Agents, Plugins, General, About), okno otwiera
// się na Notch, strona pokazuje kolejno swoje sekcje w paletce wcięcia (`WindowTokens.Classic`), wiersz ma nazwę, opis
// zawsze widoczny i prawdziwą kontrolkę (`SettingsClassicRows`). Plugins to lista dodatków z przełącznikiem, a włączony
// dodatek z własną sekcją ma przycisk „Settings” (powrót „‹ Plugins”). Legenda klawiszy tylko przy „Show keyboard hints”;
// skróty działają zawsze. Stan z `SettingsState`, akcje do `SettingsActions`; widok niczego nie zapisuje sam. Klawiatura:
// `SettingsKeys` (okno), wiersze: `SettingsRows`.
import AppKit
import MOCore
import SwiftUI

struct SettingsState: Equatable {
  /// Sekcja strony z fokusem.
  var section: SettingsSection = .general
  /// Wiersz z fokusem w sekcji o zwykłych wierszach: indeks z ostatniego ruchu fokusu (zapas, gdy wiersza z `rowId`
  /// już nie ma) i id wiersza. Wiersze przebudowują się w tle (remote access co sekundę), więc o fokusie rozstrzyga id
  /// (`focus(in:)`); nil = jeszcze bez ruchu w tej sekcji (pierwszy wiersz albo `row`).
  var row = 0
  var rowId: String?
  /// Wiersz w edycji tekstu (imię, klucz, adres).
  var editing: String?
  /// Wiersz skrótu Glauki w nagrywaniu.
  var recording: String?
  /// Zdanie pod wierszem z fokusem (odmowa skrótu, wynik wykrycia adresu).
  var note: String?
  /// Arkusz potwierdzenia nad oknem.
  var sheet: SettingsSheet?
  var widget = WidgetSettings()
  var keepMenuBarClear = NotchVisibilityStore.positionDefault
  /// Jest ekran z fizycznym wcięciem (`WidgetScreenWatcher.hasPhysicalNotch`). Bez niego „Fit to notch” nie ma czego
  /// dopasować: wiersz znika, a opis widgetu mówi o kropkach obok pasa (jak w „Customize your notch”).
  var physicalNotch = true
  /// „Black notch” (2.14.3): wiersz tylko bez fizycznego wcięcia, w miejscu „Fit to notch”.
  var blackNotch = NotchVisibilityStore.blackNotchDefault
  /// `glauka` z demona (komentarze po zdarzeniach); nil = demon bez przełącznika albo jeszcze nie odczytany.
  var glauka: Bool?
  /// Brak Claude Code: na górze panelu Glauki jedno zdanie, że ustawienia zadziałają po instalacji.
  var glaukaNeedsClaude = false
  /// Galeria 1A: znak, który wpisuje skrót pokaż/schowaj (⌥G → © na Polski Pro / U.S.).
  var toggleHotkeyTypes: String?
  /// F4-APP: „Never send images” (`GlaukaDeskPrefs`): Look wysyła sam tekst odczytany na tym Macu.
  var neverSendImages = false
  var loginItem = false
  var language = "en"
  var ownerName = ""
  var nameInvalid = false
  /// Ostatni zapis imienia nie doszedł (usługa milczy albo odmówiła inaczej niż złą wartością): zdanie pod wierszem
  /// do następnej próby albo udanego zapisu.
  var nameSaveFailed = false
  /// Jedno zdanie o głosie na tym Macu (`VoiceSummary.text`).
  var voiceText: String?
  /// Model mowy dla języka aplikacji (wiersz „speech model” w Plugins › Voice); nil = jeszcze nie odczytany.
  var speechModel: SpeechModelState?
  /// Głos Glauki i klucz (bez wartości klucza, GLOS).
  var voiceKey = VoiceKeyPane()
  /// `glauka.journal` demona (WP-GLAUKA-ROZMOWA §10); nil = demon bez dziennika (wiersz niewidoczny).
  var journal: Bool?
  var module = ModulePaneInput(present: false, driver: .needsInstall(update: false), inputMonitoring: .notDetermined)
  var canDisconnectModule = false
  /// Podłączenie, „This Mac”, „Superagent” i „Use this app” (`SettingsSetup.swift`).
  var setup = SetupState()
  var version = ""
  /// Zmiana trybu czeka na restart (UX1 P2).
  var restartNeeded = false
  /// Aplikacja wystartowała w trybie urządzenia (wiersze sterownika i dotyku mają sens).
  var deviceRunning = false
  /// WP-ONBOARDING2 §4.2: reguły powiadomień z demona, dzwonki i skupienie z menu paska.
  var notifications = NotificationsPaneState()
  /// FOLLOW §5: Settings › Customize.
  var customize = CustomizePaneState()
  /// WP-REMOTE §11: sekcja „Remote access” tylko przy fladze `experimental.remote`.
  var remoteFlag = false
  var remote = RemotePaneInput(vault: .none, now: 0)
  /// Settings › Plugins › Other Macs: tylko przy włączonym dodatku.
  var multiplayerFlag = false
  var multiplayer: MultiplayerPaneModel?
  /// Raz po aktualizacji z wersji 2: zdanie, że pytania między ludźmi idą teraz przez superagenta.
  var peopleRetired = false
  /// Settings › models: model i wysiłek Glauki i licznik wywołań (`POST /api/glauka/models`).
  var models = ModelsPane()
  /// 17.11 aktualizacja w tle: sekcja „Updates” w About (`AboutUpdatePane`, MOCore); nil = nie odczytano.
  var update: AboutUpdatePane?
  /// Settings › About w formie jednej kolumny (`AboutPane`, MOCore): aktualizacje, raporty, identyfikator instalacji.
  var about: AboutPaneModel?
  /// Settings › About w oknie klasycznym (`AboutPane.classic`): te same wiersze i akcje jako wiersze okna.
  var aboutClassic: AboutClassicModel?
  /// Strona paska bocznego (okno klasyczne); okno otwiera się na Notch.
  var page: SettingsPage = .notch
  /// Stan dodatków (`Plugins.states`) i dostępność ich przełączników.
  var plugins: [PluginID: Bool] = [:]
  var pluginAvailable: [PluginID: Bool] = [:]
  /// Ustawienia włączonego dodatku na stronie Plugins (zamiast listy dodatków); nil = lista.
  var pluginDetail: PluginID?
  /// Settings › Agents: przełącznik sterowania przez agenta, znacznik gestu i ostatnie wpisy dziennika zmian.
  var agents = AgentsPaneState()
  /// Okno otwarte na prośbę wołającego (`modularos show`): zdanie o nim pod tytułem strony; nil = otwarte przez człowieka.
  var agentShown: String?

  var sections: [SettingsSection] {
    SettingsSection.visible(remote: remoteFlag, plugins: plugins).filter { $0 != .otherMacs || multiplayerFlag }
  }

  /// Sekcje, które strona okna klasycznego pokazuje teraz. Plugins pokazuje listę dodatków albo sekcje otwartego
  /// dodatku.
  var shown: [SettingsSection] {
    if page == .plugins {
      guard let p = pluginDetail else { return [.plugins] }
      return SettingsState.detailSections(p).filter { sections.contains($0) }
    }
    // „Mode & device” tylko wtedy, gdy aplikacja działa w trybie urządzenia.
    return page.sections.filter { sections.contains($0) && ($0 != .module || deviceRunning) }
  }

  /// Ten sam stan z inną sekcją (wiersze sekcji strony, która nie ma fokusu).
  func with(section s: SettingsSection) -> SettingsState {
    var c = self
    c.section = s
    return c
  }

  /// Sekcje ustawień dodatku otwierane przyciskiem „Settings” w wierszu dodatku.
  static func detailSections(_ p: PluginID) -> [SettingsSection] {
    switch p {
    case .glauka: return [.glauka]
    case .voice: return [.voice]
    case .phone: return [.remote]
    case .otherMacs: return [.otherMacs]
    default: return []
    }
  }

  /// Strona i dodatek, pod którymi sekcja się pokazuje (wejście spoza okna, np. `show(section: .otherMacs)`).
  static func place(_ s: SettingsSection) -> (page: SettingsPage, plugin: PluginID?) {
    if s.page == .plugins, s != .plugins, let p = PluginID.allCases.first(where: { detailSections($0).contains(s) }) {
      return (.plugins, p)
    }
    return (s.page, nil)
  }
}

/// Settings › Agents: „Let agents change modularOS”, „Type into Terminal.app windows” i
/// „Changes by agents”.
struct AgentsPaneState: Equatable {
  var mayChange = true
  /// `terminalAppSend` usługi (`GET /api/settings`, pole pod `settings`); nil = jeszcze nie odczytane.
  var terminalApp: Bool?
  /// Ostatni zapis przełącznika Terminal.app nie przeszedł (zdanie pod wierszem do następnego gestu).
  var terminalAppFailed = false
  /// Najnowsze na końcu (`AgentChangeStore.recent`).
  var changes: [AgentChangeEntry] = []
  /// Ile wpisów lista pokazuje.
  static let shown = 5
}

struct SettingsActions {
  /// Otwarcie sekcji (lista, odnośnik, wejście spoza okna).
  var select: (SettingsSection) -> Void = { _ in }
  /// Nawigacja i fokus w oknie (`SettingsNav`).
  var nav: (SettingsNav) -> Void = { _ in }
  var setWidget: (Bool) -> Void = { _ in }
  var setKeepMenuBarClear: (Bool) -> Void = { _ in }
  var setBlackNotch: (Bool) -> Void = { _ in }
  var setGlauka: (Bool) -> Void = { _ in }
  /// Autopilot etap 1: cała postać (lokalnie).
  var setGlaukaCharacter: (Bool) -> Void = { _ in }
  var setHideFromCapture: (Bool) -> Void = { _ in }
  var setToggleHotkey: (GlaukaHotkey?) -> Void = { _ in }
  var setWriteHotkey: (GlaukaHotkey?) -> Void = { _ in }
  var setNeverSendImages: (Bool) -> Void = { _ in }
  var setLoginItem: (Bool) -> Void = { _ in }
  var setLanguage: (String) -> Void = { _ in }
  /// Zapis imienia z wynikiem dla pola (wołany raz, od razu albo po odpowiedzi usługi).
  var setOwnerName: (String, @escaping (SettingsSaveResult) -> Void) -> Void = { _, _ in }
  var setCloudVoice: (Bool) -> Void = { _ in }
  var setReplyVoice: (ReplyVoice) -> Void = { _ in }
  var setKeepListening: (Bool) -> Void = { _ in }
  var setJournal: (Bool) -> Void = { _ in }
  var setMode: (AppMode) -> Void = { _ in }
  var setSounds: (Bool) -> Void = { _ in }
  var notifications = NotificationsActions()
  var customize = CustomizeActions()
  var voiceKey = VoiceKeyActions()
  var remote = RemoteActions()
  var multiplayer = MultiplayerSettingsActions()
  var models = ModelsSettingsActions()
  var update = AboutUpdateActions()
  var about = AboutSettingsActions()
  var command: (SettingsCommand) -> Void = { _ in }
  /// Okno klasyczne: pozycja paska bocznego.
  var selectPage: (SettingsPage) -> Void = { _ in }
  /// Ustawienia dodatku na stronie Plugins (nil = powrót do listy dodatków).
  var openPlugin: (PluginID?) -> Void = { _ in }
  /// Przełącznik dodatku w Plugins: zapis od razu (`Plugins.set`).
  var setPlugin: (PluginID, Bool) -> Void = { _, _ in }
  /// „Show keyboard hints” (Settings › General).
  var setKeyHints: (Bool) -> Void = { _ in }
  /// „Approve file reads automatically” (Settings › Agents): zapis w ustawieniach usługi trasą tylko dla człowieka.
  /// „Download” przy wierszu „speech model” (Plugins › Voice): `SettingsApply.downloadSpeechModel`.
  var downloadSpeechModel: () -> Void = {}
  /// „Let agents change modularOS” (Settings › Agents): wiersz przełącznika (`AgentSwitch.row`).
  var setAgentsMayChange: (Bool) -> Void = { _ in }
  /// „Type into Terminal.app windows” (Settings › Agents): ta sama droga zapisu co operacja `agents.terminal-app`
  /// (`SettingsApply.setTerminalAppSend`).
  var setTerminalAppSend: (Bool) -> Void = { _ in }
  var setup = SetupActions()
}

/// Głos: klucz ElevenLabs i próba głosu.
struct VoiceKeyActions {
  var save: (String) -> Void = { _ in }
  var remove: () -> Void = {}
  var test: () -> Void = {}
}

/// Akcje sekcji „Updates” w About (17.11).
struct AboutUpdateActions {
  var setBackground: (Bool) -> Void = { _ in }
  var button: (AboutUpdatePane.Button) -> Void = { _ in }
  var goBack: () -> Void = {}
}


struct SettingsView: View {
  let state: SettingsState
  let actions: SettingsActions

  var body: some View {
    SettingsClassicView(state: state, actions: actions)
      .sheet(item: Binding(get: { state.sheet }, set: { if $0 == nil { actions.nav(.sheet(nil)) } })) { s in sheet(s) }
      .sheet(isPresented: Binding(get: { state.customize.sheet != nil }, set: { if !$0 { actions.customize.cancelDraft() } })) {
        if let d = state.customize.sheet { CustomizeProjectSheet(draft: d, actions: actions.customize) }
      }
  }

  // MARK: arkusze

  @ViewBuilder private func sheet(_ s: SettingsSheet) -> some View {
    let r = actions.remote
    switch s {
    case .remoteEnable:
      RemoteEnableSheet(turnOn: { r.setEnabled(true); actions.nav(.sheet(nil)) }, cancel: { actions.nav(.sheet(nil)) })
    case .remotePassword:
      RemotePasswordSheet(save: { pw in if r.setPassword(pw) { actions.nav(.sheet(nil)); return true }; return false },
                          copy: r.copy, cancel: { actions.nav(.sheet(nil)) })
    case .remoteReset:
      RemoteResetSheet(reset: { r.reset(); actions.nav(.sheet(nil)) }, cancel: { actions.nav(.sheet(nil)) })
    }
  }

  // MARK: teksty wierszy skrótów

  /// Nazwy wierszy skrótów Glauki (w kolumnie małą literą).
  static let toggleShortcutTitle = "Show and hide shortcut"
  static let writeShortcutTitle = "Write shortcut"

  /// Galeria 1A: podpis wiersza skrótu pokaż/schowaj; przy zabieranym znaku zdanie z projektu §3.
  static func toggleHotkeySub(_ hk: GlaukaHotkey?, types: String?) -> String {
    GlaukaHotkey.toggleSub(hk, typed: types)
  }

}

// MARK: okno klasyczne

/// Kolory i kroje okna klasycznego (`WindowTokens.Classic`).
enum SettingsClassicUI {
  typealias T = WindowTokens.Classic
  static let fill = T.fill.color
  static let side = T.side.color
  static let sideOn = T.sideOn.color
  static let line = T.line.color
  static let rowLine = T.rowLine.color
  static let text = T.text.color
  static let sideText = T.sideText.color
  static let muted = T.muted.color
  static let on = T.on.color

  static func body(_ w: Font.Weight = .regular) -> Font { WidgetUI.sans(T.bodySize, w) }
  static func help() -> Font { .system(size: T.helpSize) }
  static func title() -> Font { WidgetUI.sans(T.titleSize, .bold) }
}

/// Okno klasyczne: pasek boczny stron i strona w przewijanym obszarze treści.
struct SettingsClassicView: View {
  let state: SettingsState
  let actions: SettingsActions
  typealias UI = SettingsClassicUI

  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(UI.line).frame(height: 1)
      content
    }
    .background(UI.fill)
  }

  private var content: some View {
    HStack(spacing: 0) {
      sidebar
      Rectangle().fill(UI.line).frame(width: 1)
      VStack(alignment: .leading, spacing: 0) {
        ScrollView(.vertical) {
          page
            .padding(.top, WindowTokens.Classic.pageTop)
            .padding(.horizontal, WindowTokens.Classic.pageSide)
            .padding(.bottom, WindowTokens.Classic.pageTop)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if state.widget.keyHints, let keys = keyLine {
          keys.padding(.horizontal, WindowTokens.Classic.pageSide).padding(.vertical, 8)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .frame(minWidth: WindowTokens.Classic.size.width, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
    .background(UI.fill)
    .environment(\.surfaceKeyHints, state.widget.keyHints)
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(SettingsPage.sidebar) { p in
        Button { actions.selectPage(p) } label: {
          HStack(spacing: 0) {
            Text(verbatim: p.title).font(UI.body(p == state.page ? .semibold : .regular))
              .foregroundStyle(p == state.page ? UI.text : UI.sideText)
            Spacer(minLength: 0)
          }
          .padding(.vertical, 7).padding(.horizontal, 10)
          .background(RoundedRectangle(cornerRadius: WindowTokens.Classic.sideRadius, style: .continuous)
            .fill(p == state.page ? UI.sideOn : Color.clear))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(p == state.page ? [.isButton, .isSelected] : .isButton)
      }
      Spacer(minLength: 0)
      Button { actions.about.perform(.openReport) } label: {
        Text(verbatim: ReportCopy.menuItem).font(UI.body()).foregroundStyle(UI.sideText)
          .padding(.vertical, 7).padding(.horizontal, 10)
          .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(ReportCopy.aboutHelp)
    }
    .padding(.vertical, 10).padding(.horizontal, 8)
    .frame(width: WindowTokens.Classic.sidebarWidth)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(UI.side)
  }

  /// Tytuł strony (w ustawieniach dodatku: nazwa dodatku z powrotem „‹ Plugins” nad nią) i jej sekcje.
  @ViewBuilder private var page: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let p = state.pluginDetail {
        Button { actions.openPlugin(nil) } label: {
          Text(verbatim: "‹ Plugins").font(UI.body()).foregroundStyle(UI.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 6)
        Text(verbatim: Plugins.info(p).title).font(UI.title()).foregroundStyle(UI.text)
      } else {
        Text(verbatim: state.page.title).font(UI.title()).foregroundStyle(UI.text)
      }
      if let line = state.agentShown {
        Text(verbatim: line).font(UI.body()).foregroundStyle(UI.muted).padding(.top, 4)
      }
      let shown = state.shown
      ForEach(Array(shown.enumerated()), id: \.element) { i, s in
        VStack(alignment: .leading, spacing: 0) {
          if shown.count > 1, s.title != state.page.title, s != .models || !state.models.showsCalls {
            Text(verbatim: s.title).font(UI.body(.semibold)).foregroundStyle(UI.muted)
              .padding(.top, i == 0 ? 14 : 22).padding(.bottom, 2)
          }
          section(s).padding(.top, shown.count > 1 ? 0 : 6)
        }
      }
    }
  }

  @ViewBuilder private func section(_ s: SettingsSection) -> some View {
    switch s {
    case .otherMacs:
      if let m = state.multiplayer {
        if state.peopleRetired {
          Text(verbatim: MultiplayerSettingsClassic.Copy.peopleRetired).font(UI.body()).foregroundStyle(UI.muted).padding(.top, 6)
        }
        MultiplayerClassicView(model: m, actions: actions.multiplayer, codex: state.setup.codex).padding(.top, 6)
      }
    case .models:
      VStack(alignment: .leading, spacing: SurfaceTokens.keyLineTop) {
        if state.models.showsCalls {
          Button { actions.models.showCalls(false) } label: {
            Text(verbatim: "‹ Models").font(UI.body()).foregroundStyle(UI.muted).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .padding(.bottom, 6)
        }
        // Wiersze okna klasycznego (listy wyboru, „Details”), bez kolumny maszynowej i linii klawiszy.
        SettingsClassicRows(model: SettingsRows.model(state.with(section: .models), actions), section: .models, state: state,
                            actions: actions)
      }
      .padding(.top, 6)
    case .about:
      if let m = state.aboutClassic { AboutClassicView(model: m, actions: actions.about).padding(.top, 6) }
    default:
      SettingsClassicRows(model: SettingsRows.model(state.with(section: s), actions), section: s, state: state,
                          actions: actions)
    }
  }

  /// Legenda klawiszy sekcji z fokusem (tylko przy „Show keyboard hints”); sekcje z własną linią mają ją pod sobą.
  private var keyLine: AnyView? {
    guard state.shown.contains(state.section) else { return nil }
    switch state.section {
    case .otherMacs, .models, .about: return nil
    default:
      return AnyView(SettingsClassicRows.keyLine(SettingsRows.model(state, actions), state: state, actions: actions))
    }
  }
}
