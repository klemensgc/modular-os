// Skróty Glauki (plan rejestracji `GlaukaHotkeyPlan`: zmiana w Ustawieniach, kolizja — kombinacja zajęta, zdanie
// o zabranym znaku raz na kombinację; sonda 17.11: ⌥V na Polski Pro wpisuje √). Od 2.10.0 Look nie ma skrótu
// (WP-SUPERAGENT-CC §16.4): zostają pokaż/schowaj (⌥G) i pisz (⌃⌥G).
import Foundation
import Testing
@testable import MOCore

@Suite struct GlaukaHotkeyTests {
  @Test func noDraftNoRegistration() {
    var p = GlaukaHotkeyPlan()
    #expect(p.update(setting: .optionV, draftAvailable: false) == .none)
    #expect(p.update(setting: .optionV, draftAvailable: true) == .register(.optionV))
    #expect(p.registered(.optionV, status: .registered(takes: nil)) == nil)
    #expect(p.update(setting: .optionV, draftAvailable: true) == .none)
    // Usługa straciła `draft` (stara wersja po restarcie): skrót zdjęty.
    #expect(p.update(setting: .optionV, draftAvailable: false) == .unregister)
  }

  @Test func change() {
    var p = GlaukaHotkeyPlan()
    _ = p.update(setting: .optionV, draftAvailable: true)
    let takes = GlaukaHotkey.optionV.takesCharacterSentence(typed: "√")
    #expect(p.registered(.optionV, status: .registered(takes: takes)) == "⌥V types √ on this keyboard. The owl takes it now. Change in Settings.")
    #expect(p.update(setting: .controlOptionG, draftAvailable: true) == .register(.controlOptionG))
    #expect(p.registered(.controlOptionG, status: .registered(takes: nil)) == nil)
    #expect(p.registered == .controlOptionG)
    // Off w Ustawieniach.
    #expect(p.update(setting: nil, draftAvailable: true) == .unregister)
    // Powrót do ⌥V: rejestracja jeszcze raz, zdanie o znaku już nie (padło raz).
    #expect(p.update(setting: .optionV, draftAvailable: true) == .register(.optionV))
    #expect(p.registered(.optionV, status: .registered(takes: takes)) == nil)
  }

  @Test func collision() {
    var p = GlaukaHotkeyPlan()
    _ = p.update(setting: .commandShiftL, draftAvailable: true)
    #expect(p.registered(.commandShiftL, status: .failed(code: -9878)) == "This shortcut is taken by another app. Pick another one.")
    #expect(p.registered == nil && p.collided == .commandShiftL)
    // Ta sama zajęta kombinacja przy kolejnej migawce: bez ponawiania (nie młóci Carbon co sekundę).
    #expect(p.update(setting: .commandShiftL, draftAvailable: true) == .none)
    // Inna kombinacja: rejestracja.
    #expect(p.update(setting: .controlOptionV, draftAvailable: true) == .register(.controlOptionV))
    #expect(p.registered(.controlOptionV, status: .registered(takes: nil)) == nil && p.collided == nil)
  }

  @Test func storageAndDisplay() {
    #expect(GlaukaHotkey.parse("opt+v") == .optionV && GlaukaHotkey.optionV.display == "⌥V")
    #expect(GlaukaHotkey.parse("ctrl+opt+g")?.display == "⌃⌥G")
    #expect(GlaukaHotkey.parse("cmd+z") == nil)
    #expect(GlaukaHotkey.commandShiftL.takesCharacterSentence(typed: "L") == nil)   // z ⌘ nie wpisuje tekstu
  }

  // MARK: Galeria 1A — ⌥G pokaż/schowaj (projekt §3)

  @Test func galeriaSkrotyRozneId() {
    #expect(Set([GlaukaHotkey.toggleId, GlaukaHotkey.writeId, GlaukaHotkey.escapeId, GlaukaHotkey.fullViewEscapeId]).count == 4)
    #expect(GlaukaHotkey.toggleDefault.display == "⌥G" && GlaukaHotkey.toggleDefault.storage == "opt+g")
    #expect(WidgetSettings.defaults.toggleHotkey == .optionG)
    #expect(WidgetSettings.defaults.writeHotkey != WidgetSettings.defaults.toggleHotkey)
  }

  @Test func galeriaOdmowaRownegoSkrotu() {
    #expect(GlaukaHotkey.conflictWithToggle(.optionG, toggle: .optionG) == "Already used for Show and hide.")
    #expect(GlaukaHotkey.conflictWithToggle(.controlOptionG, toggle: .optionG) == nil, "inny zestaw modyfikatorów")
    #expect(GlaukaHotkey.conflictWithToggle(nil, toggle: .optionG) == nil)
    #expect(GlaukaHotkey.conflictWithWrite(.controlOptionG, write: .controlOptionG) == GlaukaHotkey.sameAsWrite)
  }

  @Test func galeriaZdanieOZabranymZnaku() {
    #expect(GlaukaHotkey.toggleSub(.optionG, typed: "©") == "⌥G types © on this keyboard. The owl takes it now.")
    #expect(GlaukaHotkey.toggleSub(.optionG, typed: nil) == "⌥G shows or hides the owl.")
    #expect(GlaukaHotkey.toggleSub(nil, typed: nil).hasPrefix("No shortcut."))
    #expect(GlaukaHotkey.optionG.takenSentence() == "⌥G is taken by another app. Pick another.")
  }

  @Test func galeriaZapisIOdczyt() {
    var s = WidgetSettings.defaults
    let raw = String(decoding: s.encoded(), as: UTF8.self)
    #expect(!raw.contains("toggleHotkey"), "domyślny ⌥G nie trafia do pliku")
    s.toggleHotkey = nil
    #expect(WidgetSettings.decode(s.encoded()).toggleHotkey == nil)
    s.toggleHotkey = .controlOptionG
    #expect(WidgetSettings.decode(s.encoded()).toggleHotkey == .controlOptionG)
    // Dawny skrót Look z pliku 2.9 niczego nie zabiera i zostaje na dysku bez zmian (wycofanie, §16.4).
    let stary = Data(#"{"lookHotkey":"opt+g","toggleHotkey":"opt+g","drumTab":true}"#.utf8)
    let d = WidgetSettings.decode(stary)
    #expect(d.toggleHotkey == .optionG)
    let zapis = String(decoding: d.encoded(), as: UTF8.self)
    #expect(zapis.contains(#""lookHotkey" : "opt+g""#) && zapis.contains(#""drumTab" : true"#), "\(zapis)")
  }

  @Test func galeriaPlanTogglaBezUslugi() {
    // ⌥G nie czeka na usługę: rejestruje się przy włączonej postaci, zdejmuje przy wyłączonej.
    var p = GlaukaHotkeyPlan()
    #expect(p.update(setting: .optionG, draftAvailable: true) == .register(.optionG))
    _ = p.registered(.optionG, status: .registered(takes: nil))
    #expect(p.update(setting: .optionG, draftAvailable: false) == .unregister)
  }
}
