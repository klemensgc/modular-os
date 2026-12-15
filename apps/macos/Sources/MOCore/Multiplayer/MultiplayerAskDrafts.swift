// Jedno okno People, dowolnie wiele rozmów. Szkic i trwająca wysyłka wykluczają się.
// Podgląd i „ask again” należą do konkretnej wersji pola. Ich wyniki nie wędrują między ekranami.
import Foundation

struct MultiplayerAskDrafts {
  private struct Key: Hashable {
    let peer: String
    let kind: MPAskKind

    init(_ a: MPAskState) { peer = a.peerId; kind = a.kind }
  }

  private enum Entry {
    case draft(String, warning: String?)
    case sending(UUID, text: String)
  }

  private var entries: [Key: Entry] = [:]
  private(set) var revision = UUID()

  mutating func open(_ id: String, kind: MPAskKind) -> MPAskState {
    revision = UUID()
    var a = MPAskState(peerId: id, kind: kind)
    if case let .draft(text, warning) = entries[Key(a)] {
      a.text = text
      a.sentence = warning
    }
    return a
  }

  /// Gdy wróciliśmy do pustego pola jeszcze przed końcem zapisu, ponowne wyjście nie gubi wyniku.
  mutating func keep(_ a: MPAskState) {
    let key = Key(a)
    guard entries[key] == nil, !a.sending, !a.text.isEmpty else { return }
    entries[key] = .draft(a.text, warning: nil)
  }

  /// Także skasowanie tekstu lub „ask again” unieważnia stary wynik wysyłki.
  mutating func edited(_ a: MPAskState) {
    revision = UUID()
    entries[Key(a)] = nil
  }

  mutating func beginRead() -> UUID {
    revision = UUID()
    return revision
  }

  mutating func beginSend(_ a: MPAskState) -> UUID {
    revision = UUID()
    entries[Key(a)] = .sending(revision, text: a.text)
    return revision
  }

  enum Completion {
    case ignore
    case restore(String, warning: String)
    case current
  }

  static let noReply = "the service didn’t answer · check the list"

  /// Po zamknięciu pola można odzyskać wyłącznie tekst i ostrzeżenie. Token i retry nie przechodzą do nowego pola.
  mutating func finishSend(_ request: UUID, from sent: MPAskState, result: MultiplayerCallResult,
                           visible: MPAskState?) -> Completion {
    let key = Key(sent)
    guard case let .sending(id, text) = entries[key], id == request else { return .ignore }
    entries[key] = nil
    let same = visible.map { Key($0) == key } == true
    if same, revision == request {
      if case .failed = result { entries[key] = .draft(text, warning: Self.noReply) }
      return .current
    }
    let warning: String
    switch result {
    case .ok: return .ignore
    case .failed: warning = "No confirmation. Check the conversation before trying again."
    case .refused: warning = "Couldn’t send. Check the message and try again."
    }
    entries[key] = .draft(text, warning: warning)
    return same ? .restore(text, warning: warning) : .ignore
  }
}

extension MPAskState {
  /// Panel publikuje cały wynik jednym powiadomieniem. Obserwator potrafi synchronicznie wysłać pytanie.
  mutating func finishPreview(_ result: MultiplayerCallResult, back: MPOwnSession?, now: Double, name: String) {
    previewing = false
    switch result {
    case let .ok(data):
      guard let p = MultiplayerQuestionPreview.decode(data) else {
        sentence = "the service answered oddly · nothing was sent"
        sentenceTone = .amber
        return
      }
      preview = p
      previewAt = now
      previewReturn = back
    case let .refused(status, code):
      let s = MultiplayerPersonPane.refusalText(status: status, code: code, name: name)
      sentence = s?.0
      sentenceTone = s?.1 ?? .amber
    case .failed:
      sentence = "the service didn’t answer · try again"
      sentenceTone = .amber
    }
  }

  mutating func sendRefused(status: Int, code: String?, body: Data?, token: String, now: Double, name: String) {
    sending = false
    sentenceTone = .amber
    switch (status, code) {
    case (409, "reconfirm-required"):
      guard let rc = MultiplayerReconfirm.decode(body) else {
        preview = nil
        sentence = "the service answered oddly · nothing was sent"
        return
      }
      preview = MultiplayerQuestionPreview(exact: rc.masked.text, hits: max(1, rc.masked.hits), blocked: false,
                                           token: token, confirm: rc.confirm)
      previewAt = now
    case (409, "preview-expired"), (409, "blocked-or-unknown-preview"):
      preview = nil
      sentence = "the preview expired"
      again = true
    case (503, "not-saved"):
      sentence = MultiplayerPersonPane.notSaved
      sentenceTone = .red
      retry = true
    default:
      let s = MultiplayerPersonPane.refusalText(status: status, code: code, name: name)
      sentence = s?.0
      sentenceTone = s?.1 ?? .amber
      if code != "in-progress" { preview = nil }
    }
  }
}
