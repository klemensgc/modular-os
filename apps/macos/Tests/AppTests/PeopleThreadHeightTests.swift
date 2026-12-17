// WP-MP6 S1: pole pisania stoi przy dolnej krawędzi okna People. Krótka rozmowa: panel ma najniższą wysokość, a pole
// kończy się przy dolnym marginesie (wiadomości stoją przy polu, pusta przestrzeń nad nimi). Po długiej rozmowie
// panel rośnie, a po powrocie do krótkiej wraca do 300 pt (pomiar treści przed `minHeight`, inaczej wysokość zapada
// się na raz osiągniętej wartości). Okno poza ekranem (`defer: true`, poza pulpitem), bez klawiszy i bez dźwięków.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

private let nora = "peer_0000000000000001"
private let t0: Double = 1_799_971_200_000 + 10 * 3_600_000

@MainActor private final class Probe {
  var height: CGFloat = 0
  var bottom: CGFloat = 0
}

@MainActor private func people(_ items: [MPThread.Item]) throws -> RightPeople {
  let peer: [String: Any] = [
    "peerId": nora, "login": "nora@example.test", "displayName": "Nora", "address": "https://nora.example.ts.net:8443",
    "state": "active", "keyId": String(repeating: "B", count: 43), "words": "maple · river · 47", "candidateKeyId": NSNull(),
    "candidateWords": NSNull(), "role": "person", "sameLogin": false, "alwaysAllow": false, "holdAnswers": true,
    "agentAnswers24h": 0]
  var m = RightPeople()
  m.show()
  m.peers(.success(try MultiplayerDecode.peers(JSONSerialization.data(withJSONObject: ["ok": true, "peers": [peer]]))))
  m.openThread(nora)
  m.threadRead(.success(MPThread(peerId: nora, displayName: "Nora", items: items)), peerId: nora, at: t0)
  return m
}

private func answered(_ i: Int) -> MPThread.Item {
  MPThread.Item(id: "mpo_\(i)", dir: "out", kind: "ask-agent", quote: "Question number \(i) about the staging deploy?",
                at: t0 - Double(60 - i) * 60_000, state: "answered",
                answer: MPThread.Answer(text: "Answer \(i): it runs on 8443 behind the proxy.", at: t0 - Double(59 - i) * 60_000,
                                        viaAgent: true),
                agent: MPThread.Item.Agent(stage: nil, since: nil))
}

@MainActor private func view(_ m: RightPeople, _ p: Probe) -> some View {
  RightSurfacePeopleView(model: m, now: t0, measured: { p.height = $0 }, fieldBottom: { p.bottom = $0 },
                         zone: TimeZone(identifier: "UTC")!)
    .environment(\.colorScheme, .dark)
}

@MainActor private func settle(_ host: NSView) {
  for _ in 0..<8 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
}

@MainActor @Suite struct PeopleThreadHeightTests {
  @Test func poleNatywneZaznaczaKopiujeIZastepujeFragment() throws {
    let m = try people([answered(1)])
    let draft = "Zażółć 🦉 jutro"
    let ask = RightPeopleAsk(peerId: nora, name: "Nora", text: draft, placeholder: "Message Nora…", editable: true, canAsk: true)
    var changed: [String] = []
    let actions = RightSurfacePeopleActions(editMessage: { id, text in
      #expect(id == nora)
      changed.append(text)
      return text
    })
    let width = SurfaceTokens.peopleMinWidth
    let host = NSHostingView(rootView: RightSurfacePeopleView(model: m, ask: ask, now: t0, width: width, actions: actions))
    let w = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: 600),
                     styleMask: [.borderless], backing: .buffered, defer: true)
    w.contentView = host
    settle(host)
    func find(_ v: NSView) -> PeopleTextView? {
      if let field = v as? PeopleTextView { return field }
      for child in v.subviews { if let f = find(child) { return f } }
      return nil
    }
    let f = try #require(find(host))
    #expect(f.isSelectable && f.isEditable && f.string == draft)
    #expect(w.firstResponder === f)
    #expect(f.bounds.width >= width - PeopleLayout.column - 2 * PeopleLayout.pad - 24)
    let point = f.convert(CGPoint(x: 8, y: 7), to: host.superview)
    let hit = host.hitTest(point)
    #expect(hit === f, "klik \(point), widok \(String(describing: hit)), ramka \(f.bounds)")
    let owl = (draft as NSString).range(of: "🦉")
    f.setSelectedRange(owl)
    host.rootView.askRevision += 1
    settle(host)
    #expect(f.selectedRange() == owl)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    #expect(f.writeSelection(to: board, types: f.writablePasteboardTypes), "typy \(f.writablePasteboardTypes)")
    #expect(board.string(forType: .string) == "🦉")
    f.insertText("tekst", replacementRange: f.selectedRange())
    #expect(changed == ["Zażółć tekst jutro"])
    f.setSelectedRange(NSRange(location: f.string.utf16.count, length: 0))
    f.moveLeftAndModifySelection(nil)
    #expect(f.selectedRange().length == 1)
    f.selectAll(nil)
    #expect(f.selectedRange().length == f.string.utf16.count)
    f.insertText("", replacementRange: f.selectedRange())
    #expect(changed.last == "")
    let newline = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0,
                                                windowNumber: w.windowNumber, context: nil, characters: "\r",
                                                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    f.keyDown(with: newline)
    #expect(changed.last == "\n")
  }

  @Test func krotkaRozmowaPoleNaDoleIPowrotDoMinimum() throws {
    let p = Probe()
    // Pojedynczy dymek zostawia miejsce na dwa wiersze edytora nawet przy dolnej granicy 300 pt.
    let short = try people([MPThread.Item(id: "short", dir: "in", quote: "Thanks", at: t0, state: "answered")])
    let host = NSHostingView(rootView: AnyView(view(short, p)))
    let w = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: SurfaceTokens.peopleWidth, height: 700),
                     styleMask: [.borderless], backing: .buffered, defer: true)
    w.contentView = host
    host.frame = NSRect(x: 0, y: 0, width: SurfaceTokens.peopleWidth, height: 700)
    settle(host)
    #expect(p.height == SurfaceTokens.peopleMinHeight)
    // Pole kończy się przy dolnym marginesie panelu (12 pt), nie zaraz pod ostatnim dymkiem.
    #expect(abs(p.height - p.bottom - PeopleLayout.pad) < 1, "panel \(p.height), dół pola \(p.bottom)")

    let medium = try people([answered(1)])
    host.rootView = AnyView(view(medium, p))
    settle(host)
    let singleAnswerHeight = p.height
    #expect((SurfaceTokens.peopleMinHeight..<SurfaceTokens.peopleMaxHeight).contains(singleAnswerHeight))
    #expect(abs(p.height - p.bottom - PeopleLayout.pad) < 1)

    let long = try people((1...20).map(answered))
    host.rootView = AnyView(view(long, p))
    settle(host)
    #expect(p.height > singleAnswerHeight)
    #expect(abs(p.height - p.bottom - PeopleLayout.pad) < 1)

    host.rootView = AnyView(view(short, p))
    settle(host)
    #expect(p.height == SurfaceTokens.peopleMinHeight)
    #expect(abs(p.height - p.bottom - PeopleLayout.pad) < 1)
  }
}
