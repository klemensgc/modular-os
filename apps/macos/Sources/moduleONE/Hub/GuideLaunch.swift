// Pole przewodnika (+) i to, co dzieje się dopiero po kliknięciu „Start” w tym polu (WP-SUPERAGENT-CC §2.2).
//   · `field(for:)` — sam odczyt (czy folder `~/modularOS-guide` istnieje); nic nie zakłada i nie zapisuje;
//   · `run` — po „Start”: folder i skill (`AgentGuideSkill.install`; wariant ze skillem notatek tylko wtedy, gdy człowiek
//     zgodził się na odczyt dawnych promptów i odczyt się powiódł), potem `POST /api/superagent/session {from:"start"}`
//     z promptem pola, gdy to jeden z promptów zamkniętej listy trasy (inaczej bez promptu: sesja się otwiera, a człowiek
//     pisze w niej sam). Sesję dnia otwiera usługa: Terminal.app, `--permission-mode manual`, profil `superagent`.
//     Aplikacja nie wysyła trybu ani polecenia. Wynik to odpowiedź trasy albo prawdziwe zdanie o porażce.
// Log tylko klasami, bez ścieżek.
import AppKit
import MOCore

/// Prośba o otwarcie pola przewodnika: katalog domowy, ścieżki notatek (tylko po zgodzie i udanym odczycie) i tekst
/// pola (nil = `AgentGuideSkill.prompt`). Tekst prośby stoi w polu jak prompt przewodnika: Enter przy nim nic nie robi,
/// sesja rusza dopiero po „Start”.
struct GuideLaunchRequest: Equatable {
  var home: String
  var notes: NotesPaths?
  var prompt: String? = nil
}

enum GuideLaunch {
  /// Źródło skilla w paczce: `Contents/Resources/Skills/modularos-guide` z jednym plikiem `SKILL.md` (przy uruchomieniu
  /// z `.build/` — ze zmiennej).
  static var skillSource: () -> String? = {
    let fm = FileManager.default
    if let r = Bundle.main.resourcePath {
      let p = (r as NSString).appendingPathComponent("Skills/\(AgentGuideSkill.name)")
      if fm.fileExists(atPath: p + "/SKILL.md") { return p }
    }
    if let d = ProcessInfo.processInfo.environment["MO_GUIDE_SKILL_DIR"], fm.fileExists(atPath: d + "/SKILL.md") { return d }
    return nil
  }

  /// Pole przewodnika dla prośby: napis folderu i zdania pod polem (sam odczyt dysku).
  static func field(for r: GuideLaunchRequest, fm: FileManager = .default) -> WidgetPlusGuide {
    let folder = AgentGuideSkill.folder(home: r.home)
    var dir: ObjCBool = false
    let exists = fm.fileExists(atPath: folder, isDirectory: &dir) && dir.boolValue
    return WidgetPlusGuide(prompt: r.prompt ?? AgentGuideSkill.prompt,
                           folderLabel: exists ? AgentGuideCopy.folderExisting : AgentGuideCopy.folderNew,
                           note: exists ? AgentGuideCopy.noteExisting : AgentGuideCopy.noteNew,
                           warning: nil)
  }

  /// Folder i skill w folderze przewodnika (synchronicznie). Błąd = zdanie do pokazania pod polem.
  /// Od 2.10.0 bez hooka strażnika w folderze: hook stoi w profilu sesji dnia w usłudze (`superagent-session.ts`).
  static func install(_ r: GuideLaunchRequest, fm: FileManager = .default) -> Result<AgentGuideInstall, WidgetPlusGuideFailure> {
    guard let src = skillSource() else { log("guide.launch no-source"); return .failure(.init(AgentGuideCopy.noSkill)) }
    var notes: AgentGuideNotes?
    if let p = r.notes, let ns = NotesTerminal.skillSource() {
      notes = AgentGuideNotes(source: ns, paths: p, node: NotesTerminal.node())
    }
    do {
      let i = try AgentGuideSkill.install(source: src, folder: AgentGuideSkill.folder(home: r.home), notes: notes,
                                            home: r.home, fm: fm)
      log("guide.launch installed notes=\(i.notesSkillDir == nil ? 0 : 1)")
      return .success(i)
    } catch AgentGuideError.foreignSettings {
      log("guide.launch foreign-settings")
      return .failure(.init(AgentGuideCopy.foreignSettings))
    } catch NotesSkillError.badPaths {
      log("guide.launch bad-folder")
      return .failure(.init(AgentGuideCopy.badFolder))
    } catch NotesSkillError.noSource {
      log("guide.launch no-source")
      return .failure(.init(AgentGuideCopy.noSkill))
    } catch {
      log("guide.launch install-failed")
      return .failure(.init(AgentGuideCopy.installFailed))
    }
  }

  /// Po „Start”: instalacja, potem `POST /api/superagent/session {from:"start"}`. `prompt` = tekst pola (do trasy tylko
  /// z zamkniętej listy). `done` z wynikiem (wątek dowolny; sterownik oddaje go na wątek główny).
  static func run(_ r: GuideLaunchRequest, prompt: String? = nil, poster: DaemonPoster,
                  done: @escaping @Sendable (Result<SuperagentSessionReply, WidgetPlusGuideFailure>) -> Void) {
    switch install(r) {
    case .success: break
    case let .failure(e): return done(.failure(e))
    }
    let p = prompt ?? r.prompt ?? AgentGuideSkill.prompt
    let req = SuperagentSessionRequest(from: .start, prompt: SuperagentSessionClient.prompts.contains(p) ? p : nil)
    SuperagentSessionClient.open(req, poster: poster) { res in
      switch res {
      case let .success(reply):
        log("guide.launch session=\(reply.result.rawValue)")
        done(.success(reply))
      case let .failure(f):
        log("guide.launch session-failed")
        done(.failure(.init(SuperagentSessionClient.sentence(f))))
      }
    }
  }
}
