// Klawiatura prawego okna.
import AppKit
import MOCore

/// Wspólna droga dla zdarzeń okna i testów bez NSPanel. true = obsłużone, także powtórzenie połknięte przez trasę.
struct RightSurfaceKeyboard {
  var list: (RightKey) -> Void
  var live: (OwnLiveKey) -> Void
  var control: ((OwnControlKey) -> Void)?

  func handle(_ e: NSEvent, content: RightContent, draft: ((NSEvent) -> Bool)? = nil) -> Bool {
    guard e.type == .keyDown else { return false }
    if content == .draft, let draft { return draft(e) }
    let f = e.modifierFlags
    let flags = RightKeyFlags(rawValue: f.rawValue)
    let repeating = e.isARepeat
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
