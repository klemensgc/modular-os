import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

// Testy na wątku głównym. O kolejności odpowiedzi decyduje test, bez HTTP, okna i procesu modelu.
private final class DelayedGallery: DaemonPoster, @unchecked Sendable {
  var bodies: [[String: Any]] = []
  var completions: [@Sendable (LocalHTTPResult) -> Void] = []

  func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
    bodies.append((try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:])
    completions.append(completion)
  }

  func reply(_ i: Int, _ body: [String: Any], status: Int = 200) throws {
    try #require(completions.indices.contains(i))
    completions[i](.response(status: status, body: try JSONSerialization.data(withJSONObject: body)))
  }
}

@MainActor @Suite struct GalleryPromptOrderTests {
  @Test func planDotyczyPokazanegoZakresu() throws {
    let service = DelayedGallery(), desk = GlaukaDeskController(poster: service)
    desk.promptsActions.planVault()
    desk.promptsActions.setScope("all")
    try service.reply(0, ["prompts": 50, "calls": 1])
    #expect(desk.prompts.plan == nil)
    desk.promptsActions.planVault()
    try service.reply(1, ["prompts": 900, "calls": 8])
    #expect(desk.prompts.plan?.calls == 8)
    let oldButton = desk.promptsActions.build
    desk.promptsActions.setScope("30d")
    desk.promptsActions.planVault()
    try service.reply(2, ["prompts": 900, "calls": 8])
    oldButton("build") // takie same liczby, inny zakres
    #expect(service.bodies.count == 3)
    let currentButton = desk.promptsActions.build
    currentButton("build")
    currentButton("build")
    #expect(service.bodies.count == 4)
    #expect(service.bodies.last?["scope"] as? String == "30d")
    #expect(service.bodies.last?["op"] as? String == "build")
    #expect(desk.prompts.plan == nil)
  }

  @Test func nowszyWynikWygrywaTakzePoPowrocieDoTegoSamegoFiltra() throws {
    let service = DelayedGallery(), desk = GlaukaDeskController(poster: service)
    for source: String? in [nil, "codex", nil] { desk.promptsActions.search("x", source) }
    try service.reply(2, ["entries": [["text": "nowy"]], "total": 8])
    try service.reply(1, ["error": "old-service"], status: 404)
    try service.reply(0, ["entries": [["text": "stary"]], "total": 1])
    #expect(desk.prompts.results.map(\.text) == ["nowy"])
    #expect(desk.prompts.total == 8)
    #expect(desk.promptsAvailable != false)
    #expect(desk.prompts.failure == nil)
  }

  @Test func zamknietyPodgladNieWraca() throws {
    let service = DelayedGallery(), desk = GlaukaDeskController(poster: service)
    desk.promptsActions.openFile("A.md")
    desk.promptsActions.openFile("B.md")
    try service.reply(1, ["text": "B"])
    #expect(desk.prompts.openFile?.rel == "B.md")
    desk.promptsActions.closeFile()
    try service.reply(0, ["text": "A"])
    #expect(desk.prompts.openFile == nil)
    desk.promptsActions.preview()
    desk.promptsActions.notNow()
    desk.promptsActions.notNow()
    try service.reply(2, ["sample": [["text": "a"]]])
    #expect(desk.prompts.preview == nil)
  }

  @Test func planIPlikNieAnulujaSieNawzajem() throws {
    let service = DelayedGallery(), desk = GlaukaDeskController(poster: service)
    desk.promptsActions.planVault()
    desk.promptsActions.openFile("A.md")
    try service.reply(1, ["text": "A"])
    try service.reply(0, ["prompts": 120, "calls": 1])
    #expect(desk.prompts.openFile?.state == "A")
    #expect(desk.prompts.plan?.prompts == 120)
  }
}
