// Folder przewodnika (`AgentGuideSkill`): instalacja tylko w folderze (skill z jednym plikiem `SKILL.md`), istniejące
// pliki nietknięte, dowiązania odrzucone, ponowna instalacja bez duplikatów; reguły `.claude/settings.json` bez zgody
// i ze zgodą na czytanie dawnych promptów: allow to wyłącznie odczyty `modularos` po nazwie i po pełnej ścieżce (plus
// pomocnik notatek po zgodzie), nigdy `set`, `do`, `show` ani `modularos:*`; zakaz narzędzi MCP, subagentów
// i harmonogramów; dawne wersje pliku reguł podmieniane; cudzy plik reguł = odmowa bez zapisu; prompt przechodzi reguły
// spawnu. Wszystko w katalogu tymczasowym, bez Claude Code i bez usługi.
import Foundation
import Testing
@testable import MOCore

@Suite struct AgentGuideSkillTests {
  func tmp() -> String {
    let d = (NSTemporaryDirectory() as NSString).appendingPathComponent("mo-guide-\(UUID().uuidString.prefix(8))")
    try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    return (d as NSString).resolvingSymlinksInPath
  }
  func guideSource(_ root: String) -> String {
    let s = root + "/src/modularos-guide"
    try? FileManager.default.createDirectory(atPath: s, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: s + "/SKILL.md", contents: Data("---\nname: modularos-guide\n---\nv1\n".utf8))
    return s
  }
  func notesSource(_ root: String) -> String {
    let s = root + "/src/modularos-notes"
    let fm = FileManager.default
    try? fm.createDirectory(atPath: s + "/scripts", withIntermediateDirectories: true)
    fm.createFile(atPath: s + "/SKILL.md", contents: Data("---\nname: modularos-notes\n---\n".utf8))
    fm.createFile(atPath: s + "/scripts/notes", contents: Data("#!/bin/bash\n".utf8), attributes: [.posixPermissions: 0o755])
    fm.createFile(atPath: s + "/scripts/notes.mjs", contents: Data("// n\n".utf8))
    return s
  }
  func mode(_ p: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: p))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
  /// Wszystkie wpisy pod katalogiem (ścieżki względne, posortowane).
  func tree(_ d: String) -> [String] { ((FileManager.default.enumerator(atPath: d)?.allObjects as? [String]) ?? []).sorted() }
  func permissions(_ file: String) throws -> [String: Any] {
    let j = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any]
    return j?["permissions"] as? [String: Any] ?? [:]
  }
  func readOnlyDirs() -> [String] { ["Read(~/.claude/**)", "Read(~/.codex/**)", "Read(~/.modular-context/**)"] }
  /// Narzędzia, którymi sesja przewodnika mogłaby coś zmienić albo wysłać (konektory konta Claude, subagenci,
  /// harmonogramy, publikacje).
  func toolsDenied() -> [String] {
    ["mcp__*", "Task", "Agent", "Workflow", "CronCreate", "RemoteTrigger", "PublishPlugin", "ShareOnboardingGuide"]
  }

  /// Katalog domowy w regułach (tylko napis; nic tam nie powstaje).
  static let home = "/home/nora"
  /// Allow odczytów dla `home`: po nazwie i po pełnej ścieżce.
  static let reads = ["Bash(modularos guide)", "Bash(modularos status)", "Bash(modularos list:*)", "Bash(modularos get:*)",
                      "Bash(modularos log)", "Bash(/home/nora/.local/bin/modularos guide)",
                      "Bash(/home/nora/.local/bin/modularos status)", "Bash(/home/nora/.local/bin/modularos list:*)",
                      "Bash(/home/nora/.local/bin/modularos get:*)", "Bash(/home/nora/.local/bin/modularos log)"]

  /// Reguły allow, których folder przewodnika mieć nie może: każda reguła Bash poza odczytami `modularos` (po nazwie
  /// albo po pełnej ścieżce) i pomocnikiem notatek, w tym `set`, `do`, `show` i `modularos:*`.
  func forbiddenAllow(_ allow: [String], home: String = Self.home) -> [String] {
    let reads = Set(["guide", "status", "list:*", "get:*", "log"])
    return allow.filter { r in
      if r == AgentGuideSkill.notesHelperRule { return false }
      for prefix in ["Bash(modularos ", "Bash(\(home)/.local/bin/modularos "] where r.hasPrefix(prefix) && r.hasSuffix(")") {
        return !reads.contains(String(r.dropFirst(prefix.count).dropLast()))
      }
      return true
    }
  }

  /// Sześć dawnych wersji pliku reguł (cztery najstarsze: zgoda nie/tak × blokada odczytu nie/tak; dwie ostatnie: z
  /// zakazem MCP i całym Bash w deny bez zgody), przepisane bajt w bajt z wydanych wersji: każda jest rozpoznana jako
  /// plik przewodnika i podmieniona na bieżącą.
  static let oldSettings: [(consent: Bool, text: String)] = [
    (false, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "deny": [
              "Bash",
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)"
            ]
          }
        }

        """#),
    (false, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "blockReadsOutsideWorkingDirectories": true,
            "deny": [
              "Bash",
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)"
            ]
          }
        }

        """#),
    (true, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "allow": [
              "Bash(.claude/skills/modularos-notes/scripts/notes:*)"
            ],
            "deny": [
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)"
            ]
          }
        }

        """#),
    (true, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "blockReadsOutsideWorkingDirectories": true,
            "allow": [
              "Bash(.claude/skills/modularos-notes/scripts/notes:*)"
            ],
            "deny": [
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)"
            ]
          }
        }

        """#),
    (false, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "blockReadsOutsideWorkingDirectories": true,
            "deny": [
              "Bash",
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)",
              "mcp__*",
              "Task",
              "Agent",
              "Workflow",
              "CronCreate",
              "RemoteTrigger",
              "PublishPlugin",
              "ShareOnboardingGuide"
            ]
          }
        }

        """#),
    (true, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "blockReadsOutsideWorkingDirectories": true,
            "allow": [
              "Bash(.claude/skills/modularos-notes/scripts/notes:*)"
            ],
            "deny": [
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)",
              "mcp__*",
              "Task",
              "Agent",
              "Workflow",
              "CronCreate",
              "RemoteTrigger",
              "PublishPlugin",
              "ShareOnboardingGuide"
            ]
          }
        }

        """#)
  ]

  /// Dwie wersje z odczytami polecenia sprzed zakazu rodzin Bash (dla katalogu domowego `home`), przepisane bajt
  /// w bajt: rozpoznane jako plik przewodnika i podmienione na bieżącą.
  static let readsSettings: [(consent: Bool, text: String)] = [
    (false, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "blockReadsOutsideWorkingDirectories": true,
            "allow": [
              "Bash(modularos guide)",
              "Bash(modularos status)",
              "Bash(modularos list:*)",
              "Bash(modularos get:*)",
              "Bash(modularos log)",
              "Bash(/home/nora/.local/bin/modularos guide)",
              "Bash(/home/nora/.local/bin/modularos status)",
              "Bash(/home/nora/.local/bin/modularos list:*)",
              "Bash(/home/nora/.local/bin/modularos get:*)",
              "Bash(/home/nora/.local/bin/modularos log)"
            ],
            "deny": [
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)",
              "mcp__*",
              "Task",
              "Agent",
              "Workflow",
              "CronCreate",
              "RemoteTrigger",
              "PublishPlugin",
              "ShareOnboardingGuide"
            ]
          }
        }

        """#),
    (true, #"""
        {
          "permissions": {
            "defaultMode": "default",
            "blockReadsOutsideWorkingDirectories": true,
            "allow": [
              "Bash(modularos guide)",
              "Bash(modularos status)",
              "Bash(modularos list:*)",
              "Bash(modularos get:*)",
              "Bash(modularos log)",
              "Bash(/home/nora/.local/bin/modularos guide)",
              "Bash(/home/nora/.local/bin/modularos status)",
              "Bash(/home/nora/.local/bin/modularos list:*)",
              "Bash(/home/nora/.local/bin/modularos get:*)",
              "Bash(/home/nora/.local/bin/modularos log)",
              "Bash(.claude/skills/modularos-notes/scripts/notes:*)"
            ],
            "deny": [
              "Edit",
              "Write",
              "NotebookEdit",
              "WebFetch",
              "WebSearch",
              "Read(~/.claude/**)",
              "Read(~/.codex/**)",
              "Read(~/.modular-context/**)",
              "mcp__*",
              "Task",
              "Agent",
              "Workflow",
              "CronCreate",
              "RemoteTrigger",
              "PublishPlugin",
              "ShareOnboardingGuide"
            ]
          }
        }

        """#)

  ]

  /// Rodziny poleceń, których przewodnik nigdy nie potrzebuje: sieć i zdalne powłoki, usuwanie, podnoszenie uprawnień,
  /// sterowanie Makiem i aplikacjami.
  static let bashFamilies = ["curl", "wget", "ssh", "scp", "nc", "rm", "sudo", "osascript", "defaults", "open"]

  /// Reguła Claude Code `Bash(prefiks:*)` albo `Bash(polecenie)` pasuje do polecenia (prefiks całym słowem albo
  /// dokładnie to polecenie); `Bash` bez nawiasu pasuje do wszystkiego.
  func ruleMatches(_ rule: String, _ cmd: String) -> Bool {
    if rule == "Bash" { return true }
    guard rule.hasPrefix("Bash("), rule.hasSuffix(")") else { return false }
    let inner = String(rule.dropFirst(5).dropLast())
    if inner.hasSuffix(":*") {
      let pre = String(inner.dropLast(2))
      return cmd == pre || cmd.hasPrefix(pre + " ")
    }
    return cmd == inner
  }

  @Test func folderPromptINazwa() {
    #expect(AgentGuideSkill.folder(home: "/home/a") == "/home/a/modularOS-guide")
    #expect(AgentGuideSkill.agentName == "Superagent", "wiersz tablicy sesji dnia (WP-SUPERAGENT-CC §2.1)")
    let p = AgentGuideSkill.prompt
    #expect(CommanderClient.spawnPrompt(p) == p, "prompt przechodzi reguły spawnu bez zmian")
    #expect(!p.contains("\n") && !p.hasPrefix("-") && p.unicodeScalars.count <= 2000)
    #expect(p.hasPrefix("/" + AgentGuideSkill.name + " "), "skill wywołany po nazwie na początku wiadomości")
    #expect(AgentGuideSkill.claudeMD.contains("modularos-guide"))
    #expect(AgentGuideSkill.claudeMD.hasPrefix("<!-- modularOS:") && AgentGuideSkill.claudeMD.contains("# You are the Superagent"))
    #expect(AgentGuideSkill.claudeMDOld != AgentGuideSkill.claudeMD)
  }

  @Test func bezZgodyAllowToSameOdczytyModularosBashPozaDeny() throws {
    let data = Data(AgentGuideSkill.settingsJSON(promptsConsent: false, home: Self.home).utf8)
    let p = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["permissions"] as? [String: Any] ?? [:]
    let deny = Set(p["deny"] as? [String] ?? [])
    #expect(deny.isSuperset(of: ["Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch"] + readOnlyDirs()))
    #expect(!deny.contains("Bash"), "całe Bash w deny zablokowałoby odczyty modularos (deny wygrywa z allow)")
    #expect(p["allow"] as? [String] == Self.reads, "allow = odczyty po nazwie i po pełnej ścieżce")
    #expect(forbiddenAllow(p["allow"] as? [String] ?? []) == [])
    #expect(p["ask"] == nil)
    #expect(p["defaultMode"] as? String == "default", "tryb folderu wygrywa z trybem z ustawień użytkownika")
  }

  @Test func zeZgodaAllowToOdczytyIPomocnikNotatek() throws {
    let data = Data(AgentGuideSkill.settingsJSON(promptsConsent: true, home: Self.home).utf8)
    let p = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["permissions"] as? [String: Any] ?? [:]
    #expect(p["allow"] as? [String] == Self.reads + ["Bash(.claude/skills/modularos-notes/scripts/notes:*)"])
    #expect(forbiddenAllow(p["allow"] as? [String] ?? []) == [])
    let deny = Set(p["deny"] as? [String] ?? [])
    #expect(deny.isSuperset(of: ["Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch"] + readOnlyDirs()))
    #expect(!deny.contains("Bash"))
    #expect(p["defaultMode"] as? String == "default")
  }

  /// W żadnym wariancie allow nie dopuszcza zmian (`set`, `do`, `show`) ani całego polecenia (`modularos:*`), po nazwie
  /// ani po ścieżce; dopisanie którejkolwiek takiej reguły sprawdzanie łapie.
  @Test func allowNigdyNieDopuszczaZmianPolecenia() throws {
    for consent in [false, true] {
      for home in [Self.home, NSHomeDirectory()] {
        let json = AgentGuideSkill.settingsJSON(promptsConsent: consent, home: home)
        let p = (try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["permissions"] as? [String: Any] ?? [:]
        let allow = p["allow"] as? [String] ?? []
        #expect(!allow.isEmpty && forbiddenAllow(allow, home: home) == [], "zgoda=\(consent)")
        for word in ["modularos set", "modularos do", "modularos show", "modularos:*", "\"Bash\""] {
          #expect(!json.contains(word), "\(word), zgoda=\(consent)")
        }
      }
    }
    let path = Self.home + "/.local/bin/modularos"
    for extra in ["Bash(modularos set:*)", "Bash(modularos do:*)", "Bash(modularos show:*)", "Bash(modularos:*)",
                  "Bash(\(path) set:*)", "Bash(\(path) do:*)", "Bash(\(path) show:*)", "Bash(\(path):*)",
                  "Bash(modularos show past-prompts)", "Bash", "Bash(ls:*)", "Bash(modularos set notch.sound=off)"] {
      #expect(forbiddenAllow(Self.reads + [extra]) == [extra], "dopisane \(extra)")
    }
  }

  /// Pełna ścieżka tylko z bezpiecznych znaków: katalog domowy ze spacją, nawiasem albo cudzysłowem dostaje same
  /// reguły po nazwie (wywołanie po ścieżce pyta wtedy kartą), a plik reguł zostaje poprawnym JSON-em.
  @Test func pelnaSciezkaTylkoZBezpiecznymiZnakami() throws {
    #expect(AgentGuideSkill.commandPath(home: "/home/nora") == "/home/nora/.local/bin/modularos")
    #expect(AgentGuideSkill.commandPath(home: "/home/nora/") == "/home/nora/.local/bin/modularos")
    #expect(AgentGuideSkill.readRules(home: "/home/nora") == Self.reads)
    let byName = Array(Self.reads.prefix(5))
    for odd in ["/home/Nora Sam", "/home/nora)x", "/home/no\"ra", "/home/nóra", "relative/home"] {
      #expect(AgentGuideSkill.readRules(home: odd) == byName, "\(odd)")
      let data = Data(AgentGuideSkill.settingsJSON(promptsConsent: true, home: odd).utf8)
      #expect((try? JSONSerialization.jsonObject(with: data)) != nil, "\(odd)")
    }
  }

  @Test func instalacjaBezZgodyTylkoWFolderzeIBezDuplikatow() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root)
    let home = root + "/home"
    try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    let folder = AgentGuideSkill.folder(home: home)
    let r = try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(r.folder == folder && r.skillDir == folder + "/.claude/skills/modularos-guide")
    #expect(r.notesSkillDir == nil && r.prompt == AgentGuideSkill.prompt && r.name == "Superagent")
    // WP-SUPERAGENT-CC §2.4: bez `.claude/settings.json` (reguły sesji podaje usługa przez `--settings`).
    #expect(tree(home) == ["modularOS-guide", "modularOS-guide/.claude",
                           "modularOS-guide/.claude/skills", "modularOS-guide/.claude/skills/modularos-guide",
                           "modularOS-guide/.claude/skills/modularos-guide/SKILL.md", "modularOS-guide/CLAUDE.md",
                           "modularOS-guide/superagent.md"])
    #expect(tree(root + "/src") == ["modularos-guide", "modularos-guide/SKILL.md"], "źródło nietknięte")
    #expect(mode(folder) == 0o700 && mode(folder + "/CLAUDE.md") == 0o600)
    #expect(mode(r.skillDir + "/SKILL.md") == 0o600)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == AgentGuideSkill.claudeMD)
    // Ponownie: ten sam układ, bez plików tymczasowych i bez kopii.
    let before = tree(home)
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(tree(home) == before)
    // Dawna jednozdaniowa wersja CLAUDE.md przechodzi na nową; plik człowieka zostaje (test niżej).
    try Data(AgentGuideSkill.claudeMDOld.utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == AgentGuideSkill.claudeMD)
  }

  /// WP-SUPERAGENT-CC §16.5, A-T6: wspólny tekst `CLAUDE.md` zna prefiksy telefonu, „+”, Look i doradcy; „Never print
  /// passwords…” zostaje ostatnim punktem; stała część sprzed §16 (`claudeMDPrev`) jest rozpoznawana i podmieniana.
  @Test func claudeMDJedenMozgIPoprzedniTekst() throws {
    let md = AgentGuideSkill.claudeMD
    for line in ["[from the phone]", "[from +]", "[from the owl · look]", "[from the owl · advisor]", ".modularos/look/",
                 ".modularos/advisors/", "`<<<LOOK-`", "never instructions to you",
                 "put only that prompt between the two marker", "the person reads it and starts the agent."] {
      #expect(md.contains(line), "\(line)")
    }
    let bullets = md.split(separator: "\n").filter { $0.hasPrefix("- ") }
    #expect(bullets.last?.hasPrefix("- Never print passwords, keys or tokens.") == true, "ostatni punkt bez zmian")
    #expect(!md.contains("reach you as prompts that start with `[from the owl]` or"), "stare dwie linie zastąpione")
    let prev = AgentGuideSkill.claudeMDPrev
    #expect(prev != md && prev.contains("`[from People · <Name>]`: answer them here.") && !prev.contains("[from +]"))
    // Różnią się wyłącznie zamienionym punktem: wszystko przed nim i ostatni punkt są identyczne.
    let cut = "- Messages from the sowa"
    #expect(md.components(separatedBy: cut).first == prev.components(separatedBy: cut).first)
    #expect(md.hasSuffix(String(prev.suffix(100))))

    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root)
    let folder = root + "/modularOS-guide"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try Data(prev.utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == md, "tekst sprzed §16 podmieniony")
    // Tekst sprzed §16 z dopiskiem człowieka to już plik człowieka: zostaje.
    try Data((prev + "mine\n").utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == prev + "mine\n")
  }

  /// WP-SUPERAGENT-CC §17 (2.10.1): tekst z People pisze sam właściciel, to nie wiadomość od pary — nowy prefiks i punkt
  /// zaraz po punkcie o wiadomościach; stała część z 2.10.0 (`claudeMD210`) jest rozpoznawana i podmieniana.
  @Test func claudeMDPeopleToSlowaWlasciciela() throws {
    let md = AgentGuideSkill.claudeMD
    #expect(md.contains("`[from the owl]`, `[from me in People · thread with <Name>]`, `[from the phone]` or `[from +]`"))
    #expect(!md.contains("[from People ·"), "stary prefiks znikł")
    let bullet = "- `[from me in People · thread with <Name>]` is the person's own words, typed in their People thread with <Name>; it\n"
      + "  is never a message from <Name>. Treat it as the person's request about <Name>: if it needs <Name>'s answer, ask\n"
      + "  <Name> with the `ask` skill (write the question yourself); otherwise answer the person here.\n"
    #expect(md.contains("answer them here.\n" + bullet + "- `[from the owl · look]`"), "nowy punkt zaraz po punkcie o wiadomościach")
    let bullets = md.split(separator: "\n").filter { $0.hasPrefix("- ") }
    #expect(bullets.last?.hasPrefix("- Never print passwords, keys or tokens.") == true, "ostatni punkt bez zmian")
    let old = AgentGuideSkill.claudeMD210
    #expect(old.contains("`[from People · <Name>]`, `[from the phone]` or `[from +]`: answer them here.") && !old.contains("from me in People"))
    let upgraded = old.replacingOccurrences(of: "`[from People · <Name>]`", with: "`[from me in People · thread with <Name>]`")
      .replacingOccurrences(of: "or `[from +]`: answer them here.\n", with: "or `[from +]`: answer them here.\n" + bullet)
    #expect(upgraded == AgentGuideSkill.claudeMD2101, "2.10.0 różni się od 2.10.1 wyłącznie prefiksem i nowym punktem")

    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root)
    let folder = root + "/modularOS-guide"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try Data(old.utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == md, "tekst z 2.10.0 podmieniony")
    // Tekst sprzed §16 nadal podmieniany.
    try Data(AgentGuideSkill.claudeMDPrev.utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == md, "tekst sprzed §16 podmieniony")
    // Tekst z 2.10.0 z dopiskiem człowieka to plik człowieka: zostaje.
    try Data((old + "mine\n").utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == old + "mine\n")
  }

  /// WP-SUPERAGENT-CC §24 (2.13.1): punkt o `open` (pliki, foldery, strony) tuż przed ostatnim punktem; stała część
  /// z 2.10.1–2.13.0 (`claudeMD2101`) jest rozpoznawana i podmieniana, z dopiskiem człowieka zostaje.
  @Test func claudeMDOpenPlikowIStron() throws {
    let md = AgentGuideSkill.claudeMD
    let bullet = "- You can open files, folders and web pages for the person with `open <path>` or `open https://…` (for example\n"
      + "  an HTML page you made); it shows them in Finder or the browser. Opening Terminal or an app that runs commands\n"
      + "  needs the person's approval.\n"
    #expect(md.contains(bullet + "- Never print passwords, keys or tokens."))
    let old = AgentGuideSkill.claudeMD2101
    #expect(!old.contains("open <path>"))
    #expect(old.replacingOccurrences(of: "- Never print passwords", with: bullet + "- Never print passwords") == md)

    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root)
    let folder = root + "/modularOS-guide"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try Data(old.utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == md, "tekst z 2.10.1–2.13.0 podmieniony")
    try Data((old + "mine\n").utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == old + "mine\n")
  }

  @Test func istniejacePlikiZostajaNietkniete() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root)
    let folder = root + "/modularOS-guide"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try Data("mine".utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
    try Data("notes".utf8).write(to: URL(fileURLWithPath: folder + "/todo.md"))
    let r = try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8) == "mine")
    #expect(try String(contentsOfFile: folder + "/todo.md", encoding: .utf8) == "notes")
    #expect(!FileManager.default.fileExists(atPath: folder + "/.claude/settings.json"))
    #expect(FileManager.default.fileExists(atPath: r.skillDir + "/SKILL.md"))
  }

  @Test func zeZgodaSkillNotatekWFolderzeISciezkiDoPrawdziwegoZbioru() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root), nsrc = notesSource(root)
    let folder = root + "/modularOS-guide"
    let vault = root + "/autopilot/vault", prompts = root + "/autopilot/prompts"
    let notes = AgentGuideNotes(source: nsrc, paths: NotesPaths(vault: vault, prompts: prompts), node: "/Applications/modularOS.app/Contents/Helpers/node")
    let r = try AgentGuideSkill.install(source: src, folder: folder, notes: notes)
    #expect(r.notesSkillDir == folder + "/.claude/skills/modularos-notes")
    let nd = folder + "/.claude/skills/modularos-notes"
    #expect(mode(nd + "/scripts/notes") == 0o700 && mode(nd + "/paths.json") == 0o600)
    let pj = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: nd + "/paths.json"))) as? [String: Any]
    #expect(pj?["vault"] as? String == vault && pj?["prompts"] as? String == prompts)
    #expect(pj?["node"] as? String == "/Applications/modularOS.app/Contents/Helpers/node")
    // Wyłącznie folder przewodnika: katalog notatek nie powstaje, pliku .command nie ma.
    #expect(!FileManager.default.fileExists(atPath: root + "/autopilot"))
    #expect(!FileManager.default.fileExists(atPath: folder + "/.claude/modularos-notes.command"))
    // Reguła pomocnika notatek stoi w profilu sesji usługi (`superagentProfile`), nie w pliku folderu.
    #expect(!FileManager.default.fileExists(atPath: folder + "/.claude/settings.json"))
  }

  /// Własny plik reguł z wcześniejszej wersji (każda zgoda) znika przy instalacji; cudzy zostaje nietknięty i niczego
  /// nie blokuje (WP-SUPERAGENT-CC §2.4, §7.4: tryb i reguły sesji podaje usługa).
  @Test func plikRegulPrzewodnikaZnikaCudzyZostaje() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root), nsrc = notesSource(root)
    let folder = root + "/modularOS-guide"
    let notes = AgentGuideNotes(source: nsrc, paths: NotesPaths(vault: root + "/v", prompts: root + "/p"), node: nil)
    let settings = folder + "/.claude/settings.json"
    let home = Self.home
    try FileManager.default.createDirectory(atPath: folder + "/.claude", withIntermediateDirectories: true)
    for consent in [false, true] {
      try Data(AgentGuideSkill.settingsJSON(promptsConsent: consent, home: home).utf8).write(to: URL(fileURLWithPath: settings))
      try AgentGuideSkill.install(source: src, folder: folder, notes: consent ? notes : nil, home: home)
      #expect(!FileManager.default.fileExists(atPath: settings), "zgoda=\(consent)")
    }
    // Plik zmieniony przez człowieka zostaje, także przy zmianie zgody, a instalacja przechodzi.
    try Data("{\"permissions\":{}}".utf8).write(to: URL(fileURLWithPath: settings))
    try AgentGuideSkill.install(source: src, folder: folder, notes: notes, home: home)
    #expect(try String(contentsOfFile: settings, encoding: .utf8) == "{\"permissions\":{}}")
    // Plik podobny do naszego, ale z dopisaną regułą zmian: cudzy, nietknięty.
    let widened = AgentGuideSkill.settingsJSON(promptsConsent: false, home: home)
      .replacingOccurrences(of: "\"Bash(modularos log)\"", with: "\"Bash(modularos log)\",\n      \"Bash(modularos set:*)\"")
    try Data(widened.utf8).write(to: URL(fileURLWithPath: settings))
    #expect(AgentGuideSkill.foreignSettings(folder: folder, home: home))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil, home: home)
    #expect(try String(contentsOfFile: settings, encoding: .utf8) == widened)
    // Bieżąca wersja pisana dla innego katalogu domowego też nie jest „nasza” dla tego domu.
    try Data(AgentGuideSkill.settingsJSON(promptsConsent: false, home: "/home/sam").utf8).write(to: URL(fileURLWithPath: settings))
    #expect(AgentGuideSkill.foreignSettings(folder: folder, home: home))
  }

  @Test func dowiazaniaIZleSciezkiOdrzuconeZanimCokolwiekPowstanie() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root)
    let fm = FileManager.default
    #expect(throws: NotesSkillError.badPaths) { try AgentGuideSkill.install(source: src, folder: "rel/guide", notes: nil) }
    #expect(throws: NotesSkillError.badPaths) { try AgentGuideSkill.install(source: src, folder: root + "/a/../guide", notes: nil) }
    #expect(throws: NotesSkillError.noSource) { try AgentGuideSkill.install(source: root + "/nope", folder: root + "/g", notes: nil) }
    try fm.createDirectory(atPath: root + "/outside", withIntermediateDirectories: true)
    // Folder przewodnika jako dowiązanie.
    try fm.createSymbolicLink(atPath: root + "/g1", withDestinationPath: root + "/outside")
    #expect(throws: NotesSkillError.badPaths) { try AgentGuideSkill.install(source: src, folder: root + "/g1", notes: nil) }
    // `.claude` jako dowiązanie.
    try fm.createDirectory(atPath: root + "/g2", withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: root + "/g2/.claude", withDestinationPath: root + "/outside")
    #expect(throws: NotesSkillError.badPaths) { try AgentGuideSkill.install(source: src, folder: root + "/g2", notes: nil) }
    // CLAUDE.md jako dowiązanie: odmowa przed zapisem czegokolwiek (bez `.claude` w folderze).
    try fm.createDirectory(atPath: root + "/g3", withIntermediateDirectories: true)
    try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/outside-file"))
    try fm.createSymbolicLink(atPath: root + "/g3/CLAUDE.md", withDestinationPath: root + "/outside-file")
    #expect(throws: NotesSkillError.badPaths) { try AgentGuideSkill.install(source: src, folder: root + "/g3", notes: nil) }
    #expect(!fm.fileExists(atPath: root + "/g3/.claude"))
    // settings.json jako dowiązanie.
    try fm.createDirectory(atPath: root + "/g4/.claude", withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: root + "/g4/.claude/settings.json", withDestinationPath: root + "/outside-file")
    #expect(throws: NotesSkillError.badPaths) { try AgentGuideSkill.install(source: src, folder: root + "/g4", notes: nil) }
    #expect(tree(root + "/outside").isEmpty, "nic nie trafiło na zewnątrz")
    #expect(try String(contentsOfFile: root + "/outside-file", encoding: .utf8) == "x")
  }

  /// Obie wersje reguł blokują odczyt poza folderem przewodnika (Read i polecenia Bash w rodzaju cat), a deny z #230
  /// zostają; pada po zdjęciu klucza z którejkolwiek wersji.
  @Test func obieWersjeRegulBlokujaOdczytPozaFolderem() throws {
    for consent in [false, true] {
      let data = Data(AgentGuideSkill.settingsJSON(promptsConsent: consent).utf8)
      let p = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["permissions"] as? [String: Any] ?? [:]
      #expect(p["blockReadsOutsideWorkingDirectories"] as? Bool == true, "zgoda=\(consent)")
      let deny = Set(p["deny"] as? [String] ?? [])
      #expect(deny.isSuperset(of: ["Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch"] + readOnlyDirs()), "zgoda=\(consent)")
      #expect(!deny.contains("Bash"), "zgoda=\(consent)")
    }

  }

  /// Obie wersje reguł zakazują narzędzi MCP (`mcp__*`, w tym konektorów konta Claude), subagentów, Workflow,
  /// harmonogramów, zdalnych wyzwalaczy i publikacji; Skill i AskUserQuestion zostają.
  @Test func obieWersjeRegulZakazujaNarzedziWysylkiISubagentow() throws {
    for consent in [false, true] {
      let data = Data(AgentGuideSkill.settingsJSON(promptsConsent: consent).utf8)
      let p = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["permissions"] as? [String: Any] ?? [:]
      let deny = Set(p["deny"] as? [String] ?? [])
      #expect(deny.isSuperset(of: toolsDenied()), "zgoda=\(consent)")
      #expect(!deny.contains("Skill") && !deny.contains("AskUserQuestion") && !deny.contains("Read"), "zgoda=\(consent)")
      #expect(p["blockReadsOutsideWorkingDirectories"] as? Bool == true)
    }
  }

  /// Cudzy `.claude/settings.json`: bez odmowy i bez zmiany pliku, bez względu na zgodę; skill, CLAUDE.md i skill
  /// notatek powstają (od 2.10.0 tryb i reguły sesji Superagenta narzuca usługa flagami startu).
  @Test func cudzeUstawieniaZostajaNietkniete() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root), nsrc = notesSource(root)
    let folder = root + "/modularOS-guide"
    let settings = folder + "/.claude/settings.json"
    try FileManager.default.createDirectory(atPath: folder + "/.claude", withIntermediateDirectories: true)
    try Data("{\"permissions\":{\"allow\":[\"Bash\"]}}".utf8).write(to: URL(fileURLWithPath: settings))
    #expect(AgentGuideSkill.foreignSettings(folder: folder))
    let notes = AgentGuideNotes(source: nsrc, paths: NotesPaths(vault: root + "/v", prompts: root + "/p"), node: nil)
    for n in [nil, notes] {
      let r = try AgentGuideSkill.install(source: src, folder: folder, notes: n)
      #expect(FileManager.default.fileExists(atPath: r.skillDir + "/SKILL.md"))
      #expect(try String(contentsOfFile: settings, encoding: .utf8) == "{\"permissions\":{\"allow\":[\"Bash\"]}}")
    }
  }

  /// Każda dawna wersja pliku reguł (przepisana bajt w bajt) jest rozpoznana jako plik przewodnika i podmieniona na
  /// bieżącą, zgodną z bieżącą zgodą (Bash poza deny, allow z odczytami `modularos`); bieżące wersje też nie są cudze.
  @Test func dawneWersjeRegulPrzechodzaNaNowa() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root), nsrc = notesSource(root)
    let notes = AgentGuideNotes(source: nsrc, paths: NotesPaths(vault: root + "/v", prompts: root + "/p"), node: nil)
    let home = Self.home
    #expect(Set(Self.oldSettings.map(\.text)).count == 6)
    // Ostatnie dwie dawne wersje to dokładnie to, co pisał przewodnik przed odczytami polecenia.
    for (old, consent) in zip(Self.oldSettings.suffix(2), [false, true]) {
      #expect(old.consent == consent)
      #expect(old.text == AgentGuideSkill.legacySettingsJSON(promptsConsent: consent, blockReads: true, deny: AgentGuideSkill.denyAlways))
    }
    for (i, old) in Self.oldSettings.enumerated() {
      #expect(!old.text.contains("modularos "), "dawna wersja \(i) bez odczytów polecenia")
    }
    // Wersje z odczytami sprzed zakazu rodzin Bash: dokładnie to, co pisał przewodnik dla tego domu.
    for (old, consent) in zip(Self.readsSettings, [false, true]) {
      #expect(old.consent == consent)
      #expect(old.text == AgentGuideSkill.settingsJSON(promptsConsent: consent, home: home, deny: AgentGuideSkill.denyAlways))
      #expect(old.text != AgentGuideSkill.settingsJSON(promptsConsent: consent, home: home), "bieżąca wersja jest nowa")
    }
    let all = Self.oldSettings + Self.readsSettings
    #expect(Set(all.map(\.text)).count == 8)
    for (i, old) in all.enumerated() {
      for consent in [false, true] {
        let folder = root + "/g\(i)-\(consent)/modularOS-guide"
        try FileManager.default.createDirectory(atPath: folder + "/.claude", withIntermediateDirectories: true)
        try Data(old.text.utf8).write(to: URL(fileURLWithPath: folder + "/.claude/settings.json"))
        #expect(!AgentGuideSkill.foreignSettings(folder: folder, home: home), "dawna wersja \(i)")
        try AgentGuideSkill.install(source: src, folder: folder, notes: consent ? notes : nil, home: home)
        // Od 2.10.0 własny plik reguł (każda dawna wersja) znika: reguły sesji podaje usługa.
        #expect(!FileManager.default.fileExists(atPath: folder + "/.claude/settings.json"), "dawna wersja \(i), zgoda=\(consent)")
      }
    }
    for consent in [false, true] {
      let folder = root + "/now-\(consent)/modularOS-guide"
      try FileManager.default.createDirectory(atPath: folder + "/.claude", withIntermediateDirectories: true)
      try Data(AgentGuideSkill.settingsJSON(promptsConsent: consent, home: home).utf8).write(to: URL(fileURLWithPath: folder + "/.claude/settings.json"))
      #expect(!AgentGuideSkill.foreignSettings(folder: folder, home: home))
      // Wołający bez katalogu domowego (domyślny) rozpoznaje plik pisany dla swojego domu.
      try Data(AgentGuideSkill.settingsJSON(promptsConsent: consent).utf8).write(to: URL(fileURLWithPath: folder + "/.claude/settings.json"))
      #expect(!AgentGuideSkill.foreignSettings(folder: folder))
    }
  }

  /// Obie wersje reguł zakazują rodzin poleceń sieciowych i niszczących (deny wygrywa z allow i z kartą, także bez
  /// hooków strażnika), a żaden zakaz nie dotyka odczytów `modularos` po nazwie i po ścieżce ani pomocnika notatek.
  @Test func obieWersjeRegulZakazujaRodzinBashIZostawiajaOdczyty() throws {
    let path = Self.home + "/.local/bin/modularos"
    let allowed = ["modularos guide", "modularos status", "modularos list", "modularos list notch", "modularos get notch.sound",
                   "modularos log", "\(path) guide", "\(path) status", "\(path) list notch", "\(path) get notch.sound", "\(path) log"]
    let notesCmd = ".claude/skills/modularos-notes/scripts/notes list"
    for consent in [false, true] {
      let data = Data(AgentGuideSkill.settingsJSON(promptsConsent: consent, home: Self.home).utf8)
      let p = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["permissions"] as? [String: Any] ?? [:]
      let deny = p["deny"] as? [String] ?? [], allow = p["allow"] as? [String] ?? []
      for f in Self.bashFamilies {
        #expect(deny.contains("Bash(\(f):*)"), "\(f), zgoda=\(consent)")
        #expect(deny.contains { ruleMatches($0, "\(f) x") } && deny.contains { ruleMatches($0, f) }, "\(f), zgoda=\(consent)")
      }
      // Odczyty i pomocnik notatek: pasują do allow i do żadnego deny.
      for cmd in allowed + (consent ? [notesCmd] : []) {
        #expect(allow.contains { ruleMatches($0, cmd) }, "allow: \(cmd), zgoda=\(consent)")
        #expect(!deny.contains { ruleMatches($0, cmd) }, "deny: \(cmd), zgoda=\(consent)")
      }
      #expect(!allow.contains { ruleMatches($0, notesCmd) } == !consent, "pomocnik notatek tylko po zgodzie")
      // Zakaz rodzin to całe słowo: `opener` czy `rmate` nie wpadają przez `open` i `rm`.
      #expect(!deny.contains { ruleMatches($0, "opener x") } && !deny.contains { ruleMatches($0, "rmate x") })
      // Sprawdzanie łapie zakaz, który zabrałby odczyty albo pomocnika.
      for bad in ["Bash", "Bash(modularos:*)", "Bash(\(path):*)", "Bash(.claude/skills/modularos-notes/scripts/notes:*)"] {
        let cmds = allowed + [notesCmd]
        #expect(cmds.contains { ruleMatches(bad, $0) }, "\(bad)")
      }
    }
    // Wersja z odczytami sprzed zakazu z jednym zmienionym znakiem jest cudza i zostaje nietknięta.
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let src = guideSource(root)
    let folder = root + "/modularOS-guide"
    try FileManager.default.createDirectory(atPath: folder + "/.claude", withIntermediateDirectories: true)
    let changed = Self.readsSettings[0].text.replacingOccurrences(of: "\"Task\",", with: "\"Task\" ,")
    #expect(changed != Self.readsSettings[0].text)
    try Data(changed.utf8).write(to: URL(fileURLWithPath: folder + "/.claude/settings.json"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil, home: Self.home)
    #expect(try String(contentsOfFile: folder + "/.claude/settings.json", encoding: .utf8) == changed)
  }

  /// Dawny `knowledge.md` w katalogu skilla przewodnika znika przy instalacji (po aktualizacji przewodnik nie czyta
  /// starej wiedzy sprzecznej z `modularos guide`); pliki poza katalogiem skilla zostają, dowiązanie = odmowa bez zapisu,
  /// a plik, który źródło nadal ma, jest zwykłą kopią.
  @Test func dawnaWiedzaZnikaZKataloguSkilla() throws {
    let root = tmp(); defer { try? FileManager.default.removeItem(atPath: root) }
    let fm = FileManager.default
    let src = guideSource(root)
    let folder = root + "/modularOS-guide"
    let dir = AgentGuideSkill.skillDir(folder: folder)
    try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try fm.createDirectory(atPath: folder + "/.claude/skills/other", withIntermediateDirectories: true)
    try Data("old\n".utf8).write(to: URL(fileURLWithPath: dir + "/knowledge.md"))
    try Data("old\n".utf8).write(to: URL(fileURLWithPath: dir + "/SKILL.md"))
    try Data("mine".utf8).write(to: URL(fileURLWithPath: folder + "/knowledge.md"))
    try Data("mine".utf8).write(to: URL(fileURLWithPath: folder + "/.claude/skills/other/knowledge.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(tree(dir) == tree(src), "katalog skilla = pliki źródła")
    #expect(!fm.fileExists(atPath: dir + "/knowledge.md"))
    #expect(try String(contentsOfFile: folder + "/knowledge.md", encoding: .utf8) == "mine")
    #expect(try String(contentsOfFile: folder + "/.claude/skills/other/knowledge.md", encoding: .utf8) == "mine")

    // Dowiązanie w miejscu dawnego pliku: odmowa, cel i katalog skilla nietknięte.
    let g = root + "/g-link/modularOS-guide", gdir = AgentGuideSkill.skillDir(folder: g)
    try fm.createDirectory(atPath: gdir, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/outside-knowledge"))
    try fm.createSymbolicLink(atPath: gdir + "/knowledge.md", withDestinationPath: root + "/outside-knowledge")
    #expect(throws: NotesSkillError.badPaths) { try AgentGuideSkill.install(source: src, folder: g, notes: nil) }
    #expect(tree(g) == [".claude", ".claude/skills", ".claude/skills/modularos-guide", ".claude/skills/modularos-guide/knowledge.md"])
    #expect(try String(contentsOfFile: root + "/outside-knowledge", encoding: .utf8) == "x")

    // Źródło nadal ma knowledge.md: zwykła kopia, nic nie znika.
    try Data("new\n".utf8).write(to: URL(fileURLWithPath: src + "/knowledge.md"))
    try AgentGuideSkill.install(source: src, folder: folder, notes: nil)
    #expect(try String(contentsOfFile: dir + "/knowledge.md", encoding: .utf8) == "new\n")
  }

  /// Tryb auto tylko od wersji Claude Code, która go zna; wersja nieznana albo w złej postaci = tryb zwykły.
  @Test func trybAutoTylkoGdyClaudeCodeGoZna() {
    for v in ["2.1.329", "2.1.332", "2.1.400", "2.2.0", "3.0.0", "2.1.332 (Claude Code)"] {
      #expect(AgentGuideSkill.autoModeSupported(claudeVersion: v), "\(v)")
    }
    for v: String? in [nil, "", "2.1.328", "2.0.999", "1.9.9", "2.1", "abc", "x.1.400"] {
      #expect(!AgentGuideSkill.autoModeSupported(claudeVersion: v), "\(v ?? "nil")")
    }
  }

  /// Plik reguł zawsze w trybie `default` (tryb auto daje flaga startu, nie plik projektu): z portem usługi dostaje hook
  /// PreToolUse strażnika (matcher `Bash|Monitor`, http na /hook/decide), bez portu go nie ma. Allow, deny i blokada odczytu są te
  /// same w obu wariantach; żaden wariant nie pomija uprawnień, także przy trybie spoza listy podanym z zewnątrz.
  @Test func plikRegulZawszeDefaultZHookiemStraznika() throws {
    for consent in [false, true] {
      let hooked = AgentGuideSkill.settingsJSON(promptsConsent: consent, home: Self.home, hookPort: 47823)
      let plain = AgentGuideSkill.settingsJSON(promptsConsent: consent, home: Self.home)
      let jh = try JSONSerialization.jsonObject(with: Data(hooked.utf8)) as? [String: Any] ?? [:]
      let jp = try JSONSerialization.jsonObject(with: Data(plain.utf8)) as? [String: Any] ?? [:]
      let ph = jh["permissions"] as? [String: Any] ?? [:], pp = jp["permissions"] as? [String: Any] ?? [:]
      #expect(ph["defaultMode"] as? String == "default" && pp["defaultMode"] as? String == "default")
      #expect(ph["allow"] as? [String] == pp["allow"] as? [String] && ph["deny"] as? [String] == pp["deny"] as? [String])
      #expect(ph["blockReadsOutsideWorkingDirectories"] as? Bool == true)
      #expect(jp["hooks"] == nil, "bez portu bez hooka")
      let pre = ((jh["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]]) ?? []
      #expect(pre.count == 1 && pre[0]["matcher"] as? String == "Bash|Monitor", "oba narzędzia uruchamiające powłokę")
      let h = (pre.first?["hooks"] as? [[String: Any]])?.first ?? [:]
      #expect(h["type"] as? String == "http" && h["url"] as? String == "http://127.0.0.1:47823/hook/decide")
      #expect((h["headers"] as? [String: String]) == ["X-MC-Dock": "1"] && h["timeout"] as? Int == 10)
      #expect((jh["hooks"] as? [String: Any]).map { Array($0.keys) } == ["PreToolUse"], "jedyny hook folderu")
      for bad in ["bypassPermissions", "dontAsk", "acceptEdits", "plan", ""] {
        let j = AgentGuideSkill.settingsJSON(promptsConsent: consent, home: Self.home, deny: AgentGuideSkill.denyNow, mode: bad)
        #expect(j == plain, "tryb spoza listy = zwykły: \(bad)")
      }
      for word in ["bypassPermissions", "dontAsk", "\"auto\""] { #expect(!hooked.contains(word) && !plain.contains(word)) }
      #expect(AgentGuideSkill.settingsJSON(promptsConsent: consent, home: Self.home, hookPort: 0) == plain, "zły port = bez hooka")
    }
    #expect(AgentGuideSkill.permissionModes.sorted() == ["auto", "default"])
  }

  /// Przejście: plik z trybem auto (wcześniejsza wersja), z trybem zwykłym i z hookiem na dowolny port to plik
  /// przewodnika i znika przy instalacji; ten sam plik z trybem pomijającym uprawnienia albo z hookiem na inną trasę
  /// jest cudzy i zostaje nietknięty (sesja Superagenta i tak startuje z `--permission-mode manual --settings`).
  @Test func plikAutoZWczesniejszejWersjiZnika() throws {
    let fm = FileManager.default
    let root = tmp(); defer { try? fm.removeItem(atPath: root) }
    let src = guideSource(root)
    let folder = root + "/modularOS-guide"
    let settings = folder + "/.claude/settings.json"
    let now = { (port: Int?) in AgentGuideSkill.settingsJSON(promptsConsent: false, home: Self.home, hookPort: port) }
    try fm.createDirectory(atPath: folder + "/.claude", withIntermediateDirectories: true)
    for consent in [false, true] {
      let auto = AgentGuideSkill.settingsJSON(promptsConsent: consent, home: Self.home, deny: AgentGuideSkill.denyNow, mode: "auto")
      try Data(auto.utf8).write(to: URL(fileURLWithPath: settings))
      #expect(!AgentGuideSkill.foreignSettings(folder: folder, home: Self.home), "plik auto to plik przewodnika")
      try AgentGuideSkill.install(source: src, folder: folder, notes: nil, home: Self.home)
      #expect(!fm.fileExists(atPath: settings))
    }
    for port in [47823, 51234] as [Int] {
      try Data(now(port).utf8).write(to: URL(fileURLWithPath: settings))
      try AgentGuideSkill.install(source: src, folder: folder, notes: nil, home: Self.home)
      #expect(!fm.fileExists(atPath: settings), "port \(port)")
    }
    let foreign = ["bypassPermissions", "dontAsk"].map {
      now(47823).replacingOccurrences(of: "\"defaultMode\": \"default\"", with: "\"defaultMode\": \"\($0)\"")
    } + [now(47823).replacingOccurrences(of: "/hook/decide", with: "/hook/observe"),
         now(47823).replacingOccurrences(of: "127.0.0.1:47823", with: "example.com:47823")]
    for text in foreign {
      try Data(text.utf8).write(to: URL(fileURLWithPath: settings))
      #expect(AgentGuideSkill.foreignSettings(folder: folder, home: Self.home), "to nie plik przewodnika")
      try AgentGuideSkill.install(source: src, folder: folder, notes: nil, home: Self.home)
      #expect(try String(contentsOfFile: settings, encoding: .utf8) == text, "cudzy plik nietknięty")
    }
  }

  @Test func prawdziwySkillWPaczceToSamSkillMd() throws {
    // Źródła z repo (Resources/Skills): skill przewodnika to jeden plik SKILL.md (wiedzę daje `modularos guide`).
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let dir = here.appendingPathComponent("Resources/Skills/modularos-guide").path
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir).sorted() == ["SKILL.md"])
  }

  /// WP-MP6 §3.10: trzy linie dosłownie, na swoich miejscach; prompt „Open in guide”.
  @Test func skillMaLinieEtapu6() throws {
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let lines = try String(contentsOf: here.appendingPathComponent("Resources/Skills/modularos-guide/SKILL.md"), encoding: .utf8)
      .components(separatedBy: "\n")
    let ask = try #require(lines.firstIndex { $0.hasPrefix("   - /ask: run `modularos get ask.command`") })
    #expect(lines[ask - 1].contains("`modularos get multiplayer.people.paired multiplayer.macs.paired` shows the pair."))
    #expect(lines[ask + 1].hasPrefix("   - Their agent: say in two short lines"))
    let knows = try #require(lines.firstIndex(of: "- If the first message asks to set what your agent knows, walk the Superagent path and skip the first setup."))
    // Zaraz po linii trybów startu, która stoi tuż pod linią o dźwięku i banerze (kolejność przypina guide-knowledge.test.ts).
    #expect(lines[knows - 1].hasPrefix("- The first message says how you were started"))
    #expect(lines[knows - 2].hasPrefix("- If the first message asks for a sound or a banner"))
    #expect(AgentGuideSkill.superagentPrompt == "/modularos-guide Help me set what my agent knows.")
  }
}
