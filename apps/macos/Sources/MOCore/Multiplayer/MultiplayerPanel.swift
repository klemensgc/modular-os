// Logika strony Settings › Plugins › Other Macs (bez AppKit): trzyma `MultiplayerPaneInput`, odpytuje `status` i `peers`
// tylko przy otwartym panelu, wykonuje akcje z linii klawiszy.
//   · Przełącznik Multiplayera: `MultiplayerController.enableFromPanel/disableFromPanel` (pęk kluczy + ramka stanu
//     rurą stdin), nigdy trasa usługi. To jedyne miejsce, z którego aplikacja wysyła `enabled:true`.
//   · Nadanie roli i włączenie `ownControl`: wyłącznie `MultiplayerClient` w procesie aplikacji.
//   · Spacja na roli `off` tylko uzbraja; trasę woła `⌘↵` (albo klik), z `keyId` klucza, którego słowa pokazano.
//     Tak samo włączenie promptów z własnych Maków: spacja pokazuje skutek, `ownControl:true` dopiero `⌘↵` albo klik.
//   · `remove` i `cancel invite` pytają przez `confirm` (okno systemowe w aplikacji, przycisk domyślny = Cancel).
//   · `Try again` i `Reset key…` tylko z gestu; otwarcie panelu jedynie czyta.
//   · Panel nigdy nie czyta pęku kluczy sam (ani przy powstaniu, ani w `poll`): stan sejfu bierze z kontrolera
//     (`vaultState`, `vaultKnown`, `awaitingKeychain`), który czyta w tle. Otwarcie ekranu (`opened`) i gesty proszą
//     kontroler o jeden odczyt. W czasie odczytu sekcja mówi, że czeka na odpowiedź w oknie pęku kluczy, i nie ma
//     gestów sejfu (przełącznik, reset).
//   · Obniżenie zaufania (cofnięcie roli, wyłącznik, usunięcie, odmowa, oddanie roli) bez potwierdzonego zapisu
//     w usłudze (503 `not-saved`) zostawia jedną linię błędu i `retry`, które powtarza to samo wywołanie.
//   · Włączenie i nasłuch po stronie usługi pochodzą z `GET status`; po wyłączeniu panel czyta status, dopóki usługa
//     nie potwierdzi `enabled:false`.
//   · Podniesienie zaufania, którego usługa nie zapisała, zostawia `retry` na wierszu, na którym padł gest; zmiana
//     fokusu i każdy nowy gest je zdejmują. Sukces dopiero po odpowiedzi 200.
import CoreGraphics
import Foundation

public final class MultiplayerPanel {
  public private(set) var input: MultiplayerPaneInput
  public var onChange: (() -> Void)?
  /// Etap 5, strona Multiplayera w oknie ustawień: Remove i Cancel invite bez okna potwierdzenia (to obniżenie
  /// zaufania, w każdej chwili do odwrócenia nowym zaproszeniem), a prompty z własnych Maków i rola Maca jednym
  /// kliknięciem (skutek stoi w zdaniu obok przełącznika). Kolumna przy wcięciu zostaje przy dwóch krokach.
  public var oneClick = false
  /// Etap 5 (flaga `multiplayer.tailscaleIdentity`): login Tailscale adresu pary z `tailscale whois` aplikacji; nil =
  /// brak (wtedy „Trust new key” i „Pair” idą jak dotąd, po porównaniu kodu). Usługa i tak sprawdza login i klucz.
  public var tailscaleLogin: ((MultiplayerPeer) -> String?)?

  private let controller: MultiplayerController
  private let client: MultiplayerClient
  private let copy: (String) -> Void
  private let confirm: (_ title: String, _ detail: String, _ button: String, _ done: @escaping (Bool) -> Void) -> Void
  private let log: (String) -> Void
  /// `keyId` pokazany przy uzbrojeniu roli (nadanie idzie dokładnie z nim).
  private var armedKeyId: String?
  /// Nowy klucz pary, którego słowa pokazuje jej wiersz: `⌘↵` potwierdza wyłącznie jego.
  private var shownCandidate: [String: String] = [:]
  /// Pary, którym nowy klucz zmienił się od ostatniego odczytu: pierwsze `⌘↵` każe tylko porównać słowa ponownie.
  private var candidateMoved: Set<String> = []
  /// Do kiedy `⌘↵` nie potwierdza klucza pary, której kandydat się zmienił (liczone od pokazania nowych słów i od
  /// pierwszego `⌘↵`): podwójne naciśnięcie nie przypina klucza bez porównania.
  private var candidateQuietUntil: [String: Date] = [:]
  static let candidateQuiet: TimeInterval = 1
  private var open = false
  /// Pary, którym rolę zdjął gest w tym panelu (wtedy zniknięcie roli nie jest „turned off remotely”).
  private var localDrops: Set<String> = []
  /// Wywołanie do powtórzenia po 503 `not-saved`.
  private var retryCall: (() -> Void)?
  private let now: () -> Date
  private let later: (TimeInterval, @escaping () -> Void) -> Void
  /// Pierwszy świadomy gest Multiplayera w tym panelu (Turn on, Invite, przyjęcie albo potwierdzenie pary): aplikacja
  /// rusza wtedy pełnym Multiplayerem, zanim gest dotknie sejfu (cichy start do tej chwili).
  private let gesture: () -> Void
  /// Stan pary w chwili, gdy tamten Mac nie dostał zaproszenia albo przyjęcia (wpis znika przy zmianie stanu).
  private var undeliveredAt: [String: String] = [:]
  /// Licznik zdań, które gasną same (odmowa zaproszenia): starsze wygaszenie nie zdejmuje nowszego zdania.
  private var flashSeq = 0
  public init(controller: MultiplayerController, client: MultiplayerClient, command: String, thisMac: String,
              serviceTooOld: Bool = false, copy: @escaping (String) -> Void = { _ in },
              confirm: @escaping (String, String, String, @escaping (Bool) -> Void) -> Void = { _, _, _, d in d(false) },
              log: @escaping (String) -> Void = { _ in },
              gesture: @escaping () -> Void = {},
              later: @escaping (TimeInterval, @escaping () -> Void) -> Void = { t, f in
                DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) },
              now: @escaping () -> Date = Date.init) {
    self.now = now
    self.controller = controller
    self.client = client
    self.copy = copy
    self.confirm = confirm
    self.log = log
    self.later = later
    self.gesture = gesture
    input = MultiplayerPaneInput(vault: controller.vaultState, gate: controller.gateDecision, serviceTooOld: serviceTooOld,
                                 command: command, thisMac: thisMac)
    input.disablePending = controller.status.disablePending
    controller.observe(self) { [weak self] in self?.keychainChanged() }
  }

  public var model: MultiplayerPaneModel {
    keychainWait.map { Self.waitModel($0, input) } ?? MultiplayerPane.make(input)
  }

  /// Sekcja czeka na pęk kluczy: odczyt w toku albo w tym przebiegu jeszcze żadnego odczytu.
  public enum KeychainWait: Equatable, Sendable { case answer, notRead }
  /// Co mówi sekcja, dopóki kontroler nie zna stanu pęku (nil = zna).
  private var keychainWait: KeychainWait? {
    if controller.awaitingKeychain { return .answer }
    return controller.vaultKnown ? nil : .notRead
  }

  public static let waitState = "waiting for Keychain"
  public static let waitAnswer = "Waiting for your answer in the macOS keychain window."
  public static let waitNotRead = "This Mac’s key hasn’t been read from Keychain yet."
  public static let waitNothing = "Nothing is sent or taken until it is."

  /// Sekcja w czasie odczytu pęku: prawdziwe zdanie, bez przełącznika i resetu (gest pisałby do pęku, na którego
  /// odpowiedź właśnie czekamy). Przed pierwszym odczytem `check again` prosi kontroler o jeden odczyt.
  public static func waitModel(_ w: KeychainWait, _ i: MultiplayerPaneInput) -> MultiplayerPaneModel {
    var m = MultiplayerPaneModel(title: MultiplayerPane.title, state: waitState, stateTone: .amber, lines: [], keys: [],
                                 sentence: nil, focusOrder: [.title], focus: .title)
    switch w {
    case .answer:
      m.lines = [.text(waitAnswer, .tx2), .text(waitNothing, .tx2)]
    case .notRead:
      m.lines = [.text(waitNotRead, .tx2), .text(waitNothing, .tx2)]
      m.keys = [MPKey(.cmdR, "⌘R", "check again", .checkAgain)]
    }
    return m
  }

  /// Gesty, które piszą w pęku kluczy albo zależą od jego stanu: w czasie odczytu nie działają.
  private static func needsKeychain(_ a: MPAction) -> Bool {
    switch a {
    case .turnOn, .turnOff, .armReset, .confirmReset, .tryAgain: return true
    default: return false
    }
  }

  /// Początek albo koniec odczytu pęku w kontrolerze: stan sejfu do modelu, a po wyniku (przy otwartym panelu)
  /// świeży odczyt usługi.
  private func keychainChanged() {
    let was = input
    readVault()
    onChange?()
    if open, !controller.awaitingKeychain, was.vault != input.vault || was.disablePending != input.disablePending { poll() }
  }

  // MARK: cykl życia (odpytywanie tylko przy otwartym panelu)

  /// - Parameter refresh: odświeżenie stanu Multiplayera w usłudze (okno Ustawień); karta pytania pod wcięciem tylko
  ///   czyta (`false`).
  public func opened(refresh: Bool = true) {
    open = true
    if refresh { controller.readByGesture() }
    readVault()
    poll()
  }

  public func closed() {
    open = false
    input.resetArmed = false
    input.roleArmed = nil
    armedKeyId = nil
    shownCandidate = [:]
    candidateMoved = []
    candidateQuietUntil = [:]
    retryCall = nil
    input.retry = false
    input.retryFocus = nil
    input.undelivered = [:]
    undeliveredAt = [:]
    // Status z poprzedniego otwarcia okna nie przepuszcza niczego: po otwarciu liczy się dopiero nowy odczyt.
    input.status = nil
  }

  public func setServiceTooOld(_ v: Bool) { set { $0.serviceTooOld = v } }

  /// Co 2 s przy otwartym panelu: stan sejfu z kontrolera (bez pęku kluczy), `status`, `peers`.
  public func poll() {
    guard open else { return }
    readVault()
    let on = MultiplayerPane.isOn(input)
    guard on || input.awaitingOff || input.disablePending else {
      set { $0.status = nil; $0.peers = []}
      return
    }
    client.status { [weak self] r in
      guard let self else { return }
      switch r {
      case let .success(s):
        self.set {
          $0.status = s
          if !s.enabled { $0.awaitingOff = false }
        }
      case .failure(.refused(404, _)):
        // Usługa bez klucza nie ma czego słuchać: wyłączenie potwierdzone.
        self.set { $0.status = nil; $0.awaitingOff = false }
      case .failure: self.set { $0.status = nil }
      }
    }
    guard on else { set { $0.peers = [] }; return }
    client.peers { [weak self] r in
      guard let self, case let .success(p) = r else { return }
      let drops = self.localDrops
      self.localDrops = drops.filter { id in p.contains { $0.peerId == id && $0.role == "own" } }
      self.noteCandidates(p)
      self.set {
        for old in $0.peers where old.role == "own" && old.state == "active" && !drops.contains(old.peerId) {
          if let now = p.first(where: { $0.peerId == old.peerId }), now.state == "active", now.role != "own" {
            $0.remoteOff.insert(old.peerId)
          }
        }
        $0.remoteOff = $0.remoteOff.filter { id in p.contains { $0.peerId == id && $0.state == "active" && $0.role != "own" } }
        $0.peers = p
        if let a = $0.roleArmed, !p.contains(where: { $0.peerId == a && $0.state == "active" }) { $0.roleArmed = nil }
      }
      self.afterPeers(p)
    }
  }

  /// Zapamiętuje nowy klucz każdej pary w `key-changed`, którego słowa wiersz pokaże. Inny niż pokazany wcześniej
  /// (w tym oknie albo w poprzednim odczycie) = słowa porównane przez człowieka już nie są tymi na ekranie.
  private func noteCandidates(_ p: [MultiplayerPeer]) {
    var next: [String: String] = [:]
    var moved = false
    for x in p where x.state == "key-changed" {
      guard let k = x.candidateKeyId else { continue }
      let before = shownCandidate[x.peerId] ?? peer(x.peerId).flatMap { $0.state == "key-changed" ? $0.candidateKeyId : nil }
      if let before, before != k {
        candidateMoved.insert(x.peerId); moved = true
        candidateQuietUntil[x.peerId] = now().addingTimeInterval(Self.candidateQuiet)
      }
      next[x.peerId] = k
    }
    shownCandidate = next
    candidateMoved = candidateMoved.filter { next[$0] != nil }
    candidateQuietUntil = candidateQuietUntil.filter { next[$0.key] != nil }
    if moved { flash(Self.candidateMovedText) }
  }
  static let candidateMovedText = "the new code changed · compare it again"

  private func afterPeers(_ p: [MultiplayerPeer]) {
    undeliveredAt = undeliveredAt.filter { id, st in p.contains { $0.peerId == id && $0.state == st } }
    set {
      $0.undelivered = $0.undelivered.filter { undeliveredAt[$0.key] != nil }
      let order = MultiplayerPane.focusOrder($0)
      if !order.contains($0.focus) { $0.focus = .title }
    }
  }

  /// Stan sejfu z ostatniego odczytu kontrolera. Pęk kluczy nie jest tu dotykany.
  private func readVault() {
    let v = controller.vaultState
    let g = controller.gateDecision
    let pending = controller.status.disablePending
    if v != input.vault || g != input.gate || pending != input.disablePending {
      set { $0.vault = v; $0.gate = g; $0.disablePending = pending }
    }
  }

  // MARK: klawisze i pole

  /// Fokus w polu „add a Mac”.
  public var textFieldFocused: Bool { input.focus == .field }

  /// Zdarzenie klawiatury z widoku (`MPKeyRoute`); wynik: czy panel je wziął. `pasteboard` czyta schowek przy `⌘V`.
  @discardableResult
  public func key(_ e: MPKeyEvent, pasteboard: () -> String? = { nil }) -> Bool {
    switch MPKeyRoute.of(e, textField: textFieldFocused) {
    case let .press(s): press(s)
    case let .type(t): type(t)
    case .backspace: backspace()
    case .paste: if let t = pasteboard(), !t.isEmpty { type(t) }
    case .swallow: break
    case .ignore: return false
    }
    return true
  }

  /// Klawisz: ↑↓ działają zawsze; reszta tylko, gdy taka pozycja stoi w linii klawiszy wiersza z fokusem.
  /// Druga linia obrony §7.2 (D10): klawisz z `MPStroke.neverConsent` nigdy nie wykonuje akcji zgody, wysyłki ani
  /// włączenia, nawet gdyby pozycja w linii przez pomyłkę stała na takim klawiszu.
  static func keyMay(_ s: MPStroke, _ a: MPAction) -> Bool { !(MPStroke.neverConsent.contains(s) && a.consents) }

  public func press(_ s: MPStroke) {
    // Pozycja tylko do kliknięcia nie ma klawisza (§7.2): `press` jej nie wykonuje, robi to wyłącznie `perform`.
    if s == .click { return }
    switch s {
    case .up: move(-1); return
    case .down: move(1); return
    default: break
    }
    let m = model
    if let k = m.keys.first(where: { $0.stroke == s }), Self.keyMay(s, k.action) { perform(k.action); return }
    if s == .esc, input.refusal != nil { dropRetry(); set { $0.refusal = nil } }
  }

  /// Zapomina wywołanie do powtórzenia (każdy nowy gest i każda zmiana fokusu).
  private func dropRetry() {
    retryCall = nil
    set { $0.retry = false; $0.retryFocus = nil }
  }

  /// Znaki wpisywane w pole `add a Mac` (także wklejenie).
  public func type(_ text: String) {
    guard input.focus == .field else { return }
    let clean = MultiplayerPane.clean(text.filter { !$0.isNewline })
    set { $0.field = String(($0.field + clean).prefix(120)); $0.refusal = nil }
  }

  public func backspace() {
    guard input.focus == .field, !input.field.isEmpty else { return }
    set { $0.field.removeLast(); $0.refusal = nil }
  }

  public func focus(_ f: MPFocus) {
    guard MultiplayerPane.focusOrder(input).contains(f) else { return }
    dropRetry()
    set { $0.focus = f; $0.roleArmed = nil; $0.ownControlArmed = false; $0.refusal = nil }
    armedKeyId = nil
  }

  private func move(_ d: Int) {
    let order = MultiplayerPane.focusOrder(input)
    guard let i = order.firstIndex(of: input.focus) else { focus(.title); return }
    focus(order[max(0, min(order.count - 1, i + d))])
  }

  // MARK: akcje

  public func perform(_ a: MPAction) {
    // Nowy gest zastępuje wywołanie do powtórzenia; `retry` powtarza tylko to, co stoi przy zdaniu na tym wierszu.
    switch a {
    case .retry, .move: break
    default: dropRetry()
    }
    // Okno pęku czeka na odpowiedź: gest piszący w pęku zatrzymałby wątek główny na tym samym wpisie.
    if controller.awaitingKeychain, Self.needsKeychain(a) { return }
    if Self.isGesture(a) { gesture() }
    switch a {
    case .turnOn:
      let wasEmpty = input.vault == .empty
      let e = controller.enableFromPanel()
      set { $0.saveFailed = e == .saveFailed; $0.newKey = wasEmpty && e == nil }
      readVault()
      if e == nil {
        set { $0.focus = .title }
        poll()
      }
    case .turnOff:
      _ = controller.disableFromPanel()
      set { $0.status = nil; $0.peers = []; $0.focus = .title; $0.newKey = false; $0.awaitingOff = true; $0.resetArmed = false }
      readVault()
      poll()
    case .copyCommand:
      copy(input.command)
    case .copyAddress:
      guard let a = MultiplayerPane.carried(input.status?.selfAddress) else { return }
      copy(a)
      flash("address copied · \(a.count) characters")
    case .checkAgain:
      controller.readByGesture()
      readVault()
      poll()
    case .tryAgain:
      controller.tryAgain()
      set { $0.saveFailed = false; $0.refusal = nil }
      readVault()
      poll()
    case .armReset:
      set { $0.resetArmed = true }
    case .confirmReset:
      guard input.resetArmed else { return }
      let e = controller.resetKeyFromPanel()
      set { $0.resetArmed = false; $0.saveFailed = e == .saveFailed; $0.newKey = e == nil; $0.focus = .title }
      readVault()
      poll()
    case .retry:
      guard let call = retryCall, MultiplayerPane.retryShown(input) else { return }
      dropRetry()
      set { $0.refusal = nil }
      call()
    case .cancel:
      set { $0.resetArmed = false; $0.roleArmed = nil; $0.ownControlArmed = false; $0.refusal = nil }
      armedKeyId = nil
    case .invite:
      invite()
    case let .cancelInvite(id):
      if oneClick { lower(peer: id) { c, done in c.remove(peerId: id, done) }; return }
      ask("Cancel the invite to \(name(id))?", "It stops asking that Mac to pair.", "Cancel Invite") { [weak self] in
        self?.lower(peer: id) { c, done in c.remove(peerId: id, done) }
      }
    case let .accept(id):
      // `keyId` = klucz, którego kod pokazano w tym wierszu (usługa odmawia `key-mismatch`, gdy zmienił się w trakcie).
      guard let p = peer(id), p.state == "invited-in", p.sameLogin, let k = p.keyId else { return }
      lower(peer: id) { c, done in c.accept(peerId: id, keyId: k, done) } then: { [weak self] r in self?.noteDelivery(r, peer: id) }
    case let .decline(id):
      lower(peer: id) { c, done in c.decline(peerId: id, done) }
    case let .armRole(id):
      guard let p = peer(id), p.state == "active", let k = p.keyId else { return }
      if oneClick {
        // Jedno kliknięcie na stronie: rola idzie od razu, dokładnie z kluczem tej pary.
        client.grantOwn(peerId: id, keyId: k) { [weak self] r in self?.after(r, peer: id) }
        return
      }
      armedKeyId = k
      set { $0.roleArmed = id; $0.refusal = nil }
    case let .grantRole(id):
      guard input.roleArmed == id, let k = armedKeyId else { return }
      armedKeyId = nil
      client.grantOwn(peerId: id, keyId: k) { [weak self] r in
        self?.set { $0.roleArmed = nil }
        self?.after(r, peer: id)
      }
    case let .dropRole(id):
      localDrops.insert(id)
      lower(peer: id) { c, done in c.dropOwn(peerId: id, done) }
    case let .giveUp(id):
      lower(peer: id) { c, done in c.revokeOwn(peerId: id, done) }
    case .armOwnControl:
      guard input.status?.ownControl == false else { return }
      if oneClick {
        client.setOwnControl(true) { [weak self] r in self?.after(r, peer: nil) }
        return
      }
      set { $0.ownControlArmed = true; $0.refusal = nil }
    case let .ownControl(on):
      // Włączenie tylko po pokazaniu skutku (`armOwnControl`); samo zdarzenie bez uzbrojenia nic nie robi.
      if on {
        guard input.ownControlArmed, input.status?.ownControl == false else { return }
        set { $0.ownControlArmed = false }
        client.setOwnControl(true) { [weak self] r in self?.after(r, peer: nil) }
      } else { lower(peer: nil) { c, done in c.setOwnControl(false, done) } }
    case let .confirmKey(id):
      // Tylko klucz, którego słowa wiersz pokazał; po zmianie kandydata najpierw ponowne porównanie.
      guard let p = peer(id), p.state == "key-changed", let k = p.candidateKeyId, shownCandidate[id] == k else { return }
      if candidateMoved.contains(id) {
        candidateMoved.remove(id)
        candidateQuietUntil[id] = now().addingTimeInterval(Self.candidateQuiet)
        flash(Self.candidateMovedText)
        return
      }
      if let until = candidateQuietUntil[id], now() < until {
        flash(Self.candidateMovedText)
        return
      }
      candidateQuietUntil[id] = nil
      let ts = tailscaleLogin?(p)
      lower(peer: id) { c, done in c.confirmKey(peerId: id, keyId: k, tsLogin: ts, done) }
    case let .confirmPair(id):
      guard let p = peer(id), p.state == "unconfirmed", let k = p.keyId else { return }
      let ts = tailscaleLogin?(p)
      lower(peer: id) { c, done in c.confirmPair(peerId: id, keyId: k, tsLogin: ts, done) }
    case let .remove(id):
      if oneClick { lower(peer: id) { c, done in c.remove(peerId: id, done) }; return }
      ask("Remove \(name(id)) from your Macs?", "Its role here goes too. To pair again, both Macs compare the whole code.",
          "Remove") { [weak self] in
        self?.lower(peer: id) { c, done in c.remove(peerId: id, done) }
      }
    case let .move(d):
      move(d)
    case let .pause(id):
      guard let p = peer(id), p.state == "active" else { return }
      lower(peer: id) { c, done in c.pause(peerId: id, done) }
    case let .resume(id):
      guard let p = peer(id), p.state == "paused" else { return }
      lower(peer: id) { c, done in c.resume(peerId: id, done) }
    case let .acceptRequests(on):
      lower(peer: nil) { c, done in c.setAcceptRequests(on, done) }
    case let .reconnect(id):
      // Jedno kliknięcie, bez kodów i bez okna: para nadpisana w miejscu, potem świeży odczyt osób (`after` → `poll`).
      guard let p = peer(id), p.reconnectable, !fixing.contains(id) else { return }
      fixing.insert(id)
      let n = name(id)
      lower(peer: id) { c, done in c.reconnect(peerId: id, done) } then: { [weak self] r in
        self?.fixing.remove(id)
        if let t = MPPairFixCopy.reconnected(r, name: n) { self?.flash(t) }
      }
    }
  }

  /// Reconnect w drodze (pary): drugi klik nic nie robi.
  private var fixing: Set<String> = []

  /// Gesty, które kończą cichy start: włączenie, zaproszenie i przyjęcie albo potwierdzenie pary.
  static func isGesture(_ a: MPAction) -> Bool {
    switch a {
    case .turnOn, .invite, .accept, .confirmPair, .confirmKey: return true
    default: return false
    }
  }

  /// `delivered:false` w odpowiedzi zaproszenia albo przyjęcia: wiersz mówi, że tamten Mac jeszcze nie wie.
  private func noteDelivery(_ r: MultiplayerCallResult, peer id: String?) {
    guard case let .ok(d) = r, let o = MultiplayerPairOutcome.decode(d), let pid = o.peer?.peerId ?? id else { return }
    if o.delivered == false {
      undeliveredAt[pid] = o.peer?.state ?? peer(pid)?.state
      let hint = o.hint ?? "unreachable"
      set { $0.undelivered[pid] = hint }
    } else {
      undeliveredAt[pid] = nil
      set { $0.undelivered[pid] = nil }
    }
  }

  /// Jedno przygaszone zdanie w miejscu linii klawiszy, gaśnie samo po 4 s.
  private func flash(_ text: String) {
    flashSeq += 1
    let seq = flashSeq
    set { $0.refusal = text; $0.refusalTone = .dim }
    later(4) { [weak self] in
      guard let self, self.flashSeq == seq, self.input.refusal == text else { return }
      self.set { $0.refusal = nil }
    }
  }

  /// Etap 5: „Invite” przy Macu z listy tej samej sieci (klik człowieka na stronie). `tsLogin` = konto z `tailscale
  /// status` (tylko przy fladze tożsamości): usługa dowodzi klucza pod adresem i odpowiedź „Connect” tamtej strony robi
  /// parę aktywną bez kodu. Gdy usługa tożsamości nie potwierdzi (409 `identity-unconfirmed`: starsza wersja, brak
  /// dowodu), to samo kliknięcie idzie raz jako zwykłe zaproszenie (porównanie kodu, jak dotąd).
  public func inviteNearby(_ m: MPNearbyMac, tsLogin: String?) {
    guard MultiplayerPane.isOn(input) else { return }
    gesture()
    let name = m.macName
    let plain: () -> Void = { [weak self] in
      self?.lower(peer: nil) { c, done in c.invite(address: m.address, displayName: name, done) }
    }
    guard let tsLogin else { plain(); return }
    client.invite(address: m.address, displayName: name, tsLogin: tsLogin) { [weak self] r in
      guard let self else { return }
      if case .refused(409, "identity-unconfirmed") = r { plain(); return }
      self.after(r, peer: nil)
    }
  }

  /// Etap 5: przełącznik „Let this Mac send prompts here” przy własnym Macu na stronie — jeden gest, bez uzbrajania.
  /// Włączenie nadaje rolę temu Macowi (z kluczem tej pary) i, gdy prompty z własnych Maków są wyłączone, w tym samym
  /// geście włącza `ownControl`; role zachowane wtedy na innych Makach (na stronie stoją jako wyłączone) zdejmuje, żeby
  /// włączył się dokładnie ten jeden Mac. Wyłączenie zdejmuje rolę tylko temu Macowi.
  public func macPrompts(_ id: String, on: Bool) {
    guard MultiplayerPane.isOn(input), let p = peer(id), p.state == "active", p.sameLogin else { return }
    gesture()
    guard on else {
      if p.role == "own" { perform(.dropRole(id)) }
      return
    }
    if input.status?.ownControl != true {
      for o in input.peers where o.peerId != id && o.role == "own" { perform(.dropRole(o.peerId)) }
      client.setOwnControl(true) { [weak self] r in self?.after(r, peer: nil) }
    }
    if p.role != "own", let k = p.keyId {
      client.grantOwn(peerId: id, keyId: k) { [weak self] r in self?.after(r, peer: id) }
    }
  }

  private func invite() {
    guard let address = MultiplayerPane.normalizeAddress(input.field) else { return }
    lower(peer: nil) { c, done in c.invite(address: address, displayName: MultiplayerPane.suggestedName(address), done) } then: { [weak self] r in
      guard let self, case .ok = r else { return }
      self.noteDelivery(r, peer: nil)
      self.set { $0.field = "" }
    }
  }

  /// Zmiana pary albo wyłącznika: wynik `not-saved` zapamiętuje to samo wywołanie dla `retry` razem z wierszem, na
  /// którym padło (fokus w chwili gestu); sukces (i `then`) dopiero po 200. Nazwa z czasów, gdy przechodziły tędy tylko
  /// obniżenia zaufania; podniesienie idzie tą samą drogą, bo usługa też potwierdza je dopiero po zapisie, ale jego
  /// `retry` znika ze zmianą fokusu, więc zaufanie rośnie tylko na wierszu, na którym widać kody.
  private func lower(peer id: String?, _ call: @escaping (MultiplayerClient, @escaping (MultiplayerCallResult) -> Void) -> Void,
                     then: ((MultiplayerCallResult) -> Void)? = nil) {
    let target = input.focus
    call(client) { [weak self] r in
      guard let self else { return }
      if case .refused(503, "not-saved") = r {
        self.retryCall = { [weak self] in self?.lower(peer: id, call, then: then) }
        self.set { $0.retry = true; $0.retryFocus = target }
      } else {
        self.dropRetry()
      }
      self.after(r, peer: id)
      then?(r)
    }
  }

  private func ask(_ title: String, _ detail: String, _ button: String, _ then: @escaping () -> Void) {
    confirm(title, detail, button) { ok in if ok { then() } }
  }

  private func after(_ r: MultiplayerCallResult, peer id: String?) {
    switch r {
    case .ok:
      set { $0.refusal = nil }
    case let .refused(status, code):
      log("mp.panel refused status=\(status) code=\(code ?? "-")")
      let t = MultiplayerPane.refusalText(status: status, code: code, name: id.map(name) ?? "that Mac")
      set { $0.refusal = t?.0; $0.refusalTone = t?.1 ?? .amber }
    case .failed:
      let t = MultiplayerPane.refusalText(status: nil, code: nil)
      set { $0.refusal = t?.0; $0.refusalTone = t?.1 ?? .amber }
    }
    poll()
  }

  private func peer(_ id: String) -> MultiplayerPeer? { input.peers.first { $0.peerId == id } }
  private func name(_ id: String) -> String { peer(id).map { MultiplayerPane.clean($0.displayName) } ?? "that Mac" }

  private func set(_ f: (inout MultiplayerPaneInput) -> Void) {
    let before = input
    f(&input)
    if input != before { onChange?() }
  }
}
