// Prawdziwy silnik i kod aplikacji razem (WP-ROZMOWA §3): `app.json` i odpowiedzi poleceń zapisane przez
// `engine/scripts/app-samples.mjs` z dwóch działających silników (widok Ann, po drugiej stronie Ben). Nic tu nie jest
// pisane ręcznie: po zmianie silnika plik składa się od nowa i to ten test mówi, czego aplikacja się nie spodziewała.
import AppKit
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite(.serialized) struct RozmowaPrawdziweTests {
  private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("MOCoreTests/Fixtures/engine-rozmowa.json")
  private static let all = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: [String: Any]] ?? [:]

  private struct Sample {
    var app: Data, out: Data, state: EngineState, thread: EngineThread
    init(_ name: String) throws {
      let o = try #require(RozmowaPrawdziweTests.all["samples"]?[name] as? [String: Any])
      app = try JSONSerialization.data(withJSONObject: try #require(o["app"]))
      out = try JSONSerialization.data(withJSONObject: try #require(o["thread"]))
      guard case let .state(s)? = EngineState.decode(app) else { throw CocoaError(.coderInvalidValue) }
      state = s
      thread = try #require(EngineThread.decode(out))
      #expect(thread.items.count == ((try JSONSerialization.jsonObject(with: out) as? [String: Any])?["items"] as? [Any])?.count, "żadna pozycja nie wypadła")
    }
    func bubbles(_ pending: [ThreadPending] = [], at: TimeInterval = 0, place: (String) -> String? = { _ in "In your Claude app" }) -> [ThreadBubble] {
      PersonThread(thread, pending: pending, now: state.at.addingTimeInterval(at), place: place).bubbles
    }
    func owls(expanded: Bool) -> [MultiplayerBandAsk] { EngineRows.owls(state, expanded: expanded, quietMs: nil, now: state.at) ?? [] }
  }

  private static func reply(_ name: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: try #require(all["replies"]?[name]))
  }

  @Test func wymianaZTrzydziestuDni() throws {
    let s = try Sample("talk"), b = s.bubbles()
    #expect(b.map(\.text) == ["poster.png", "plan.pdf", "Older build with\nthe driver?", "Take 0.2.0, the first one.", "Did my answer arrive?", "Yes, all of it.", "attachment.zip"])
    #expect(b.map(\.mine) == [false, true, false, true, true, false, false] && b.allSatisfy { !$0.asks && $0.at != nil })
    #expect(b[0].place == "In modularos-received" && b[0].path == "/Users/anna/modularos-received/poster.png")
    #expect(b[1].place == "In Ben's modularos-received" && b[1].path == "/Users/anna/w/plan.pdf")
    #expect(b[3].line?.hasPrefix("Shown in Ben's conversation, ") == true && b[2].line == nil && b[4].line == nil)
    #expect(b[5].line == "In your Claude app" && b[5].action == .session("5e551011-0000-4000-8000-00000000000a"))
    #expect(b[6].file && b[6].path?.hasSuffix("/attachment.zip") == true, "plik przy odpowiedzi stoi pod nią")
    #expect(s.thread.online && s.thread.person.first == "Ben")
    #expect(s.owls(expanded: false).isEmpty && s.owls(expanded: true).map(\.green) == [true], "nieprzeczytana odpowiedź: sowa z zieloną kropką dopiero po najechaniu")
    #expect(EngineRows.rows(s.state).isEmpty, "doręczone i odpowiedziane są w rozmowie, nie na liście")
  }

  @Test func plikCzekaNaZgode() throws {
    let s = try Sample("file-offer"), id = try #require(s.state.waiting.first?.id)
    #expect(s.bubbles().map(\.place) == ["Waiting for your OK"] && s.bubbles()[0].action == .superagent(id))
    #expect(s.owls(expanded: false).map(\.files) == [1] && EngineRows.rows(s.state).map(\.slug) == ["ben-b"])
  }

  /// Dymek ma od razu słowa człowieka, a po wysłaniu prawdziwą treść; „Sending…” znika dzięki `said`.
  @Test func pytanieZlecone() throws {
    let out = try Self.reply("background"), id = try #require((try JSONSerialization.jsonObject(with: out) as? [String: Any])?["id"] as? String)
    #expect(EngineCommands.said(out) == .running(id: id))
    #expect(EngineCommands.said(try Self.reply("running")).sentence != nil)
    let s = try Sample("sending"), p = ThreadPending(slug: "ben-b", id: id, text: "Is the film ready?", at: s.state.at)
    #expect(s.state.superagent.open && s.state.superagent.session == "0123abcd", "kropka jest od razu i ma co otworzyć")
    #expect(s.bubbles([p]).last?.text == "Is the film ready?" && s.bubbles([p]).last?.line == "Sending…" && s.bubbles([p]).count == s.bubbles().count)
    #expect(s.bubbles([p], at: 121).last?.line == PersonThread.late && !p.settled(by: s.thread))
    let asked = try Sample("asked")
    #expect(p.settled(by: asked.thread) && asked.bubbles().last?.text == "Is the launch film ready? The one for modularOS." && asked.bubbles().last?.line == "On Ben's Mac")
    #expect(asked.state.superagent.session?.count == 36)
  }

  @Test func czekajacePytaniaISzkic() throws {
    let s = try Sample("two-questions"), d = try Sample("draft")
    #expect(s.bubbles().filter(\.asks).map(\.text) == ["Do we need badges?"], "odpowiedź idzie do najstarszego")
    #expect(s.owls(expanded: false).map(\.count) == [2] && EngineRows.rows(s.state).count == 2)
    #expect(d.thread.asks?.draft == "Yes, for everybody.\nI'll send the list.")
    let wish = ThreadPending(slug: "ben-b", id: "x", text: "", at: s.state.at, re: s.thread.asks?.id)
    #expect(!wish.settled(by: s.thread) && wish.settled(by: d.thread))
  }

  @Test func osobaOffline() throws {
    let s = try Sample("offline"), b = s.bubbles()
    #expect(!s.thread.online && s.state.recent?.first?.online == false)
    #expect(b[0].text == "Lost?" && b[0].line == "Not delivered" && b[0].action == .resend(b[0].id))
    #expect(b.last?.line == "Ben's Mac is offline. It goes out as soon as it's back.")
    #expect(EngineRows.rows(s.state).map(\.item).contains(b[0].id) && !EngineRows.rows(s.state).map(\.item).contains(b.last!.id), "na liście tylko to, co nie doszło")
  }

  @Test func odpowiedziPolecen() throws {
    #expect(EngineCommands.reply(try Self.reply("answered")) == .ok)
    #expect(EngineLink.sentence(EngineCommands.reply(try Self.reply("twice"))) == SuperagentSay.settled, "bez identyfikatora pytania w zdaniu")
    #expect(EngineCommands.said(try Self.reply("window")) == .new)
    #expect(EngineThread.decode(try Self.reply("unknown")) == nil)
    #expect(EngineCommands.said(try Self.reply("agent")) == .refusal("not-the-app"))
  }

  /// Ta sama wymiana prawdziwą drogą aż do widoku.
  @Test func przezKontroler() async throws {
    let home = "/private/tmp/mo-engine-\(UUID().uuidString)", s = try Sample("draft"), panel = NotchPanel(), c = WidgetController()
    defer { try? FileManager.default.removeItem(atPath: home) }
    try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: home + "/.local/bin/modularos", contents: Data("#!/bin/bash\n# silnik\n".utf8), attributes: [.posixPermissions: 0o755])
    let link = EngineLink(commands: EngineCommands(home: home, runner: { _, _, _ in s.out }), flags: MemoryFlagStorage(), now: { s.state.at })
    link.observe { [weak c] in c?.peopleChanged() }
    c.engine = link
    c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    c.useGeometryForTests(try #require(NotchGeometry(screen: NotchScreenInfo(displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
      auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32), auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 37))), panel: panel)
    c.linkChanged(.up)
    link.received(s.app)
    c.makeActions().talk("ben-b")
    for _ in 0..<200 where c.store.thread?.bubbles.isEmpty != false { try await Task.sleep(for: .milliseconds(10)) }
    #expect(c.store.thread?.name == "Ben B" && c.store.thread?.online == true && c.store.thread?.bubbles.count == s.bubbles().count)
    #expect(c.store.plus?.draft == "Yes, for everybody.\nI'll send the list." && c.store.plus?.placeholder == "Answer Ben…" && c.store.plus?.showsDraft == true)
    #expect(!panel.isVisible)
  }
}
