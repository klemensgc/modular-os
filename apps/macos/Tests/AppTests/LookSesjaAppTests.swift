// Look idzie do superagenta i rusza wyłącznie kliknięciem: tekst wiadomości (obraz osobno albo sam tekst z ekranu po
// masce), jedno miejsce zrzutu, żadnego skrótu, oko w kapsule bez fokusu (Enter i spacja w polu go nie wciskają).
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@Suite("Look · sesja dnia")
struct LookSesjaAppTests {
  @Test func tekstLookZObrazemAlboBez() throws {
    let img = GlaukaLookPayload(shot: "20301101-120000-aaaaaa", text: "Quarterly plan", frontApp: "com.apple.Safari", noImage: false)
    #expect(SuperagentSay.lookText(img) == "Look at my screen.", "obraz mówi sam")
    let text = try #require(GlaukaLookPayload.make(shot: "20301101-120000-aaaaaa", text: "token ghp_" + String(repeating: "Ab1", count: 12),
                                                   frontApp: nil, noImage: false, choice: .textOnly))
    let only = SuperagentSay.lookText(text)
    #expect(only.hasPrefix("Look at my screen. Only its text, no picture:\n\ntoken") && !only.contains("ghp_"))
    let long = GlaukaLookPayload(shot: nil, text: String(repeating: "🦉a", count: 4_000), frontApp: nil, noImage: true)
    let cut = SuperagentSay.lookText(long)
    #expect((3_998...4_000).contains(cut.utf16.count) && (cut.hasSuffix("a") || cut.hasSuffix("🦉")), "bez połówki znaku")
    let plain = GlaukaLookPayload(shot: nil, text: String(repeating: "a", count: 9_000), frontApp: nil, noImage: true)
    #expect(SuperagentSay.lookText(plain).utf16.count == SuperagentSay.maxText)
  }

  @Test func lookTylkoZKlikniecia() throws {
    let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/moduleONE")
    func flat(_ path: String) throws -> String {
      try String(contentsOf: src.appendingPathComponent(path), encoding: .utf8)
        .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    let c = try flat("Widget/GlaukaPetController.swift")
    #expect(!c.contains("hotkeys.onPressed = { [weak self] in self?.lookPressed"), "skrót nie prowadzi do Look")
    #expect(!c.contains("lookKeys") && !c.contains("lookId"), "Look nie ma skrótu")
    #expect(c.components(separatedBy: "GlaukaLook.capture(").count == 2, "jedno miejsce zrzutu")
    #expect(c.components(separatedBy: "lookPressed(source:").count == 4, "definicja + menu sowy + oko w kapsule")
    #expect(c.contains("look: { [weak self] in self?.lookPressed(source: \"menu\") }"))
    #expect(c.contains("eye: { [weak self] in self?.lookPressed(source: \"eye\") }"))
    #expect(c.contains("lookDo { $0.trigger(serviceLook: serviceLook) }"), "bez nasłuchu")
    let cap = try flat("Widget/GlaukaCapsuleView.swift")
    #expect(cap.contains("CapsuleIconButton(kind: .eye, help: GlaukaFloatMenuItem.lookTitle, action: actions.eye) .focusable(false)"))
  }
}
