// Prawdziwe NSEvent i trasa z RightSurfacePanel.wire. Rejestrujemy wybrane akcje bez okna, schowka i usługi.
import AppKit
import Testing
@testable import MOCore
@testable import moduleONE

private final class KeyTarget {
  enum Action: Equatable { case list(RightKey), live(OwnLiveKey), control(OwnControlKey) }

  var actions: [Action] = []
  lazy var keyboard = RightSurfaceKeyboard(
    list: { [unowned self] in actions.append(.list($0)) },
    live: { [unowned self] in actions.append(.live($0)) },
    control: { [unowned self] in actions.append(.control($0)) })
}

@MainActor @Suite struct RightSurfaceKeyboardTests {
  private func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = [], repeat held: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                     context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: held, keyCode: code)!
  }

  @Test func listaPodgladISterowanieDostajaWlasneKlawisze() {
    let target = KeyTarget()
    let keyboard = target.keyboard
    let enter = key(36, "\r")
    let held = key(36, "\r", repeat: true)
    let command = key(36, "\r", .command)
    let heldCommand = key(36, "\r", .command, repeat: true)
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
    #expect(target.actions == [.list(.pick), .list(.down), .live(.enter), .live(.copy), .control(.on), .control(.stop)])
  }
}
