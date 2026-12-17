// Klawiatura prawego okna. Stan People jest odczytywany przy każdym zdarzeniu, także po otwarciu nakładki.
import AppKit
import MOCore

/// Tylko te akcje People, do których prowadzi klawiatura. Bez bezpośredniego dostępu do panelu Ustawień.
protocol RightPeopleKeyTarget: AnyObject {
  var peopleOpen: Bool { get }
  var askOpen: Bool { get }
  var inviteOpen: Bool { get }
  var incomingLink: Bool { get }
  /// Enter w polu wiadomości: ta sama wysyłka co klik „Send”, ale bez drugiej zgody przy zakrytym fragmencie.
  func ask()
  func fieldKey(_ key: MPKeyEvent) -> Bool
  func closeInvite()
  func cancelLink()
  func closeThread()
  func closePeople()
}

extension RightSurfaceStore: RightPeopleKeyTarget {
  func ask() { askFlow?.ask(byKey: true) }
  func fieldKey(_ key: MPKeyEvent) -> Bool {
    guard let flow = askFlow else { return false }
    return flow.key(key, pasteboard: { NSPasteboard.general.string(forType: .string) })
  }
}

/// Wspólna droga dla zdarzeń okna i testów bez NSPanel. true = obsłużone, także powtórzenie połknięte przez trasę.
struct RightSurfaceKeyboard {
  var list: (RightKey) -> Void
  var live: (OwnLiveKey) -> Void
  var control: ((OwnControlKey) -> Void)?
  var question: ((MPKeyEvent) -> Bool)?
  weak var people: RightPeopleKeyTarget?
  /// Składanie znaków metodą wprowadzania w toku (IME, `hasMarkedText`): Enter należy wtedy do niej.
  var composing: () -> Bool = { false }
  var editingMessage: () -> Bool = { false }

  func handle(_ e: NSEvent, content: RightContent, draft: ((NSEvent) -> Bool)? = nil) -> Bool {
    guard e.type == .keyDown else { return false }
    if content == .draft, let draft { return draft(e) }
    let f = e.modifierFlags
    let flags = RightKeyFlags(rawValue: f.rawValue)
    let repeating = e.isARepeat
    func fieldEvent() -> MPKeyEvent? {
      MPKeyEvent.window(ignoring: e.charactersIgnoringModifiers, characters: e.characters,
                        command: f.contains(.command), shift: f.contains(.shift), isRepeat: repeating)
    }

    if let people, people.peopleOpen {
      // W edytorze AppKit obsługuje zaznaczanie, schowek, IME i ⇧↵.
      // Panel zachowuje reguły wysyłki, Esc, Tab i pierwszeństwo nakładek.
      if people.askOpen, editingMessage(), !people.inviteOpen, !people.incomingLink {
        if composing() { return false }
        if ![36, 76, 48, 53].contains(e.keyCode) { return false }
      }
      switch RightPeopleKeys.route(keyCode: e.keyCode, field: people.askOpen, command: f.contains(.command),
                                   shift: f.contains(.shift), option: f.contains(.option), control: f.contains(.control),
                                   inviteOpen: people.inviteOpen || people.incomingLink, isRepeat: repeating,
                                   composing: composing()) {
      case .ask: people.ask(); return true
      case .closeInvite:
        if people.inviteOpen { people.closeInvite() } else { people.cancelLink() }
        return true
      case .cancel: people.closeThread(); return true
      case .close: people.closePeople(); return true
      case .swallow: return true
      case .pass: return false
      case .field:
        if editingMessage() { return false }
        guard let key = fieldEvent() else { return false }
        return people.fieldKey(key)
      }
    }
    if content == .question, let question {
      guard let key = fieldEvent() else { return false }
      return question(key)
    }
    if content == .control, let control {
      switch OwnControl.route(keyCode: e.keyCode, flags: flags, isRepeat: repeating) {
      case .pass: return false
      case .swallow: return true
      case let .key(k): control(k); return true
      }
    }
    if content == .live {
      switch OwnLive.route(keyCode: e.keyCode, flags: flags, isRepeat: repeating) {
      case .pass: return false
      case .swallow: return true
      case let .key(k): live(k); return true
      }
    }
    switch RightSurfaceRoute.route(keyCode: e.keyCode, flags: flags, isRepeat: repeating) {
    case .pass: return false
    case .swallow: return true
    case let .key(k): list(k); return true
    }
  }
}
