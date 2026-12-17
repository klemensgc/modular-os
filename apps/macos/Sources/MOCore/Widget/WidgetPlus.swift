// „+” przy kropkach wcięcia (WP-SUPERAGENT-CC §21, 2.11.0): jedno pole z wyborem celu. Czysty automat bez AppKit,
// sieci i zegara — kontroler wykonuje efekty (`WidgetPlusEffect`) i podaje wyniki z powrotem z tym samym `token`.
//
//   „+” (widoczny tylko przy rozwiniętym wcięciu albo otwartym polu, `visible`) → pole (compose): tekst, cel (pigułka
//   z menu: pierwsza pozycja „Superagent”, potem foldery z `canSpawn` i „Choose folder…”) i narzędzie.
//   · cel „Superagent” (domyślny przy KAŻDYM otwarciu pola): główny przycisk „Send” i Enter w polu wysyłają tekst
//     człowieka do sesji dnia Superagenta jak sowa (`.askSuperagent` → `POST /api/superagent/session {from:"plus",
//     text}`; usługa otwiera albo wznawia sesję na to kliknięcie i stawia prefiks `[from +]`). Narzędzia nie widać.
//     Sukces zamyka pole; odmowa (zajęta, czeka na Ciebie, tryb…) zostawia tekst w polu z jednym zdaniem;
//   · cel = folder: główny przycisk „Start” → `.spawn` od razu z dosłownym tekstem pola (`CommanderClient.spawnPrompt`),
//     z `from:"plus"` — tryb startu (auto Claude Code, piaskownica Codexa) wybiera usługa, nie aplikacja. Start WYŁĄCZNIE
//     kliknięciem: Enter i spacja przy wybranym folderze niczego nie uruchamiają.
//   Wyjątek: „Show me” (`openExample`, ścieżka bez Claude Code) otwiera pole z domyślnym folderem jako celem.
//   Dawne „Prepare” (pole wyboru „Add context from my other agents”, karta „Prepared by your Superagent”) zniknęło;
//   zapamiętany stan pola wyboru (`widget.plus.addContext`) zostaje w ustawieniach nieczytany.
//
// Twarda zasada: `.spawn` powstaje WYŁĄCZNIE w `start()` przy wybranym folderze, czyli z kliknięcia „Start”. `submit()`
// (Enter), wybór celu, wysyłka do Superagenta, zamknięcie i upływ czasu nigdy go nie dają. Drugi `start()` w trakcie
// uruchamiania nic nie robi (podwójne kliknięcie = jeden agent). Wynik o starym `token` jest pomijany.
//
// Pole przewodnika (`openGuide`, krok 3 okna „Get started”): widoczny i edytowalny prompt przewodnika (niezaznaczony),
// stały folder przewodnika i Claude Code. Enter przy nietkniętym, podstawionym tekście (przewodnik albo przykład
// z „Show me”) nic nie robi. „Start” daje `.openSuperagent` (WP-SUPERAGENT-CC §2.2): sterownik zakłada folder i skill,
// potem woła `POST /api/superagent/session {from:"start"}`; sesję dnia otwiera usługa w Terminal.app. Pole przewodnika
// nigdy nie daje `.spawn`. Wynik wraca do `guideReady` z tym samym `token`.
// Otwarcie przewodnika nie nadpisuje tekstu, który człowiek już wpisał: szkic zostaje, a zdanie pod polem mówi dlaczego
// (`guideBlocked` pozwala oknu „Get started” zostać otwartym i powiedzieć to samo przed otwarciem pola).
// Projekty folderu przewodnika (`guideFolders`) nie stoją na liście folderów: zastępuje je pozycja „Superagent”.
//
// Decyzje do 2.13.0 (WP-SUPERAGENT-CC §23): Enter w polu przy celu Superagent wysyła zawsze, także gdy sesji
// dnia jeszcze nie ma (usługa ją otwiera) — świadomy wyjątek od „agent startuje tylko po kliknięciu”, wyłącznie dla
// „+” → Superagent. Przy Superagencie pigułka silnika jest zawsze: „Claude Code” (zaznaczony) i „Codex” wyszarzony
// z dopiskiem „Soon”, niewybieralny (`superagentEngines`); Superagent dalej zawsze na Claude Code.
import Foundation

/// Narzędzie nowego agenta (`provider` w `POST /api/spawn`).
public enum WidgetPlusProvider: String, Equatable, Sendable, CaseIterable {
  case claude, codex
  public var title: String { self == .claude ? "Claude Code" : "Codex" }
}

/// Pozycja listy silników w „+”: silnik i czy da się go wybrać (Codex przy Superagencie: zapowiedź „Soon”).
public struct WidgetPlusEngineItem: Equatable, Sendable {
  public var provider: WidgetPlusProvider
  public var enabled: Bool
  public init(_ provider: WidgetPlusProvider, enabled: Bool) {
    self.provider = provider
    self.enabled = enabled
  }
}

/// Folder, w którym wolno uruchomić agenta (projekt usługi z `canSpawn`).
public struct WidgetPlusFolder: Equatable, Sendable {
  public var id: String
  /// Nazwa do pokazania: ścieżka z „~”, gdy krótka, inaczej nazwa projektu.
  public var label: String

  public init(id: String, label: String) {
    self.id = id
    self.label = label
  }

  /// Folder z wiersza `projects[]`: krótka ścieżka (`~/site`) albo nazwa projektu.
  public static func from(_ p: WidgetProjectRow, home: String = NSHomeDirectory()) -> WidgetPlusFolder {
    var path = p.cwd
    if !home.isEmpty, path == home || path.hasPrefix(home + "/") { path = "~" + path.dropFirst(home.count) }
    let label = !path.isEmpty && path.count <= WidgetPlusLayout.folderChars ? path : (p.label.isEmpty ? path : p.label)
    return WidgetPlusFolder(id: p.id, label: label)
  }
}

/// Pole „+” otwarte dla przewodnika: prompt, stały folder i zdania pod polem (bez ścieżek i bez stanu na dysku).
public struct WidgetPlusGuide: Equatable, Sendable {
  /// Prompt podstawiony w polu (zaczyna się od wywołania skilla przewodnika).
  public var prompt: String
  /// Napis pigułki folderu: „modularOS-guide (new folder)” albo „modularOS-guide”.
  public var folderLabel: String
  /// Zdanie pod polem: okno Terminala i folder.
  public var note: String
  /// Dodatkowe zdanie (np. przewodnik ruszy bez dawnych promptów); nil = bez.
  public var warning: String?

  public init(prompt: String, folderLabel: String, note: String, warning: String? = nil) {
    self.prompt = prompt; self.folderLabel = folderLabel; self.note = note; self.warning = warning
  }
}

/// Główny przycisk pola: „Send” (cel Superagent) albo „Start” (folder albo pole przewodnika).
public enum WidgetPlusPrimary: Equatable, Sendable {
  case start, send
  public var title: String { self == .start ? "Start" : "Send" }
}

public enum WidgetPlusPhase: Equatable, Sendable {
  /// Pole tekstowe z wyborem celu i narzędzia.
  case compose
  /// Kliknięte „Start” albo „Send”: czeka na usługę (pole stoi z „Starting…” / „Sending…”).
  case starting
}

/// Efekt do wykonania przez kontroler.
public enum WidgetPlusEffect: Equatable, Sendable {
  /// Tekst człowieka do sesji dnia Superagenta (`POST /api/superagent/session {from:"plus", text}`); wynik wraca do
  /// `sent` z tym `token`.
  case askSuperagent(token: Int, text: String)
  /// `POST /api/spawn` z `confirm:true` i `from:"plus"` — wyłącznie z `start()` przy wybranym folderze.
  case spawn(token: Int, CommanderSpawn)
  /// Pole przewodnika po „Start”: folder i skill, potem `POST /api/superagent/session {from:"start", prompt}` (prompt
  /// tylko z zamkniętej listy trasy); wynik wraca do `guideReady` z tym `token`.
  case openSuperagent(token: Int, prompt: String)
  /// Systemowy wybór folderu i `POST /api/projects/add`.
  case chooseFolder
  /// Klasa do dziennika (bez treści).
  case log(String)
}

public enum WidgetPlusCopy {
  /// Pierwsza pozycja wyboru celu (domyślna): sesja dnia Superagenta.
  public static let superagent = "Superagent"
  /// Dopisek przy Codexie na liście silników Superagenta (decyzja 5: zapowiedź, niewybieralny).
  public static let soon = "Soon"
  /// Podpowiedź pola przy celu „Superagent” (bez obietnic o dawnych sesjach: te czyta dopiero po „Learn how you work”).
  public static let placeholderSuperagent = "Ask your Superagent…"
  public static let placeholder = "What should the new agent do?"
  public static let terminal = "Opens in a new Terminal window."
  public static let starting = "Starting…"
  public static let sending = "Sending…"
  public static let chooseFolder = "Choose folder…"
  public static let noFolders = "No folders yet. Choose one to start an agent in."
  public static let needsFolder = "Choose a folder for the new agent."
  public static let badText = "This text can't start an agent. Remove the dash at the start or shorten it."
  public static let folderFailed = "Couldn't add that folder."
  /// Otwarcie przewodnika przy polu z własnym tekstem człowieka: tekst zostaje (okno „Get started” zostaje otwarte).
  public static let guideKeptDraft = "Your text is still here. Press Cancel, then click again in Get started."
  /// Odmowa sterowania Terminalem przy starcie przewodnika (rozpoznana odmowa Automatyzacji z usługi).
  public static let guideTerminal = "Claude didn't start: Terminal didn't open. In System Settings › Privacy & Security › Automation, allow modularOS to control Terminal, then click Start again."
}

public enum WidgetPlusLayout {
  /// Pole kliknięcia „+” w pasie (pt): co najmniej 22 × 22.
  public static let hit: CGFloat = 22
  /// Znak „+” (pt).
  public static let glyph: CGFloat = 13
  /// Najdłuższa ścieżka pokazana zamiast nazwy projektu.
  public static let folderChars = 24
  /// Pole: najwyżej 3 linie, potem przewijanie.
  public static let fieldLines = 3
}

/// Wiersz przycisków pola „+”: pigułka folderu, narzędzie, „Cancel” i przyciski główne w szerokości pola.
/// Czysty rachunek na szerokościach (widok mierzy napisy tymi samymi krojami): przyciski nigdy nie są skracane,
/// pierwsza oddaje miejsce pigułka folderu (nazwa skrócona w środku, najwyżej do `folderMin`), a gdy i tak się nie
/// mieści — wybory idą do pierwszego wiersza, przyciski do drugiego (wyrównane do prawej).
/// Liczba wierszy i szerokość pigułki są stałe dla danego pola: liczy je najszerszy zestaw przycisków, jaki pole może
/// pokazać (`layout(…, buttonSets:)`), więc zmiana celu, „Starting…” ani „Sending…” nie przestawiają układu.
public struct WidgetPlusRow: Equatable, Sendable {
  /// Odstęp między elementami wiersza (`HStack(spacing:)`).
  public static let spacing: CGFloat = 8
  /// Najmniejszy odstęp przed przyciskami (`Spacer(minLength:)`).
  public static let minGap: CGFloat = 4
  /// Odstęp między pierwszym a drugim wierszem.
  public static let rowGap: CGFloat = 4
  /// Najmniej tyle znaków nazwy folderu po skróceniu w środku (pełna nazwa zostaje w menu).
  public static let folderMinChars = 10

  /// Dwa wiersze: wybory wyżej, przyciski niżej.
  public var twoRows: Bool
  /// Szerokość pigułki folderu (≤ naturalnej; mniejsza = nazwa skrócona w środku).
  public var folderWidth: CGFloat

  public init(twoRows: Bool, folderWidth: CGFloat) {
    self.twoRows = twoRows
    self.folderWidth = folderWidth
  }

  /// Układ w szerokości `width`: `folder` = naturalna szerokość pigułki folderu, `folderMin` = jej szerokość po
  /// skróceniu do `folderMinChars` znaków, `tool` = narzędzie (pigułka albo napis), `buttons` = „Cancel” i przyciski
  /// główne w kolejności.
  public static func layout(width: CGFloat, folder: CGFloat, folderMin: CGFloat, tool: CGFloat,
                            buttons: [CGFloat]) -> WidgetPlusRow {
    let lower = min(folder, folderMin)
    let room = width - fixed(tool: tool, buttons: buttons)
    if room >= lower { return WidgetPlusRow(twoRows: false, folderWidth: min(folder, room)) }
    // Pierwszy wiersz: folder, narzędzie i odstęp do prawej krawędzi.
    let top = width - tool - 2 * spacing - minGap
    return WidgetPlusRow(twoRows: true, folderWidth: max(0, min(folder, top)))
  }

  /// Układ stały dla pola: ten sam wynik przy każdym zestawie przycisków z `buttonSets` (liczony z najszerszego).
  public static func layout(width: CGFloat, folder: CGFloat, folderMin: CGFloat, tool: CGFloat,
                            buttonSets: [[CGFloat]]) -> WidgetPlusRow {
    let widest = buttonSets.max { fixed(tool: tool, buttons: $0) < fixed(tool: tool, buttons: $1) } ?? []
    return layout(width: width, folder: folder, folderMin: folderMin, tool: tool, buttons: widest)
  }

  /// Jeden wiersz bez pigułki folderu: narzędzie, odstęp przed przyciskami, przyciski i odstępy między elementami.
  public static func fixed(tool: CGFloat, buttons: [CGFloat]) -> CGFloat {
    let items = 3 + buttons.count  // folder, narzędzie, odstęp, przyciski
    return tool + minGap + buttons.reduce(0, +) + CGFloat(items - 1) * spacing
  }

  /// Szerokości wierszy po ułożeniu (do sprawdzenia, że każdy mieści się w polu).
  public func rowWidths(tool: CGFloat, buttons: [CGFloat]) -> [CGFloat] {
    let b = buttons.reduce(0, +) + CGFloat(max(0, buttons.count - 1)) * Self.spacing
    if !twoRows { return [folderWidth + Self.fixed(tool: tool, buttons: buttons)] }
    return [folderWidth + 2 * Self.spacing + tool + Self.minGap, Self.minGap + Self.spacing + b]
  }
}

/// Miejsce pola i karty „+” w treści wcięcia.
public enum WidgetPlusStack {
  /// Otwarta karta pytania albo zgody ma pierwszeństwo: stoi nad polem „+”, które jej nie spycha w dół.
  public static func below(_ lines: WidgetLinesBody?) -> Bool { lines?.open != nil }
  /// Wysokość, którą może zająć „+”: sufit treści pod pasem minus reszta treści.
  public static func room(maxBody: CGFloat, rest: CGFloat) -> CGFloat { max(0, maxBody - rest) }
}

/// Porażka przygotowania folderu przewodnika (przed `POST /api/superagent/session`): prawdziwe zdanie pod polem.
public struct WidgetPlusGuideFailure: Error, Equatable, Sendable {
  public var text: String
  public init(_ text: String) { self.text = text }
}

public struct WidgetPlus: Equatable, Sendable {
  public private(set) var open = false
  public private(set) var phase: WidgetPlusPhase = .compose
  public private(set) var draft = ""
  /// Cel: sesja dnia Superagenta (domyślny przy każdym otwarciu pola) albo folder (`folder`).
  public private(set) var toSuperagent = true
  /// Folder nowego agenta, gdy celem nie jest Superagent.
  public private(set) var folder: WidgetPlusFolder?
  public private(set) var provider: WidgetPlusProvider = .claude
  /// Jedno zdanie pod polem (odmowa Superagenta, brak folderu, zły tekst).
  public private(set) var notice: String?
  /// Foldery z migawki (projekty z `canSpawn`, bez folderu przewodnika) i czy wolno wybrać Codex.
  public private(set) var folders: [WidgetPlusFolder] = []
  /// Kolejność menu i domyślnego wyboru. Stara usługa bez listy narzędzi zakładała Claude Code.
  public private(set) var providers: [WidgetPlusProvider] = [.claude]
  public var codexAllowed: Bool { providers.contains(.codex) }
  public var providerAvailable: Bool { providers.contains(provider) }
  /// Pigułka silnika jest zawsze (decyzja 5, 2.13.0): pole przewodnika, cel = folder i cel Superagent („Claude Code”).
  public var showsProvider: Bool { true }
  /// Pigułka silnika z menu: przy Superagencie zawsze (Claude Code i Codex „Soon”), przy folderze, gdy jest wybór.
  public var showsProviderMenu: Bool {
    guide == nil && (toSuperagent || providers.count > 1 || (!providerAvailable && !providers.isEmpty))
  }
  /// Silniki Superagenta: Claude Code (jedyny wybieralny) i Codex jako zapowiedź — także gdy Codexa nie ma na Macu.
  public static let superagentEngines = [WidgetPlusEngineItem(.claude, enabled: true), WidgetPlusEngineItem(.codex, enabled: false)]
  /// Silnik na pigułce: przy Superagencie zawsze Claude Code (`provider` bez zmian, dotyczy tylko celu-folderu).
  public var shownProvider: WidgetPlusProvider { guide == nil && toSuperagent ? .claude : provider }
  /// Lista menu silników: przy Superagencie `superagentEngines`, przy folderze dostępne silniki (wszystkie wybieralne).
  public var engineMenu: [WidgetPlusEngineItem] {
    guide == nil && toSuperagent ? WidgetPlus.superagentEngines : providers.map { WidgetPlusEngineItem($0, enabled: true) }
  }
  /// Przy utracie narzędzia nie wysyłamy szkicu do innego modelu (Superagent nie używa wyboru silnika).
  public var providerNotice: String? {
    guard guide != nil || !toSuperagent, !providerAvailable, phase != .starting else { return nil }
    if guide != nil { return "The guide needs Claude Code. Check that it’s available, then try again." }
    if providers.isEmpty { return "No agent is available. Check Claude Code or Codex, then try again." }
    return "\(provider.title) is unavailable. Choose another agent."
  }
  /// Nowy agent otworzy się w oknie Terminala (z migawki usługi; nil = nie wiadomo → bez zdania).
  public private(set) var opensTerminal = false
  private var token = 0
  /// Folder wybrany przez człowieka (nie podmieniamy go domyślnym przy kolejnej migawce).
  private var folderChosen = false
  /// W polu stoi przykładowe zdanie z „Show me” (zaznaczone: pisanie je zastępuje); gaśnie przy pierwszej zmianie.
  public private(set) var example = false
  /// Pole przewodnika (nil = zwykłe pole).
  public private(set) var guide: WidgetPlusGuide?
  /// Tekst przewodnika z chwili „Start”.
  private var guidePrompt: String?
  /// Projekty folderu przewodnika (z migawki): nie stoją na liście folderów zwykłego pola.
  public private(set) var guideFolders: Set<String> = []
  /// Domyślny folder z ostatniej migawki.
  private var defaultId: String?

  public init() {}

  /// „+” jest w pasie: usługa odpowiada i umie uruchamiać agentów.
  public static func available(linkUp: Bool, mine: Bool, spawnAvailable: Bool?) -> Bool {
    linkUp && mine && spawnAvailable != false
  }

  /// „+” widać (i przyjmuje kliknięcia) tylko przy rozwiniętym wcięciu — ten sam warunek, który rozwija listę — albo
  /// przy otwartym polu. W spoczynku jego miejsce w pasie stoi puste.
  public static func visible(expanded: Bool, open: Bool) -> Bool { expanded || open }

  /// Główny przycisk pola: „Send” przy celu Superagent, inaczej „Start”.
  public var primary: WidgetPlusPrimary { guide == nil && toSuperagent ? .send : .start }

  /// W polu stoi podstawiony tekst, którego człowiek nie zmienił (przykład albo prompt przewodnika).
  public var untouched: Bool { example || (guide.map { draft == $0.prompt } ?? false) }

  /// Podpowiedź w pustym polu.
  public var placeholder: String { guide == nil && toSuperagent ? WidgetPlusCopy.placeholderSuperagent : WidgetPlusCopy.placeholder }

  /// Napis pigułki celu: folder przewodnika, „Superagent”, folder albo „Choose folder…”.
  public var targetLabel: String {
    if let g = guide { return g.folderLabel }
    if toSuperagent { return WidgetPlusCopy.superagent }
    return folder?.label ?? WidgetPlusCopy.chooseFolder
  }

  // MARK: migawka

  /// Dane z migawki: foldery (kolejność usługi), domyślny folder, narzędzia, okno Terminala. `guideFolders` = projekty
  /// folderu przewodnika (nie trafiają na listę: zastępuje je „Superagent”).
  public mutating func update(folders: [WidgetPlusFolder], defaultId: String?, claude: Bool = true, codex: Bool, opensTerminal: Bool,
                              guideFolders: Set<String> = []) {
    self.guideFolders.formUnion(guideFolders)
    self.folders = folders.filter { !self.guideFolders.contains($0.id) }
    providers = WidgetPlusProvider.allCases.filter { $0 == .claude ? claude : codex }
    // Tylko nowy lub pusty formularz dostaje automatyczny wybór. Przewodnik zawsze wymaga Claude Code.
    if !open || (guide == nil && phase == .compose && (example || draft.isEmpty)) {
      chooseAvailableProvider()
    }
    self.opensTerminal = opensTerminal
    let present = folder.map { f in self.folders.contains { $0.id == f.id } } ?? false
    if let f = folder, present, let fresh = self.folders.first(where: { $0.id == f.id }) { folder = fresh }
    self.defaultId = defaultId
    // Brakujący folder dostaje domyślny przy zamkniętym polu albo w polu, w którym człowiek go nie wybrał; w trakcie
    // uruchamiania i w polu przewodnika folder stoi.
    if !present, guide == nil, !open || (!folderChosen && phase == .compose) {
      folder = usualDefault()
      if !open { folderChosen = false }
    }
  }

  private mutating func chooseAvailableProvider() {
    if !providerAvailable, let first = providers.first { provider = first }
  }

  /// Domyślny folder z ostatniej migawki.
  private func usualDefault() -> WidgetPlusFolder? {
    defaultId.flatMap { id in folders.first { $0.id == id } } ?? folders.first
  }

  /// Domyślny folder: projekt najświeższego własnego agenta, inaczej pierwszy folder z listy. Projekty z `avoid`
  /// (folder przewodnika) nigdy nie są domyślne; gdy zostaje tylko taki, domyślnego folderu nie ma.
  public static func defaultFolder(agents: [WidgetAgent], mine: [String], folders: [WidgetPlusFolder],
                                   avoid: Set<String> = []) -> String? {
    let usable = folders.filter { !avoid.contains($0.id) }
    let ids = Set(usable.map(\.id))
    let own = Set(mine)
    let fresh = agents.filter { own.contains($0.id) && !$0.closed }
      .sorted { ($0.lastActive ?? 0) > ($1.lastActive ?? 0) }
      .compactMap { $0.project?.id }.first { ids.contains($0) }
    return fresh ?? usable.first?.id
  }

  // MARK: pole

  /// Klik w „+”: otwiera pole albo zamyka całość (jak Cancel). Cel z ustawienia „What should + do?” (`NotchLayout.plus`):
  /// Superagent (domyślnie) albo projekt — ostatnio użyty folder, a bez niego pierwszy z listy (bez folderów: „Choose
  /// folder…”) — z silnikiem `engine`, gdy jest na Macu. Pigułka celu dalej przełącza cel w tym otwarciu.
  public mutating func toggle(_ target: NotchLayout.Plus = .superagent, engine: WidgetEngine = .claude) -> [WidgetPlusEffect] {
    if open { return cancel() }
    chooseAvailableProvider()
    open = true
    phase = .compose
    draft = ""
    toSuperagent = target != .project
    notice = nil
    example = false
    guide = nil
    if target == .project {
      folder = lastFolderId.flatMap { id in folders.first { $0.id == id } } ?? folders.first
      let want: WidgetPlusProvider = engine == .codex ? .codex : .claude
      if providers.contains(want) { provider = want }
      return [.log("plus.open project")]
    }
    return [.log("plus.open")]
  }

  /// Folder ostatnio wybrany albo użyty w „+” (cel otwarcia przy `plus = project`).
  private var lastFolderId: String?

  /// „Show me” (krok „Start your first agent” listy „Get started”, gdy nie ma Claude Code): pole otwarte z jednym
  /// przykładowym zdaniem do podmiany i celem = domyślny folder (Superagent bez Claude Code nie ruszy, a przykład mówi
  /// o folderze). Niczego nie wysyła ani nie uruchamia — Enter przy nietkniętym przykładzie nic nie robi, a „Start” jak
  /// zawsze tylko kliknięciem.
  public mutating func openExample(_ text: String) -> [WidgetPlusEffect] {
    var fx: [WidgetPlusEffect] = []
    if !open { fx = toggle() }
    guard phase == .compose, guide == nil else { return fx }
    // Tekst wpisany przez człowieka zostaje (przykład tylko do pustego pola albo w miejsce poprzedniego przykładu).
    guard example || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return fx }
    draft = text
    example = true
    toSuperagent = false
    chooseAvailableProvider()
    return fx + [.log("plus.example")]
  }

  /// Pole jest zajęte i pole przewodnika by go nie zastąpiło: „Starting…”, „Sending…” albo tekst, który człowiek
  /// napisał sam.
  public var guideBlocked: Bool {
    guard open else { return false }
    guard phase == .compose else { return true }
    return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !untouched
  }

  /// „Set up with Claude”: pole z promptem przewodnika (widoczny, niezaznaczony), folderem przewodnika i Claude Code.
  /// Niczego nie zakłada i nie uruchamia. Własny tekst człowieka w otwartym polu zostaje (zdanie pod polem).
  public mutating func openGuide(_ g: WidgetPlusGuide) -> [WidgetPlusEffect] {
    if open {
      guard phase == .compose else { return [] }
      if guideBlocked {
        notice = WidgetPlusCopy.guideKeptDraft
        return [.log("plus.guide kept-draft")]
      }
    } else {
      _ = toggle()
    }
    example = false
    guide = g
    draft = g.prompt
    provider = .claude
    notice = nil
    return [.log("plus.guide")]
  }

  public mutating func type(_ text: String) {
    guard open, phase == .compose else { return }
    if text != draft { example = false }
    draft = text
    if notice != nil, notice != WidgetPlusCopy.noFolders { notice = nil }
  }

  /// Wybór „Superagent” w menu celu. Niczego nie wysyła.
  public mutating func pickSuperagent() {
    guard open, guide == nil, phase == .compose else { return }
    toSuperagent = true
    if notice == WidgetPlusCopy.needsFolder || notice == WidgetPlusCopy.noFolders || notice == WidgetPlusCopy.badText { notice = nil }
  }

  /// Wybór folderu w menu celu. Niczego nie uruchamia.
  public mutating func pickFolder(_ id: String) {
    guard open, guide == nil, phase == .compose, let f = folders.first(where: { $0.id == id }) else { return }
    folder = f
    folderChosen = true
    lastFolderId = f.id
    toSuperagent = false
    chooseAvailableProvider()
    if notice != nil { notice = nil }
  }

  /// Enter w polu: przy celu „Superagent” wysyła tekst (jak sowa); w polu przewodnika = „Start” (tekst zmieniony przez
  /// człowieka). Przy wybranym folderze Enter NIC nie robi: agent rusza wyłącznie kliknięciem „Start”. Pusty tekst
  /// i nietknięty, podstawiony tekst też nic nie robią.
  public mutating func submit() -> [WidgetPlusEffect] {
    guard open, phase == .compose, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
    if untouched { return [] }
    if guide != nil { return start() }
    return toSuperagent ? send() : []
  }

  public mutating func pickProvider(_ p: WidgetPlusProvider) {
    guard open, phase == .compose, guide == nil, !toSuperagent, providers.contains(p) else { return }
    provider = p
  }

  /// „Choose folder…”: systemowy wybór folderu (kontroler) i `POST /api/projects/add`.
  public mutating func chooseFolder() -> [WidgetPlusEffect] {
    guard open, phase == .compose, guide == nil else { return [] }
    return [.chooseFolder]
  }

  /// Folder dodany trasą `projects/add`: wybrany od razu jako cel, także zanim pojawi się w migawce.
  public mutating func folderAdded(_ f: WidgetPlusFolder?) {
    guard open, guide == nil, phase == .compose else { return }
    guard let f else {
      notice = WidgetPlusCopy.folderFailed
      return
    }
    if !folders.contains(where: { $0.id == f.id }) { folders.append(f) }
    folder = f
    folderChosen = true
    lastFolderId = f.id
    toSuperagent = false
    chooseAvailableProvider()
    notice = nil
  }

  // MARK: Superagent

  /// „Send” albo Enter przy celu „Superagent”: tekst człowieka do sesji dnia (usługa otwiera albo wznawia ją na to
  /// kliknięcie). Nigdy nie uruchamia agenta w folderze.
  public mutating func send() -> [WidgetPlusEffect] {
    guard open, phase == .compose, guide == nil, toSuperagent else { return [] }
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return [] }
    guard text.count <= SuperagentSessionClient.maxText else {
      notice = SuperagentSessionCopy.tooLong
      return []
    }
    notice = nil
    phase = .starting
    token += 1
    return [.log("plus.send"), .askSuperagent(token: token, text: text)]
  }

  /// Wynik wysyłki do Superagenta: przyjęta (sesja otwarta, wznowiona, wysunięta albo tekst wpisany) = pole się
  /// zamyka; odmowa = tekst zostaje w polu z jednym zdaniem.
  public mutating func sent(token t: Int, _ r: Result<SuperagentSessionReply, SuperagentSessionFailure>) -> [WidgetPlusEffect] {
    guard open, phase == .starting, t == token, guide == nil, toSuperagent else { return [] }
    switch r {
    case let .success(reply):
      reset()
      return [.log("plus.sent \(reply.result.rawValue)")]
    case let .failure(e):
      phase = .compose
      notice = SuperagentSessionClient.sentence(e)
      return [.log("plus.sent refused")]
    }
  }

  // MARK: start

  /// „Start” — JEDYNA droga do `.spawn` (i do `.openSuperagent` pola przewodnika). Przy wybranym folderze: dosłowny
  /// tekst człowieka od razu, bez modelu i bez karty pośredniej, z `from:"plus"`. Przy celu „Superagent” nic nie robi.
  public mutating func start() -> [WidgetPlusEffect] {
    guard open, phase == .compose, providerAvailable else { return [] }
    if guide != nil { return startGuide() }
    guard !toSuperagent else { return [] }
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return [] }
    guard let f = folder else {
      notice = folders.isEmpty ? WidgetPlusCopy.noFolders : WidgetPlusCopy.needsFolder
      return []
    }
    guard let p = CommanderClient.spawnPrompt(text) else {
      notice = WidgetPlusCopy.badText
      return []
    }
    notice = nil
    phase = .starting
    token += 1
    lastFolderId = f.id
    return [.log("plus.start own"),
            .spawn(token: token, CommanderSpawn(project: f.id, projectLabel: f.label, prompt: p, provider: provider.rawValue,
                                                from: CommanderSpawn.fromPlus))]
  }

  /// „Start” w polu przewodnika: tekst z pola (te same reguły co zawsze), potem przygotowanie folderu przez sterownik.
  private mutating func startGuide() -> [WidgetPlusEffect] {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return [] }
    guard let p = CommanderClient.spawnPrompt(text) else {
      notice = WidgetPlusCopy.badText
      return []
    }
    guidePrompt = p
    notice = nil
    phase = .starting
    token += 1
    return [.log("plus.start guide"), .openSuperagent(token: token, prompt: p)]
  }

  /// Wynik „Start” w polu przewodnika: sesja dnia Superagenta otwarta, wznowiona albo wysunięta = pole się zamyka;
  /// błąd = zdanie pod polem, tekst zostaje do ponownego „Start”.
  public mutating func guideReady(token t: Int, _ r: Result<SuperagentSessionReply, WidgetPlusGuideFailure>) -> [WidgetPlusEffect] {
    guard open, phase == .starting, t == token, guide != nil, guidePrompt != nil else { return [] }
    switch r {
    case let .success(reply):
      reset()
      return [.log("plus.guide \(reply.result.rawValue)")]
    case let .failure(e):
      guidePrompt = nil
      phase = .compose
      // To samo zdanie stoi już pod polem: bez powtórzenia.
      notice = e.text == guide?.warning ? nil : e.text
      return [.log("plus.guide failed")]
    }
  }

  /// Wynik uruchomienia: sukces zamyka pole (agent pojawi się na liście), błąd = jedno zdanie pod polem z tekstem do
  /// poprawienia. `automationDenied`: usługa rozpoznała odmowę sterowania Terminalem (`CommanderClient.automationDenied`).
  public mutating func started(token t: Int, _ r: Result<SpawnReply, CommanderFailure>,
                               automationDenied: Bool = false) -> [WidgetPlusEffect] {
    guard open, phase == .starting, t == token, guide == nil, !toSuperagent else { return [] }
    switch r {
    case .success:
      reset()
      return [.log("plus.started ok")]
    case let .failure(e):
      phase = .compose
      notice = BubbleModel.spawnText(e)
      return [.log("plus.started error=\(BubbleModel.code(e))")]
    }
  }

  /// „Cancel”, Esc albo drugi klik w „+”: zamyka bez wysyłania i bez uruchamiania. W trakcie (żądanie już poszło) nic
  /// nie robi.
  public mutating func cancel() -> [WidgetPlusEffect] {
    guard open, phase != .starting else { return [] }
    reset()
    return [.log("plus.cancel")]
  }

  /// Usługa przestała odpowiadać: całość znika bez uruchamiania.
  public mutating func linkLost() -> [WidgetPlusEffect] {
    guard open else { return [] }
    reset()
    return []
  }

  private mutating func reset() {
    open = false
    phase = .compose
    draft = ""
    toSuperagent = true
    notice = nil
    example = false
    guide = nil
    guidePrompt = nil
    token += 1
  }
}
