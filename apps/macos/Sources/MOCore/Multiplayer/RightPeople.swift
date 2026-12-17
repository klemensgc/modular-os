// Powierzchnia People po prawej pod wcięciem jako dane: sowa w prawym skrzydle pasa, wąska kolumna osób po lewej
// (imię, nazwa Maca drobno, jeden sygnał) i wątek rozmowy z wybraną osobą (dymki obu stron, linia stanu, wpisy próśb,
// pole wiadomości do agenta drugiej osoby; rozkład wątku: `RightThread`). Klik w sowę otwiera od razu ostatnią rozmowę
// (`pick`). Czysta logika i sterownik bez AppKit; rysunek: `RightSurfacePeopleView` (aplikacja).
//
// Odczyty: `GET status` (wyłącznik przyjmowania), `GET peers`, `GET outbox`, `GET inbox` (sygnał przy osobie), przy
// otwartym wątku `GET thread/{peerId}` (jeden odczyt na cały wątek: co 2 s, gdy coś w nim jest w toku, inaczej co
// 10 s). „Ask my agent” i „Continue in Superagent” wołają trasę sesji dnia (`POST /api/superagent/session`, §10.1).
//
// Zasady, których pilnuje (testy w `RightPeopleTests`):
//   · sowa stoi w pasie wyłącznie przy włączonym Multiplayerze i co najmniej jednej aktywnej parze z osobą (nie
//     z własnym Makiem) albo przy czekającej karcie zgody na parę (także pierwszej, gdy pary jeszcze nie ma: to jedyny
//     znak, że karta czeka); bez tego i przy wyłączonym Multiplayerze prawy koniec skrzydła jest pusty;
//   · zgoda zapraszającego przy drodze linkiem to jedno kliknięcie „Connect” na karcie w People (`peers/accept`
//     z kluczem, który karta pokazała), bez porównania kodu; droga kodem zostaje w Settings (karta mówi to jednym
//     zdaniem i ma „Open Settings”); bez kliknięcia nic nie wychodzi;
//   · odświeżanie co 10 s tylko przy otwartej powierzchni; przy zamkniętej jeden odczyt na rytm pasa (30 s), wyłącznie
//     po to, żeby wiedzieć, czy sowa ma stać i czy czeka nieotwarta odpowiedź; bez Multiplayera nic nie jest czytane;
//   · kropka przy sowie = odpowiedź, której karty człowiek jeszcze nie zamknął przyciskiem „Done”; to, co skończyło
//     się przed pierwszym odczytem, liczy się jako otwarte (start aplikacji nie zapala starych kropek);
//   · otwarcie wątku liczy odpowiedzi tej osoby jako otwarte (kropka przy sowie gaśnie), także te, które przyjdą przy
//     otwartym wątku;
//   · wiadomość (zwykła wiadomość do osoby, `ask-person`, §5.1) wychodzi wyłącznie z gestu „Send” (klik; Enter w polu
//     przy `PeopleCompose.enterSends`, dziś `true`) przez `MultiplayerPanel` tymi samymi trasami
//     i strażnikami co w Ustawieniach (podgląd, token, druga zgoda przy masce, silny sekret bez wysyłki). Jeden gest
//     „Ask” pobiera podgląd i, gdy usługa niczego nie zamaskowała, wysyła dokładnie ten tekst; przy masce wysyłka
//     czeka na osobny klik „Send as shown” po przerwie od pokazania maski; bez gestu nic nie wychodzi;
//   · „Ask my agent” (tylko kursor, nigdy Enter) daje tekst z pola sesji dnia Superagenta jako polecenie tej osoby; po
//     sukcesie pole jest puste i przez 5 s stoi „Sent to your Superagent · Open”, przy `busy`/`needs-you` tekst zostaje
//     w polu, a pod nim „Your Superagent is busy · Open”. Sesję otwiera tylko ten klik (P-4 A);
//   · odpowiedź osoby to dane: bez sekwencji sterujących i zmiany kierunku pisma, pokazana w całości (zawijana).
import CoreGraphics
import Foundation

/// Sowa w prawym skrzydle pasa: kropka przy nieotwartej odpowiedzi i liczba czekających pytań przychodzących.
public struct MacWingOwl: Equatable, Sendable {
  public var dot: Bool
  public var count: Int
  /// Powierzchnia People stoi teraz po prawej.
  public var open: Bool
  /// Karta osoby czeka w „Waiting for you” (prośba o sparowanie, porównanie kodów; `RightPeople.pairRequest`): coś
  /// czeka na decyzję, więc liczy się do licznika w pasku menu (`NotchVisibility.waitingCount`). Ukrytej sowy nie
  /// przywraca. Rysunku sowy nie zmienia.
  public var pairing: Bool

  /// Identyfikator kliku sowy na drodze kliku znaku osoby w pasie (`WidgetActions.personAsk`).
  public static let tapId = "people.owl"

  public init(dot: Bool = false, count: Int = 0, open: Bool = false, pairing: Bool = false) {
    self.dot = dot
    self.count = count
    self.open = open
    self.pairing = pairing
  }
}

/// Osoba na liście People.
public struct RightPeoplePerson: Equatable, Sendable {
  public var peerId: String
  public var name: String
  public var metal: String
}

/// Wiersz kolumny osób pod wcięciem: imię na pierwszym planie, pod nim nazwa Maca drobno (albo słowo stanu pary, gdy
/// para nie działa), jeden sygnał po prawej.
public struct RightPeopleColumnRow: Equatable, Sendable {
  public enum Signal: Equatable, Sendable {
    case none
    /// Coś czeka tutaj na gest (bursztynowa kropka).
    case request
    /// Odpowiedź, której wątku nie otwarto (kremowa kropka).
    case unread
    /// Moja wiadomość w drodze albo agent pracuje („…”).
    case busy
  }
  public var peerId: String
  public var name: String
  /// Nazwa Maca albo słowo stanu („Muted”, „Disconnected”, „Needs an update”, „invited”).
  public var detail: String
  public var metal: String
  public var signal: Signal
  /// Zaproszenie wychodzące: wiersz przygaszony, bez wątku.
  public var invited: Bool
  /// Para nie działa (słowo stanu zamiast nazwy Maca).
  public var stateWord: Bool

  /// Słowo stanu pary ma pierwszeństwo, także gdy jest identyczne z imieniem.
  public var subtitle: String? { stateWord ? detail : RightPeople.deviceDetail(detail, for: name) }
}

/// Stan brzegowy powierzchni: jedno zdanie i jeden przycisk.
public enum RightPeopleEdge: Equatable, Sendable {
  case none
  case noTailscale
  case unreachable

  public var sentence: String {
    switch self {
    case .none: return ""
    case .noTailscale: return "Tailscale isn’t running on this Mac."
    case .unreachable: return "The agents service isn’t answering."
    }
  }

  public var button: String {
    switch self {
    case .none: return ""
    case .noTailscale: return "Open Settings"
    case .unreachable: return "Try again"
    }
  }
}

/// Para do naprawy w People: zdanie, przycisk (nil = naprawia się sama) i stan gestu.
public struct RightPeopleFix: Equatable, Sendable {
  public var peerId: String
  public var text: String
  public var fix: MPPairFix?
  public var button: String?
  /// Gest w drodze: przycisk czeka na wynik.
  public var busy: Bool
  /// Zdanie po wyniku gestu (nil = jeszcze nic).
  public var said: String?
}

public struct RightPeopleFixSaid: Equatable, Sendable {
  public var peerId: String
  public var text: String
}

public enum RightPeopleFixCopy {
  public static let failed = "That didn’t go through. Try again."
}

public enum RightPeopleEffect: Equatable, Sendable {
  case readPeers
  case readOutbox
  case readInbox
  /// Otwarty wątek z osobą `peerId`.
  case readThread(String)
}

public struct RightPeople: Equatable, Sendable {
  /// Rytm odczytów: jak pas (30 s w spoczynku, 10 s przy otwartej powierzchni).
  public static let restMs: Double = OwnBand.restMs
  public static let openMs: Double = OwnBand.openMs
  /// Wątek, w którym coś jest w toku (wiadomość w drodze, agent pracuje): co 2 s.
  public static let liveMs: Double = 2_000
  /// Rodzaje zadań, które są pytaniami do osób.
  public static let kinds: Set<String> = ["ask-agent", "ask-person"]
  /// Sufit wysokości powierzchni People (wyżej treść przewija się w środku); ten sam co duży panel pod wcięciem.
  public static let maxHeight: CGFloat = SurfaceTokens.peopleMaxHeight
  /// Klucz UserDefaults: osoba ostatniej rozmowy (klik w sowę otwiera ją od razu).
  public static let lastThreadKey = "multiplayer.lastThreadPeer"

  public private(set) var peers: [MultiplayerPeer]?
  /// Pierwszy udany odczyt bez pary po odczycie z parą: jeszcze nie wiadomo, czy pary naprawdę nie ma (sowa i People
  /// zostają, następny takt czyta od razu). Dopiero drugi taki odczyt z rzędu gasi sowę.
  var pairGoneOnce = false
  public private(set) var rows: [MultiplayerOutboxRow] = []
  /// Prośby od osób (`GET inbox`): sygnał przy osobie w kolumnie.
  public private(set) var inbox: [MultiplayerInboxRow] = []
  /// Odpowiedzi widziane w otwartym wątku (i wszystko, co skończyło się przed pierwszym odczytem).
  public private(set) var opened: Set<String> = []
  var baselined = false
  /// Ostatni odczyt nie dostał odpowiedzi usługi.
  public private(set) var unreachable = false
  var lastRead: Double = -.infinity
  var lastThreadRead: Double = -.infinity
  /// „Earlier messages”: wątek czyta się z wyższym limitem (nil = domyślne 40 usługi), do zmiany osoby.
  public internal(set) var threadLimit: Int?
  public static let earlierLimit = 100
  /// Powierzchnia stoi po prawej.
  public private(set) var open = false
  /// Barwy głów i zamiary zaproszeń (pamięć aplikacji, `MultiplayerPeopleLook`).
  public var metals: [String: String] = [:]
  public var intents: [String: String] = [:]
  /// Otwarty wątek rozmowy (osoba) i jego ostatni odczyt (`GET thread/{peerId}`) z chwilą odczytu.
  public private(set) var threadPeer: String?
  public private(set) var thread: MPThread?
  public private(set) var threadReadAt: Double = 0
  /// Odczyt wątku się nie udał, a wcześniejszego nie ma.
  public private(set) var threadFailed = false
  /// Obserwujemy tylko zgody udzielone w tym procesie. Stara historia nie zapala kropki po starcie.
  var pendingApprovals: Set<String> = []
  private var failedApprovals: [MultiplayerInboxRow] {
    pendingApprovals.isEmpty ? [] : inbox.filter { $0.state == "failed" && pendingApprovals.contains($0.id) }
  }
  /// Tarcza w nagłówku wątku rozwinięta.
  public internal(set) var identityOpen = false
  /// Zdanie po „Continue in Superagent” pod odpowiedzią (nil = nic nie kliknięto w tym wątku).
  public internal(set) var continued: RightThreadContinued?
  /// „Continue in Superagent” w drodze (zadanie).
  public internal(set) var continuing: String?
  /// Oryginały moich wiadomości z zakrytym fragmentem (zadanie → tekst sprzed zakrycia). Wyłącznie pamięć aplikacji
  /// nadawcy: nigdy dysk, dziennik ani telemetria; po restarcie zostaje samo „1 item hidden”. Najwyżej `originalsMax`.
  public internal(set) var originals: [String: String] = [:]
  var originalOrder: [String] = []
  public static let originalsMax = 20
  /// Wiadomości, których oryginał człowiek odsłonił („Show”).
  public internal(set) var revealed: Set<String> = []
  /// Osoby usunięte z oknem „Undo” (znikają z kolumny od razu, usługa dostaje usunięcie po czasie).
  public var removing: Set<String> = []

  public init() {}

  // MARK: odczyty

  /// Takt: para odczytów, gdy minął czas rytmu (10 s przy otwartej powierzchni, 30 s przy zamkniętej).
  public mutating func tick(now: Double) -> [RightPeopleEffect] {
    var fx: [RightPeopleEffect] = []
    if now - lastRead >= (open ? Self.openMs : Self.restMs) {
      lastRead = now
      fx = [.readPeers, .readOutbox, .readInbox]
    }
    // Wątek: co 2 s, dopóki coś w nim jest w toku, inaczej w rytmie otwartej powierzchni.
    if open, let p = threadPeer, now - lastThreadRead >= (RightThread.live(thread) ? Self.liveMs : Self.openMs) {
      lastThreadRead = now
      fx.append(.readThread(p))
    }
    return fx
  }

  public mutating func peers(_ r: Result<[MultiplayerPeer], MultiplayerCallError>) {
    switch r {
    case let .success(list):
      let had = hasPair, before = peers
      peers = list
      unreachable = false
      // Sowa i People gasną tylko na pewnym braku pary: pojedynczy odczyt bez niej po odczycie z nią zostawia
      // poprzednią listę i każe przeczytać pary od razu jeszcze raz.
      if had, !hasPair, !pairGoneOnce {
        pairGoneOnce = true
        peers = before
        lastRead = -.infinity
      } else {
        pairGoneOnce = false
      }
    case .failure(.unreachable), .failure(.refused(503, _)):
      unreachable = true
    case .failure:
      break
    }
  }

  /// `GET outbox`: tylko pytania do osób. Pierwszy udany odczyt oznacza wszystkie odpowiedzi jako otwarte.
  public mutating func outbox(_ r: Result<[MultiplayerOutboxRow], MultiplayerCallError>) {
    guard case let .success(list) = r else { return }
    rows = list.filter { Self.kinds.contains($0.kind) }
    if !baselined {
      baselined = true
      opened.formUnion(rows.filter { $0.state == "answered" }.map(\.id))
    }
    let ids = Set(rows.map(\.id))
    opened = opened.filter { ids.contains($0) }
    markThreadOpened()
  }

  /// `GET inbox`: prośby od osób (sygnał przy osobie).
  public mutating func inbox(_ r: Result<[MultiplayerInboxRow], MultiplayerCallError>) {
    guard case let .success(list) = r else { return }
    inbox = list
    if !pendingApprovals.isEmpty {
      pendingApprovals.formIntersection(list.lazy.filter { !["answered", "declined", "expired", "canceled"].contains($0.state) }.map(\.id))
    }
  }

  /// Odpowiedzi osoby z otwartego wątku liczą się jako otwarte (to samo, co dotąd robiło „Done” na karcie odpowiedzi).
  mutating func markThreadOpened() {
    guard let p = threadPeer else { return }
    opened.formUnion(rows.filter { $0.to.peerId == p && $0.state == "answered" }.map(\.id))
    if let t = thread, t.peerId == p { opened.formUnion(t.items.filter { $0.mine && $0.state == "answered" }.map(\.id)) }
  }

  /// Multiplayer wyłączony: nic nie zostaje (ani sowa, ani lista).
  public mutating func clear() {
    peers = nil
    fixBusy = nil
    askPeers = []
    askBusy = nil
    fixSaid = nil
    pairGoneOnce = false
    status = nil
    consentBusy = nil
    consentFailed = nil
    connected = nil
    rows = []
    inbox = []
    pendingApprovals = []
    unreachable = false
    open = false
    lastRead = -.infinity
    lastThreadRead = -.infinity
    originals = [:]
    originalOrder = []
    revealed = []
    closeThread()
  }

  // MARK: powierzchnia

  /// Otwarcie: następny takt czyta od razu.
  public mutating func show() {
    open = true
    lastRead = -.infinity
  }

  public mutating func close() {
    open = false
    consentFailed = nil
    connected = nil
    closeThread()
  }

  // MARK: wątek rozmowy

  /// Klik w osobę: wątek z nią; następny takt czyta od razu. Odpowiedzi tej osoby liczą się jako otwarte.
  public mutating func openThread(_ peerId: String) {
    if threadPeer != peerId {
      threadLimit = nil
      askErrors.removeAll()
      thread = nil
      threadFailed = false
      continued = nil
      continuing = nil
      identityOpen = false
    }
    threadPeer = peerId
    lastRead = -.infinity
    lastThreadRead = -.infinity
    markThreadOpened()
  }

  /// Powrót do People.
  public mutating func closeThread() {
    threadPeer = nil
    askErrors.removeAll()
    thread = nil
    threadFailed = false
    identityOpen = false
    continued = nil
    continuing = nil
  }

  /// Wynik `GET thread/{peerId}` (tylko dla wątku, który nadal stoi).
  public mutating func threadRead(_ r: Result<MPThread, MultiplayerCallError>, peerId: String, at: Double) {
    guard threadPeer == peerId else { return }
    switch r {
    case let .success(t) where t.peerId == peerId:
      thread = t
      askErrors = askErrors.filter { id, _ in t.items.contains { $0.id == id && $0.state == "needs-send" } }
      threadReadAt = at
      threadFailed = false
      pendingApprovals.subtract(t.items.lazy.filter { !$0.mine && $0.state == "failed" }.map(\.id))
      markThreadOpened()
      // Zdanie po „Continue” stoi tylko przy odpowiedzi, która nadal jest w wątku.
      if let c = continued, !t.items.contains(where: { $0.id == c.taskId && $0.answer != nil }) { continued = nil }
    default:
      if thread == nil { threadFailed = true }
    }
  }

  /// Wątek do rysunku (nil = żaden nie stoi).
  public func threadView(now: Double, zone: TimeZone) -> RightThreadView? {
    guard let p = threadPeer else { return nil }
    let peer = peers?.first { $0.peerId == p }
    let mac = peer.map { Self.mac($0.address) } ?? ""
    // Puste imię: nazwa Maca (nigdy „Someone”).
    let name = peer.map { Self.name($0.displayName) } ?? thread?.displayName.map { Self.name($0) } ?? ""
    let identity = peer.map { RightThreadIdentity(login: MultiplayerPane.clean($0.login ?? "—"), words: $0.words.map { MultiplayerPane.clean($0) }) }
    let rows = thread.map { RightThread.rows($0, now: now, readAt: threadReadAt, zone: zone, peer: peer,
                                             name: name, originals: originals, revealed: revealed) }
    return RightThreadView(peerId: p, name: name.isEmpty ? mac : name, mac: name.isEmpty ? "" : mac, metal: metals[p] ?? "patina",
                           identity: identity, identityOpen: identityOpen, rows: rows, more: thread?.more ?? false,
                           failed: threadFailed && thread == nil, continued: continued)
  }

  /// Wysłana wiadomość z zakrytym fragmentem: oryginał zostaje w pamięci aplikacji (najwyżej `originalsMax`).
  public mutating func remember(original: String, taskId: String) {
    if originals[taskId] == nil { originalOrder.append(taskId) }
    originals[taskId] = original
    while originalOrder.count > Self.originalsMax {
      let old = originalOrder.removeFirst()
      originals[old] = nil
      revealed.remove(old)
    }
  }

  /// „Show” / „Hide” przy zakrytym fragmencie (tylko nadawca, tylko z oryginałem w pamięci).
  public mutating func toggleReveal(_ taskId: String) {
    guard originals[taskId] != nil else { return }
    if revealed.contains(taskId) { revealed.remove(taskId) } else { revealed.insert(taskId) }
  }

  /// Osoba, której rozmowę otwiera klik w sowę: najpierw ta, której prośba czeka tutaj (`waiting`), potem ostatnia
  /// rozmowa (`last`), potem osoba z najnowszym wierszem, potem pierwsza po imieniu. nil = nikogo nie ma.
  public func pick(waiting: String?, last: String?) -> String? {
    let ids = Set(people.map(\.peerId))
    if let w = waiting, ids.contains(w) { return w }
    if let pending = askPeers.intersection(ids).min() { return pending }
    if let review = inbox.first(where: { $0.needsReview && ids.contains($0.peerId ?? "") }) { return review.peerId }
    if let failure = failedApprovals.first(where: { ids.contains($0.peerId ?? "") }) { return failure.peerId }
    if let l = last, ids.contains(l) { return l }
    let newest = (rows.map { ($0.to.peerId, $0.createdAt) } + inbox.compactMap { r in r.peerId.map { ($0, r.deliveredAt) } })
      .filter { ids.contains($0.0) }.max { $0.1 < $1.1 }
    return newest?.0 ?? people.first?.peerId
  }

  // MARK: co widać

  /// Sparowane osoby (bez własnych Maków), po imieniu: aktywne i wstrzymane (wątek zostaje); bez usuwanych z „Undo”.
  public var people: [RightPeoplePerson] {
    (peers ?? [])
      .filter { ($0.state == "active" || $0.state == "paused") && MultiplayerPane.isPerson($0, intents: intents) && !removing.contains($0.peerId) }
      .map { RightPeoplePerson(peerId: $0.peerId, name: Self.display($0), metal: metals[$0.peerId] ?? "patina") }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  /// Zaproszenia wychodzące do osób (przygaszony wiersz „Ewa · invited”).
  public var invitedOut: [RightPeoplePerson] {
    (peers ?? [])
      .filter { $0.state == "invited-out" && MultiplayerPane.isPerson($0, intents: intents) && !removing.contains($0.peerId) }
      .map { RightPeoplePerson(peerId: $0.peerId, name: Self.display($0), metal: metals[$0.peerId] ?? "patina") }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  /// Kolumna osób: imię, nazwa Maca drobno (albo słowo stanu pary), jeden sygnał. Kolejność sygnałów: prośba czeka
  /// tutaj, nieprzeczytana odpowiedź, coś w drodze.
  public var column: [RightPeopleColumnRow] {
    let failed = Set(failedApprovals.compactMap(\.peerId))
    let rowsOut = people.map { person -> RightPeopleColumnRow in
      let p = peers?.first { $0.peerId == person.peerId }
      let word: String? = p?.state == "paused" ? "Muted" : MPWaitCause.ofPeer(p).flatMap { $0.state.isEmpty ? nil : $0.state }
      let id = person.peerId
      // Etap 4: prośba agenta tego Maca czeka na „Send” do tej osoby (otwarty wątek z własnego odczytu, reszta z `board`).
      let asks = thread?.peerId == id ? thread?.items.contains { $0.mine && $0.state == "needs-send" } == true : askPeers.contains(id)
      let waits = inbox.contains { $0.peerId == id && ($0.isOpenItem || $0.needsReview) }
        || (thread?.peerId == id && thread?.items.contains { !$0.mine && $0.needs != nil } == true) || asks
      let unread = failed.contains(id) || rows.contains { $0.to.peerId == id && $0.state == "answered" && !opened.contains($0.id) }
      let busy = rows.contains { $0.to.peerId == id && ($0.isOpen || $0.state == "canceling") }
        || inbox.contains { $0.peerId == id && ["allowed", "working"].contains($0.state) }
      let signal: RightPeopleColumnRow.Signal = waits ? .request : unread ? .unread : busy ? .busy : .none
      return RightPeopleColumnRow(peerId: id, name: person.name, detail: word ?? Self.mac(p?.address ?? ""), metal: person.metal,
                                  signal: signal, invited: false, stateWord: word != nil)
    }
    let invites = invitedOut.map {
      RightPeopleColumnRow(peerId: $0.peerId, name: $0.name, detail: "invited", metal: $0.metal, signal: .none, invited: true, stateWord: true)
    }
    return rowsOut + invites
  }

  /// Osoby, których para nie minie sama (rozłączona, potrzebna aktualizacja) albo naprawia się teraz: jedno zdanie
  /// i jeden przycisk pod osobami (Reconnect, „Ask … to update”, „Update modularOS”). Starsza usługa nie podaje stanu
  /// pary, więc lista jest pusta.
  public var fixes: [RightPeopleFix] {
    people.compactMap { person in
      let p = peers?.first { $0.peerId == person.peerId }
      guard let c = MPWaitCause.ofPeer(p) else { return nil }
      let f = c.fix(person.peerId, peer: p)
      return RightPeopleFix(peerId: person.peerId, text: c.sentence(person.name), fix: f, button: f?.button(name: person.name),
                            busy: fixBusy == person.peerId, said: fixSaid?.peerId == person.peerId ? fixSaid?.text : nil)
    }
  }

  /// Etap 4: pary, do których prośba agenta tego Maca czeka na „Send” (`asksWaitingPeers` z `GET board`, odczyt
  /// strażnika skrzynki); kropka przy osobie w kolumnie. Otwarty wątek mówi o swojej osobie sam (świeższy odczyt).
  public internal(set) var askPeers: Set<String> = []
  /// Etap 4: „Send” albo „Not now” przy prośbie agenta w drodze (id prośby).
  public internal(set) var askBusy: String?
  public internal(set) var askErrors: [String: String] = [:]

  /// Reconnect albo prośba o aktualizację w drodze (para) i zdanie po wyniku.
  public internal(set) var fixBusy: String?
  public internal(set) var fixSaid: RightPeopleFixSaid?

  /// Sowa ma powód stać: para z osobą, karta zgody na parę (`consentWaiting`; przy pierwszym parowaniu to jedyny znak,
  /// że karta czeka) albo zaproszenie wychodzące do osoby. Powierzchnia People zamyka się, gdy powodu nie ma.
  public var hasPair: Bool { !people.isEmpty || consentWaiting || !invitedOut.isEmpty }

  /// Czeka karta zgody na parę pod wcięciem (link albo kod).
  public var consentWaiting: Bool { linkInvite != nil || codeConsent != nil }

  /// „Connect” albo „Decline” karty zgody w drodze (`peerId`): przyciski czekają na wynik.
  public internal(set) var consentBusy: String?
  /// Zdanie po nieudanym „Connect” albo „Decline” (karta zostaje).
  public internal(set) var consentFailed: String?
  /// Imię osoby, z którą właśnie połączono (jedna linia „Connected with <imię>.” do zamknięcia powierzchni).
  public internal(set) var connected: String?

  /// Czeka odpowiedź, której wątku nie otwarto.
  public var unread: Bool { !failedApprovals.isEmpty || rows.contains { $0.state == "answered" && !opened.contains($0.id) } }

  /// `GET status` (wyłącznik przyjmowania pytań od ludzi); nil = jeszcze nie odczytano.
  public private(set) var status: MultiplayerStatus?

  /// Coś od osoby czeka na decyzję człowieka poza pytaniami: to samo, co Settings › Plugins › Multiplayer pokazuje
  /// jako kartę osoby w „Waiting for you” (prośba o sparowanie, porównanie kodów, nowy klucz). Liczone tą samą funkcją
  /// co strona (`MultiplayerSettingsClassic.lists`), więc zaproszenie wstrzymane przez wyłączone przyjmowanie
  /// (`MultiplayerPane.isHeld`) się nie liczy. Pytania i prośby do agenta niesie licznik sowy. Przed pierwszym
  /// odczytem statusu: samo zaproszenie przychodzące od osoby.
  public var pairRequest: Bool {
    let list = peers ?? []
    guard let st = status else {
      return list.contains { $0.state == "invited-in" && MultiplayerPane.isPerson($0, intents: intents) }
    }
    var i = MultiplayerPaneInput(vault: .empty, status: st, peers: list, command: "", thisMac: "")
    i.intents = intents
    let split = MultiplayerPane.split(i)
    return MultiplayerSettingsClassic.lists(i, st, macs: split.macs, people: split.people).waiting.contains { $0.kind == .person }
  }

  /// Zgoda zapraszającego przy drodze linkiem: pierwsze (w kolejności usługi) zaproszenie, które przyszło linkiem z tego Maca (`viaLink`,
  /// osoba albo własny Mac), z nazwą i loginem do karty „<imię> opened your invite” z „Connect” (ta sama zgoda co
  /// `MPAction.accept` na stronie). Bez porównania kodu: link przypiął klucz. nil = nic takiego nie czeka.
  public var linkInvite: RightPeopleLinkInvite? {
    (peers ?? []).first { $0.state == "invited-in" && $0.viaLink == true && !held($0) }
      .map { RightPeopleLinkInvite(peerId: $0.peerId, keyId: $0.keyId, name: Self.name($0.displayName),
                                   login: MultiplayerPane.clean($0.login ?? "—"),
                                   ownMac: !MultiplayerPane.isPerson($0, intents: intents)) }
  }

  /// Prośba osoby o parę drogą kodem (bez linku z tego Maca) albo para z osobą czekająca na porównanie kodu: karta pod
  /// wcięciem mówi jednym zdaniem, że kod porównuje się w Settings, i ma „Open Settings”. Gdy czeka karta linku, stoi
  /// tylko ona. Własny Mac drogą kodem zostaje w całości w Settings (człowiek sam wpisał tam adres).
  public var codeConsent: RightPeopleCodeConsent? {
    guard linkInvite == nil else { return nil }
    return (peers ?? []).first { p in
      guard MultiplayerPane.isPerson(p, intents: intents) else { return false }
      return (p.state == "invited-in" && p.viaLink != true && !held(p)) || p.state == "unconfirmed"
    }.map { RightPeopleCodeConsent(peerId: $0.peerId, name: Self.name($0.displayName), compare: $0.state == "unconfirmed") }
  }

  /// Zaproszenie od osoby przy wyłączonym przyjmowaniu: strona go nie pokazuje, więc karta też nie.
  private func held(_ p: MultiplayerPeer) -> Bool {
    p.state == "invited-in" && status?.acceptRequests == false && MultiplayerPane.isPerson(p, intents: intents)
  }

  /// `GET status`: wyłącznik przyjmowania. Brak odpowiedzi zostawia poprzedni stan.
  public mutating func status(_ r: Result<MultiplayerStatus, MultiplayerCallError>) {
    if case let .success(st) = r { status = st }
  }

  /// Sowa w pasie: przy co najmniej jednej aktywnej parze z osobą albo przy czekającej karcie zgody na parę (wtedy
  /// `pairing`; ukryta nie wraca, kartę liczy licznik w pasku menu). Klik w nią otwiera People z kartą.
  public func owl(count: Int) -> MacWingOwl? {
    hasPair ? MacWingOwl(dot: unread, count: max(0, count), open: open, pairing: pairRequest || consentWaiting) : nil
  }

  /// Stan brzegowy (pierwszeństwo: brak Tailscale, potem brak odpowiedzi usługi).
  public func edge(tailscale: Bool) -> RightPeopleEdge {
    if !tailscale { return .noTailscale }
    if unreachable { return .unreachable }
    return .none
  }

  // MARK: słowa

  /// Imię bez znaków sterujących; puste zostaje puste (wołający bierze wtedy nazwę Maca, nigdy „Someone”).
  static func name(_ s: String) -> String {
    MultiplayerPane.clean(s).trimmingCharacters(in: .whitespaces)
  }

  /// Imię pary albo, gdy puste, nazwa jej Maca.
  public static func display(_ p: MultiplayerPeer) -> String {
    let n = name(p.displayName)
    return n.isEmpty ? mac(p.address) : n
  }

  /// Nazwa Maca z adresu Tailscale (pierwsza etykieta nazwy hosta: `sams-mbp`).
  public static func mac(_ address: String) -> String {
    MultiplayerPane.clean(String(MultiplayerPane.host(address).split(separator: ".").first ?? ""))
  }

  /// Nazwa wyświetlana bywa tą samą nazwą komputera z odstępami zamiast łączników.
  /// Tylko do układu tekstu. Odbiorcę nadal wyznacza peerId.
  public static func deviceDetail(_ mac: String, for name: String) -> String? {
    guard !mac.isEmpty else { return nil }
    let words = name.lowercased().split { $0 == "-" || $0 == "(" || $0 == ")" || $0.isWhitespace }
    return mac.lowercased() == words.joined(separator: "-") ? nil : mac
  }

  /// Czas względny: `now` poniżej minuty, potem minuty, godziny i dni.
  public static func ago(_ at: Double, now: Double) -> String {
    let s = max(0, (now - at) / 1000)
    if s < 60 { return "now" }
    if s < 3_600 { return "\(Int(s / 60))m" }
    if s < 86_400 { return "\(Int(s / 3_600))h" }
    return "\(Int(s / 86_400))d"
  }
}

// MARK: - sterownik

/// Odczyty powierzchni People na prawdziwym kliencie. Bez włączonego Multiplayera nic nie czyta i sowy nie ma.
/// Wątek główny.
public final class RightPeopleDriver {
  public private(set) var model = RightPeople()
  private let client: MultiplayerClient
  private let isOn: () -> Bool
  private let holding: () -> Bool
  private let clock: () -> Double
  private let memory: () -> (metals: [String: String], intents: [String: String])
  private var busy = 0
  /// Numer ostatniego rozpoczętego odczytu. Klik „Connect” zapamiętuje go przed `show()`, aby nie
  /// reagować na status z pamięci albo na wynik odczytu, który już był w drodze.
  public private(set) var statusRequest = 0
  private var lastGoodStatusRequest = 0

  public func status(after request: Int) -> MultiplayerStatus? {
    lastGoodStatusRequest > request ? model.status : nil
  }
  /// Wołane po każdej zmianie (pas, okno).
  public var changed: () -> Void = {}

  /// - Parameter holding: ponowny odczyt pęku kluczy przy włączonym Multiplayerze (`MultiplayerController.inboxHolds`,
  ///   np. Enter w polu wątku): takt nic wtedy nie czyta i niczego nie czyści, więc sowa i lista zostają.
  public init(client: MultiplayerClient, isOn: @escaping () -> Bool, holding: @escaping () -> Bool = { false },
              clock: @escaping () -> Double,
              memory: @escaping () -> (metals: [String: String], intents: [String: String]) = { ([:], [:]) }) {
    self.client = client
    self.isOn = isOn
    self.holding = holding
    self.clock = clock
    self.memory = memory
  }

  /// Takt co sekundę (z taktu pasa); odczyt dopiero po swoim czasie.
  public func tick() {
    if holding() { return }
    guard isOn() else {
      if model != RightPeople() { model.clear(); changed() }
      return
    }
    guard busy == 0 else { return }
    let fx = model.tick(now: clock())
    guard !fx.isEmpty else { return }
    let m = memory()
    model.metals = m.metals
    model.intents = m.intents
    for e in fx { run(e) }
  }

  private func run(_ e: RightPeopleEffect) {
    busy += 1
    switch e {
    case .readPeers:
      // Najpierw wyłącznik przyjmowania, potem pary: sowa wie, czy zaproszenie od osoby stoi w „Waiting for you”.
      statusRequest += 1
      let request = statusRequest
      client.status { [weak self] st in
        guard let self else { return }
        self.client.peers { [weak self] r in
          guard let self else { return }
          self.busy -= 1
          guard self.isOn() else { return }
          if case .success = st { self.lastGoodStatusRequest = request }
          self.model.status(st)
          self.model.peers(r)
          self.changed()
        }
      }
    case .readOutbox:
      client.outbox { [weak self] r in
        guard let self else { return }
        self.busy -= 1
        guard self.isOn() else { return }
        self.model.outbox(r)
        self.changed()
      }
    case .readInbox:
      client.inbox { [weak self] r in
        guard let self else { return }
        self.busy -= 1
        guard self.isOn() else { return }
        self.model.inbox(r)
        self.changed()
      }
    case let .readThread(p):
      client.thread(peerId: p, limit: model.threadLimit) { [weak self] r in
        guard let self else { return }
        self.busy -= 1
        guard self.isOn() else { return }
        self.model.threadRead(r, peerId: p, at: self.clock())
        self.changed()
      }
    }
  }

  /// Powierzchnia staje: odczyt od razu, potem co 10 s. Odczyt rusza przed zgłoszeniem zmiany, więc powierzchnia
  /// nie zamyka się na starym odczycie par (np. prośba o parę przyszła po ostatnim odczycie), dopóki ten trwa.
  public func show() {
    guard isOn() else { return }
    model.show()
    tick()
    changed()
  }

  /// Odczyt w drodze (stara lista par może się jeszcze zmienić).
  public var reading: Bool { busy > 0 }

  public func close() {
    guard model.open else { return }
    model.close()
    changed()
  }

  /// Ponowienie po braku odpowiedzi usługi (przycisk „Try again”).
  public func retry() {
    model.show()
    tick()
  }

  /// Wysłana wiadomość, w której usługa coś zakryła: oryginał do „Show” (tylko pamięć aplikacji), potem odczyt wątku.
  public func sent(taskId: String, original: String?, hidden: Bool) {
    if hidden, let o = original, !o.isEmpty { model.remember(original: o, taskId: taskId) }
    rereadThread()
    changed()
  }

  public func approved(_ id: String) {
    guard isOn(), !id.isEmpty else { return }
    model.pendingApprovals.insert(id)
    changed()
  }

  /// „Show” / „Hide” przy zakrytym fragmencie mojej wiadomości.
  public func toggleReveal(_ taskId: String) {
    model.toggleReveal(taskId)
    changed()
  }

  /// Osoby usuwane z „Undo” znikają z kolumny (i ich wątek się zamyka) od razu.
  public func setRemoving(_ ids: Set<String>) {
    guard model.removing != ids else { return }
    model.removing = ids
    if let p = model.threadPeer, ids.contains(p) { model.closeThread() }
    changed()
  }

  // MARK: wątek rozmowy

  /// Klik w osobę w kolumnie (albo w sowę: ostatnia rozmowa): wątek z nią i odczyt od razu. Nic nie wysyła.
  public func openThread(_ peerId: String) {
    guard isOn(), model.open else { return }
    model.openThread(peerId)
    changed()
    tick()
  }

  /// „‹” w nagłówku wątku albo `esc`: z powrotem People.
  public func closeThread() {
    guard model.threadPeer != nil else { return }
    model.closeThread()
    changed()
  }

  /// Klik w tarczę: kto to jest (konto i kod słowny); drugi klik chowa.
  public func toggleIdentity() {
    guard model.threadPeer != nil else { return }
    model.identityOpen.toggle()
    changed()
  }

  /// Odczyt wątku od razu (po wysłanej wiadomości, po geście na wpisie prośby).
  /// „Earlier messages”: ten sam wątek z limitem `earlierLimit`.
  public func earlier() {
    guard model.threadPeer != nil, model.threadLimit == nil else { return }
    model.threadLimit = RightPeople.earlierLimit
    rereadThread()
  }

  /// Pary (i skrzynki) od razu: po usunięciu osoby ostatni odczyt jest sprzed niego. Odczyt w drodze kończy się
  /// najpierw, a następny takt czyta jeszcze raz.
  public func rereadPeers() {
    model.lastRead = -.infinity
    tick()
  }

  public func rereadThread() {
    guard model.threadPeer != nil else { return }
    model.lastRead = -.infinity
    model.lastThreadRead = -.infinity
    tick()
  }

  /// „Continue in Superagent” pod odpowiedzią drugiej strony (§4.5): trasa sesji dnia z `from: "answer"`; usługa
  /// przypina odpowiedź do sesji i wpisuje stałą linię `[modularOS] …` (treści odpowiedzi nie wkleja). Jeden gest naraz;
  /// tylko moja wiadomość z odpowiedzią w otwartym wątku.
  public func continueInSuperagent(_ taskId: String, session: PeopleSuperagentSession) {
    guard isOn(), model.continuing == nil,
          model.thread?.items.contains(where: { $0.id == taskId && $0.mine && $0.answer != nil }) == true else { return }
    model.continuing = taskId
    model.continued = nil
    changed()
    session.open(.answer(outId: taskId)) { [weak self] r in
      PeopleSuperagentSession.onMain {
        guard let self, self.model.continuing == taskId else { return }
        self.model.continuing = nil
        let (text, tone) = RightThread.continued(r.delivered ? nil : r.error)
        self.model.continued = RightThreadContinued(taskId: taskId, text: text, tone: tone)
        self.changed()
      }
    }
  }

  // MARK: prośby agentów (etap 4, `/ask`)

  /// Prośba w drodze („Send” albo „Not now” kliknięte, odpowiedź usługi jeszcze nie przyszła).
  public var askBusy: String? { model.askBusy }

  /// Pary z prośbą agenta czekającą na „Send” (odczyt strażnika skrzynki): kropka przy osobie w kolumnie.
  public func setAskPeers(_ peers: Set<String>) {
    guard model.askPeers != peers else { return }
    model.askPeers = peers
    changed()
  }

  /// „Send” przy prośbie agenta tego Maca w rozmowie: wysyłka przez usługę (`agent/ask/{id}/send`), potem odczyt.
  public func askSend(_ id: String, confirm: String?) {
    guard isOn(), askBusy == nil, model.thread?.items.contains(where: { $0.id == id && $0.state == "needs-send" }) == true else { return }
    model.askBusy = id
    model.askErrors[id] = nil
    changed()
    client.agentAskSend(id: id, confirm: confirm) { [weak self] result in
      self?.askFinished(id, result: result, sending: true)
    }
  }

  /// Obecność plików po ponownym otwarciu nie potwierdza włączenia pytań w usłudze.
  public func readAgentAsks(_ done: @escaping (Bool?) -> Void) {
    client.agentAsksStatus { result in done(try? result.get()) }
  }

  /// „Install /ask” i „Undo”: pytania agentów tego Maca włączone albo wyłączone (`agent/settings`); done(true) = zapisane.
  public func setAgentAsks(_ on: Bool, _ done: @escaping (Bool) -> Void) {
    client.agentAsks(on: on) { r in
      guard case let .ok(data) = r else { done(false); return }
      done((try? MultiplayerClient.decodeAgentAsks(data)) == on)
    }
  }

  /// „Not now” przy prośbie agenta: odmowa (sesja milczy 10 min), potem odczyt.
  public func askDecline(_ id: String) {
    guard isOn(), askBusy == nil, model.thread?.items.contains(where: { $0.id == id && $0.state == "needs-send" }) == true else { return }
    model.askBusy = id
    model.askErrors[id] = nil
    changed()
    client.agentAskDecline(id: id) { [weak self] result in
      self?.askFinished(id, result: result, sending: false)
    }
  }

  /// Nie ponawiaj automatycznie po utracie odpowiedzi. Wynik należy wyłącznie do nadal widocznej prośby.
  private func askFinished(_ id: String, result: MultiplayerCallResult, sending: Bool) {
    guard model.askBusy == id else { return }
    model.askBusy = nil
    if model.thread?.items.contains(where: { $0.id == id && $0.state == "needs-send" }) == true {
      switch result {
      case .ok: break
      case .refused(409, "strong-secret"), .refused(409, "content-changed"):
        model.askErrors[id] = "This version can’t be sent. Choose Not now and ask your agent for a new question."
      case .refused:
        model.askErrors[id] = sending ? "Couldn’t send. Review the question and try again." : "Couldn’t decline. Try Not now again."
      case .failed:
        model.askErrors[id] = "No confirmation. Check the conversation before trying again."
      }
    }
    rereadThread()
    changed()
  }

  // MARK: naprawa pary

  /// Klik „Reconnect” albo „Ask … to update” (wiersz osoby w People albo linia w rozmowie): te same trasy co Settings
  /// (`peers/reconnect`; podgląd i wysyłka stałego zdania z `note: "update"`), jeden gest naraz, potem odczyt od razu.
  /// „Update modularOS” to droga aktualizacji aplikacji, nie usługi (woła ją aplikacja).
  public func fix(_ f: MPPairFix) {
    guard isOn(), model.fixBusy == nil else { return }
    let id: String
    switch f {
    case let .reconnect(p), let .askUpdate(p): id = p
    case .update: return
    }
    let name = model.peers?.first { $0.peerId == id }.map { RightPeople.name($0.displayName) } ?? ""
    model.fixBusy = id
    model.fixSaid = nil
    changed()
    let done: (MultiplayerCallResult) -> Void = { [weak self] r in
      guard let self else { return }
      self.model.fixBusy = nil
      let said: String
      if case .askUpdate = f, case .ok = r { said = MPPairFixCopy.askedUpdate(name) }
      else { said = MPPairFixCopy.reconnected(r, name: name) ?? RightPeopleFixCopy.failed }
      self.model.fixSaid = RightPeopleFixSaid(peerId: id, text: said)
      self.reread()
    }
    if case .askUpdate = f { client.askUpdate(peerId: id, done) } else { client.reconnect(peerId: id, done) }
  }

  // MARK: zgoda na parę

  /// Klik „Connect” na karcie „<imię> opened your invite”: `peers/accept` z kluczem, który pokazała karta (przypięty
  /// linkiem), więc para jest aktywna bez porównania kodu. Tylko karta, która nadal stoi z tym samym kluczem; jeden
  /// gest naraz. Po wyniku pary czytają się od razu.
  public func connect(_ c: RightPeopleLinkInvite) {
    guard isOn(), model.consentBusy == nil, let now = model.linkInvite, now == c, let k = c.keyId else { return }
    model.consentBusy = c.peerId
    model.consentFailed = nil
    changed()
    client.accept(peerId: c.peerId, keyId: k) { [weak self] r in
      guard let self else { return }
      self.model.consentBusy = nil
      if case .ok = r {
        self.model.connected = c.ownMac ? nil : c.name
      } else {
        self.model.consentFailed = RightPeopleLinkInvite.failed
      }
      self.reread()
    }
  }

  /// Klik „Decline”: zaproszenie znika, nic nie zostaje udostępnione.
  public func decline(_ c: RightPeopleLinkInvite) {
    guard isOn(), model.consentBusy == nil, model.linkInvite?.peerId == c.peerId else { return }
    model.consentBusy = c.peerId
    model.consentFailed = nil
    changed()
    client.decline(peerId: c.peerId) { [weak self] r in
      guard let self else { return }
      self.model.consentBusy = nil
      if case .ok = r {} else { self.model.consentFailed = RightPeopleLinkInvite.failed }
      self.reread()
    }
  }

  /// Odczyt par od razu (po decyzji karta znika albo para staje się aktywna).
  private func reread() {
    model.lastRead = -.infinity
    changed()
    tick()
  }
}

// MARK: - pole wiadomości: Send i „Ask my agent” (WP-SUPERAGENT-CC §1.2)

/// Zachowanie pola wiadomości w People. Enter w polu wysyła wiadomość do osoby (`enterSends`, P-3);
/// „Ask my agent” i każdy przycisk zgody działają wyłącznie kursorem.
public enum PeopleCompose {
  /// P-3 = A (WP-SUPERAGENT-CC §16): Enter w polu wiadomości wysyła ją do osoby jak
  /// w czacie (ta sama droga co klik „Send”). To wiadomość, nie zgoda: druga zgoda przy zakrytym fragmencie
  /// (`reconfirm-required`), „Ask my agent” i przyciski zgody zostają wyłącznie pod kursorem.
  public static let enterSends = true
  public static let send = "Send"
  public static let askMyAgent = "Ask my agent"
  public static let open = "Open agent"
  public static let sentLine = "Sent to your Superagent"
  public static let busyLine = "Your Superagent is busy"
  /// Jak długo stoi „Sent to your Superagent · Open” (§1.2).
  public static let sentMs: Double = 5_000
  /// Najdłuższy tekst trasy sesji (§10.1, `text` ≤ 4000).
  public static let textMax = 4_000

  /// Odmowa `message-unknown` (§19): wiadomości na karcie już nie ma w usłudze albo nie jest od tej osoby.
  public static let messageGoneLine = "This message is no longer here. Nothing went to your Superagent."

  /// Zdanie pod polem po „Ask my agent” (kod odmowy trasy sesji; nil = wysłane). `open` = przy zdaniu stoi „Open”.
  /// `reason: "draft"` przy `needs-you` (2.10.2): w polu sesji w Terminalu stoi tekst — zdanie mówi, co zrobić;
  /// `reason: "screen-unknown"` (2.11.1): ekranu Terminala nie da się odczytać — zdanie prosi o sprawdzenie okna.
  public static func line(_ error: String?, reason: String? = nil) -> (text: String, tone: MPTone, open: Bool) {
    switch error {
    case nil: return (sentLine, .dim, true)
    case "needs-you"? where reason == "draft": return (SuperagentSessionCopy.draftWaiting, .tx2, true)
    case "needs-you"? where reason == "screen-unknown": return (SuperagentSessionCopy.screenUnknown, .tx2, true)
    case "busy"?: return (busyLine, .tx2, true)
    case "needs-you"?: return ("Not sent. Your agent needs you in Terminal.", .tx2, true)
    case "message-unknown"?: return (messageGoneLine, .tx2, false)
    case "mode-unknown"?: return ("Not sent. Can’t verify agent mode yet. Try again.", .tx2, false)
    case "unsafe-mode"?: return ("Not sent. Switch your agent to Default or Plan.", .tx2, true)
    case "no-claude"?: return ("Claude Code isn’t on this Mac", .tx2, false)
    case "host-error"?: return ("Terminal didn’t open · allow modularOS to control Terminal", .tx2, false)
    case "rate-limit"?: return ("Too many in a row · try again in a minute", .tx2, false)
    case "superagent-session-unavailable"?: return ("Your Superagent needs a newer modularOS service", .tx2, false)
    default: return ("That didn’t go through. Your text is still here.", .tx2, false)
    }
  }
}

/// Wynik trasy sesji dnia (§10.1): `result` przy 200, `error` przy odmowie, nil-e przy braku odpowiedzi usługi.
public struct PeopleSuperagentOutcome: Equatable, Sendable {
  public var result: String?
  public var error: String?
  /// Szczegół odmowy (`reason` trasy, np. `draft` przy `needs-you`); nil = brak.
  public var reason: String?
  public init(result: String? = nil, error: String? = nil, reason: String? = nil) {
    self.result = result; self.error = error; self.reason = reason
  }
  /// Tekst trafił do sesji (albo ją otworzył): pole można wyczyścić.
  public var delivered: Bool { error == nil && result != nil }

  public static func decode(_ r: LocalHTTPResult) -> PeopleSuperagentOutcome {
    switch r {
    case let .response(status, body):
      let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
      if status == 200, o?["ok"] as? Bool == true, let res = o?["result"] as? String { return .init(result: res) }
      return .init(error: (o?["error"] as? String) ?? "http-\(status)", reason: o?["reason"] as? String)
    case .failed: return .init(error: "unreachable")
    }
  }
}

/// Wywołanie trasy sesji dnia Superagenta (`POST /api/superagent/session`, §10.1) z People: własne krótkie wywołanie
/// przez `DaemonPoster` (bez zależności od klienta paczki P3). Tylko kliknięcia człowieka w aplikacji je wołają.
public struct PeopleSuperagentSession: Sendable {
  public enum Request: Equatable, Sendable {
    /// „Ask my agent”: tekst z pola i osoba wątku (imię do prefiksu bierze usługa).
    case people(text: String, peerId: String)
    /// „Continue in Superagent” pod odpowiedzią.
    case answer(outId: String)
    /// „Open” przy zdaniu pod polem: samo otwarcie (focus) sesji dnia.
    case menu
    /// „Ask my agent” na karcie wiadomości od osoby (§19): wiadomość `inboxId` tej osoby i słowa człowieka z pola
    /// odpowiedzi (puste = słowa domyślne usługi). Treść wiadomości do pliku sesji bierze usługa, nie aplikacja.
    case message(text: String, peerId: String, inboxId: String)

    /// Id wiadomości jak `ID_RE` usługi: 1–64 znaki `A–Z a–z 0–9 _ -` (sprawdzane bajt po bajcie).
    public static func isInboxId(_ s: String) -> Bool {
      let b = Array(s.utf8)
      guard (1...64).contains(b.count) else { return false }
      return b.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x5F || $0 == 0x2D }
    }

    /// Ciało żądania (§10.1); nil = tekst pusty albo za długi (nic nie wychodzi).
    public var body: [String: Any]? {
      switch self {
      case let .people(text, peerId):
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= PeopleCompose.textMax, !peerId.isEmpty else { return nil }
        return ["from": "people", "text": t, "peerId": peerId]
      case let .answer(outId): return outId.isEmpty ? nil : ["from": "answer", "outId": outId]
      case .menu: return ["from": "menu"]
      case let .message(text, peerId, inboxId):
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= PeopleCompose.textMax, !peerId.isEmpty, Self.isInboxId(inboxId) else { return nil }
        var b: [String: Any] = ["from": "people", "peerId": peerId, "inboxId": inboxId]
        if !t.isEmpty { b["text"] = t }
        return b
      }
    }
  }

  public static let path = "/api/superagent/session"
  /// Start Terminal.app może chwilę trwać (okno zaufania, `do script`).
  public static let timeoutMs = 15_000
  let poster: DaemonPoster

  public init(poster: DaemonPoster) { self.poster = poster }

  /// Wynik trasy na wątku głównym: od razu, gdy już na nim jest (atrapa w testach), inaczej w kolejce.
  static func onMain(_ f: @escaping () -> Void) {
    if Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) }
  }

  public func open(_ req: Request, _ done: @escaping @Sendable (PeopleSuperagentOutcome) -> Void) {
    guard let b = req.body, let data = try? JSONSerialization.data(withJSONObject: b, options: [.sortedKeys]) else {
      done(.init(error: "bad-request"))
      return
    }
    poster.postJSON(path: Self.path, body: data, timeoutMs: Self.timeoutMs) { r in done(PeopleSuperagentOutcome.decode(r)) }
  }
}

/// Zdanie pod polem po „Ask my agent”: tekst, barwa, „Open” i do kiedy stoi (nil = do następnego gestu).
public struct PeopleAskMyAgentLine: Equatable, Sendable {
  public var peerId: String
  /// Wiadomość karty pod wcięciem (§19); nil = pole wątku w People.
  public var inboxId: String?
  public var text: String
  public var tone: MPTone
  public var open: Bool
  public var until: Double?
  public init(peerId: String, inboxId: String? = nil, text: String, tone: MPTone, open: Bool, until: Double?) {
    self.peerId = peerId; self.inboxId = inboxId; self.text = text; self.tone = tone; self.open = open; self.until = until
  }

  /// Linia po wyniku trasy w chwili `now`; sukces znika po `PeopleCompose.sentMs`.
  public static func after(_ o: PeopleSuperagentOutcome, peerId: String, inboxId: String? = nil, now: Double) -> PeopleAskMyAgentLine {
    let l = PeopleCompose.line(o.delivered ? nil : o.error, reason: o.reason)
    return PeopleAskMyAgentLine(peerId: peerId, inboxId: inboxId, text: l.text, tone: l.tone, open: l.open,
                                until: o.delivered ? now + PeopleCompose.sentMs : nil)
  }

  public func shown(now: Double) -> Bool { until.map { now < $0 } ?? true }
}

/// „Ask my agent” w polu People: jeden gest naraz, tekst czyści się tylko po przyjęciu przez sesję dnia.
public final class PeopleAskMyAgent: @unchecked Sendable {
  public private(set) var busy = false
  private var revision = 0
  public private(set) var line: PeopleAskMyAgentLine?
  private let session: PeopleSuperagentSession
  private let clock: () -> Double
  /// Wołane po zmianie (rysunek).
  public var changed: () -> Void = {}

  public init(session: PeopleSuperagentSession, clock: @escaping () -> Double) {
    self.session = session
    self.clock = clock
  }

  /// Klik „Ask my agent”: `text` z pola dla osoby `peerId`. `clear` czyści pole po przyjęciu tekstu przez sesję.
  /// Wynik po zmianie pola (pisanie, zamknięcie) nie czyści nowszego szkicu, ale zdanie o wyniku zostaje: polecenie
  /// mogło już dojść do sesji, a bez „Sent to your Superagent” człowiek wysłałby je drugi raz.
  public func ask(text: String, peerId: String, clear: @escaping () -> Void) {
    guard !busy, PeopleSuperagentSession.Request.people(text: text, peerId: peerId).body != nil else { return }
    let sentRevision = revision
    busy = true
    line = nil
    changed()
    session.open(.people(text: text, peerId: peerId)) { [weak self] o in
      PeopleSuperagentSession.onMain {
        guard let self else { return }
        self.busy = false
        if o.delivered, self.revision == sentRevision { clear() }
        self.line = PeopleAskMyAgentLine.after(o, peerId: peerId, now: self.clock())
        self.changed()
      }
    }
  }

  /// Klik „Ask my agent” na karcie wiadomości od osoby (§19): wiadomość `inboxId` od `peerId` i słowa człowieka
  /// z pola odpowiedzi (mogą być puste). `clear` czyści pole dopiero po przyjęciu przez sesję; przy odmowie tekst zostaje.
  public func ask(message inboxId: String, text: String, peerId: String, clear: @escaping () -> Void) {
    let req = PeopleSuperagentSession.Request.message(text: text, peerId: peerId, inboxId: inboxId)
    guard !busy, req.body != nil else { return }
    busy = true
    line = nil
    changed()
    session.open(req) { [weak self] o in
      PeopleSuperagentSession.onMain {
        guard let self else { return }
        self.busy = false
        if o.delivered { clear() }
        self.line = PeopleAskMyAgentLine.after(o, peerId: peerId, inboxId: inboxId, now: self.clock())
        self.changed()
      }
    }
  }

  /// „Open” przy zdaniu: sama sesja dnia (focus albo wznowienie), bez tekstu.
  public func open() {
    session.open(.menu) { _ in }
  }

  /// Zdanie dla osoby `peerId` w chwili `now` (wygasłe znika); zdanie karty wiadomości tu nie należy.
  public func line(for peerId: String, now: Double) -> PeopleAskMyAgentLine? {
    guard let l = line, l.peerId == peerId, l.inboxId == nil, l.shown(now: now) else { return nil }
    return l
  }

  /// Zdanie karty wiadomości `inboxId` w chwili `now` (wygasłe znika).
  public func line(message inboxId: String, now: Double) -> PeopleAskMyAgentLine? {
    guard let l = line, l.inboxId == inboxId, l.shown(now: now) else { return nil }
    return l
  }

  /// Pisanie w polu kasuje zdanie (nowy tekst, nowy gest). Potwierdzenie dostarczenia (`until`) gaśnie samo po
  /// `PeopleCompose.sentMs`, żeby pisanie zaraz po wyniku go nie zjadło.
  public func forget() {
    revision &+= 1
    guard let l = line, l.until == nil else { return }
    line = nil
    changed()
  }
}

// MARK: - pole wiadomości

/// Wspólny szkic. „Send” wysyła do osoby, „Ask my agent” kieruje polecenie do własnego agenta.
public struct RightPeopleAsk: Equatable, Sendable {
  public var peerId: String
  public var name: String
  public var text: String
  public var placeholder: String
  /// Pole przyjmuje pisanie (nic nie jest w drodze).
  public var editable: Bool
  /// Zdanie pod polem (stan albo błąd) i jego barwa.
  public var sentence: String?
  public var sentenceTone: MPTone
  /// „Send” może teraz ruszyć (jest tekst, nic w drodze, bez mocnego sekretu).
  public var canAsk: Bool
  /// Mocny sekret: nic nie wychodzi, tekst zostaje w polu.
  public var blocked: Bool
  /// Zdanie pod polem po „Ask my agent” (nil = nic) i czy wywołanie jest w drodze.
  public var agentLine: PeopleAskMyAgentLine? = nil
  public var agentBusy = false
  /// „Ask my agent” może ruszyć: jest tekst (≤ 4000 znaków), nic w drodze. Sekret maskuje usługa sesji, nie to pole.
  public var canAskAgent: Bool {
    editable && !blocked && !agentBusy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && text.count <= PeopleCompose.textMax
  }

  public static let strongSecret = "That looks like a key or token. Remove it to send."

  public init(peerId: String, name: String, text: String, placeholder: String, editable: Bool, sentence: String? = nil,
              sentenceTone: MPTone = .dim, canAsk: Bool, blocked: Bool = false) {
    self.peerId = peerId; self.name = name; self.text = text; self.placeholder = placeholder; self.editable = editable
    self.sentence = sentence; self.sentenceTone = sentenceTone; self.canAsk = canAsk; self.blocked = blocked
  }

  /// Pole z modelu ekranu osoby; nil = model nie jest ekranem pytania do osoby.
  public static func make(_ m: MultiplayerPaneModel, peerId: String, name: String) -> RightPeopleAsk? {
    var draft: (text: String, placeholder: String)?
    var redMark = false
    for l in m.lines {
      switch l {
      case let .draft(t, placeholder, _, _, marks, tone): draft = (t, placeholder); redMark = tone == .red && !marks.isEmpty
      default: break
      }
    }
    guard let d = draft else { return nil }
    let has = { (a: MPAction) in m.keys.contains { $0.action == a } }
    let busy = m.sentence.map { $0.text == "checking what leaves…" || $0.text == "saving…" } ?? false
    let blocked = (m.sentence?.tone == .red && !m.keys.contains { $0.action == .previewQuestion || $0.action == .sendQuestion }) || redMark
    let canAsk = !busy && !blocked && !d.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (has(.previewQuestion) || has(.sendQuestion) || has(.sendQuestionAsShown))
    var sentence = m.sentence?.text
    var tone = m.sentence?.tone ?? .dim
    if busy { sentence = nil }
    if blocked { sentence = strongSecret; tone = .red }
    return RightPeopleAsk(peerId: peerId, name: name, text: d.text, placeholder: RightThread.placeholder(name), editable: !busy,
                          sentence: sentence, sentenceTone: tone, canAsk: canAsk, blocked: blocked)
  }
}

/// Gest „Send” na `MultiplayerPanel`: jedyna droga wysyłki z rozmowy pod wcięciem. Bez gestu nic nie wychodzi; gest
/// pobiera podgląd (`previewQuestion`) i wysyła ten sam tekst (`sendQuestion` z tokenem podglądu). Gdy usługa zakryła
/// fragment (hasło, klucz słabego kształtu), wiadomość wychodzi od razu z drugą zgodą (`sendMaskedNow`), a wątek
/// pokazuje „1 item hidden · Show”; oryginał zna tylko pamięć aplikacji (`onSent`). Mocny sekret nic nie wysyła.
public final class RightPeopleAskFlow {
  public let panel: MultiplayerPanel
  /// Gest „Send” czeka na podgląd (uzbrojenie trwa tylko do pierwszej zmiany stanu panelu po podglądzie).
  public private(set) var armed = false
  /// Osoba, której pole czeka na pierwszy odczyt statusu w panelu (nil = pole stoi albo nic nie czeka).
  public private(set) var pending: String?
  /// `panel.openAsk` w toku. Panel woła `onChange` synchronicznie z wnętrza `openAsk`, a wołający (`onChange` →
  /// `place()`) wołałby go znowu, zanim `pending` zdąży zniknąć: pętla bez końca i przepełnienie stosu.
  private var placing = false
  /// Tekst z chwili gestu (oryginał wiadomości z zakrytym fragmentem) i czy usługa coś zakryła.
  private var armedText: String?
  private var armedHidden = false
  /// Wiadomość zapisana w kolejce: zadanie, osoba, oryginał (tylko gdy coś zakryto) i czy zakryto.
  public var onSent: (_ taskId: String, _ peerId: String, _ original: String?, _ hidden: Bool) -> Void = { _, _, _, _ in }

  public init(panel: MultiplayerPanel) {
    self.panel = panel
    panel.onSent = { [weak self] id, peer in
      guard let self else { return }
      let hidden = self.armedHidden
      self.onSent(id, peer, hidden ? self.armedText : nil, hidden)
      self.armedText = nil
      self.armedHidden = false
    }
  }

  /// Pole wiadomości do osoby `peerId`: staje od razu albo po pierwszym odczycie statusu (`place()` przy każdej zmianie
  /// panelu). Nic nie wysyła.
  public func request(_ peerId: String) {
    pending = peerId
    place()
  }

  /// Przy każdej zmianie panelu: czekające pole staje, gdy panel je przyjmie (`pending` zostaje do skutku). Wywołanie
  /// z wnętrza `openAsk` nic nie robi, bo zewnętrzne wywołanie samo rozstrzyga wynik.
  public func place() {
    guard !placing, let id = pending else { return }
    placing = true
    defer { placing = false }
    if panel.openAsk(id), pending == id { pending = nil }
  }

  /// Pole zamknięte: czekająca osoba przepada.
  public func forget() { pending = nil }

  /// Gest uzbrojony Enterem (`ask(byKey: true)`): przy zakrytym fragmencie nie daje drugiej zgody.
  public private(set) var armedByKey = false

  /// Klik strzałki „Send” (`byKey: false`) albo Enter w polu (`byKey: true`). Enter wysyła zwykłą wiadomość tak samo
  /// jak klik, ale nigdy nie jest drugą zgodą: gdy usługa zakryła fragment (podgląd z `hits > 0`, także po odmowie
  /// `reconfirm-required`), podgląd zostaje i wysyła go dopiero klik „Send” (WP-SUPERAGENT-CC §16.7 A-T1).
  public func ask(byKey: Bool = false) {
    let keys = panel.model.keys
    if keys.contains(where: { $0.action == .sendQuestion }) {
      armedText = panel.input.person?.text
      armedHidden = false
      armed = false
      armedByKey = false
      panel.perform(.sendQuestion)
    } else if let p = panel.input.person?.preview, p.hits > 0, !p.blocked, p.token != nil {
      // Podgląd z zakrytym fragmentem już stoi (np. po odmowie `reconfirm-required`): wysyła go wyłącznie klik.
      guard !byKey else { return }
      armedText = panel.input.person?.text
      armed = false
      armedByKey = false
      armedHidden = true
      panel.sendMaskedNow()
    } else if keys.contains(where: { $0.action == .previewQuestion }) {
      armedText = panel.input.person?.text
      armedHidden = false
      armed = true
      armedByKey = byKey
      panel.perform(.previewQuestion)
      changed()
    }
  }

  /// Rezygnacja z gestu (Cancel, zamknięcie pola, zmiana tekstu).
  public func disarm() { armed = false; armedByKey = false }

  public func replaceText(_ text: String, peerId: String) -> String? {
    guard panel.input.person?.peerId == peerId else { return nil }
    disarm()
    return panel.replacePersonText(text, peerId: peerId)
  }

  /// Klawisz pisania w polu (znak, ⌫, ⇧↵, ⌘V). Do panelu idzie wyłącznie przy stojącym polu wiadomości; bez niego
  /// (pole czeka na status) jest połykany, więc nic nie trafia do klawiszy sekcji Multiplayera. Pisanie kończy gest.
  public func key(_ e: MPKeyEvent, pasteboard: () -> String? = { nil }) -> Bool {
    guard panel.input.question == nil, panel.input.agent == nil, panel.input.person != nil else { return true }
    disarm()
    // Zmiana tekstu po podglądzie z zakrytym fragmentem: podgląd przepada (następny gest pobiera nowy).
    let r = panel.key(e, pasteboard: pasteboard)
    return r
  }

  /// Po każdej zmianie panelu: uzbrojony gest kończy się wysyłką — od razu bez maski, z drugą zgodą przy zakrytym
  /// fragmencie; mocny sekret (podgląd zablokowany) nic nie wysyła.
  public func changed() {
    guard armed, let a = panel.input.person else { return }
    if a.previewing || a.sending { return }
    // Podgląd jeszcze nie stanął (odpowiedź usługi w drodze): gest czeka; zdanie stanu (odmowa, brak odpowiedzi) go kończy.
    guard let p = a.preview else {
      if a.sentence != nil { armed = false }
      return
    }
    armed = false
    let byKey = armedByKey
    armedByKey = false
    guard !p.blocked, p.token != nil else { return }
    if p.hits == 0 {
      guard panel.model.keys.contains(where: { $0.action == .sendQuestion }) else { return }
      panel.perform(.sendQuestion)
    } else if !byKey {
      armedHidden = true
      panel.sendMaskedNow()
    }
    // Enter przy zakrytym fragmencie: podgląd stoi, druga zgoda tylko klikiem „Send”.
  }
}

// MARK: - klawisze

/// Klawisze okna People. Enter w polu (sam albo z ⌘) wysyła wiadomość do osoby (ta sama droga co klik „Send”,
/// `PeopleCompose.enterSends`; bez przełącznika jest połykany). „Ask my agent” nie ma klawisza. Powtórzenie klawisza,
/// `⌥↵` i `⌃↵` nic nie robią, `⇧↵` to nowy wiersz w polu. Enter w trakcie składania znaków metodą wprowadzania (IME,
/// `composing`) należy do metody wprowadzania (`.pass`) i niczego nie wysyła. `⇥` i strzałki w polu są połykane.
public enum RightPeopleKeys: Equatable, Sendable {
  case ask, cancel, close, closeInvite, swallow, pass, field

  public static func route(keyCode: UInt16, field: Bool, command: Bool, shift: Bool, option: Bool, control: Bool,
                           inviteOpen: Bool = false, isRepeat: Bool, composing: Bool = false,
                           enterSends: Bool = PeopleCompose.enterSends) -> RightPeopleKeys {
    // „+ Invite” i karta odebranego linku przykrywają rozmowę. Esc wraca do szkicu, a Enter (także
    // numeryczny i z ⌘) ani pisanie nie mogą trafić do pola pod spodem.
    if inviteOpen {
      switch keyCode {
      case 53: return isRepeat ? .swallow : .closeInvite
      case 36, 76: return .swallow
      default: return .pass
      }
    }
    switch keyCode {
    case 53: return field ? .cancel : .close
    case 36, 76:
      guard field else { return .pass }
      // Składanie znaków (IME): Enter zatwierdza kandydata w metodzie wprowadzania, nie wysyła wiadomości.
      if composing { return .pass }
      if isRepeat || option || control { return .swallow }
      if shift { return command ? .swallow : .field }
      return enterSends ? .ask : .swallow
    case 48, 125, 126:
      return field ? .swallow : .pass
    default:
      return field ? .field : .pass
    }
  }
}

/// Karta „<imię> opened your invite” (zgoda zapraszającego przy drodze linkiem): nazwa i login do pokazania, `peerId`
/// i `keyId` do `peers/accept`; Connect i Decline to te same akcje co na stronie Multiplayera.
public struct RightPeopleLinkInvite: Equatable, Sendable {
  public var peerId: String
  public var keyId: String?
  public var name: String
  public var login: String
  /// Twój drugi Mac (ten sam login Tailscale albo zamiar „mac”), nie inna osoba.
  public var ownMac: Bool
  public init(peerId: String, keyId: String?, name: String, login: String, ownMac: Bool = false) {
    self.peerId = peerId; self.keyId = keyId; self.name = name; self.login = login; self.ownMac = ownMac
  }
  public var title: String { "\(name) opened your invite" }
  /// Linia pod tytułem: kto (login z Tailscale) i skąd prośba.
  public var detail: String { ownMac ? "Your other Mac · \(login)" : "\(login) · from your invite link" }
  public static let connect = MultiplayerInviteModel.Copy.connect
  public static let decline = "Decline"
  public static let connecting = "Connecting…"
  public static let failed = "That didn’t go through. Try again, or open Settings."
  public static func connectedLine(_ name: String) -> String { "Connected with \(name)." }
}

/// Karta zgody na parę drogą kodem: kod porównuje się w Settings (tam stoi przycisk zgody), pod wcięciem tylko zdanie
/// i „Open Settings”.
public struct RightPeopleCodeConsent: Equatable, Sendable {
  public var peerId: String
  public var name: String
  /// Para czeka na porównanie kodu po tej stronie (`unconfirmed`), nie na przyjęcie prośby.
  public var compare: Bool
  public var title: String { compare ? "Compare the code with \(name)" : "\(name) asks to pair" }
  public static let sentence = "This pairing uses a code, which you compare in Settings."
  public static let button = "Open Settings"
}

/// Menu „Options” osoby w nagłówku rozmowy pod wcięciem: ustawienia agenta dla tej osoby („Send without asking” jako
/// znacznik), wyciszenie i „Remove” (z „Undo”, bez okna). Każda pozycja obniża zaufanie albo je przywraca do stanu
/// sprzed wyciszenia; „Always for <imię>” włącza się tylko na karcie prośby w rozmowie.
public enum RightPeoplePersonMenu {
  public enum Action: Equatable, Sendable {
    case turnOffAlways, hold(Bool), mute, unmute, remove
  }
  public struct Item: Equatable, Sendable {
    public var title: String
    /// nil = linia informacyjna (nieklikalna).
    public var action: Action?
    /// Znacznik przy pozycji („Send without asking” włączone).
    public var checked = false
    /// Zdanie pomocy przy pozycji.
    public var help: String?
    public init(title: String, action: Action?, checked: Bool = false, help: String? = nil) {
      self.title = title; self.action = action; self.checked = checked; self.help = help
    }
  }

  public static func items(_ p: MultiplayerPeer) -> [Item] {
    let a = MPAgentPerson(p)
    var out = [Item(title: a.line, action: nil)]
    if a.alwaysAllow { out.append(Item(title: MPAgentPerson.turnOff, action: .turnOffAlways)) }
    // Przegląd domyślny; znacznik „Send without asking” = odpowiedzi wychodzą bez przeglądu (włączenie tylko
    // z aplikacji). Nie dotyczy „nie wiem” (`needs-owner`), §6.5.
    out.append(Item(title: MPAgentPerson.sendWithoutAsking, action: .hold(!a.hold), checked: !a.hold,
                    help: MPAgentPerson.noReviewHelp(RightPeople.name(p.displayName))))
    out.append(p.state == "paused" ? Item(title: "Unmute", action: .unmute) : Item(title: "Mute", action: .mute))
    out.append(Item(title: "Remove", action: .remove))
    return out
  }
}

extension MPAgentPerson {
  /// WP-SUPERAGENT-CC §6.5: dawne „Send without review” (`noReviewLabel`) w menu osoby i w Settings; semantyka bez
  /// zmian (`holdAnswers: false`).
  public static let sendWithoutAsking = "Send without asking"
}
