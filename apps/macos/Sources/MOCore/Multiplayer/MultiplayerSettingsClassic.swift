// Settings › Plugins › Other Macs jako dane: `MultiplayerPaneModel` ułożony w części strony w porządku dla człowieka:
//   Status (jedno zdanie, jeden przełącznik, linia zdrowia wejścia ze strażnika `MultiplayerServeGuard`) → Waiting for
//   you (prośba o parę, porównanie kodu, nowy klucz) → Your Macs (stan słowem i przełącznik „Let this Mac send prompts
//   here”) → Add a Mac (Maki tej samej sieci i Twojego konta) → Details (zwinięte: kod, adres, Mac po adresie, klucz).
//
// Zasady, które ten plik pilnuje (testy w `MultiplayerSettingsClassicTests`):
//   · akcje pochodzą wyłącznie z modelu panelu (`macRow`), więc działają te same bramki `MultiplayerPanel.perform`;
//   · każda para stoi w jednej części; wycofania stoją przy niej zawsze, a `retry` przy zdaniu stanu jej wiersza;
//   · kod porównawczy to pole `words` usługi bez przekształceń;
//   · przycisk zgody albo podniesienia zaufania nie bierze fokusu klawiatury (`takesKeyboardFocus`).
import Foundation

public enum MPClassicPart: String, Equatable, Sendable, CaseIterable {
  case status, waiting, connected, invite, connection
}

/// Kontrolka strony, nazwana po tym, co robi. Fokus klawiatury rozstrzyga wyłącznie
/// `MultiplayerSettingsClassic.takesKeyboardFocus(_: MPControl)`.
public enum MPControl: Equatable, Sendable {
  /// Przycisk pozycji modelu panelu: decyzja po akcji.
  case key(MPAction)
  case multiplayerSwitch, macPromptsSwitch, acceptRequestsSwitch
  /// Menu „…” karty (Remove przy nowym kluczu).
  case more
  /// „Open” przy linii „Entrance closed”.
  case openEntrance
  /// „Pair a Mac” przy Macu z listy sieci.
  case inviteNearby
  /// Pobranie albo otwarcie Tailscale.
  case tailscale
  /// Niczego nie zmieniają: kopiowanie i rozwinięcie części.
  case copy, disclosure
}

/// Jedna część strony: tytuł, wstęp, wiersze modelu panelu, zdanie stanu i przyciski elementu z fokusem.
public struct MPClassicGroup: Equatable, Sendable {
  public var part: MPClassicPart
  public var title: String
  public var intro: [String]
  public var lines: [MPLine]
  public var sentence: MPSide?
  public var keys: [MPKey]

  public init(part: MPClassicPart, title: String, intro: [String] = [], lines: [MPLine] = [], sentence: MPSide? = nil,
              keys: [MPKey] = []) {
    self.part = part; self.title = title; self.intro = intro; self.lines = lines; self.sentence = sentence; self.keys = keys
  }
}

/// Zdanie albo wiersz z wartością pod kartą lub w rozwinięciu wiersza pary.
public struct MPClassicNote: Equatable, Sendable {
  /// `code` = kod do porównania (krój maszynowy), `value` = etykieta i wartość.
  public enum Style: String, Equatable, Sendable { case text, warning, code, value }

  public var style: Style
  public var label: String?
  public var text: String
  public var tone: MPTone

  public init(_ style: Style, _ text: String, label: String? = nil, tone: MPTone = .tx2) {
    self.style = style; self.text = text; self.label = label; self.tone = tone
  }
}

/// Para na stronie: karta decyzji (Waiting for you) albo wiersz Maca (Your Macs).
public struct MPClassicEntry: Equatable, Sendable {
  public var peerId: String
  public var focus: MPFocus
  public var name: String
  public var state: String
  public var tone: MPTone
  public var dimmed: Bool
  /// Pierwsze zdanie karty (pełne).
  public var title: String = ""
  /// Zdania i kody: na karcie zawsze, przy wierszu tylko w rozwinięciu.
  public var notes: [MPClassicNote] = []
  public var keys: [MPKey]
  public var focused: Bool
  /// Naprawa pary jednym kliknięciem w samym wierszu (Reconnect); nil = brak.
  public var fix: MPKey?
  /// Adres wejścia pary (lista Maców sieci pomija Maki, które już tu stoją).
  public var address: String = ""
  /// Login Tailscale pary (karta nowego klucza: czy `whois` adresu go potwierdza).
  public var login: String?
  /// Przyciski w menu „…” karty (Remove przy nowym kluczu), nie obok zgody.
  public var more: [MPKey] = []
  /// Kod i jedno zdanie, które rozwija „Compare code”; do rozwinięcia przyciski karty nie stoją.
  public var compare: [MPClassicNote] = []
  /// Przełącznik „Let this Mac send prompts here” (nil = bez przełącznika).
  public var prompts: Bool?
}

/// Pary i przełączniki strony przy nasłuchu (liczone z wejścia panelu w `MultiplayerPane.make`).
public struct MPClassicLists: Equatable, Sendable {
  public var waiting: [MPClassicEntry] = []
  public var macs: [MPClassicEntry] = []
  public var ownControl = false
  public var acceptRequests = true
  /// Wiersz zdania „This Mac has a new key” (Details).
  public var newKey = false

  public init() {}

  public var all: [MPClassicEntry] { waiting + macs }
}

public struct MPClassicPage: Equatable, Sendable {
  public var state: String
  public var groups: [MPClassicGroup]
  /// Przełącznik w części Status: nil = bez przełącznika (stan naprawy), inaczej czy włączony.
  public var switchOn: Bool?
  /// Pary i przełączniki strony przy nasłuchu (nil w innych stanach).
  public var lists: MPClassicLists?

  public func group(_ p: MPClassicPart) -> MPClassicGroup? { groups.first { $0.part == p } }
}

public enum MultiplayerSettingsClassic {
  /// Flaga `multiplayer.tailscaleIdentity` (ustawia okno przy odczycie).
  public static var tailscaleIdentity = false

  public enum Copy {
    public static let status = "Other Macs"
    public static let waiting = "Waiting for you"
    public static let yourMacs = "Your other Macs"
    public static let connection = "Details"
    public static let pair = "Pair a Mac"
    /// Lista pokazuje tylko Maki bez pary tutaj, więc pusta też wtedy, gdy wszystkie są już połączone.
    public static let nearbyEmpty = "No other Mac of yours on your Tailscale network. Turn on Other Macs there too."
    public static let nearbyLooking = "Looking for your Macs on your Tailscale network…"
    public static let nearbyOlder = "Update modularOS there first"
    public static let macPrompts = "Let this Mac send prompts here"
    /// Nazwa ustawienia dla wszystkich Maków naraz (etykieta operacji `multiplayer.own-control`).
    public static let ownControl = "Prompts from your Macs"
    public static let acceptRequests = "New Macs can ask to pair"
    /// Karta nowego klucza, gdy Tailscale nie potwierdza konta: rozwija kod i jedno zdanie.
    public static let compareCode = "Compare code"
    public static let identity = "Confirm with Tailscale"
    public static let noOne = "No other Mac yet."
    public static let addMac = "Add a Mac by its address"
    public static let addMacHelp = "Turn on Other Macs on your other Mac, signed in to the same Tailscale account. Type its address here and click Pair, then check that both Macs show the same code."
    /// Raz po aktualizacji z wersji 2, w której pary z ludźmi żyły tutaj (`peopleRetired` w statusie usługi).
    public static let peopleRetired = "Questions between people now go through your superagent."
  }

  /// Zdanie stanu części Status. Strona jest tylko o własnych Makach, więc mówi też, którędy do ludzi (`codex`: `$ask`).
  public static func statusSentence(_ state: String, lines: [MPLine] = [], codex: Bool = false) -> String {
    let own = "For your own Macs only. To reach a teammate, type \(codex ? "$" : "/")ask."
    switch state {
    case "on · listening": return "On. \(own)"
    case "experimental · off": return "Off, nothing listens. \(own)"
    case "on · starting": return "On and starting. One moment."
    case "on · no address": return "Tailscale is off or signed out on this Mac."
    case "off · service too old": return "Update modularOS on this Mac first."
    case "reset key?":
      return "This Mac gets a new key and a new code. Every paired Mac asks to compare the whole code again, and prompts from your Macs are off until then."
    case "off · key unreadable": return "This Mac’s key can’t be read from Keychain. Nothing is sent or taken until it can."
    case "off · key missing":
      return "This Mac’s key is missing from Keychain. Nothing is sent or taken until you reset it; paired Macs then compare the code again."
    case "off · key not saved": return "The key couldn’t be saved to the Keychain. Nothing is sent or taken until it is."
    case "off · not saved":
      return "Off now: nothing is sent or taken. The Keychain hasn’t saved it yet, so after a restart it stays off until it does."
    case "off · copy not verified": return "This copy of modularOS can’t be verified. Install it again; nothing is sent."
    case "off · service still on": return "Turned off here. Waiting for the service to report that it stopped listening."
    default:
      if state.hasPrefix("on · port ") { return "Another program holds the port this Mac listens on. Quit it, then check again." }
      // Zdania pisane już w całości (odczyt pęku kluczy) albo stan, którego tabela nie zna.
      let texts = lines.compactMap { if case let .text(t, _) = $0 { return t } else { return nil } }
      return texts.isEmpty ? stateWord(state) : texts.joined(separator: " ")
    }
  }

  /// Część, do której należy wiersz z fokusem (tam stoją jego przyciski i zdanie stanu).
  public static func part(of f: MPFocus, lists: MPClassicLists? = nil) -> MPClassicPart {
    switch f {
    case .title: return .status
    case .field: return .connection
    case .ownControl: return .connected
    case let .mac(id): return lists?.waiting.contains { $0.peerId == id } == true ? .waiting : .connected
    }
  }

  /// Przyciski z linii klawiszy: bez samego ruchu fokusu (mysz klika wiersz) i bez kopiowania polecenia Tailscale
  /// (wejście pilnuje strażnik; polecenie wraca pod „Show details”, gdy naprawa się nie uda).
  public static func buttons(_ keys: [MPKey]) -> [MPKey] {
    keys.filter {
      switch $0.action {
      case .move, .copyCommand: return false
      default: return true
      }
    }
  }

  /// Pozycja roli Maca (`allow prompts`, `turn off`): na stronie robi to przełącznik przy Macu.
  public static func isRoleKey(_ k: MPKey) -> Bool {
    switch k.action {
    case .armRole, .grantRole, .dropRole: return true
    default: return false
    }
  }

  /// Czy przycisk strony może dostać fokus klawiatury (Tab, potem spacja albo Enter). Zgoda, podniesienie zaufania,
  /// włączenie i każda zmiana pary nigdy: wyłącznie kliknięcie. W razie wątpliwości: nie.
  public static func takesKeyboardFocus(_ a: MPAction) -> Bool {
    switch a {
    case .copyCommand, .copyAddress, .checkAgain, .cancel, .move: return true
    default: return false
    }
  }

  /// Fokus klawiatury każdej kontrolki strony. Bez gałęzi domyślnej: nowa kontrolka wymaga decyzji tutaj.
  public static func takesKeyboardFocus(_ c: MPControl) -> Bool {
    switch c {
    case let .key(a): return takesKeyboardFocus(a)
    case .copy, .disclosure, .tailscale: return true
    case .multiplayerSwitch, .macPromptsSwitch, .acceptRequestsSwitch, .more, .openEntrance, .inviteNearby: return false
    }
  }

  /// Słowo na przycisku: słowo pozycji z wielką literą; samo `esc` to „Back”.
  public static func word(_ k: MPKey) -> String {
    switch k.action {
    case .turnOn: return "Turn on"
    case .turnOff: return "Turn off"
    case .invite: return "Pair"
    case .accept, .confirmPair: return "Code matches, pair"
    case .confirmKey: return "Trust new key"
    default:
      let w = k.word.isEmpty ? (k.stroke == .esc ? "back" : k.label) : k.word
      return w.prefix(1).uppercased() + w.dropFirst()
    }
  }

  public static func stateWord(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

  /// Słowo stanu wiersza Maca na stronie.
  public static func rowState(_ s: String, name: String) -> String {
    switch s {
    case "paired", "sends prompts here", "role kept", "turned off remotely": return "Connected"
    case "invited": return "Waiting for \(name)"
    default: return stateWord(s)
    }
  }

  /// Karta nowego klucza: „Trust new key” stoi od razu tylko przy włączonej fladze tożsamości, gdy `whois` adresu pary
  /// daje ten sam login co para; inaczej najpierw „Compare code” (kod i jedno zdanie), potem ten sam przycisk.
  public static func trustInOneClick(_ e: MPClassicEntry, whois: String?) -> Bool {
    tailscaleIdentity && !e.compare.isEmpty && TailscaleWhois.same(whois, e.login)
  }

  /// Napis wiersza (`from an older version · compare again`) jako zdania okna.
  public static func sentence(_ s: String) -> String {
    var out = s.components(separatedBy: " · ").map(stateWord).joined(separator: ". ")
    if let last = out.last, !".!?:…".contains(last) { out += "." }
    return out
  }

  public static func page(_ m: MultiplayerPaneModel, codex: Bool = false) -> MPClassicPage {
    let sentence = m.sentence.map { MPSide(text: $0.text, tone: $0.tone) }
    let keys = buttons(m.keys)
    guard let lists = m.classic else {
      let turn = keys.first { $0.action == .turnOn || $0.action == .turnOff }
      let g = MPClassicGroup(part: .status, title: Copy.status, intro: [statusSentence(m.state, lines: m.lines, codex: codex)],
                             lines: m.lines.filter { if case .command = $0 { return true } else { return false } },
                             sentence: sentence, keys: keys)
      return MPClassicPage(state: m.state, groups: [g], switchOn: turn.map { $0.action == .turnOff }, lists: nil)
    }
    let turnOff = MPKey(.space, "space", "turn off", .turnOff)
    var groups = [MPClassicGroup(part: .status, title: Copy.status, intro: [statusSentence(m.state, codex: codex)], keys: [turnOff])]
    if !lists.waiting.isEmpty { groups.append(MPClassicGroup(part: .waiting, title: Copy.waiting)) }
    groups += [MPClassicGroup(part: .connected, title: Copy.yourMacs), MPClassicGroup(part: .invite, title: Copy.pair)]
    groups.append(MPClassicGroup(part: .connection, title: Copy.connection, lines: m.lines.filter(isDetail),
                                 keys: [MultiplayerPane.resetKey]
                                   + (m.state == "on · listening" ? [] : [MPKey(.cmdR, "⌘R", "check again", .checkAgain)])))
    // Zdanie stanu i przyciski wiersza z fokusem stoją w jego części.
    if let i = groups.firstIndex(where: { $0.part == part(of: m.focus, lists: lists) }) {
      groups[i].sentence = sentence
      switch groups[i].part {
      case .status, .connection: groups[i].keys += keys.filter { $0.action == .retry }
      default: groups[i].keys = keys
      }
    }
    return MPClassicPage(state: m.state, groups: groups, switchOn: true, lists: lists)
  }

  /// Wiersze dla szczegółów: ten Mac, adres, login, kod i pole Maca po adresie.
  static func isDetail(_ l: MPLine) -> Bool {
    switch l {
    case .kv, .address, .field: return true
    default: return false
    }
  }

  // MARK: pary strony (z wejścia panelu)

  static func lists(_ i: MultiplayerPaneInput, _ st: MultiplayerStatus, macs: [MultiplayerPeer]) -> MPClassicLists {
    var l = MPClassicLists()
    l.ownControl = st.ownControl
    l.acceptRequests = st.acceptRequests
    l.newKey = i.newKey && !i.peers.isEmpty
    for p in macs {
      let (e, waits) = macEntry(p, i, st)
      if waits { l.waiting.append(e) } else { l.macs.append(e) }
    }
    return l
  }

  /// Wiersz albo karta Maca; `true` = czeka na decyzję człowieka (Waiting for you).
  static func macEntry(_ p: MultiplayerPeer, _ i: MultiplayerPaneInput, _ st: MultiplayerStatus) -> (MPClassicEntry, Bool) {
    let focus = MPFocus.mac(p.peerId)
    let remoteOff = i.remoteOff.contains(p.peerId)
    let (row, _, k) = MultiplayerPane.macRow(p, focused: i.focus == focus, armed: i.roleArmed == p.peerId,
                                             ownControl: st.ownControl, remoteOff: remoteOff)
    let n = row.name
    let login = MultiplayerPane.clean(p.login ?? "—")
    let words = p.words ?? "—"
    let another = MPClassicNote(.warning, "Another person · \(login)", tone: .amber)
    var e = MPClassicEntry(peerId: p.peerId, focus: focus, name: n, state: rowState(row.state, name: n), tone: row.tone,
                           dimmed: row.dimmed, keys: buttons(k), focused: row.focused, address: p.address, login: p.login)
    switch p.state {
    case "invited-in":
      e.tone = .amber
      e.title = "\(n) asks to pair with this Mac"
      e.notes = [MPClassicNote(.text, "Same Tailscale login · \(login)."),
                 MPClassicNote(.code, words, label: "Code", tone: .tx),
                 MPClassicNote(.text, "Check that \(n) shows this same code, all words and digits. If any part differs, decline.")]
      return (e, true)
    case "unconfirmed":
      e.title = "Compare the code with \(n)"
      if let note = p.trustNote {
        e.notes.append(MPClassicNote(.text, sentence(note), tone: .tx))
        if p.untrustedBy == "update" { e.notes.append(MPClassicNote(.text, "Then allow its prompts here again.")) }
        e.notes.append(MPClassicNote(.value, MultiplayerPane.carried(p.address) ?? "—", label: "Address"))
      }
      guard p.sameLogin else { e.notes.append(another); return (e, true) }
      e.notes += [MPClassicNote(.text, "Same Tailscale login · \(login)."), MPClassicNote(.code, words, label: "Code", tone: .tx),
                  MPClassicNote(.text, "\(n) accepted. Pair only if it shows this same code, all words and digits. If any part differs, remove it.")]
      return (e, true)
    case "key-changed":
      // Jedna linia, „Trust new key”, Remove w menu „…”, a kod z jednym zdaniem pod „Compare code”.
      e.title = "\(n) set up modularOS again"
      e.state = ""
      e.more = e.keys.filter { if case .remove = $0.action { return true } else { return false } }
      e.keys = e.keys.filter { !e.more.contains($0) }
      e.compare = [MPClassicNote(.code, p.candidateWords ?? "—", label: "Code", tone: .tx),
                   MPClassicNote(.text, "Trust it only if \(n) shows the same code.")]
      return (e, true)
    case "invited-out":
      if p.trustWait == true {
        e.notes = [MPClassicNote(.text, "\(n) knows this Mac by its old key. Click Trust new key there.")]
      } else {
        e.notes = [MPClassicNote(.text, "Accept on \(n). It must show this same code."),
                   MPClassicNote(.code, st.words ?? "—", label: "This Mac’s code", tone: .tx)]
      }
      switch i.undelivered[p.peerId] {
      case nil: break
      case "clock-skew"?:
        e.notes.append(MPClassicNote(.text, "The two clocks are more than 60 seconds apart. Set both Macs to automatic time."))
      default: e.notes.append(MPClassicNote(.text, "\(n) gets the invite when it wakes."))
      }
    case "paused":
      if let note = p.pauseNote { e.notes.append(MPClassicNote(.text, sentence(note), tone: .tx)) }
      e.notes.append(MPClassicNote(.value, words, label: "Its code"))
    case _ where !p.sameLogin:
      e.notes = [another, MPClassicNote(.value, words, label: "Its code")]
    default:
      let own = p.role == "own"
      e.prompts = own && st.ownControl
      if let c = MPWaitCause.ofPeer(p) {
        e.state = c.state; e.tone = .tx2
        e.notes.append(MPClassicNote(.text, c.sentence(n) + "."))
        if c == .gone || c == .repair, p.reconnectable { e.fix = MPKey.click("Reconnect", .reconnect(p.peerId)) }
      }
      if !own && remoteOff { e.notes.append(MPClassicNote(.text, "\(n) gave up its role here.", tone: .dim)) }
      // Ukryty przy wcięciu (tylko widok): ciche słowo, przywraca menu ikony modularOS.
      if NotchVisibilityStore.shared.value.macHidden(p.peerId) {
        e.notes.append(MPClassicNote(.text, NotchVisibilityCopy.hiddenWord, tone: .dim))
      }
    }
    return (e, false)
  }
}
