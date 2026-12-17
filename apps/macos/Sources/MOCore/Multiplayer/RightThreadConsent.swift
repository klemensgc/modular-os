// Wpisy próśb przychodzących w rozmowie pod wcięciem (WP-SUPERAGENT-CC §1.3, §6): karta zgody „Let my agent answer ·
// Always for Nora · Decline” (także dla starego pytania do osoby `ask-person`), szkic odpowiadającego „Answer for Nora ·
// from: api · 13.12” z „Send · Edit · Don’t send”, karta „Your agent doesn’t know.” z polem „Answer yourself…” i „Stop”
// przy pracy agenta. Lekki sterownik bez drugiego `MultiplayerPanel` i bez klawiatury: czyta `GET inbox/{id}`, raz
// wysyła `seen`, gesty idą tymi samymi trasami co karta (`inbox/{id}/allow` z `executor: superagent`, `decline`, `send`,
// `stop`; własna odpowiedź przy „nie wiem” idzie pełną kartą, trasą `inbox/{id}/answer`). Rysunek: aplikacja.
//
// Zasady, których pilnuje (testy w `Etap3RozmowaTests`, `ConsentKeysTests`):
//   · nic nie wychodzi bez kliknięcia; przyciski karty nie mają skrótów klawiszy (Enter, spacja, ⌘↵, ⌘G nic nie robią);
//     „Let my agent answer” ożywa dopiero `allowDelayMs` po narysowaniu karty z tym skrótem (`contentHash`
//     z `card.superagent`), więc klik, który zaczął się przed zmianą treści, niczego nie zatwierdza;
//   · przy `why` (brak Claude Code, brak projektów, beta) zgody nie ma: jedno zdanie, co nie działa;
//   · „Always for Nora” nie stoi, gdy zgoda na osobę jest już włączona;
//   · „nie wiem” (`needs-owner`) nigdy nie ma „Send” szkicu bez tekstu człowieka;
//   · jeden gest naraz; po wyniku wątek czyta się od razu (`reread`).
import Foundation

/// Wpis prośby do rysunku.
public struct RightThreadConsentView: Equatable, Sendable {
  public enum Approval: String, Sendable {
    case sending = "Sending approval…"
    case confirmed = "Approved. Waiting for your agent…"
  }
  public var approval: Approval?
  public var entry: RightThreadEntry
  /// Przy szkicu karta jest gotowa dopiero z tekstem do przejrzenia.
  public var loaded: Bool
  public var canRetryDraft = false
  /// Identyfikator odczytu, z którego pochodzi widoczny tekst. Bez niego nie ma „Send” ani „Edit”.
  public var draftID: UUID? = nil
  /// „Your agent only reads · you review before it sends”.
  public var scopeLine: String?
  /// Pełne linie zakresu pod „What it can do”.
  public var scope: [String]
  public var scopeOpen: Bool
  /// „Let my agent answer” stoi (agent może) i ożył (`canAllow`), albo stoi jeszcze martwy.
  public var allow: Bool
  public var canAllow: Bool
  /// Zgoda na tę osobę jest już włączona (wtedy „Always for Nora” nie stoi).
  public var alwaysOn: Bool
  /// Zdanie, gdy agent tutaj nie może („Your agent is unavailable…”).
  public var bar: String?
  /// Tekst wpisu: szkic odpowiadającego albo jego zdanie „nie wiem”.
  public var text: String?
  public var busy: Bool
  /// Zdanie po odmowie usługi.
  public var said: String?
  /// Nagłówek wpisu: „Nora’s agent asks: …” przy zgodzie, „Answer for Nora · from: api · 13.12” przy szkicu,
  /// „Your agent doesn’t know.” przy „nie wiem”; nil = bez nagłówka.
  public var title: String? = nil
  /// Metka źródła szkicu i jej barwa (bursztyn: źródło nienazwane), gdy usługa nie podała metki w nagłówku.
  public var source: String? = nil
  public var sourceTone: MPTone = .dim
  /// Odpowiadający nie wie: pole „Answer yourself…” (klik otwiera pełną kartę z polem) i „Don’t send”, bez „Send”.
  public var needsOwner = false
  /// Imię pytającego do napisu „Always for Nora”.
  public var asker: String = ""

  public static let allowWord = "Let my agent answer"
  public static let declineWord = "Decline"
  public static let dontSendWord = RightThread.dontSend
  public static let moreWord = "More…"
  public static let replyMyself = "Reply myself"
  /// Prośba o aktualizację od nich: zwykła odpowiedź w karcie wiadomości.
  public static let replyWord = "Reply"
  public static let whatItCanDo = "What it can do"
  public static let sendWord = "Send"
  public static let stopWord = "Stop"
  public static let held = "Your agent · held for review"
  /// „Always for Nora” (zgoda raz na osobę, D6); bez imienia „Always for this person”.
  public static func alwaysWord(_ name: String) -> String {
    name.isEmpty ? "Always for this person" : MultiplayerPane.fit("Always for \(name)", "Always for this person", max: 28)
  }
  /// „Nora’s agent asks: <pytanie>” (pytanie jako dane, ucięte do jednej myśli).
  public static func asks(_ name: String, _ question: String) -> String {
    let who = name.isEmpty ? "Their agent asks" : MultiplayerPane.fit("\(name)’s agent asks", "Their agent asks", max: 30)
    let q = MultiplayerPane.clean(question).trimmingCharacters(in: .whitespaces)
    let head = q.count > 140 ? String(q.prefix(139)) + "…" : q
    return head.isEmpty ? who : "\(who): \(head)"
  }
  /// Linia przed zgodą.
  public static let onlyReads = "Your agent only reads · you review before it sends"
  public static func reviewLine(holdAnswers: Bool?) -> String {
    switch holdAnswers {
    case true?: return onlyReads
    case false?: return "Your agent only reads · it sends without asking you"
    case nil: return whatItCanDo
    }
  }
}

public final class RightThreadConsent {
  /// „Allow” ożywa sekundę po narysowaniu karty z tym skrótem.
  public static let allowDelayMs: Double = 1_000

  struct Card: Equatable {
    var entry: RightThreadEntry
    var card: MultiplayerInboxCard?
    var readID: UUID?
    var retryDraftAt: Double?
    var hash: String?
    var shownAt: Double = 0
    var seen = false
    var scopeOpen = false
    var busy = false
    var approval: RightThreadConsentView.Approval?
    var said: String?
    /// Zgoda bez potwierdzenia (`.failed`: np. limit czasu): przyciski czekają na odczyt karty, który rozstrzyga,
    /// czy usługa ją przyjęła.
    var checking = false
  }

  private let client: MultiplayerClient
  private let clock: () -> Double
  private(set) var cards: [String: Card] = [:]
  /// Wołane po każdej zmianie wpisów.
  public var changed: () -> Void = {}
  /// Wątek czyta się od razu (po geście).
  public var reread: () -> Void = {}
  public var approved: (String) -> Void = { _ in }

  public init(client: MultiplayerClient, clock: @escaping () -> Double) {
    self.client = client
    self.clock = clock
  }

  /// Wpisy, które stoją teraz w wątku: nowe (albo ze zmienionym gestem) czytają swoją kartę, reszta przepada.
  public func sync(_ entries: [RightThreadEntry]) {
    let ids = Set(entries.map(\.taskId))
    var dirty = false
    for id in cards.keys where !ids.contains(id) { cards[id] = nil; dirty = true }
    for e in entries {
      if let c = cards[e.taskId], c.entry.need == e.need, c.entry.draftPeerId == e.draftPeerId {
        if c.entry.bar != e.bar {
          // Nie zastępuj trwającej decyzji. Po jej wyniku ponowny odczyt rozpozna zmianę.
          guard !c.busy else { continue }
          cards[e.taskId] = Card(entry: e, seen: c.seen)
          dirty = true
          read(e.taskId)
          continue
        }
        if c.entry != e { cards[e.taskId]?.entry = e; dirty = true }
        // sync przychodzi także po zmianach w UI. Przy błędzie ponawiamy tylko GET, najwyżej raz na 10 s.
        if let retryAt = c.retryDraftAt, !c.busy, clock() >= retryAt {
          read(e.taskId)
          dirty = true
        }
        continue
      }
      cards[e.taskId] = Card(entry: e)
      dirty = true
      read(e.taskId)
    }
    if dirty { changed() }
  }

  /// Wszystko zapomniane (wątek zamknięty, Multiplayer wyłączony).
  public func clear() {
    guard !cards.isEmpty else { return }
    cards = [:]
    changed()
  }

  /// „Try again” od razu ponawia sam odczyt. W trakcie odczytu kolejny klik nic nie robi.
  public func retryDraft(_ id: String) {
    guard let c = cards[id], c.entry.need == .send, !c.busy, c.retryDraftAt != nil else { return }
    read(id)
    changed()
  }

  private func read(_ id: String) {
    guard let entry = cards[id]?.entry else { return }
    let need = entry.need
    let readID = UUID()
    cards[id]?.readID = readID
    if need == .send {
      // Po zmianie stanu poprzedniego szkicu nie wolno już wysłać.
      cards[id]?.card = nil
      cards[id]?.retryDraftAt = nil
      cards[id]?.said = nil
    }
    client.inboxCard(id: id) { [weak self] r in
      // Po zamknięciu i ponownym otwarciu rozmowy może wrócić starszy odczyt tego samego zadania.
      guard let self, self.cards[id]?.readID == readID else { return }
      if self.cards[id]?.checking == true { self.settleCheck(id, r) }
      guard case let .success(card) = r, card.id == id,
            entry.draftPeerId == nil || entry.draftPeerId == card.peerId,
            need != .send || card.heldDraft(for: id) != nil || card.needsOwner else {
        if need == .send {
          self.cards[id]?.retryDraftAt = self.clock() + 10_000
          self.changed()
        }
        return
      }
      let hash = card.superagent?.contentHash
      if self.cards[id]?.hash != hash || self.cards[id]?.card == nil {
        self.cards[id]?.shownAt = self.clock()
        self.cards[id]?.scopeOpen = card.superagent?.holdAnswers != true
      }
      self.cards[id]?.card = card
      self.cards[id]?.hash = hash
      // Nadawca widzi „Seen” raz, gdy karta naprawdę stanęła w rozmowie.
      if card.state == "received", self.cards[id]?.seen == false {
        self.cards[id]?.seen = true
        self.client.seen(id: id) { _ in }
      }
      self.changed()
    }
  }

  /// Odczyt karty po zgodzie bez potwierdzenia: karta nadal czeka na decyzję (`received`) albo odczyt się nie udał =
  /// zgoda nie przeszła, przyciski wracają; inny stan = usługa ją przyjęła, karta czeka na odpowiadającego, a ponowny
  /// odczyt wątku zdejmie wpis.
  private func settleCheck(_ id: String, _ r: Result<MultiplayerInboxCard, MultiplayerCallError>) {
    cards[id]?.checking = false
    if case let .success(card) = r, card.id == id, card.state != "received" {
      cards[id]?.approval = .confirmed
      cards[id]?.said = nil
      return
    }
    cards[id]?.busy = false
    cards[id]?.said = Self.notConfirmed
    changed()
  }

  static let checkingStatus = "Approval not confirmed. Checking status…"
  static let notConfirmed = "Approval not confirmed. Try again."

  /// Wpis do rysunku.
  public func view(_ e: RightThreadEntry) -> RightThreadConsentView {
    let c = cards[e.taskId].flatMap { $0.entry.need == e.need && $0.entry.draftPeerId == e.draftPeerId ? $0 : nil }
    let sa = c?.card?.superagent
    let scopeLine = sa?.available == true ? RightThreadConsentView.reviewLine(holdAnswers: sa?.holdAnswers) : nil
    let bar = RightThread.barLine(sa?.why ?? e.bar)
    let canTake = sa?.available == true && sa?.contentHash != nil && bar == nil
    let alive = c.map { clock() - $0.shownAt >= Self.allowDelayMs } ?? false
    let name = c?.card.map { RightPeople.name($0.from.displayName) } ?? ""
    var text: String?
    var title: String?
    var source: (text: String, tone: MPTone)?
    var needsOwner = false
    switch e.need {
    case .send:
      if let card = c?.card, card.needsOwner {
        needsOwner = true
        title = RightThread.doesntKnow
        text = (sa?.answer?.text).map { MultiplayerQuestionPane.cleanMultiline($0) }.flatMap {
          $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        }
      } else {
        text = c?.card?.heldDraft(for: e.taskId)
        if let card = c?.card {
          let label = sa?.answer?.source?.label
          title = RightThread.answerFor(name, label: label)
          // Bez metki od odpowiadającego: metka źródła ze starszego kształtu karty (WP-MP6).
          if label == nil { source = RightThread.sourceLine(card.source, now: clock()) }
        }
      }
    case .decide:
      if let card = c?.card { title = RightThreadConsentView.asks(name, card.quote) }
    case .reply:
      break
    }
    var v = RightThreadConsentView(entry: e, loaded: c?.card != nil, scopeLine: scopeLine, scope: (sa?.scope ?? []).map { MultiplayerPane.clean($0) },
                                   scopeOpen: c?.scopeOpen ?? false, allow: e.need == .decide && canTake,
                                   canAllow: e.need == .decide && canTake && alive && c?.busy == false,
                                   alwaysOn: sa?.alwaysAllow == true, bar: e.need == .decide ? bar : nil, text: text,
                                   busy: c?.busy ?? false, said: c?.said)
    v.canRetryDraft = c?.retryDraftAt != nil
    v.approval = c?.approval
    if e.need == .send, text != nil, !needsOwner { v.draftID = c?.readID }
    v.title = title
    v.source = source?.text
    v.sourceTone = source?.tone ?? .dim
    v.needsOwner = needsOwner
    v.asker = name
    return v
  }

  /// „What it can do”: pełne linie zakresu (drugi klik chowa).
  public func toggleScope(_ id: String) {
    guard cards[id] != nil else { return }
    cards[id]?.scopeOpen.toggle()
    changed()
  }

  /// „Let my agent answer” albo „Always for Nora”: zgoda na odpowiadającego (`executor: superagent`, jedyny wykonawca
  /// próśb osób) ze skrótem karty, którą człowiek widział. Wyłącznie klik.
  public func allow(_ id: String, always: Bool) {
    guard let c = cards[id], !c.busy, c.entry.need == .decide, let card = c.card, let sa = card.superagent, sa.available,
          RightThread.barLine(sa.why ?? c.entry.bar) == nil,
          let hash = sa.contentHash, hash == c.hash, clock() - c.shownAt >= Self.allowDelayMs else { return }
    cards[id]?.approval = .sending
    gesture(id) { done in
      self.client.allowSuperagent(id: id, contentHash: hash, always: always) { [weak self] result in
        // Nieznany skutek (`.failed`) też mógł przejść: People pilnuje tej prośby tak samo (kropka przy błędzie agenta).
        switch result {
        case .ok, .failed: self?.approved(id)
        case .refused: break
        }
        done(result)
      }
    }
  }

  /// „Decline” (karta zgody) i „Don’t send” (szkic, „nie wiem”) bez kroku powodu. Przed zgodą i przy szkicu trasą
  /// `decline`; w trakcie pracy (`allowed`, `working`) prośbę kończy `stop` — usługa odmawia `decline` po zgodzie.
  public func decline(_ id: String) {
    guard let c = cards[id], !c.busy else { return }
    if Self.endsByStop(c) {
      gesture(id) { done in self.client.stopAgent(id: id, done) }
    } else {
      gesture(id) { done in self.client.declineQuestion(id: id, reason: "", done) }
    }
  }

  /// W trakcie pracy odpowiadającego (`queued`/`working`) prośbę kończy wyłącznie `stop`; szkic (`review`,
  /// `needs-owner`) kończy `decline`.
  static func endsByStop(_ c: Card) -> Bool {
    guard let card = c.card else { return false }
    if let stage = card.superagent?.stage, stage == "review" || stage == "needs-owner" { return false }
    return card.state == "allowed" || card.state == "working"
  }

  /// „Send” przy szkicu odpowiedzi (`text` = wersja po „Edit”; nil = szkic agenta).
  public func sendHeld(_ id: String, text: String? = nil, reviewed: UUID? = nil) {
    guard let c = cards[id], !c.busy, c.entry.need == .send, c.card?.heldDraft(for: id) != nil, c.card?.needsOwner != true,
          reviewed == nil || reviewed == c.readID else { return }
    if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
    gesture(id) { done in self.client.sendHeld(id: id, text: text, done) }
  }

  /// „Stop” przy pracy agenta tutaj (obniżenie zaufania: bez potwierdzenia).
  public func stop(_ id: String) {
    client.stopAgent(id: id) { [weak self] _ in self?.reread() }
  }

  private func gesture(_ id: String, _ call: (@escaping (MultiplayerCallResult) -> Void) -> Void) {
    guard let readID = cards[id]?.readID else { return }
    cards[id]?.busy = true
    cards[id]?.said = nil
    changed()
    call { [weak self] r in
      guard let self, self.cards[id]?.readID == readID else { return }
      // Po potwierdzeniu następny odczyt zastąpi kartę wynikiem albo szkicem do przejrzenia.
      // W międzyczasie poprzednie przyciski nie mogą po raz drugi zdecydować o tej samej prośbie.
      let approving = self.cards[id]?.approval == .sending
      self.cards[id]?.approval = nil
      self.cards[id]?.busy = false
      switch r {
      case .ok:
        if approving {
          self.cards[id]?.approval = .confirmed
          self.cards[id]?.busy = true
        }
      case let .refused(_, code):
        if code == "content-changed" || code == "state-changed" || code == "expired" { self.read(id) }
        switch code {
        case "strong-secret"?: self.cards[id]?.said = MPSuperagentText.strongSecret
        case "needs-text"?: self.cards[id]?.said = RightThread.answerYourself
        case "executor-retired"?: self.cards[id]?.said = "Update modularOS to answer this. Nothing ran."
        default:
          self.cards[id]?.said = RightThread.barLine(code) ?? "That didn’t go through. Try again."
        }
      case .failed:
        if approving {
          // Skutek nieznany: przyciski nie wracają, dopóki odczyt karty nie powie, czy zgoda przeszła (`settleCheck`).
          self.cards[id]?.said = Self.checkingStatus
          self.cards[id]?.busy = true
          self.cards[id]?.checking = true
          self.read(id)
        } else {
          self.cards[id]?.said = "That didn’t go through. Try again."
        }
      }
      self.changed()
      self.reread()
    }
  }
}
