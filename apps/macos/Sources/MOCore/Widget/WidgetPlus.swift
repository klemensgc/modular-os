// „+” przy kropkach wcięcia (WP-SUPERAGENT-CC §21, 2.11.0): jedno pole z wyborem celu. Czysty automat bez AppKit,
// sieci i zegara — kontroler wykonuje efekty (`WidgetPlusEffect`) i podaje wyniki z powrotem z tym samym `token`.
//
//   „+” (widoczny tylko przy rozwiniętym wcięciu albo otwartym polu, `visible`) → pole (compose): tekst i cel (pigułka
//   z menu: pierwsza pozycja „Superagent”, potem foldery z `canSpawn` i „Choose folder…”). Cel otwarcia wybiera
//   ustawienie „What should + do?” (domyślnie nowy agent w projekcie).
//   · cel „Superagent”: „Send” i Enter wysyłają tekst człowieka poleceniem silnika
//     (`.askSuperagent` → `modularos app say`); w pustym polu przycisk to „Open” (`.openSuperagent`): sama rozmowa.
//     Sukces zamyka pole; odmowa zostawia tekst w polu z jednym zdaniem;
//   · cel = folder: silnik do wyboru i główny przycisk „Start” → `.spawn` od razu z dosłownym tekstem pola
//     (`CommanderClient.spawnPrompt`), z `from:"plus"` — tryb startu wybiera usługa, nie aplikacja. Start WYŁĄCZNIE
//     kliknięciem: Enter i spacja przy wybranym folderze niczego nie uruchamiają;
//   · cel = osoba (klik w jej sowę, WP-ROZMOWA): to samo pole pod rozmową z nią, bez pigułki celu. „Send” i Enter: pytanie
//     idzie do superagenta z adresatem (`.askPerson`), a gdy osoba czeka na odpowiedź, wychodzi od razu
//     (`.answerPerson`). „Draft it” prosi superagenta o szkic, który wraca do pustego pola. Po wysłaniu pole zostaje.
//     Tekst do końca idzie tam, dokąd był pisany (`aim`): własne pytanie zostaje pytaniem, choć osoba w tym czasie o coś
//     zapytała, a odpowiedź na pytanie już rozstrzygnięte nie idzie nigdzie. Obie rzeczy mówi zdanie pod polem.
//
// Twarda zasada: `.spawn` powstaje WYŁĄCZNIE w `start()` przy wybranym folderze, czyli z kliknięcia „Start”. `submit()`
// (Enter), wybór celu, wysyłka do superagenta, zamknięcie i upływ czasu nigdy go nie dają. Drugi `start()` w trakcie
// uruchamiania nic nie robi (podwójne kliknięcie = jeden agent). Wynik o starym `token` jest pomijany.
import Foundation

/// Narzędzie nowego agenta (`provider` w `POST /api/spawn`).
public enum WidgetPlusProvider: String, Equatable, Sendable, CaseIterable {
  case claude, codex
  public var title: String { self == .claude ? "Claude Code" : "Codex" }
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

/// Osoba, z którą człowiek rozmawia w polu.
public struct WidgetPlusPerson: Equatable, Sendable {
  public var slug: String
  /// Imię do podpowiedzi.
  public var first: String
  /// Pytania tej osoby bez odpowiedzi, od najstarszego.
  public var open: [String]
  /// Pytanie, na które idzie odpowiedź; nil = człowiek pyta.
  public var asks: String? { open.first }
  /// Początek tego pytania, gdy czeka ich kilka.
  public var quote: String?
  /// Szkic odpowiedzi od superagenta.
  public var draft: String?
  /// Superagent właśnie pisze szkic.
  public var drafting = false
  /// Dlaczego szkicu jeszcze nie ma.
  public var note: String?
  /// Wskazówki człowieka do tego szkicu: wracają do pola razem z powodem.
  public var hint: String?

  public init(slug: String, first: String, open: [String] = [], quote: String? = nil, draft: String? = nil, drafting: Bool = false, note: String? = nil, hint: String? = nil) {
    self.slug = slug
    self.first = first
    self.open = open
    self.quote = quote
    self.draft = draft
    self.drafting = drafting
    self.note = note
    self.hint = hint
  }
}

/// Główny przycisk pola: „Send” (cel Superagent; w pustym polu „Open”) albo „Start” (folder).
public enum WidgetPlusPrimary: Equatable, Sendable {
  case start, send, open
  public var title: String {
    switch self {
    case .start: return "Start"
    case .send: return "Send"
    case .open: return "Open"
    }
  }
}

public enum WidgetPlusPhase: Equatable, Sendable {
  /// Pole tekstowe z wyborem celu i narzędzia.
  case compose
  /// Kliknięte „Start” albo „Send”: czeka na usługę (pole stoi z „Starting…” / „Sending…”).
  case starting
}

/// Efekt do wykonania przez kontroler.
public enum WidgetPlusEffect: Equatable, Sendable {
  /// Tekst człowieka do superagenta; wynik wraca do `sent` z tym `token`.
  case askSuperagent(token: Int, text: String)
  /// Sama rozmowa superagenta; wynik wraca do `opened` z tym `token`.
  case openSuperagent(token: Int)
  /// Pytanie do osoby: słowa do superagenta z adresatem; wynik wraca do `sent`.
  case askPerson(token: Int, slug: String, text: String)
  /// Odpowiedź człowieka na pytanie osoby, bez zmian; wynik wraca do `sent`.
  case answerPerson(token: Int, question: String, text: String)
  /// Prośba o szkic odpowiedzi (`text` = wskazówki, może być pusty); wynik wraca do `sent`.
  case draftAnswer(token: Int, slug: String, question: String, text: String)
  /// Zdanie po zamknięciu pola (notka przy wcięciu).
  case say(String)
  /// `POST /api/spawn` z `confirm:true` i `from:"plus"` — wyłącznie z `start()` przy wybranym folderze.
  case spawn(token: Int, CommanderSpawn)
  /// Systemowy wybór folderu i `POST /api/projects/add`.
  case chooseFolder
  /// Klasa do dziennika (bez treści).
  case log(String)
}

public enum WidgetPlusCopy {
  /// Pierwsza pozycja wyboru celu.
  public static let superagent = "Superagent"
  /// Podpowiedź pola przy celu „Superagent”.
  public static let placeholderSuperagent = "Ask your superagent…"
  public static let placeholder = "What should the new agent do?"
  public static let terminal = "Opens in a new Terminal window."
  public static let starting = "Starting…"
  public static let sending = "Sending…"
  public static let opening = "Opening…"
  public static let draftIt = "Draft it"
  public static let drafting = "Drafting…"
  /// W polu stoi szkic superagenta, którego człowiek nie zmienił.
  public static let theirDraft = "Superagent's draft"
  public static let chooseFolder = "Choose folder…"
  /// Cel to nowy agent, a folderu jeszcze nie ma: dlaczego „Start” jest nieaktywny i co można wybrać w pigułce celu.
  public static let noFolders = "Choose a folder for the new agent, or Superagent."
  /// Enter przy nowym agencie: agent rusza tylko kliknięciem.
  public static let clickStart = "Click Start to start the agent."
  public static let badText = "This text can't start an agent. Remove the dash at the start or shorten it."
  public static let folderFailed = "Couldn't add that folder."
  /// Bez silnika na tym Macu „Send” i „Open” zaczynają jego ustawienie (Claude Code dostał tekst instalacji).
  public static let setUpFirst = "Your superagent isn't set up yet. Finish that in Claude Code, then come back."
}

public enum WidgetPlusLayout {
  /// Pole kliknięcia „+” w pasie (pt): co najmniej 22 × 22.
  public static let hit: CGFloat = 22
  /// Znak „+” (pt).
  public static let glyph: CGFloat = 13
  /// Najdłuższa ścieżka pokazana zamiast nazwy projektu.
  public static let folderChars = 24
  /// Pole: najwyżej 3 linie, w rozmowie z osobą 12 (szkic czyta się przed wysłaniem), potem przewijanie.
  public static let fieldLines = 3
  public static let personLines = 12
  /// „Send” i Enter milczą tyle po tym, jak w polu sam stanął tekst: drugi z dwóch szybkich kliknięć go nie wyśle.
  public static let unseenMs = 1000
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

/// Miejsce pola „+” w treści wcięcia: zawsze pierwsze, tuż pod pasem, także przy otwartej karcie pytania albo zgody.
/// Człowiek właśnie kliknął „+”, więc pole musi być widać; lista z kartą dostaje resztę wysokości i przewija się pod nim.
public enum WidgetPlusStack {
  /// Sufit skorupy dla listy, gdy nad nią stoi pole o wysokości `plus` (0 = pole zamknięte).
  public static func listCeiling(_ ceiling: CGFloat, plus: CGFloat) -> CGFloat { max(0, ceiling - max(0, plus)) }
}

public struct WidgetPlus: Equatable, Sendable {
  public private(set) var open = false
  public private(set) var phase: WidgetPlusPhase = .compose
  public private(set) var draft = ""
  /// Cel: superagent albo folder (`folder`).
  public private(set) var toSuperagent = true
  /// Osoba, z którą jest ta rozmowa; nil = zwykłe „+”.
  public private(set) var person: WidgetPlusPerson?
  /// Tekst w drodze z rozmowy: pole pustoszeje od razu, po odmowie wraca.
  private var posted = ""
  /// Szkic i wskazówki, które już stały w polu przy tym pytaniu: te same nie wracają po wyczyszczeniu.
  private var usedDraft: Unsent?, usedHint: Unsent?
  /// Numer tekstu, który sam stanął w polu i którego człowiek nie miał jeszcze kiedy przeczytać (`WidgetPlusLayout.unseenMs`).
  public private(set) var unseen: Int?
  private var arrivals = 0
  /// Pytanie, na które odpowiada tekst w polu (nil = własne pytanie): ustala je pierwsza litera i nic go potem nie zmienia.
  private var aim: String?
  /// Tamto pytanie rozstrzygnięto w międzyczasie: tekst nie ma dokąd pójść.
  private var stranded: Bool { !draft.isEmpty && aim.map { person?.open.contains($0) != true } == true }
  /// Pytanie osoby, na które pójdzie to, co stoi w polu; puste pole czeka na odpowiedź na najstarsze.
  public var answers: String? { draft.isEmpty ? person?.asks : stranded ? nil : aim }
  /// Co się zmieniło, odkąd człowiek zaczął pisać.
  private var moved: String? {
    guard let p = person, !draft.isEmpty else { return nil }
    if stranded { return "That question is already settled. Clear this to write something new." }
    return aim == nil && p.asks != nil ? "\(p.first) asked you something. This still goes out as your own question." : nil
  }
  private struct Unsent: Equatable { var text: String, aim: String? }
  /// Niewysłany tekst każdej osoby: przypadkowe zamknięcie niczego nie kasuje.
  private var unsent: [String: Unsent] = [:]
  /// Folder nowego agenta, gdy celem nie jest Superagent.
  public private(set) var folder: WidgetPlusFolder?
  public private(set) var provider: WidgetPlusProvider = .claude
  /// Zdanie po ostatniej próbie (odmowa superagenta, nieudany folder, zły tekst, błąd startu).
  public private(set) var notice: String?
  /// Foldery z migawki (projekty z `canSpawn`, bez folderu superagenta) i czy wolno wybrać Codex.
  public private(set) var folders: [WidgetPlusFolder] = []
  /// Kolejność menu i domyślnego wyboru. Stara usługa bez listy narzędzi zakładała Claude Code.
  public private(set) var providers: [WidgetPlusProvider] = [.claude]
  public var codexAllowed: Bool { providers.contains(.codex) }
  public var providerAvailable: Bool { providers.contains(provider) }
  /// Silnik wybiera się tylko dla nowego agenta w folderze; menu, gdy jest wybór.
  public var showsProvider: Bool { !toSuperagent }
  public var showsProviderMenu: Bool {
    showsProvider && (providers.count > 1 || (!providerAvailable && !providers.isEmpty))
  }
  /// Przy utracie narzędzia nie wysyłamy szkicu do innego modelu (superagent nie używa wyboru silnika).
  public var providerNotice: String? {
    guard !toSuperagent, !providerAvailable, phase != .starting else { return nil }
    if providers.isEmpty { return "No agent is available. Check Claude Code or Codex, then try again." }
    return "\(provider.title) is unavailable. Choose another agent."
  }
  /// Jedno zdanie pod polem: brak narzędzia, wynik ostatniej próby, a bez nich brak folderu dla nowego agenta.
  public var sentence: String? {
    providerNotice ?? notice ?? moved ?? person?.note ?? (!toSuperagent && folder == nil ? WidgetPlusCopy.noFolders : nil)
  }
  /// Nowy agent otworzy się w oknie Terminala (z migawki usługi; nil = nie wiadomo → bez zdania).
  public private(set) var opensTerminal = false
  private var token = 0
  /// Folder wybrany przez człowieka (nie podmieniamy go domyślnym przy kolejnej migawce).
  private var folderChosen = false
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

  private var text: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// Główny przycisk pola: przy osobie „Send”, przy celu Superagent „Send” (puste pole: „Open”), inaczej „Start”.
  public var primary: WidgetPlusPrimary { person != nil ? .send : toSuperagent ? (text.isEmpty ? .open : .send) : .start }
  /// Przycisk działa: „Open” zawsze, „Send” z tekstem, „Start” z tekstem, folderem i dostępnym silnikiem.
  public var primaryEnabled: Bool { phase == .compose && unseen == nil && (person == nil || !text.isEmpty) && !stranded && (toSuperagent || (providerAvailable && folder != nil && !text.isEmpty)) }

  /// „Draft it” obok „Send”: osoba czeka na odpowiedź, a w polu nie stoi nic innego.
  public var showsDraft: Bool { person?.asks != nil && answers == person?.asks }
  /// W polu stoi szkic superagenta bez zmian.
  public var holdsDraft: Bool { !draft.isEmpty && draft == usedDraft?.text }

  /// Podpowiedź w pustym polu.
  public var placeholder: String {
    if let p = person { return "\(p.asks == nil ? "Ask" : "Answer") \(p.first)…" }
    return toSuperagent ? WidgetPlusCopy.placeholderSuperagent : WidgetPlusCopy.placeholder
  }

  /// Napis pigułki celu: „Superagent”, folder albo „Choose folder…”.
  public var targetLabel: String {
    if toSuperagent { return WidgetPlusCopy.superagent }
    return folder?.label ?? WidgetPlusCopy.chooseFolder
  }

  // MARK: migawka

  /// Dane z migawki: foldery (kolejność usługi), domyślny folder, narzędzia, okno Terminala.
  public mutating func update(folders: [WidgetPlusFolder], defaultId: String?, claude: Bool = true, codex: Bool, opensTerminal: Bool) {
    self.folders = folders
    providers = WidgetPlusProvider.allCases.filter { $0 == .claude ? claude : codex }
    // Tylko nowy lub pusty formularz dostaje automatyczny wybór.
    if !open || (phase == .compose && draft.isEmpty) {
      chooseAvailableProvider()
    }
    self.opensTerminal = opensTerminal
    let present = folder.map { f in self.folders.contains { $0.id == f.id } } ?? false
    if let f = folder, present, let fresh = self.folders.first(where: { $0.id == f.id }) { folder = fresh }
    self.defaultId = defaultId
    // Brakujący folder dostaje domyślny przy zamkniętym polu albo w polu, w którym człowiek go nie wybrał; w trakcie
    // uruchamiania folder stoi.
    if !present, !open || (!folderChosen && phase == .compose) {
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

  /// Domyślny folder: projekt najświeższego własnego agenta, inaczej pierwszy folder z listy.
  public static func defaultFolder(agents: [WidgetAgent], mine: [String], folders: [WidgetPlusFolder]) -> String? {
    let ids = Set(folders.map(\.id))
    let own = Set(mine)
    let fresh = agents.filter { own.contains($0.id) && !$0.closed }
      .sorted { ($0.lastActive ?? 0) > ($1.lastActive ?? 0) }
      .compactMap { $0.project?.id }.first { ids.contains($0) }
    return fresh ?? folders.first?.id
  }

  // MARK: pole

  /// Klik w „+”: otwiera pole albo zamyka całość (jak Cancel). Cel z ustawienia „What should + do?” (`NotchLayout.plus`):
  /// Superagent albo projekt — ostatnio użyty folder, a bez niego domyślny (`defaultFolder`; bez folderów:
  /// „Choose folder…”) — z silnikiem `engine`, gdy jest na Macu. Pigułka celu dalej przełącza cel w tym otwarciu.
  public mutating func toggle(_ target: NotchLayout.Plus, engine: WidgetEngine = .claude) -> [WidgetPlusEffect] {
    if open, person == nil || phase == .starting { return cancel() }
    reset()
    chooseAvailableProvider()
    open = true
    phase = .compose
    draft = ""
    toSuperagent = target != .project
    notice = nil
    if target == .project {
      folder = lastFolderId.flatMap { id in folders.first { $0.id == id } } ?? usualDefault()
      let want: WidgetPlusProvider = engine == .codex ? .codex : .claude
      if providers.contains(want) { provider = want }
      return [.log("plus.open project")]
    }
    return [.log("plus.open")]
  }

  /// Folder ostatnio wybrany albo użyty w „+” (cel otwarcia przy `plus = project`).
  private var lastFolderId: String?

  /// Klik w osobę: rozmowa z nią w tym samym polu; drugi klik w tę samą ją zamyka. Tekst wpisany do kogoś innego nie
  /// przechodzi na nową osobę.
  public mutating func toggle(_ p: WidgetPlusPerson) -> [WidgetPlusEffect] {
    guard phase == .compose else { return [] }
    if open, person?.slug == p.slug { return cancel() }
    reset()
    open = true
    person = p
    (draft, aim) = unsent[p.slug].map { ($0.text, $0.aim) } ?? ("", nil)
    takeDraft()
    return [.log("plus.open person")]
  }

  /// Zdanie o czymś, co człowiek kliknął w rozmowie (nieudane otwarcie, ponowienie).
  public mutating func note(_ sentence: String?) {
    guard open, person != nil else { return }
    notice = sentence
  }

  /// Świeży stan rozmowy z osobą: na co czeka i czy przyszedł szkic. Nietknięty szkic do innego pytania znika.
  public mutating func update(person p: WidgetPlusPerson) {
    guard open, phase == .compose, person?.slug == p.slug else { return }
    // Zdanie sprzed zmiany nie zasłania tego, co się zmieniło.
    if p.open != person?.open { notice = nil }
    person = p
    if holdsDraft, stranded { draft = "" }
    takeDraft()
  }

  /// Szkic wchodzi do pustego pola albo na miejsce nietkniętych wskazówek: tego, co człowiek napisał, nie zastępuje.
  private mutating func takeDraft() {
    guard phase == .compose, let q = person?.asks else { return }
    let d = person?.draft.map { Unsent(text: $0, aim: q) }, h = person?.hint.map { Unsent(text: $0, aim: q) }
    if let d, d != usedDraft, draft.isEmpty || Unsent(text: draft, aim: aim) == usedHint {
      usedDraft = d
      arrive(d)
    } else if let h, h != usedHint, draft.isEmpty {
      usedHint = h
      arrive(h)
    }
  }

  private mutating func arrive(_ t: Unsent) {
    (draft, aim) = (t.text, t.aim)
    notice = nil
    arrivals += 1
    unseen = arrivals
  }

  /// Człowiek miał czas zobaczyć tekst `n`; nowszy czeka na swoją kolej.
  public mutating func seen(_ n: Int) {
    if unseen == n { unseen = nil }
  }

  public mutating func type(_ text: String) {
    // Po Enterze pole oddaje ten sam tekst jeszcze raz: to nie jest dalsze pisanie, zdanie zostaje.
    guard open, phase == .compose, text != draft else { return }
    if draft.isEmpty { aim = person?.asks }
    draft = text
    notice = nil
    unseen = nil
    takeDraft()
  }

  /// Wybór „Superagent” w menu celu. Niczego nie wysyła.
  public mutating func pickSuperagent() {
    guard open, phase == .compose else { return }
    toSuperagent = true
    notice = nil
  }

  /// Wybór folderu w menu celu. Niczego nie uruchamia.
  public mutating func pickFolder(_ id: String) {
    guard open, phase == .compose, let f = folders.first(where: { $0.id == id }) else { return }
    folder = f
    folderChosen = true
    lastFolderId = f.id
    toSuperagent = false
    chooseAvailableProvider()
    if notice != nil { notice = nil }
  }

  /// Enter w polu: przy celu „Superagent” wysyła tekst (jak sowa); przy wybranym folderze
  /// niczego nie uruchamia: agent rusza wyłącznie kliknięciem „Start”, a pole mówi to jednym zdaniem. Pusty tekst nic
  /// nie robi.
  public mutating func submit() -> [WidgetPlusEffect] {
    guard open, phase == .compose, !text.isEmpty else { return [] }
    if toSuperagent { return send() }
    if primaryEnabled { notice = WidgetPlusCopy.clickStart }
    return []
  }

  public mutating func pickProvider(_ p: WidgetPlusProvider) {
    guard open, phase == .compose, !toSuperagent, providers.contains(p) else { return }
    provider = p
  }

  /// „Choose folder…”: systemowy wybór folderu (kontroler) i `POST /api/projects/add`.
  public mutating func chooseFolder() -> [WidgetPlusEffect] {
    guard open, phase == .compose else { return [] }
    return [.chooseFolder]
  }

  /// Folder dodany trasą `projects/add`: wybrany od razu jako cel, także zanim pojawi się w migawce.
  public mutating func folderAdded(_ f: WidgetPlusFolder?) {
    guard open, phase == .compose else { return }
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

  /// „Send” albo Enter przy celu „Superagent”: tekst człowieka do superagenta; klik w „Open” (puste pole) otwiera samą
  /// rozmowę. Nigdy nie uruchamia agenta w folderze.
  public mutating func send() -> [WidgetPlusEffect] {
    guard open, phase == .compose, toSuperagent else { return [] }
    if let p = person {
      guard primaryEnabled else { return [] }
      guard let q = answers else { return post { .askPerson(token: $0, slug: p.slug, text: $1) } }
      return post(answer: true) { .answerPerson(token: $0, question: q, text: $1) }
    }
    guard text.utf16.count <= SuperagentSay.maxText else {
      notice = SuperagentSay.tooLong
      return []
    }
    notice = nil
    phase = .starting
    token += 1
    if text.isEmpty { return [.log("plus.open-superagent"), .openSuperagent(token: token)] }
    return [.log("plus.send"), .askSuperagent(token: token, text: text)]
  }

  /// „Draft it”: szkic pisze superagent; to, co stoi w polu, to wskazówki dla niego.
  public mutating func askDraft() -> [WidgetPlusEffect] {
    guard open, phase == .compose, let p = person, let q = p.asks, answers == q, !p.drafting else { return [] }
    let out = post { .draftAnswer(token: $0, slug: p.slug, question: q, text: $1) }
    person?.drafting = !out.isEmpty
    usedHint = nil
    return out
  }

  private mutating func post(answer: Bool = false, _ effect: (Int, String) -> WidgetPlusEffect) -> [WidgetPlusEffect] {
    guard text.utf16.count <= (answer ? SuperagentSay.maxAnswer : SuperagentSay.maxText) else {
      notice = answer ? SuperagentSay.answerTooLong : SuperagentSay.tooLong
      return []
    }
    notice = nil
    phase = .starting
    token += 1
    let out = effect(token, text)
    posted = draft
    draft = ""
    return [.log("plus.person"), out]
  }

  /// Wynik wysyłki do superagenta: przyjęta = pole się zamyka i zostaje notka; odmowa = tekst zostaje w polu z jednym
  /// zdaniem.
  public mutating func sent(token t: Int, _ r: SuperagentSay) -> [WidgetPlusEffect] {
    guard open, phase == .starting, t == token, toSuperagent else { return [] }
    if case let .refused(sentence) = r {
      phase = .compose
      if person != nil {
        person?.drafting = false
        draft = posted
      }
      notice = sentence
      return [.log("plus.sent refused")]
    }
    if person != nil {
      // Rozmowa zostaje: następne słowo wysłane widać w dymku.
      phase = .compose
      return [.log("plus.sent")]
    }
    reset()
    return [.log("plus.sent"), .say(r.sentence ?? SuperagentSay.sent)]
  }

  /// Wynik „Open”: nil = rozmowa otwarta, pole się zamyka; inaczej zdanie pod polem.
  public mutating func opened(token t: Int, _ sentence: String?) {
    guard open, phase == .starting, t == token, toSuperagent else { return }
    guard let sentence else { return reset() }
    phase = .compose
    notice = sentence
  }

  // MARK: start

  /// „Start” — JEDYNA droga do `.spawn`. Przy wybranym folderze: dosłowny
  /// tekst człowieka od razu, bez modelu i bez karty pośredniej, z `from:"plus"`. Przy celu „Superagent” nic nie robi.
  public mutating func start() -> [WidgetPlusEffect] {
    guard open, phase == .compose, providerAvailable else { return [] }
    guard !toSuperagent else { return [] }
    guard !text.isEmpty, let f = folder else { return [] }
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

  /// Wynik uruchomienia: sukces zamyka pole (agent pojawi się na liście), błąd = jedno zdanie pod polem z tekstem do
  /// poprawienia.
  public mutating func started(token t: Int, _ r: Result<SpawnReply, CommanderFailure>) -> [WidgetPlusEffect] {
    guard open, phase == .starting, t == token, !toSuperagent else { return [] }
    switch r {
    case .success:
      reset()
      return [.log("plus.started ok")]
    case let .failure(e):
      phase = .compose
      notice = e.spawnText
      return [.log("plus.started error=\(e.logCode)")]
    }
  }

  /// „Cancel”, Esc albo drugi klik w „+”: zamyka bez wysyłania i bez uruchamiania. W trakcie (żądanie już poszło) nic
  /// nie robi.
  public mutating func cancel() -> [WidgetPlusEffect] {
    guard open, phase != .starting else { return [] }
    reset()
    return [.log("plus.cancel")]
  }

  /// Usługa przestała odpowiadać: całość znika bez uruchamiania. Rozmowa z osobą jej nie potrzebuje.
  public mutating func linkLost() -> [WidgetPlusEffect] {
    guard open, person == nil else { return [] }
    reset()
    return []
  }

  private mutating func reset() {
    if let p = person { unsent[p.slug] = draft.isEmpty || holdsDraft ? nil : Unsent(text: draft, aim: aim) }
    open = false
    phase = .compose
    draft = ""
    toSuperagent = true
    person = nil
    usedDraft = nil
    unseen = nil
    notice = nil
    token += 1
  }
}
