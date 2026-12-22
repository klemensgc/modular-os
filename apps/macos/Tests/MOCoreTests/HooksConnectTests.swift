// „Connect · podgląd · Undo” w Settings › Agents (WP-3.0 §8): pierwszy klik niczego nie zapisuje, zapis idzie tylko
// z wartością z podglądu, a odmowa i brak usługi kończą się jednym zdaniem. Oraz jeden wiersz podłączenia przy wcięciu.
import Foundation
import Testing
@testable import MOCore

private let shaA = String(repeating: "a", count: 64)
private let shaB = String(repeating: "b", count: 64)

private func doc(_ r: HooksResult, _ expect: String? = nil, _ files: [HooksFile] = [], error: DaemonCLIErrorInfo? = nil) -> HooksDocument {
  HooksDocument(command: .install, result: r, exitCode: 0, expect: expect, files: files, error: error)
}

private let hooksPreview = doc(.preview, shaA, [
  HooksFile(target: "claude", path: NSHomeDirectory() + "/.claude/settings.json", status: .change, diff: "+ hook",
            changes: HooksFileChanges(added: ["Stop", "Notification"], foreignKept: 1)),
])
private let linkPreview = doc(.preview, shaB, [HooksFile(target: "command", path: NSHomeDirectory() + "/.local/bin/modularos-app", status: .new)])

@Suite struct HooksConnectTests {
  @Test func connectNajpierwPokazujeAPotemZapisujeTylkoToCoPokazal() {
    var f = HooksConnectFlow()
    #expect(f.handle(.connect) == [.preview] && f.busy)
    #expect(f.handle(.connect).isEmpty, "drugi klik w trakcie nic")
    #expect(f.handle(.previewed(hooks: .success(hooksPreview), link: .success(linkPreview))).isEmpty, "podgląd niczego nie zapisuje")
    guard case let .preview(p) = f.phase else { Issue.record("\(f.phase)"); return }
    #expect(p.lines == ["~/.claude/settings.json: 2 entries, your own hooks stay",
                        "~/.local/bin/modularos-app: the modularos-app command"])
    #expect(f.handle(.confirm) == [.installHooks(expect: shaA)])
    #expect(f.handle(.hooksInstalled(.success(doc(.installed)))) == [.installLink(expect: shaB), .recheck])
    #expect(f.handle(.linkInstalled(.success(doc(.installed)))) == [.gesture(true), .recheck])
    #expect(f.phase == .done(HooksConnectFlow.Copy.connected))
  }

  @Test func anulowanieIStanNaMiejscuNicNieZapisuja() {
    var f = HooksConnectFlow()
    _ = f.handle(.connect)
    _ = f.handle(.previewed(hooks: .success(hooksPreview), link: .success(linkPreview)))
    #expect(f.handle(.cancel).isEmpty && f.phase == .idle)
    #expect(f.handle(.confirm).isEmpty, "bez podglądu nie ma zapisu")
    _ = f.handle(.connect)
    #expect(f.handle(.previewed(hooks: .success(doc(.unchanged, shaA)), link: .success(doc(.unchanged, shaB)))) == [.gesture(true), .recheck])
    #expect(f.phase == .done(HooksConnectFlow.Copy.inPlace))
  }

  @Test func odmowaIBrakUslugiToJednoZdanie() {
    var f = HooksConnectFlow()
    _ = f.handle(.connect)
    _ = f.handle(.previewed(hooks: .failure(.launchFailed("x")), link: .success(linkPreview)))
    #expect(f.phase == .failed("The agents service is not available yet. Wait a moment, then try again."))
    // Hooki zapisane, polecenie nie: zdanie mówi, co jest, a czego nie ma.
    _ = f.handle(.connect)
    _ = f.handle(.previewed(hooks: .success(hooksPreview), link: .success(linkPreview)))
    _ = f.handle(.confirm)
    _ = f.handle(.hooksInstalled(.success(doc(.installed))))
    #expect(f.handle(.linkInstalled(.success(doc(.error)))) == [.recheck])
    #expect(f.phase == .failed(HooksConnectFlow.Copy.linkMissing + " " + HooksConnectFlow.Copy.refused))
    // Undo: znacznik „założone kliknięciem” schodzi tylko, gdy polecenie naprawdę zdjęto.
    #expect(f.handle(.undo) == [.uninstall])
    #expect(f.handle(.undone(hooks: .success(doc(.uninstalled)), link: .success(doc(.uninstalled)))) == [.gesture(false), .recheck])
    #expect(f.phase == .done(HooksConnectFlow.Copy.removed))
  }

  @Test func przyWcieciuJednaRzeczNaraz() {
    #expect(NotchSetup.pick(chooseFirst: true, hooks: .missing, reports: true) == .useThisApp)
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .missing, reports: true) == .connect)
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .missing, restart: true, plugin: true, askTeam: true, reports: true) == .connect)
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .current, restart: true, plugin: true, askTeam: true, reports: true) == .restart)
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .current, plugin: true, askTeam: true, reports: true) == .plugin)
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .current, askTeam: true, reports: true) == .askTeam)
    #expect(NotchSetup.pick(chooseFirst: false, hooks: .current, reports: true) == .reports)
    for h in [HooksState.current, .outdated, .skipped, nil] {
      #expect(NotchSetup.pick(chooseFirst: false, hooks: h, reports: false) == nil)
    }
  }
}
