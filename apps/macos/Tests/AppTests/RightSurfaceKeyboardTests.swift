// Prawdziwe NSEvent i trasa z RightSurfacePanel.wire. Rejestrujemy wybrane akcje bez okna, schowka i usługi.
import AppKit
import Testing
@testable import MOCore
@testable import moduleONE

private final class KeyTarget: RightPeopleKeyTarget {
  enum Action: Equatable {
    case ask, closeInvite, cancelLink, closeThread, closePeople
    case field(MPKeyEvent), question(MPKeyEvent), list(RightKey), live(OwnLiveKey), control(OwnControlKey)
  }

  var peopleOpen = true
  var askOpen = true
  var inviteOpen = false
  var incomingLink = false
  var actions: [Action] = []
  func ask() { actions.append(.ask) }
  func closeInvite() { actions.append(.closeInvite); inviteOpen = false }
  func cancelLink() { actions.append(.cancelLink); incomingLink = false }
  func closeThread() { actions.append(.closeThread); askOpen = false }
  func closePeople() { actions.append(.closePeople); peopleOpen = false }
  func fieldKey(_ key: MPKeyEvent) -> Bool {
    actions.append(.field(key))
    return MPKeyRoute.of(key, textField: true) != .ignore
  }

  lazy var keyboard = RightSurfaceKeyboard(
    list: { [unowned self] in actions.append(.list($0)) },
    live: { [unowned self] in actions.append(.live($0)) },
    control: { [unowned self] in actions.append(.control($0)) },
    question: { [unowned self] in actions.append(.question($0)); return true },
    people: self)
}

@MainActor @Suite struct RightSurfaceKeyboardTests {
  private func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], repeat held: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                     context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: held, keyCode: code)!
  }

  /// P-3 = A (WP-SUPERAGENT-CC §16): Enter w polu People (sam i z ⌘, także numeryczny) wysyła
  /// wiadomość do osoby (`ask`, ta sama droga co klik „Send”); powtórzenie, ⌥↵, ⌃↵ i ⇧⌘↵ nic nie wysyłają.
  @Test func enterWPoluWysylaWiadomosc() {
    for (code, chars) in [(UInt16(36), "\r"), (UInt16(76), "\u{3}")] {
      for flags: NSEvent.ModifierFlags in [[], .command] {
        let target = KeyTarget()
        let keyboard = target.keyboard
        #expect(keyboard.handle(key(code, chars, flags, repeat: true), content: .none))
        #expect(keyboard.handle(key(code, chars, .option), content: .none))
        #expect(keyboard.handle(key(code, chars, .control), content: .none))
        #expect(keyboard.handle(key(code, chars, [.shift, .command]), content: .none))
        #expect(target.actions.isEmpty, "\(code) \(flags): \(target.actions)")
        #expect(keyboard.handle(key(code, chars, flags), content: .none))
        #expect(target.actions == [.ask], "\(code) \(flags): \(target.actions)")
      }
    }
  }

  /// Enter w trakcie składania znaków (IME) przechodzi do metody wprowadzania i niczego nie wysyła.
  @Test func enterPrzyIMENicNieWysyla() {
    let target = KeyTarget()
    var keyboard = target.keyboard
    keyboard.composing = { true }
    for flags: NSEvent.ModifierFlags in [[], .command] {
      #expect(!keyboard.handle(key(36, "\r", flags), content: .none))
      #expect(!keyboard.handle(key(76, "\u{3}", flags), content: .none))
    }
    #expect(target.actions.isEmpty)
    keyboard.composing = { false }
    #expect(keyboard.handle(key(36, "\r"), content: .none))
    #expect(target.actions == [.ask])
  }

  @Test func edytorDostajeKlawiatureIPozostawiaWysylkePanelowi() {
    let target = KeyTarget()
    var k = target.keyboard
    k.editingMessage = { true }
    for event in [key(0, "a", .command), key(8, "c", .command), key(9, "v", .command), key(7, "x", .command),
                  key(123, "\u{F702}", .shift), key(126, "\u{F700}", .shift), key(125, "\u{F701}"),
                  key(51, "\u{7F}"), key(14, "e"), key(36, "\r", .shift)] {
      #expect(!k.handle(event, content: .none))
    }
    k.composing = { true }
    #expect(!k.handle(key(36, "\r"), content: .none))
    #expect(!k.handle(key(53, "\u{1B}"), content: .none))
    k.composing = { false }
    #expect(k.handle(key(36, "\r", repeat: true), content: .none))
    #expect(target.actions.isEmpty)
    #expect(k.handle(key(36, "\r"), content: .none))
    #expect(target.actions == [.ask])
    target.inviteOpen = true
    #expect(k.handle(key(36, "\r"), content: .none))
    #expect(target.actions == [.ask])
  }

  /// Poza polem wiadomości (pole zamknięte, np. karta zgody albo lista osób) Enter i spacja nie wysyłają i niczego
  /// nie zatwierdzają: przechodzą dalej, a przyciski zgody nie biorą fokusu klawiatury.
  @Test func enterISpacjaPozaPolemNicNieWysylaja() {
    let target = KeyTarget()
    target.askOpen = false
    let keyboard = target.keyboard
    for (code, chars) in [(UInt16(36), "\r"), (UInt16(76), "\u{3}"), (UInt16(49), " ")] {
      for flags: NSEvent.ModifierFlags in [[], .command] {
        #expect(!keyboard.handle(key(code, chars, flags), content: .none))
      }
    }
    #expect(target.actions.isEmpty)
  }

  @Test func zaproszenieILinkZaslaniajaPole() {
    for link in [false, true] {
      let target = KeyTarget()
      let keyboard = target.keyboard
      target.inviteOpen = !link
      target.incomingLink = link
      // Pod nakładką nadal istnieje otwarty wątek. Żadne zdarzenie nie może trafić do pola ani listy.
      for e in [key(36, "\r"), key(36, "\r", .command), key(76, "\u{3}", .numericPad),
                key(36, "\r", .shift), key(53, "\u{1B}", repeat: true)] {
        #expect(keyboard.handle(e, content: .none))
      }
      #expect(!keyboard.handle(key(9, "v", .command), content: .none))
      #expect(!keyboard.handle(key(0, "a"), content: .none))
      #expect(target.actions.isEmpty)
      #expect(keyboard.handle(key(53, "\u{1B}"), content: .none))
      #expect(target.actions == [link ? .cancelLink : .closeInvite])
      #expect(keyboard.handle(key(36, "\r", repeat: true), content: .none))
      #expect(target.actions == [link ? .cancelLink : .closeInvite], "powtórzenie nic nie wysyła")
      #expect(keyboard.handle(key(36, "\r"), content: .none))
      // Po zamknięciu nakładki Enter w polu wysyła wiadomość (P-3 A).
      #expect(target.actions == [link ? .cancelLink : .closeInvite, .ask])
    }
  }

  @Test func skrotyPolaIEscape() {
    let target = KeyTarget()
    let keyboard = target.keyboard
    #expect(keyboard.handle(key(36, "\r", .shift), content: .none))
    #expect(keyboard.handle(key(9, "v", .command), content: .none))
    #expect(keyboard.handle(key(0, "a", repeat: true), content: .none))
    #expect(!keyboard.handle(key(13, "w", .command), content: .none))
    #expect(keyboard.handle(key(53, "\u{1B}"), content: .none))
    #expect(!keyboard.handle(key(36, "\r"), content: .none))
    #expect(keyboard.handle(key(53, "\u{1B}"), content: .none))
    #expect(target.actions == [.field(MPKeyEvent(.enter, "\r", shift: true)),
                               .field(MPKeyEvent(.character, "v", command: true)),
                               .field(.text("a", isRepeat: true)),
                               .field(MPKeyEvent(.character, "w", command: true)), .closeThread, .closePeople])
  }

  @Test func kartaListaPodgladISterowanieDostajaWlasneKlawisze() {
    let target = KeyTarget()
    target.peopleOpen = false
    let keyboard = target.keyboard
    let enter = key(36, "\r")
    let held = key(36, "\r", repeat: true)
    let command = key(36, "\r", .command)
    let heldCommand = key(36, "\r", .command, repeat: true)
    #expect(keyboard.handle(heldCommand, content: .question))
    #expect(keyboard.handle(enter, content: .list))
    #expect(keyboard.handle(held, content: .list))
    #expect(!keyboard.handle(command, content: .list))
    #expect(keyboard.handle(key(125, "\u{F701}", [.function, .numericPad], repeat: true), content: .list))
    #expect(keyboard.handle(enter, content: .live))
    #expect(keyboard.handle(held, content: .live))
    #expect(keyboard.handle(key(8, "c", .command), content: .live))
    #expect(keyboard.handle(enter, content: .control))
    #expect(keyboard.handle(command, content: .control))
    #expect(keyboard.handle(heldCommand, content: .control))
    #expect(keyboard.handle(key(47, ".", .command), content: .control))
    #expect(target.actions == [.question(MPKeyEvent(.enter, "\r", command: true, isRepeat: true)),
                               .list(.pick), .list(.down), .live(.enter), .live(.copy), .control(.on), .control(.stop)])
  }
}

/// §19 (2.10.4): „Ask my agent” i „Open” na karcie wiadomości idą do trasy sesji dnia (magazyn okna), nigdy do panelu
/// Multiplayera; reszta przycisków dalej przez `messageRun`. Bez panelu (karta zniknęła) klik zamyka tylko przez panel.
@Suite struct RightSurfaceMessageAskAgentTests {
  @Test func askMyAgentIOpenIdaDoSesjiNieDoPanelu() {
    var asked = 0, opened = 0, panelReads = 0, closed = 0
    let a = RightSurfaceMessageActions.over({ panelReads += 1; return nil }, close: { closed += 1 },
                                            askAgent: { asked += 1 }, openAgent: { opened += 1 })
    a.run(.askAgent)
    a.run(.openAgent)
    #expect(asked == 1 && opened == 1 && panelReads == 0 && closed == 0)
    a.run(.later)
    #expect(panelReads == 1 && asked == 1)
    // Domyślnie (uprząż bez trasy sesji) oba nic nie robią.
    let plain = RightSurfaceMessageActions.over({ nil }, close: {})
    plain.run(.askAgent)
    plain.run(.openAgent)
  }
}
