// Voice to the superagent on the real glue: `WidgetVoice` (microphone model, capsule target, recording id) and
// `GlaukaPetController` (conversation, binding of a recording to the chat it started in, effects). Only the voice bridge
// (microphone and speech engine) and the superagent engine are stand-ins. Recording A, „New chat”, recording B: only the
// text of B reaches chat B, whichever text arrives first and whether a late text of A comes back as a bridge event or
// straight from `WidgetVoice`.
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

/// Voice bridge stand-in: records what the widget asks for; recording events are sent by the test.
private final class Bridge: WidgetVoiceBridge {
  var starts: [String] = []
  var stops: [String] = []
  var cancels: [String] = []
  var gone = 0
  func widgetStart(_ start: VoiceStart) { starts.append(start.rid) }
  func widgetStop(rid: String) { stops.append(rid) }
  func widgetCancel(rid: String) { cancels.append(rid) }
  func widgetGone() { gone += 1 }
}

@MainActor
@Suite(.serialized)
struct GlaukaVoiceChatTests {
  private let voice = WidgetVoice.shared
  private let pet = GlaukaPetController.shared
  private let bridge = Bridge()
  private let engine = FakeEngine()

  init() {
    voice.bridge = bridge
    pet.engine = engine.link
    pet.wireCapsuleVoice(voice)
    if voice.capsuleTarget { voice.cancelCapsuleRecording() }
    pet.perform(pet.mutateConversation { $0.newChat() })
  }

  /// Click on the owl with „Click starts listening”: the capsule opens and recording starts (second click ends it).
  private func clickOwl() {
    pet.perform(pet.mutateConversation { $0.tapOwl(listen: true) })
  }

  private func newChat() {
    pet.perform(pet.mutateConversation { $0.newChat() })
  }

  private func engineText(_ rid: String, _ text: String) {
    voice.voiceEvent(VoiceHostEvent(rid: rid, which: .ask, event: .text(text, cutAtLimit: false)))
  }

  /// Recording A, New chat (A cancelled, in the given phase), recording B. Returns the ids of A and B and chat B.
  private func recordAThenB(stopABeforeNewChat: Bool) throws -> (a: String, b: String, chatA: String, chatB: String) {
    let chatA = pet.store.conversation.conversationId
    clickOwl()
    #expect(pet.store.conversation.phase == .recording)
    let a = try #require(voice.capsuleRid)
    #expect(bridge.starts.last == a)
    if stopABeforeNewChat {
      clickOwl()
      #expect(pet.store.conversation.phase == .transcribing)
      #expect(bridge.stops.last == a, "second click ends A; the engine is recognising it")
    }
    newChat()
    #expect(bridge.cancels.last == a, "New chat cancels A, also while it is being recognised")
    #expect(voice.capsuleRid == nil)
    let chatB = pet.store.conversation.conversationId
    #expect(chatB != chatA)
    clickOwl()
    #expect(pet.store.conversation.phase == .recording)
    let b = try #require(voice.capsuleRid)
    #expect(b != a)
    return (a, b, chatA, chatB)
  }

  private func expectOnlyB(_ chatB: String) async {
    #expect(await FakeEngine.wait { pet.store.conversation.phase == .reply })
    #expect(engine.calls == ["app say --from voice|bravo question"])
    #expect(pet.store.conversation.conversationId == chatB && pet.store.conversation.reply == SuperagentSay.sent)
  }

  @Test(arguments: [false, true])
  func lateTextOfAFirstThenB(stopABeforeNewChat: Bool) async throws {
    let r = try recordAThenB(stopABeforeNewChat: stopABeforeNewChat)
    // A's text comes late: as a bridge event and straight from `WidgetVoice` with A's recording id.
    engineText(r.a, "alpha question")
    voice.onCapsuleText?("alpha question", r.a)
    #expect(engine.calls.isEmpty, "text of A never reaches chat B")
    #expect(pet.store.conversation.phase == .recording, "B keeps recording")
    engineText(r.b, "bravo question")
    await expectOnlyB(r.chatB)
  }

  @Test(arguments: [false, true])
  func textOfBFirstThenLateA(stopABeforeNewChat: Bool) async throws {
    let r = try recordAThenB(stopABeforeNewChat: stopABeforeNewChat)
    engineText(r.b, "bravo question")
    engineText(r.a, "alpha question")
    voice.onCapsuleText?("alpha question", r.a)
    await expectOnlyB(r.chatB)
  }

  @Test func textWithoutRecordingIdIsDropped() async throws {
    clickOwl()
    let b = try #require(voice.capsuleRid)
    voice.onCapsuleText?("alpha question", nil)
    #expect(engine.calls.isEmpty)
    engineText(b, "bravo question")
    await expectOnlyB(pet.store.conversation.conversationId)
  }

  /// The superagent's sentence replaces „Sent to your superagent.”; without the engine nothing leaves and the text stays.
  @Test func saidComesBackAndNoEngineKeepsTheText() async throws {
    clickOwl()
    engineText(try #require(voice.capsuleRid), "what waits for me")
    #expect(await FakeEngine.wait { pet.store.conversation.awaitsSaid })
    engine.state(said: ("other", "Not this one."))
    pet.saidArrived()
    #expect(pet.store.conversation.reply == SuperagentSay.sent)
    engine.state(said: ("say1", "Docs waits for you."))
    pet.saidArrived()
    #expect(pet.store.conversation.reply == "Docs waits for you." && !pet.store.conversation.awaitsSaid)
    let calls = engine.calls.count
    engine.state(running: false)
    pet.perform(pet.mutateConversation { $0.pencil() })
    pet.perform(pet.mutateConversation { $0.draft = "And tomorrow?"; return $0.submit() })
    #expect(pet.store.conversation.note == SuperagentSay.notSetUp && pet.store.conversation.draft == "And tomorrow?")
    #expect(engine.calls.count == calls)
  }
}
