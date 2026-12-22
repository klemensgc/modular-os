// Settings › Plugins › Other Macs jako dane: stan, wiersze (klucz–wartość, komenda, Maki, pole dodania Maca) i pozycje
// wiersza z fokusem. Rysuje je `MultiplayerSettingsView`; tu nie ma AppKit ani SwiftUI.
//
// Zasady, które ten plik pilnuje (testy w `MultiplayerPaneTests`):
//   · włączenie to gest w panelu: zapisuje `switch-v1` w pęku kluczy przez `MultiplayerController` (nie trasa usługi);
//   · usuwanie, odmowa i cofnięcie dostępu są zawsze wypisane i klikalne;
//   · parowanie, nadanie roli, prompty z własnych Maków, nowy klucz i reset klucza zatwierdza wyłącznie kliknięcie;
//   · kod porównawczy to pole `words` usługi bez przekształceń; porównuje się cały kod (słowa i cyfry);
//   · zdjęcie roli i wyłączenie działają od razu; gdy usługa nie zapisała zmiany (503 `not-saved`), panel mówi to
//     wprost i daje `retry`;
//   · stoją tu tylko Twoje Maki (ten sam login Tailscale); prośba z cudzego loginu nie jest rysowana, a para z cudzym
//     loginem ma wyłącznie „Remove”.
import Foundation


public enum MPTone: String, Equatable, Sendable { case tx, tx2, dim, amber, red, copper }

/// Wiersz z fokusem.
public enum MPFocus: Hashable, Sendable {
  case title
  case ownControl
  case mac(String)
  case field
}

/// Klawisz naciśnięty w panelu (widok tłumaczy zdarzenia klawiatury na te wartości).
public enum MPStroke: String, Equatable, Sendable {
  case space, enter, cmdEnter, cmdDelete, esc, up, down, cmdC, cmdR, cmdG, tab
  /// Tylko klik (WP-SUPERAGENT-CC §7.2, D10): pozycja bez klawisza. `MPKeyRoute` nigdy jej nie daje, więc zgoda,
  /// wysyłka, odmowa i włączenie z taką pozycją nie reagują na Enter, spację, ⌘↵ ani ⌘G.
  case click

  /// Klawisze, które nigdy nie prowadzą do zgody, wysyłki ani włączenia (§7.2, test `ConsentKeysTests`).
  public static let neverConsent: Set<MPStroke> = [.enter, .cmdEnter, .space, .cmdG]
}

public enum MPAction: Equatable, Sendable {
  case turnOn, turnOff
  case copyCommand
  /// Klik `copy` przy adresie tego Maca: pełny adres z portem do schowka.
  case copyAddress
  case checkAgain
  case tryAgain
  case armReset, confirmReset
  /// Ponowienie obniżenia zaufania, którego usługa nie zapisała (503 `not-saved`).
  case retry
  case cancel
  case invite
  case cancelInvite(String)
  case accept(String)
  case decline(String)
  case armRole(String)
  case grantRole(String)
  case dropRole(String)
  /// Ten Mac oddaje rolę, którą trzyma na tamtym (`own/{id}/revoke`): obniżenie zaufania, bez uzbrajania.
  case giveUp(String)
  case ownControl(Bool)
  /// Pierwszy z dwóch gestów włączenia `ownControl`: pokazuje skutek; włącza dopiero `⌘↵` albo klik (`ownControl(true)`).
  case armOwnControl
  case confirmKey(String)
  /// Strona zapraszająca porównała kod drugiej strony (`peers/confirm`); także para odczytana bez pieczęci.
  case confirmPair(String)
  case remove(String)
  /// Fokus o wiersz w górę (-1) albo w dół (1).
  case move(Int)
  /// Pauza pary (obniżenie zaufania, od razu) i wznowienie (tylko z procesu aplikacji).
  case pause(String)
  case resume(String)
  /// Czy nowe Maki mogą prosić o parę (`settings {acceptRequests}`).
  case acceptRequests(Bool)
  /// Reconnect pary w miejscu jednym kliknięciem (`peers/reconnect`, bez kodów i okna).
  case reconnect(String)

  /// Akcje, które zgadzają się, wysyłają albo włączają (§7.2): nigdy na klawiszu z `MPStroke.neverConsent`.
  public var consents: Bool {
    switch self {
    case .turnOn, .accept, .grantRole, .ownControl(true), .confirmKey, .confirmPair, .resume, .acceptRequests(true), .invite,
         .decline, .reconnect:
      return true
    default:
      return false
    }
  }
}

/// Tekst z kolorem.
public struct MPSide: Equatable, Sendable {
  public var text: String
  public var tone: MPTone
  public init(text: String, tone: MPTone) { self.text = text; self.tone = tone }
}

/// Pozycja linii klawiszy: klawisz, słowo, akcja; każda jest też przyciskiem.
public struct MPKey: Equatable, Sendable {
  /// Pozycja tylko do kliknięcia (`MPStroke.click`): bez klawisza w linii, samo słowo.
  public static func click(_ word: String, _ action: MPAction, keeps: Bool = false, side: Bool? = nil) -> MPKey {
    MPKey(.click, "", word, action, keeps: keeps, side: side)
  }

  public var stroke: MPStroke
  public var label: String
  public var word: String
  public var action: MPAction
  /// Usuwanie, odmowa i cofnięcie dostępu: nigdy nie ustępuje z linii.
  public var keeps: Bool
  /// Pozycja poboczna (kopiowanie, ruch fokusu, oddanie roli): stoi przy prawej krawędzi linii.
  public var side: Bool

  public init(_ stroke: MPStroke, _ label: String, _ word: String, _ action: MPAction, keeps: Bool = false,
              side: Bool? = nil) {
    self.stroke = stroke
    self.label = label
    self.word = word
    self.action = action
    self.keeps = keeps
    switch action {
    case .copyCommand, .move, .giveUp: self.side = side ?? true
    default: self.side = side ?? false
    }
  }

  /// Wycofanie z wiersza (`decline`, `remove`, `cancel invite`): stoi w linii także obok zdania stanu.
  public var withdraws: Bool {
    switch action {
    case .decline, .remove, .cancelInvite: return true
    default: return false
    }
  }
}

public struct MPMacRow: Equatable, Sendable {
  public var peerId: String
  public var name: String
  public var host: String
  public var state: String
  public var tone: MPTone
  public var focused: Bool
  public var dimmed: Bool
}

public enum MPLine: Equatable, Sendable {
  /// Klucz w kolumnie 72 pt, wartość `tx2`; `strong` = słowa klucza do porównania (600, `tx`).
  case kv(key: String, value: String, strong: Bool)
  /// Wiersz treści.
  case text(String, MPTone)
  /// Komenda do wpisania w Terminalu (znak `$`).
  case command(String)
  /// 6 pt.
  case gap
  /// Drugi wiersz tytułu w tej samej kolumnie (12 pt nad nim), np. `your Macs`; `focus` = wiersz przełącznika.
  case title(String, right: String, tone: MPTone, focus: MPFocus?)
  case mac(MPMacRow)
  /// Wiersz pod wierszem Maca, wcięty 30 pt.
  case sub(String, right: String?, tone: MPTone, strong: Bool)
  /// Pole `› add a Mac`.
  case field(String, focused: Bool)
  /// Krok ze znakiem w kolumnie znaku.
  case signed(String, String, sign: MPTone, tone: MPTone)
  /// Adres, który człowiek przenosi na drugiego Maca: klucz w kolumnie 72 pt, wartość cała (zawijana w kolumnie, bez
  /// wielokropka) i klikalne `copy` po prawej (`MPAction.copyAddress`).
  case address(key: String, value: String)
  /// Wiersz-gest pod wierszem Maca (wcięty 30 pt): tekst `tx` i klawisz po prawej; klik robi `action`.
  case action(String, key: String, action: MPAction)
}

public struct MultiplayerPaneModel: Equatable, Sendable {
  public var title: String
  public var state: String
  public var stateTone: MPTone
  public var lines: [MPLine]
  public var keys: [MPKey]
  /// Zdanie stanu w miejscu linii klawiszy (błąd, odmowa); `keys` mogą wtedy dalej działać.
  public var sentence: (text: String, tone: MPTone)?
  public var focusOrder: [MPFocus]
  /// Wiersz z fokusem (kopia wejścia, dla widoku).
  public var focus: MPFocus = .title
  /// Pary i przełączniki dla strony okna klasycznego (`MultiplayerSettingsClassic`); nil = Multiplayer nie nasłuchuje.
  public var classic: MPClassicLists?
  /// Pozycje, które widać w linii klawiszy. Bez zdania: wszystkie. Przy zdaniu: obok niego `retry` i wycofania
  /// wiersza z fokusem (`decline`, `remove`, `cancel invite`), które nigdy nie ustępują; gdy nie ma żadnej, `esc`
  /// (jeśli zdanie zostawia na nie miejsce). Pozostałe pozycje działają dalej z klawiatury.
  public var visibleKeys: [MPKey] {
    guard let s = sentence else { return keys }
    let beside = keys.filter { $0.action == .retry || $0.withdraws }
    if !beside.isEmpty { return beside }
    return s.text.count <= 44 ? [MPKey(.esc, "esc", "", .cancel)] : []
  }

  public static func == (a: Self, b: Self) -> Bool {
    a.title == b.title && a.state == b.state && a.stateTone == b.stateTone && a.lines == b.lines && a.keys == b.keys
      && a.sentence?.text == b.sentence?.text && a.sentence?.tone == b.sentence?.tone && a.focusOrder == b.focusOrder
      && a.focus == b.focus && a.classic == b.classic
  }
}

/// Wszystko, z czego powstaje panel.
public struct MultiplayerPaneInput: Equatable, Sendable {
  public var vault: MultiplayerVaultState
  /// Bramka klucza bieżącego dziecka (nil = jeszcze nie sprawdzano).
  public var gate: KeyGateDecision?
  /// Usługa nie zgłasza zdalnego dostępu w `/api/capabilities`.
  public var serviceTooOld: Bool
  /// `GET status`; nil = jeszcze nie odczytano albo usługa nie ma jeszcze klucza (404).
  public var status: MultiplayerStatus?
  public var peers: [MultiplayerPeer]
  /// Pełna komenda `tailscale serve` (aplikacja jej nie wykonuje, tylko kopiuje).
  public var command: String
  public var thisMac: String
  public var focus: MPFocus
  public var resetArmed: Bool
  public var roleArmed: String?
  /// Włączenie promptów z własnych Maków uzbrojone (skutek na ekranie, czeka na `⌘↵` albo klik).
  public var ownControlArmed: Bool = false
  /// Ostatni gest nie zapisał klucza w pęku kluczy.
  public var saveFailed: Bool
  /// Klucz powstał gestem w tym oknie (pierwsze włączenie albo reset), a usługa zna już pary.
  public var newKey: Bool
  public var field: String
  /// Zdanie odmowy po ostatniej akcji (jedna linia), z kolorem.
  public var refusal: String?
  public var refusalTone: MPTone
  /// Pary, którym rolę `own` zdjął tamten Mac (oddał ją), a nie gest na tym; wiersz mówi `turned off remotely`.
  public var remoteOff: Set<String> = []
  /// Wyłączenie działa, ale pęk kluczy go jeszcze nie zapisał (`MultiplayerController.Status.disablePending`).
  public var disablePending: Bool = false
  /// Wyłączono gestem, a `GET status` jeszcze nie potwierdził `enabled:false`.
  public var awaitingOff: Bool = false
  /// Ostatnia zmiana pary albo wyłącznika nie została zapisana przez usługę; `retry` ją powtarza.
  public var retry: Bool = false
  /// Wiersz, na którym stał fokus, gdy padło wywołanie do powtórzenia: `retry` stoi tylko na nim i tylko przy zdaniu.
  public var retryFocus: MPFocus?
  /// Zaproszenie albo przyjęcie, którego tamten Mac nie dostał (`clock-skew` albo `unreachable`); trzymane, dopóki
  /// para nie zmieni stanu albo panel się nie zamknie.
  public var undelivered: [String: String] = [:]
  public init(vault: MultiplayerVaultState, gate: KeyGateDecision? = nil, serviceTooOld: Bool = false,
              status: MultiplayerStatus? = nil, peers: [MultiplayerPeer] = [], command: String, thisMac: String,
              focus: MPFocus = .title, resetArmed: Bool = false, roleArmed: String? = nil, saveFailed: Bool = false,
              newKey: Bool = false, field: String = "", refusal: String? = nil, refusalTone: MPTone = .amber) {
    self.vault = vault
    self.gate = gate
    self.serviceTooOld = serviceTooOld
    self.status = status
    self.peers = peers
    self.command = command
    self.thisMac = thisMac
    self.focus = focus
    self.resetArmed = resetArmed
    self.roleArmed = roleArmed
    self.saveFailed = saveFailed
    self.newKey = newKey
    self.field = field
    self.refusal = refusal
    self.refusalTone = refusalTone
  }
}

public enum MultiplayerPane {
  public static let title = "Other Macs"
  public static let placeholder = "add a Mac · name.tailnet.ts.net:8443"

  /// `tailscale serve` dla wejścia Multiplayera; `name` = `TailscaleProbe.commandName` (reszta stała).
  public static func command(_ name: String) -> String {
    "\(name) serve --bg --https=\(MultiplayerAddress.servePort) http://127.0.0.1:\(DOCK_MP_PORT_DEFAULT)"
  }

  /// Adres bez `https://` (tak pokazuje go panel).
  public static func host(_ address: String?) -> String {
    guard let a = address else { return "—" }
    return a.hasPrefix("https://") ? String(a.dropFirst(8)) : a
  }

  /// Adres tego Maca do przepisania na drugim: bez `https://`, zawsze z portem (pole `add a Mac` przyjmuje go w tej
  /// postaci). nil = usługa nie zna jeszcze adresu.
  public static func carried(_ address: String?) -> String? {
    guard let a = address, !a.isEmpty else { return nil }
    let h = host(a)
    return h.contains(":") ? h : "\(h):\(MultiplayerAddress.servePort)"
  }

  /// Znaki kroju 12 pt w wierszu pod wierszem Maca (szerokość formy bez marginesów i wcięcia 30 pt).
  public static let subChars = Int(((SurfaceTokens.width - 2 * SurfaceTokens.padSide - 30) / SurfaceTokens.charWidth).rounded(.down))

  /// Adres pary pod jej wierszem: `address  ` i cały adres z portem, dalsze wiersze wcięte pod pierwszym; łamany jak
  /// `addressRows`, więc nic nie jest ucinane.
  static func addressSubRows(_ address: String?) -> [MPLine] {
    let key = "address  "
    let pad = String(repeating: " ", count: key.count)
    let rows = addressRows(carried(address) ?? "—", cols: subChars - key.count)
    return rows.enumerated().map { i, r in .sub((i == 0 ? key : pad) + r, right: nil, tone: .tx, strong: false) }
  }

  /// Adres w wierszach po `cols` znaków: łamany za kropką albo przed dwukropkiem, gdy się da, inaczej w miejscu.
  /// Złączone wiersze dają dokładnie adres (żaden znak nie znika).
  public static func addressRows(_ a: String, cols: Int) -> [String] {
    let n = max(1, cols)
    var rows: [String] = []
    var rest = Substring(a)
    while rest.count > n {
      let head = rest.prefix(n)
      var cut = head.endIndex
      if let i = head.lastIndex(where: { $0 == "." || $0 == ":" }), i > head.startIndex {
        cut = head[i] == "." ? head.index(after: i) : i
      }
      rows.append(String(rest[rest.startIndex..<cut]))
      rest = rest[cut...]
    }
    if !rest.isEmpty || rows.isEmpty { rows.append(String(rest)) }
    return rows
  }

  /// Adres wpisany w pole → adres dla `peers/invite` (`https://<nazwa>.ts.net:<port>`, domyślnie 8443), albo nil.
  /// Ta sama reguła co `sanitizeAddress` usługi: tylko `*.ts.net`, bez ścieżki, zapytania i danych logowania.
  public static func normalizeAddress(_ raw: String) -> String? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if s.hasPrefix("https://") { s.removeFirst(8) } else if s.contains("://") { return nil }
    while s.hasSuffix("/") { s.removeLast() }
    guard !s.isEmpty, !s.contains("/"), !s.contains("@"), !s.contains("?"), !s.contains("#") else { return nil }
    if !s.contains(":") { s += ":\(MultiplayerAddress.servePort)" }
    return MultiplayerFields.address("https://" + s)
  }

  /// Nazwa nadawana nowemu Macowi: pierwszy człon adresu.
  public static func suggestedName(_ address: String) -> String {
    let h = host(address)
    return String(h.split(separator: ".").first ?? Substring(h))
  }

  /// Tekst z drugiego Maca jako dane: bez znaków sterujących (C0, C1) i znaków zmiany kierunku pisma, w jednej linii.
  public static func clean(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    for u in s.unicodeScalars {
      let v = u.value
      if v == 0x0A || v == 0x0D || v == 0x09 { out.append(" "); continue }
      if v < 0x20 || (0x7F...0x9F).contains(v) || v == 0x061C || (0x200B...0x200F).contains(v)
        || (0x2028...0x202E).contains(v) || (0x2060...0x2069).contains(v) || v == 0xFEFF || (0xE0000...0xE007F).contains(v) {
        continue
      }
      out.append(u)
    }
    return String(out)
  }

  /// Wiersz pod wierszem mieści 40 znaków: zdanie z nazwą, a gdy nazwa jest za długa, to samo bez niej.
  static func fit(_ named: String, _ plain: String, max: Int = 40) -> String { named.count <= max ? named : plain }

  // MARK: odmowy usługi → jedna linia

  /// Tekst odmowy (W6b, jedna linia); nil = bez interfejsu (tylko dziennik: `app-only`, `agent-caller`).
  public static func refusalText(status: Int?, code: String?, name: String = "that Mac") -> (String, MPTone)? {
    guard let status else { return ("the service didn’t answer · try again", .amber) }
    switch code {
    case "not-in-beta": return ("not in this beta", .dim)
    case "own-needs-stage-2": return ("this Mac’s key is not in the Keychain yet", .amber)
    case "not-own-login": return ("can’t confirm both Macs use your login", .amber)
    case "key-mismatch": return ("its key changed while you checked", .amber)
    case "bad-state": return ("finish pairing with \(name) first", .amber)
    case "no-address": return ("this Mac has no Tailscale address yet", .amber)
    case "duplicate": return ("already in your Macs", .dim)
    case "not-saved": return (notSaved, .red)
    case "own-off": return ("\(name) no longer takes prompts from this Mac", .dim)
    case "preview-expired": return ("the preview expired · preview again", .amber)
    case "reconfirm-required": return ("confirm the hidden parts again", .amber)
    case "not-confirmed": return ("compare \(name)’s code first", .amber)
    // Etap 5: Tailscale nie potwierdził tej pary (inne konto albo inny klucz pod adresem): nic się nie zmieniło.
    case "identity-unconfirmed": return ("Tailscale didn’t confirm \(name) · compare the code", .amber)
    case "app-only", "agent-caller", "unidentified-caller": return nil
    case "bad-request": return ("not a Tailscale address · name.tailnet.ts.net:8443", .red)
    case "not found", "unknown-peer", "not-paired": return ("\(name) is no longer in your Macs", .dim)
    default: return ("refused by the service · \(code ?? String(status))", .amber)
    }
  }

  // MARK: model

  public static func focusOrder(_ i: MultiplayerPaneInput) -> [MPFocus] {
    guard isOn(i), let st = i.status, !["no-address", "port-busy", "no-port"].contains(st.gate) else { return [.title] }
    let order: [MPFocus] = [.title, .ownControl] + shown(i).map { .mac($0.peerId) } + [.field]
    return order
  }

  /// Własny Mac: to samo konto Tailscale albo para z rolą własnego Maka.
  public static func isOwn(_ p: MultiplayerPeer) -> Bool { p.sameLogin || p.role == "own" }

  /// Pary, które strona pokazuje: bez próśb z cudzego loginu (obcy Mac nie jest Twoim Makiem).
  public static func shown(_ i: MultiplayerPaneInput) -> [MultiplayerPeer] {
    i.peers.filter { !($0.state == "invited-in" && $0.login != nil && !$0.sameLogin) }
  }

  /// Przełącznik zapisany w pęku kluczy, włączony i bez niezapisanego wyłączenia.
  public static func isOn(_ i: MultiplayerPaneInput) -> Bool { i.vault.switchedOn && !i.disablePending }

  /// Linia klawiszy dla `reset key…` (uzbraja; reset dopiero `⌘↵` albo klik w następnym kroku).
  static let resetKey = MPKey(.cmdDelete, "⌘⌫", "reset key…", .armReset, keeps: true)

  public static func make(_ i: MultiplayerPaneInput) -> MultiplayerPaneModel {
    var m = MultiplayerPaneModel(title: title, state: "", stateTone: .dim, lines: [], keys: [], sentence: nil,
                                 focusOrder: focusOrder(i), focus: i.focus)
    let copy = MPKey(.cmdC, "⌘C", "copy command", .copyCommand)

    // 1. Stany, w których nic nie wychodzi (klucz, bundel, usługa), w kolejności pierwszeństwa.
    if i.serviceTooOld {
      m.state = "off · service too old"; m.stateTone = .amber
      m.lines = [.text("update modularOS on this Mac first", .tx2)]
      return m
    }
    if i.resetArmed {
      m.state = "reset key?"; m.stateTone = .amber
      m.lines = [.text("this Mac gets a new key and a new code", .tx2), .text("every paired Mac asks to compare the", .tx2),
                 .text("whole code again · every role that takes", .tx2), .text("prompts is switched off until then", .tx2)]
      m.keys = [MPKey(.cmdEnter, "⌘↵", "reset key", .confirmReset, keeps: true), MPKey(.esc, "esc", "cancel", .cancel)]
      return m
    }
    switch i.vault {
    case .unreadable:
      m.state = "off · key unreadable"; m.stateTone = .amber
      m.lines = [.text("this Mac’s key can’t be read from Keychain", .tx2), .text("nothing is sent or taken until it can", .tx2)]
      m.keys = [MPKey(.cmdR, "⌘R", "try again", .tryAgain), resetKey]
      return withRefusal(m, i)
    case .missing:
      m.state = "off · key missing"; m.stateTone = .amber
      m.lines = [.text("this Mac’s key is missing from Keychain", .tx2), .text("nothing is sent or taken until you reset", .tx2),
                 .text("it · paired Macs compare the code again", .tx2)]
      m.keys = [MPKey(.cmdR, "⌘R", "try again", .tryAgain), resetKey]
      return withRefusal(m, i)
    default: break
    }
    if i.saveFailed {
      m.state = "off · key not saved"; m.stateTone = .amber
      m.lines = [.text("the key couldn’t be saved to the Keychain", .tx2), .text("nothing is sent or taken until it is", .tx2)]
      m.keys = [MPKey(.cmdR, "⌘R", "try again", .tryAgain)]
      return m
    }
    if i.disablePending {
      m.state = "off · not saved"; m.stateTone = .amber
      m.lines = [.text("off now · nothing is sent or taken", .tx2), .text("the Keychain hasn’t saved it yet; it stays", .tx2),
                 .text("off after a restart until it does", .tx2)]
      m.keys = [MPKey(.cmdR, "⌘R", "try again", .tryAgain)]
      return m
    }
    if isOn(i), case let .deny(why)? = i.gate {
      _ = why
      m.state = "off · copy not verified"; m.stateTone = .amber
      m.lines = [.text("this copy of modularOS can’t be verified", .tx2), .text("install it again · nothing is sent", .tx2)]
      m.keys = [MPKey(.space, "space", "turn off", .turnOff)]
      return m
    }

    // 2. Wyłączony (domyślnie).
    guard isOn(i) else {
      if i.awaitingOff {
        // Wyłączone w pęku; usługa jeszcze nie potwierdziła `enabled:false` w `GET status`.
        m.state = "off · service still on"; m.stateTone = .amber
        m.lines = [.text("turned off here · waiting for the service", .tx2), .text("to report it stopped listening", .tx2)]
        m.keys = [MPKey.click("turn on", .turnOn), MPKey(.cmdR, "⌘R", "check again", .checkAgain)]
        return withRefusal(m, i)
      }
      m.state = "experimental · off"; m.stateTone = .dim
      m.lines = [.text("prompts for agents on your other Macs", .tx2), .text("over your Tailscale · off: nothing listens", .tx2),
                 .gap, .command(i.command), .text("you run this once in Terminal, on each Mac", .dim)]
      m.keys = [MPKey.click("turn on", .turnOn), copy]
      return m
    }

    // 3. Włączony, usługa jeszcze bez klucza albo jeszcze nie włączona (`GET status` mówi `enabled:false`).
    guard let st = i.status, st.enabled else {
      m.state = "on · starting"; m.stateTone = .dim
      m.lines = [.text("the service takes this Mac’s key when it", .tx2), .text("starts · after reset key: on its restart", .tx2),
                 .gap, .command(i.command), .text("you run this once in Terminal, on each Mac", .dim)]
      m.keys = [MPKey(.space, "space", "turn off", .turnOff), MPKey(.cmdR, "⌘R", "check again", .checkAgain), resetKey]
      return m
    }

    // 4. Włączony.
    var gateBad = true
    switch st.gate {
    case "listening" where st.listening: m.state = "on · listening"; m.stateTone = .tx2; gateBad = false
    case "no-address": m.state = "on · no address"; m.stateTone = .amber
    case "port-busy", "no-port": m.state = "on · port \(DOCK_MP_PORT_DEFAULT) is busy"; m.stateTone = .red
    default: m.state = "on · \(st.gate)"; m.stateTone = .dim
    }
    var lines: [MPLine] = []
    // Bramka nie słucha: reszta panelu znika do czasu naprawy (bez bramki nic w nim nie działa).
    if st.gate == "no-address" || st.gate == "port-busy" || st.gate == "no-port" {
      m.lines = st.gate == "no-address"
        ? [.text("Tailscale is off or signed out on this Mac", .tx2), .text("modularOS only reads its status", .tx2)]
        : [.text("another program holds the port this Mac", .tx2), .text("listens on · quit it, then check again", .tx2)]
      m.keys = [MPKey(.space, "space", "turn off", .turnOff), MPKey(.cmdR, "⌘R", "check again", .checkAgain)]
      m.focusOrder = [.title]
      return withRefusal(m, i)
    }
    let macs = shown(i)
    lines += [.kv(key: "this Mac", value: i.thisMac, strong: false),
              carried(st.selfAddress).map { .address(key: "address", value: $0) } ?? .kv(key: "address", value: "—", strong: false),
              .kv(key: "login", value: st.selfLogin ?? "—", strong: false),
              .kv(key: "code", value: st.words ?? "—",
                  strong: macs.contains { $0.state == "invited-out" || $0.state == "invited-in" })]
    if i.newKey, !i.peers.isEmpty {
      lines += [.text("this Mac has a new key · paired Macs will", .amber), .text("ask you to compare the code again", .tx2)]
    }
    if i.peers.isEmpty || gateBad {
      lines += [.gap, .command(i.command), .text("you run this once in Terminal, on each Mac", .dim)]
    }
    lines.append(.title("your Macs", right: "prompts from your Macs · \(st.ownControl ? "on" : "off")",
                        tone: st.ownControl ? .tx2 : .dim, focus: .ownControl))
    if !st.ownControl, macs.contains(where: { $0.role == "own" }) {
      lines.append(.text("off for every Mac · roles below are kept", .dim))
    }
    if i.ownControlArmed, !st.ownControl, i.focus == .ownControl {
      // Zatwierdzenie stoi kilka wierszy niżej niż wiersz, który uzbroił: podwójny klik nie włącza.
      lines += [.text("prompts from your Macs that have a role", .tx2), .text("are typed straight into your agents’", .tx2),
                .text("terminals here · no one is asked", .tx2),
                .action("turn on prompts from your Macs", key: "", action: .ownControl(true))]
    }
    var keys: [MPKey] = []
    for p in macs {
      let focused = i.focus == .mac(p.peerId)
      let (row, sub, k) = macRow(p, focused: focused, armed: i.roleArmed == p.peerId, ownControl: st.ownControl,
                                    remoteOff: i.remoteOff.contains(p.peerId))
      lines.append(.mac(row))
      if focused { lines += sub; keys = k }
    }
    lines.append(.field(i.field, focused: i.focus == .field))
    // Kroki na drugim Macu pod polem dodawania.
    if i.focus == .field || macs.isEmpty { lines += macSteps }
    m.lines = lines
    m.classic = MultiplayerSettingsClassic.lists(i, st, macs: macs)

    switch i.focus {
    case .title:
      keys = [MPKey(.space, "space", "turn off", .turnOff), resetKey]
      if gateBad { keys.append(MPKey(.cmdR, "⌘R", "check again", .checkAgain)) } else { keys.append(copy) }
    case .ownControl:
      // Wyłączenie to obniżenie zaufania (spacja, od razu); włączenie najpierw pokazuje skutek, potem `⌘↵` albo klik.
      if st.ownControl {
        keys = [MPKey(.space, "space", "turn off", .ownControl(false)), MPKey(.down, "↑↓", "Mac", .move(1))]
      } else if i.ownControlArmed {
        keys = [MPKey.click("turn on", .ownControl(true)), MPKey(.esc, "esc", "cancel", .cancel)]
      } else {
        keys = [MPKey(.space, "space", "turn on…", .armOwnControl), MPKey(.down, "↑↓", "Mac", .move(1))]
      }
    case .field:
      keys = [MPKey.click("invite", .invite), MPKey(.up, "↑↓", macs.isEmpty ? "row" : "Mac", .move(-1))]
      if i.peers.isEmpty { keys.append(copy) }
      if !i.field.isEmpty, normalizeAddress(i.field) == nil {
        m.sentence = ("not a Tailscale address · name.tailnet.ts.net:8443", .red)
      }
    case .mac: break
    }
    m.keys = keys
    return withRefusal(m, i)
  }

  /// `retry` stoi tylko przy zdaniu i tylko na wierszu, na którym padło niezapisane wywołanie: gest na innym wierszu
  /// nie powtarza zmiany pary, której kodów tam nie widać.
  public static func retryShown(_ i: MultiplayerPaneInput) -> Bool {
    i.retry && i.refusal != nil && i.retryFocus == i.focus
  }

  private static func withRefusal(_ m: MultiplayerPaneModel, _ i: MultiplayerPaneInput) -> MultiplayerPaneModel {
    var m = m
    if let r = i.refusal { m.sentence = (r, i.refusalTone) }
    if retryShown(i) {
      m.keys.removeAll { $0.stroke == .cmdR }
      m.keys.insert(MPKey(.cmdR, "⌘R", "retry", .retry, keeps: true), at: 0)
    }
    // `retry` i `cancel invite` obok pełnego zdania nie mieszczą się w 50 znakach: zdanie traci drugi człon.
    if let s = m.sentence, s.text == notSaved, lineChars(s.text, m.visibleKeys) > 50 { m.sentence = ("not saved", s.tone) }
    return m
  }

  static let notSaved = "not saved · nothing changed"

  /// Co zrobić na drugim własnym Macu. Ten sam login Tailscale: inaczej para nie powstaje.
  /// Tamten Mac pokazuje polecenie `serve` (z `⌘C`), dopóki nie ma par; kod pod `asks to pair` to kod tego Maca.
  /// Ten sam login nie zastępuje porównania kodu: po przyjęciu tam ten Mac pokazuje `compare code` i też potwierdza `⌘↵`.
  static let macSteps: [MPLine] = [
    .text("on your other Mac, same Tailscale login:", .dim),
    .signed("1", AgentCopy.settingsPath(.plugins, .otherMacs) + " · turn on", sign: .dim, tone: .tx2),
    .signed("2", "in Terminal, run the command it shows", sign: .dim, tone: .tx2),
    .signed("3", "type its address row here · ↵ invite", sign: .dim, tone: .tx2),
    .signed("4", "code there = code above, all of it:", sign: .dim, tone: .tx2),
    .signed("", "there, then here: ⌘↵ code matches · pair", sign: .dim, tone: .tx2),
  ]

  /// Szerokość linii klawiszy w znakach kroju 11 pt (332 pt = 50 znaków): zdanie, pozycje (klawisz, odstęp 6 pt
  /// liczony jako znak, słowo) i odstępy 16 pt między nimi.
  public static func lineChars(_ sentence: String?, _ keys: [MPKey]) -> Double {
    let items = (sentence.map { [$0.count] } ?? []) + keys.map { [$0.label, $0.word].filter { !$0.isEmpty }.joined(separator: " ").count }
    return Double(items.reduce(0, +)) + Double(max(0, items.count - 1)) * (16 / (332 / 50.0))
  }

  /// Wiersz Maca, wiersze pod nim (gdy ma fokus) i linia klawiszy.
  static func macRow(_ p: MultiplayerPeer, focused: Bool, armed: Bool, ownControl: Bool, remoteOff: Bool = false)
    -> (MPMacRow, [MPLine], [MPKey]) {
    let n = clean(p.displayName)
    var row = MPMacRow(peerId: p.peerId, name: n, host: clean(host(p.address)).replacingOccurrences(of: ":\(MultiplayerAddress.servePort)", with: ""),
                       state: "", tone: .tx2, focused: focused, dimmed: false)
    var sub: [MPLine] = []
    var keys: [MPKey] = []
    let words = p.words ?? "—"
    let remove = MPKey(.cmdDelete, "⌘⌫", "remove", .remove(p.peerId), keeps: true)
    // Rolę tego Maca na tamtym zna tylko tamten; oddać ją można zawsze (gdy jej nie ma, nic się nie zmienia).
    let giveUp = MPKey(.cmdG, "⌘G", "give up", .giveUp(p.peerId))
    switch p.state {
    case "invited-out":
      row.state = "invited"; row.tone = .copper
      sub = [.sub("waiting for a person at \(n)", right: nil, tone: .tx2, strong: false),
             .sub("\(n) shows this Mac’s code · all of it,", right: nil, tone: .dim, strong: false),
             .sub("words and digits, must match the code above", right: nil, tone: .dim, strong: false)]
      keys = [MPKey(.cmdDelete, "⌘⌫", "cancel invite", .cancelInvite(p.peerId), keeps: true), MPKey(.down, "↑↓", "Mac", .move(1))]
    case "invited-in":
      row.state = "asks to pair"
      do {
        row.tone = .tx
        sub = [.sub("same Tailscale login · \(p.login ?? "—")", right: nil, tone: .tx2, strong: false),
               .sub(words, right: nil, tone: .tx, strong: true),
               .sub("the whole code, words and digits, must", right: nil, tone: .tx2, strong: false),
               .sub("match the code shown on \(n)", right: nil, tone: .tx2, strong: false),
               .sub("if any part differs, decline", right: nil, tone: .tx2, strong: false)]
        keys = [MPKey.click("code matches · pair", .accept(p.peerId)),
                MPKey(.cmdDelete, "⌘⌫", "decline", .decline(p.peerId), keeps: true)]
      }
    case "unconfirmed":
      // Zaproszenie przyjęte po tamtej stronie: nic nie wychodzi ani nie wchodzi, dopóki człowiek tu nie porówna kodu.
      // Para sparowana wcześniej mówi, dlaczego porównuje się znowu (rola wraca dopiero nowym nadaniem).
      row.state = "compare code"; row.tone = .amber
      sub = [.sub(p.sameLogin ? "same Tailscale login · \(p.login ?? "—")" : "⚠ another person · \(p.login ?? "—")", right: nil,
                  tone: p.sameLogin ? .tx2 : .amber, strong: false),
             .sub(words, right: nil, tone: .tx, strong: true),
             .sub("the whole code, words and digits, must", right: nil, tone: .tx2, strong: false),
             .sub("match the code shown on \(n)", right: nil, tone: .tx2, strong: false),
             .sub("if any part differs, remove it", right: nil, tone: .tx2, strong: false)]
      if let note = p.trustNote {
        // Kod dowodzi klucza, nie adresu: cały adres z portem, zawijany (nigdy ucinany), żeby człowiek widział,
        // dokąd po ⌘↵ pójdą prompty.
        var head: [MPLine] = [.sub(note, right: nil, tone: .tx, strong: false)]
        if p.untrustedBy == "update" { head.append(.sub("then allow its prompts here again", right: nil, tone: .tx2, strong: false)) }
        sub.insert(contentsOf: head + addressSubRows(p.address), at: 0)
      }
      keys = p.sameLogin ? [MPKey.click("code matches · pair", .confirmPair(p.peerId)), remove] : [remove]
    case "key-changed":
      row.state = "key changed"; row.tone = .amber
      sub = [.sub("old  \(words)", right: "don’t compare", tone: .dim, strong: false),
             .sub("new  \(p.candidateWords ?? "—")", right: "compare this", tone: .tx, strong: true),
             .sub("compare the whole new code with the code", right: nil, tone: .tx2, strong: false),
             .sub("on \(n) · its role is off until then", right: nil, tone: .tx2, strong: false)]
      keys = [MPKey.click("confirm new key", .confirmKey(p.peerId)), remove]
    case "paused":
      row.state = "paused"; row.tone = .dim
      sub = [.sub("its code  \(words)", right: nil, tone: .tx2, strong: false)]
      if let note = p.pauseNote { sub.insert(.sub(note, right: nil, tone: .tx, strong: false), at: 0) }
      // Wznowienie podnosi zaufanie: tylko `⌘↵`, jak u osoby. Rola (jeśli była) wraca razem z parą.
      keys = [MPKey.click("resume", .resume(p.peerId)), remove, MPKey(.down, "↑↓", "Mac", .move(1))]
    case _ where !p.sameLogin:
      // Druga osoba: rola `own` istnieje tylko między Makami jednego loginu (usługa jej odmawia), więc wiersz nie
      // proponuje ani roli, ani jej oddania.
      row.state = "paired"; row.tone = .tx2
      sub = [.sub("⚠ another person · \(p.login ?? "—")", right: nil, tone: .amber, strong: false),
             .sub("its code  \(words)", right: nil, tone: .tx2, strong: false)]
      keys = [remove, MPKey(.down, "↑↓", "Mac", .move(1))]
    default:
      let own = p.role == "own"
      if own && !ownControl { row.state = "role kept"; row.tone = .dim; row.dimmed = true }
      else if !own && remoteOff { row.state = "turned off remotely"; row.tone = .dim }
      else { row.state = own ? "sends prompts here" : "paired"; row.tone = own ? .tx : .tx2 }
      sub = [.sub("this Mac takes prompts from \(n)", right: own ? "on" : "off", tone: .tx2, strong: false),
             .sub("its code  \(words)", right: nil, tone: .tx2, strong: armed)]
      if !own && remoteOff && !armed { sub.insert(.sub("\(n) gave up its role here", right: nil, tone: .dim, strong: false), at: 1) }
      if armed {
        // Zatwierdzenie stoi trzy wiersze niżej niż wiersz, który uzbroił: podwójny klik nie nadaje roli.
        sub += [.sub("check this whole code on \(n) first", right: nil, tone: .tx2, strong: false),
                .sub("its prompts are typed straight into your", right: nil, tone: .tx2, strong: false),
                .sub("agents’ terminals here · no one is asked", right: nil, tone: .tx2, strong: false),
                .action("allow \(n) to type prompts here", key: "", action: .grantRole(p.peerId))]
        keys = [MPKey.click("allow \(n)", .grantRole(p.peerId)), MPKey(.esc, "esc", "cancel", .cancel)]
      } else if own {
        keys = [MPKey(.space, "space", "turn off", .dropRole(p.peerId)), remove, giveUp]
      } else {
        // Pierwszy z dwóch gestów jako wiersz do kliknięcia: tylko uzbraja (spacja robi to samo).
        sub.append(.action("allow prompts from \(n)…", key: "space", action: .armRole(p.peerId)))
        // `give up` po prawej nie mieści się obok długiego zdania (50 znaków), więc słowo roli jest krótkie (bez nazwy Maca).
        keys = [MPKey(.space, "space", "allow prompts", .armRole(p.peerId)), remove, giveUp]
      }
    }
    return (row, sub, keys)
  }
}

/// Port wejścia Multiplayera (`tailscale serve` kieruje na niego `:8443`).
public let DOCK_MP_PORT_DEFAULT = 47825
