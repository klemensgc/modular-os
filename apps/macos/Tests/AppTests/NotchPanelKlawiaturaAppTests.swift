// Klawiatura panelu wcięcia w trakcie pisania w polu karty (decyzja 1, 2.13.0, WP-NOTCH-DOPASOWANIE §3.4) na
// prawdziwym `NotchPanel`, bez pokazywania okna i bez `makeKey`: syntetyczne `NSEvent` idą prosto do `sendEvent`.
// Return (sam, numeryczny, z ⌘ i z ⇧) nie dociera do pola, gdy panel go połyka; zwykłe litery docierają; bez
// połykania Return dociera (pole „+”); kończenie kompozycji IME przechodzi do pola; bez `acceptsKeys` klawisz idzie
// trasą karty (`onKey`), nie do pola. Utrata statusu okna kluczowego zgłasza `onResignKey`, a wciśnięcie myszy przy
// pisaniu — `onFieldPointer`. Fokus prawdziwej aplikacji (pierwsza litera, Esc, klik w inne okno) zostaje ręcznym
// punktem w TESTING.md.
import AppKit
import Testing
@testable import moduleONE

/// Pole, które zapisuje, jakie klawisze do niego dotarły.
private final class Odbiorca: NSView {
  var klawisze: [UInt16] = []
  override var acceptsFirstResponder: Bool { true }
  override func keyDown(with event: NSEvent) { klawisze.append(event.keyCode) }
}

/// Edytor pola z niezatwierdzoną kompozycją (IME).
private final class EdytorIME: NSTextView {
  var klawisze: [UInt16] = []
  override func keyDown(with event: NSEvent) { klawisze.append(event.keyCode) }
}

@MainActor @Suite("Panel wcięcia · klawiatura pola karty")
struct NotchPanelKlawiaturaAppTests {
  private func klawisz(_ p: NSPanel, _ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = [], held: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                     windowNumber: p.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                     isARepeat: held, keyCode: code)!
  }

  private let returny: [(UInt16, String, NSEvent.ModifierFlags)] = [
    (36, "\r", []), (76, "\u{3}", []), (36, "\r", .command), (76, "\u{3}", .command), (36, "\r", .shift), (76, "\u{3}", .shift),
  ]

  private func panel() -> (NotchPanel, Odbiorca) {
    let p = NotchPanel()
    let o = Odbiorca(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
    p.shell.addSubview(o)
    #expect(p.makeFirstResponder(o))
    #expect(!p.isVisible && !p.isKeyWindow)
    return (p, o)
  }

  @Test func returnPolykanyWTrakciePisaniaWKarcie() {
    let (p, o) = panel()
    p.acceptsKeys = true
    p.swallowsReturn = true
    #expect(!p.isVisible && !p.isKeyWindow, "niewidoczny panel nie bierze klawiatury")
    for (code, chars, mods) in returny { p.sendEvent(klawisz(p, code, chars, mods)) }
    #expect(o.klawisze.isEmpty, "Return dotarł do pola: \(o.klawisze)")
    p.sendEvent(klawisz(p, 0, "a"))
    p.sendEvent(klawisz(p, 53, "\u{1b}"))
    #expect(o.klawisze == [0, 53], "litery i Esc idą do pola zwykłą drogą")
  }

  /// Widoczny panel w przebiegu testów prosi o klawiaturę, ale jej nie dostaje: człowiek przy Macu pisze dalej.
  @Test func testyNieZabierajaKlawiatury() {
    let p = NotchPanel()
    p.stageFrontRegardless()
    defer { p.orderOut(nil) }
    let przed = TestRun.keyRequests
    p.acceptsKeys = true
    #expect(TestRun.keyRequests == przed + 1 && !p.isKeyWindow)
    p.stageKeyAndFront()
    #expect(TestRun.keyRequests == przed + 2 && !p.isKeyWindow && p.isVisible)
  }

  @Test func bezPolykaniaReturnDocieraDoPola() {
    let (p, o) = panel()
    p.acceptsKeys = true
    p.swallowsReturn = false
    p.sendEvent(klawisz(p, 36, "\r"))
    p.sendEvent(klawisz(p, 76, "\u{3}"))
    #expect(o.klawisze == [36, 76])
  }

  /// Przytrzymany Return wysłałby po tekście człowieka następny szkic, a litery pisane w trakcie wysyłki nie mają dokąd iść.
  @Test func przytrzymanyReturnILiteryWTrakcieWysylki() {
    let (p, o) = panel()
    p.acceptsKeys = true
    p.sendEvent(klawisz(p, 36, "\r", held: true))
    p.sendEvent(klawisz(p, 0, "a", held: true))
    #expect(o.klawisze == [0])
    p.swallowsKeys = true
    p.sendEvent(klawisz(p, 0, "a"))
    #expect(o.klawisze == [0] && p.performKeyEquivalent(with: klawisz(p, 9, "v", .command)))
  }

  @Test func kompozycjaIMEKonczySieWPolu() {
    let p = NotchPanel()
    let tv = EdytorIME(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
    p.shell.addSubview(tv)
    #expect(p.makeFirstResponder(tv))
    p.acceptsKeys = true
    p.swallowsReturn = true
    tv.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(tv.hasMarkedText())
    p.sendEvent(klawisz(p, 36, "\r"))
    #expect(tv.klawisze == [36], "Return kończy kompozycję w polu")
    tv.unmarkText()
    p.sendEvent(klawisz(p, 36, "\r"))
    #expect(tv.klawisze == [36], "bez kompozycji Return połknięty")
  }

  @Test func bezKlawiaturyKlawiszIdzieTrasaKarty() {
    let (p, o) = panel()
    var trasa: [UInt16] = []
    p.onKey = { trasa.append($0.keyCode); return true }
    p.acceptsKeys = false
    p.sendEvent(klawisz(p, 36, "\r"))
    p.sendEvent(klawisz(p, 0, "a"))
    #expect(o.klawisze.isEmpty && trasa == [36, 0])
  }

  @Test func utrataKluczowegoIWcisniecieMyszyZglaszane() {
    let (p, _) = panel()
    var oddane = 0
    p.onResignKey = { oddane += 1 }
    p.resignKey()
    #expect(oddane == 1)
    var wcisniecia: [Bool] = []
    p.onFieldPointer = { down, _ in if down { wcisniecia.append(down) } }
    // Gest zjada zdarzenie przed AppKit: niewidoczny panel nie dostaje kliknięcia (i nie staje się kluczowy).
    p.onGesture = { _, _ in true }
    p.acceptsKeys = true
    let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 400, y: 400), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
    p.sendEvent(e)
    #expect(wcisniecia == [true], "klik w panelu przy pisaniu idzie do kontrolera (klik obok kończy pisanie)")
  }
}
