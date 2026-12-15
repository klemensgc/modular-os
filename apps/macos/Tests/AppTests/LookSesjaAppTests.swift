// WP-SUPERAGENT-CC §16.2 (A-T3, A-N2): Look idzie do sesji dnia Superagenta i rusza wyłącznie kliknięciem.
//   · prośba `from:"look"`: zrzut z obrazem (`shot`, `noImage:false`) albo sam tekst po masce (`lookText`,
//     `noImage:true`); pytanie z pola tylko, gdy jest; bez pól innych rodzajów;
//   · żaden skrót nie prowadzi do zrzutu: uchwyt Look w kontrolerze nie woła `lookPressed`, `GlaukaLook.capture`
//     tylko w `lookPressed`, a `lookPressed` tylko z akcji menu/oka (`actions.look`);
//   · oko w kapsule bez fokusu (Enter/spacja w polu go nie wciskają).
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@Suite("Look · sesja dnia")
struct LookSesjaAppTests {
  private func body(_ r: SuperagentSessionRequest) throws -> NSDictionary {
    let d = try #require(SuperagentSessionClient.body(r))
    return try #require(try JSONSerialization.jsonObject(with: d) as? NSDictionary)
  }

  @Test func prosbaLookZObrazemAlboSamymTekstem() throws {
    let img = GlaukaLookPayload(shot: "20301101-120000-aaaaaa", text: "Quarterly plan", frontApp: "com.apple.Safari",
                                noImage: false)
    #expect(try body(GlaukaPetController.lookRequest(message: "", look: img))
      == ["from": "look", "shot": "20301101-120000-aaaaaa", "noImage": false] as NSDictionary)
    #expect(try body(GlaukaPetController.lookRequest(message: "  what is wrong here? ", look: img))
      == ["from": "look", "shot": "20301101-120000-aaaaaa", "noImage": false, "text": "what is wrong here?"] as NSDictionary)
    // „Send text only” / „Never send images”: bez obrazu, tekst ze zrzutu (już po masce w aplikacji).
    let text = try #require(GlaukaLookPayload.make(shot: "20301101-120000-aaaaaa", text: "token ghp_" + String(repeating: "Ab1", count: 12),
                                                   frontApp: nil, noImage: false, choice: .textOnly))
    let b = try body(GlaukaPetController.lookRequest(message: "", look: text))
    #expect(b["from"] as? String == "look" && b["shot"] == nil && b["noImage"] as? Bool == true)
    #expect((b["lookText"] as? String)?.contains("ghp_") == false)
    // Pusty zrzut bez obrazu: nic do wysłania — klient nie buduje ciała (zdanie zamiast żądania).
    let empty = GlaukaLookPayload(shot: nil, text: "", frontApp: nil, noImage: true)
    #expect(SuperagentSessionClient.body(GlaukaPetController.lookRequest(message: "", look: empty)) == nil)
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
    #expect(!c.contains("lookKeys") && !c.contains("lookId"), "Look nie ma skrótu (§16.2)")
    #expect(c.components(separatedBy: "GlaukaLook.capture(").count == 2, "jedno miejsce zrzutu")
    #expect(c.components(separatedBy: "lookPressed(source:").count == 4, "definicja + menu sowy + oko w kapsule")
    #expect(c.contains("look: { [weak self] in self?.lookPressed(source: \"menu\") }"))
    #expect(c.contains("eye: { [weak self] in self?.lookPressed(source: \"eye\") }"))
    #expect(c.contains("lookDo { $0.trigger(serviceLook: serviceLook) }"), "bez nasłuchu")
    let cap = try flat("Widget/GlaukaCapsuleView.swift")
    #expect(cap.contains("CapsuleIconButton(kind: .eye, help: GlaukaFloatMenuItem.lookTitle, action: actions.eye) .focusable(false)"))
  }
}
