// Klawisze i klik na powierzchni szkicu do agenta na innym Twoim Macu (`OwnDraftKeys`): wysyła tylko klik, przytrzymany
// klawisz nie działa drugi raz, a widoki idą przez te same trasy.
import Foundation
import Testing
@testable import MOCore

@Suite struct OwnDraftKeysTests {
  typealias K = GlaukaSurface.Key

  private func source(_ path: String) throws -> String {
    try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/moduleONE/" + path), encoding: .utf8)
  }

  /// Powierzchnia samego szkicu do innego Maca: powtórzenie przytrzymanego klawisza nic nie robi (także `⌘C`, `⌘D`
  /// i `esc` bez szkicu, który zamyka powierzchnię); nowe naciśnięcie i klik działają.
  @Test func ownSurfaceHeldKeysActOnce() {
    for k in [K("⌘↵", "send as shown"), K("↵", "run on mini · no one is asked"), K("esc", ""), K("⌘C", "copy"),
              K("⌘D", "speak"), K("⇥", "owl")] {
      #expect(OwnDraftKeys.ownSurfaceRoute(k, hasDraft: true, isRepeat: true) == GlaukaOwnSurfaceRoute.none, "\(k.key)")
      #expect(OwnDraftKeys.ownSurfaceRoute(k, hasDraft: false, isRepeat: true) == GlaukaOwnSurfaceRoute.none, "\(k.key)")
    }
    // Wysyłka tylko klikiem w pozycję bez klawisza (D10); `⌘↵` i `↵` nic nie robią.
    #expect(OwnDraftKeys.ownSurfaceRoute(K("", OwnDraft.sendAsShownWord), hasDraft: true, isRepeat: false) == .own(.sendAsShown))
    #expect(OwnDraftKeys.ownSurfaceRoute(K("", OwnDraft.tryAgainWord), hasDraft: true, isRepeat: false) == .own(.enter))
    #expect(OwnDraftKeys.ownSurfaceRoute(K("", "run on mini · no one is asked"), hasDraft: true, isRepeat: false) == .own(.enter))
    for k in [K("⌘↵", "send as shown"), K("↵", "try again"), K("↵", "run on mini · no one is asked")] {
      #expect(OwnDraftKeys.ownSurfaceRoute(k, hasDraft: true, isRepeat: false) == GlaukaOwnSurfaceRoute.none, "\(k.key)")
    }
    #expect(OwnDraftKeys.ownSurfaceRoute(K("⌘C", "copy"), hasDraft: true, isRepeat: false) == .own(.copy))
    #expect(OwnDraftKeys.ownSurfaceRoute(K("esc", "edit"), hasDraft: true, isRepeat: false) == .own(.escape))
    #expect(OwnDraftKeys.ownSurfaceRoute(K("", "could not send", tone: .failed), hasDraft: true, isRepeat: false)
            == GlaukaOwnSurfaceRoute.none, "zdanie stanu nie jest przyciskiem")
    // Bez szkicu (same linie po ↵): esc zamyka powierzchnię, ⌘D mówi, nic nie wysyła.
    #expect(OwnDraftKeys.ownSurfaceRoute(K("esc", ""), hasDraft: false, isRepeat: false) == .dismiss)
    #expect(OwnDraftKeys.ownSurfaceRoute(K("⌘D", "speak"), hasDraft: false, isRepeat: false) == .own(.speak))
    for k in [K("⌘↵", "send as shown"), K("↵", "send"), K("⌘C", "copy")] {
      #expect(OwnDraftKeys.ownSurfaceRoute(k, hasDraft: false, isRepeat: false) == GlaukaOwnSurfaceRoute.none, "\(k.key)")
    }
  }

  /// Strażnik źródeł: każdy przycisk i skrót, który wysyła, ponawia albo zdejmuje maskę szkicu do innego Maca, niesie
  /// `KeyGesture.isRepeat`, a `KeyGesture` czyta `isARepeat` tylko przy zdarzeniu klawisza.
  @Test func ownGesturesCarryKeyRepeat() throws {
    let conv = try source("Widget/GlaukaConversationSurface.swift")
    let store = try source("Multiplayer/OwnDraftStore.swift")
    #expect(!conv.contains(".keyboardShortcut(.return") && !conv.contains("press(\"⌘↵\")"), "D10: wysyła tylko klik")
    #expect(conv.contains("switch OwnDraftKeys.ownSurfaceRoute(k, hasDraft: hasDraft, isRepeat: isRepeat)"))
    let own = String(conv[try #require(conv.range(of: "// MARK: - szkic do agenta na innym Twoim Macu")).lowerBound...])
    let shortcuts = String(conv[try #require(conv.range(of: "struct GlaukaOwnShortcuts")).lowerBound...])
    let buttons = shortcuts.split(separator: "\n").filter { $0.contains("Button(\"\")") }
    #expect(buttons.count == 3 && buttons.allSatisfy { $0.contains("{ press(\"") }, "\(buttons)")
    for name in ["sendAsShown", "enter", "escape"] {
      for pre in ["actions.\(name)(", "a.\(name)("] {
        var rest = Substring(own)
        while let r = rest.range(of: pre) {
          let arg = rest[r.upperBound...].prefix { $0 != ")" }
          #expect(arg == "KeyGesture.isRepeat" || arg == "isRepeat", "\(pre)\(arg))")
          rest = rest[r.upperBound...]
        }
      }
    }
    #expect(!conv.contains(".onSubmit { actions.enter("), "Enter w polu szkicu nic nie wysyła (D10)")
    #expect(conv.contains("e.type == .keyDown || e.type == .keyUp else { return false }\n    return e.isARepeat"))
    #expect(store.contains("self?.driver.sendAsShown(isRepeat: $0)") && store.contains("self?.driver.enter(isRepeat: $0)")
            && store.contains("self?.driver.escape(isRepeat: $0)"))
    #expect(conv.contains(".onAppear { actions.focus(true) }"))
    #expect(store.contains("focus: { [weak self] in self?.driver.focus($0) }"))
    // Schowana postać jest tylko przezroczysta (widoki zostają): widoczność idzie do modelu osobno.
    let pet = try source("Widget/GlaukaPetView.swift")
    #expect(pet.contains(".opacity(shown ? 1 : 0)"))
    #expect(pet.contains(".onChange(of: shown) { _, s in own.screen(s) }"))
    #expect(store.contains("func screen(_ on: Bool) { driver.screen(on) }"))
  }

  /// Strażnik formy: szkic do innego Maca bierze odstępy z `SurfaceTokens`, bez stałych wymiarów obok tokenów.
  @Test func ownSurfacesUseTokensOnly() throws {
    let conv = try source("Widget/GlaukaConversationSurface.swift")
    let own = String(conv[try #require(conv.range(of: "// MARK: - szkic do agenta na innym Twoim Macu")).lowerBound...])
    let literal = try Regex(#"\.padding\(\.top, [0-9]|SurfaceTokens\.[a-zA-Z]+ [-+] [0-9]"#)
    for line in own.split(separator: "\n") where line.contains(literal) {
      Issue.record("stały wymiar obok tokenów: \(line.trimmingCharacters(in: .whitespaces))")
    }
    #expect(own.contains("HStack(spacing: SurfaceTokens.dotToName)"))
    #expect(own.contains("Text(verbatim: \" › \").font(SurfaceUI.body()).foregroundStyle(SurfaceUI.muted)"))
    #expect(SurfaceTokens.keyLineLift + SurfaceTokens.partGap == SurfaceTokens.keyLineTop)
  }
}
