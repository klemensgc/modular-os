// Look (F3-APP §10 → WP-SUPERAGENT-CC §16.2, §16.6): sekrety w tekście zrzutu, lista programów, tryb bez obrazu,
// Look tylko z kliknięcia (bez mikrofonu i skrótu), pytanie o sekret kursorem, Esc anuluje.
// Klucze w testach są zmyślone i niedziałające (wzorce, nie sekrety).
import Foundation
import Testing
@testable import MOCore

@Suite struct GlaukaLookPolicyTests {
  @Test func secretsFound() {
    let fakeAws = "AKIA" + String(repeating: "Z", count: 16)
    let fakeGh = "ghp_" + String(repeating: "a1", count: 18)
    let fakeSk = "sk-ant-" + String(repeating: "x", count: 24)
    #expect(GlaukaLookPolicy.secrets(in: "export AWS=\(fakeAws)") == ["aws"])
    #expect(GlaukaLookPolicy.secrets(in: "token \(fakeGh) and \(fakeSk)") == ["api-key", "github"])
    #expect(GlaukaLookPolicy.secrets(in: "-----BEGIN OPENSSH PRIVATE" + " KEY-----") == ["private-key"])
    #expect(GlaukaLookPolicy.secrets(in: "password = hunter2hunter2") == ["assignment", "phrase"])
    #expect(GlaukaLookPolicy.secrets(in: "× totals.test.ts expected 42 received 41").isEmpty)
    #expect(GlaukaLookPolicy.secrets(in: "send the token to Docs").isEmpty)
    let masked = GlaukaLookPolicy.mask("key \(fakeAws) end")
    #expect(masked == "key [hidden] end")
  }

  /// Odbiór 2 (17.11) #1, #2, #7: decyzja przed wysyłką = pytanie, tekst po maskowaniu bez wartości.
  @Test func secretsAcceptance2() {
    let pw = "Zq9x" + "TT77aa"
    #expect(GlaukaLookDecision.decide(frontBundle: "com.apple.Terminal", text: "mysql -uroot -p\(pw) prod", serviceLook: "image")
      == .ask(kinds: ["db-password"]))
    #expect(GlaukaLookPolicy.mask("mysql -uroot -p\(pw) prod") == "mysql -uroot -p[hidden] prod")
    #expect(GlaukaLookPolicy.mask("REDIS_URL=redis://:\(pw)@cache:6379/0") == "REDIS_URL=redis://[hidden]@cache:6379/0")
    #expect(GlaukaLookPolicy.mask("DATABASE_PASSWORD=\\\n  \(pw)") == "DATABASE_PASSWORD=[hidden]")
    #expect(GlaukaLookPolicy.mask("echo a \\\n  && ls") == "echo a \\\n  && ls")
    #expect(GlaukaLookPolicy.secrets(in: "author: Jan Kowalski").isEmpty)
  }

  /// Przegląd po szlifie (17.11), bloker 1: te postaci dawały pustą listę, czyli obraz bez pytania. Ten sam zestaw
  /// sprawdza `glauka-look.test.ts` w usłudze (port 1:1).
  @Test func secretsReviewForms() {
    let cases = [
      "Authorization: Basic dXNlcjpwYXNzd29yZDEy", "PASS=Zq9xTT77aa", "DB_PWD=Zq9xTT77aa", "Cookie: session=Zq9xTT77aaZq9x",
      "credentials: Zq9xTT77aa", "auth: Zq9xTT77aa", "glpat-" + String(repeating: "Z", count: 20),
      "hf_" + String(repeating: "Z", count: 32), "npm_" + String(repeating: "Z", count: 36),
      "-----BEGIN RSA PRIVATE" + " KEY-----",
    ]
    for t in cases { #expect(!GlaukaLookPolicy.secrets(in: t).isEmpty, "\(t)") }
    #expect(GlaukaLookDecision.decide(frontBundle: "com.apple.Terminal", text: "auth: Zq9xTT77aa", serviceLook: "image")
      == .ask(kinds: ["assignment"]))
  }

  @Test func passwordManagers() {
    #expect(GlaukaLookPolicy.isPasswordManager("com.1password.1password"))
    #expect(GlaukaLookPolicy.isPasswordManager("com.bitwarden.desktop"))
    #expect(GlaukaLookPolicy.isPasswordManager("com.apple.Passwords"))
    #expect(!GlaukaLookPolicy.isPasswordManager("md.obsidian"))
    #expect(!GlaukaLookPolicy.isPasswordManager(nil))
    #expect(GlaukaLookDecision.decide(frontBundle: "com.agilebits.onepassword7", text: "", serviceLook: "image")
      == .refuse("I don't look at password managers."))
  }

  @Test func noImageMode() {
    #expect(GlaukaLookDecision.decide(frontBundle: "md.obsidian", text: "FAIL", serviceLook: "text") == .send(noImage: true))
    #expect(GlaukaLookDecision.decide(frontBundle: "md.obsidian", text: "FAIL", serviceLook: "image") == .send(noImage: false))
    let p = GlaukaLookPayload.make(shot: "s1", text: "FAIL", frontApp: nil, noImage: true)
    #expect(p?.shot == nil && p?.noImage == true)
    let long = GlaukaLookPayload.make(shot: "s1", text: String(repeating: "x", count: 7000), frontApp: nil, noImage: false)
    #expect(long?.text.count == 6000 && long?.shot == "s1")
  }

  /// Look z kliknięcia (WP-SUPERAGENT-CC §16.2): zrzut → wysyłka od razu, bez mikrofonu, słów i skrótu.
  @Test func clickSendsShot() {
    var s = GlaukaLookSession()
    #expect(s.trigger(serviceLook: "image").isEmpty && s.phase == .shooting && s.active)
    #expect(s.trigger(serviceLook: "image").isEmpty, "kolejny klik w trakcie zrzutu nic nie robi")
    let fx = s.shotReady(name: "n1", text: "FAIL src/a.test.ts", frontApp: "md.obsidian")
    #expect(fx == [.submit(GlaukaLookPayload(shot: "n1", text: "FAIL src/a.test.ts", frontApp: "md.obsidian", noImage: false))])
    #expect(s.phase == .sent && !s.active)
    // Tryb „tylko tekst” usługi: obraz kasowany przed wysyłką.
    var t = GlaukaLookSession()
    _ = t.trigger(serviceLook: "text")
    #expect(t.shotReady(name: "n2", text: "ok", frontApp: nil)
      == [.deleteShot, .submit(GlaukaLookPayload(shot: nil, text: "ok", frontApp: nil, noImage: true))])
  }

  /// Sekret na zrzucie: pytanie odpowiadane wyłącznie kliknięciem (Text only / Send anyway / Cancel).
  @Test func secretAsks() {
    let fake = "AKIA" + String(repeating: "Q", count: 16)
    var s = GlaukaLookSession()
    _ = s.trigger(serviceLook: "image")
    #expect(s.shotReady(name: "n1", text: "env \(fake)", frontApp: "com.googlecode.iterm2").isEmpty)
    #expect(s.phase == .askingSecret(kinds: ["aws"]))
    #expect(s.answerSecret(.textOnly) == [.deleteShot, .submit(GlaukaLookPayload(shot: nil, text: "env [hidden]",
                                                                                frontApp: "com.googlecode.iterm2", noImage: true))])
    var a = GlaukaLookSession()
    _ = a.trigger(serviceLook: "image")
    _ = a.shotReady(name: "n2", text: fake, frontApp: nil)
    #expect(a.answerSecret(.anyway) == [.submit(GlaukaLookPayload(shot: "n2", text: fake, frontApp: nil, noImage: false, secretOk: true))])
    var c = GlaukaLookSession()
    _ = c.trigger(serviceLook: "image")
    _ = c.shotReady(name: "n3", text: fake, frontApp: nil)
    #expect(c.answerSecret(.cancel) == [.deleteShot] && c.phase == .idle)
    #expect(c.answerSecret(.anyway).isEmpty, "po zamknięciu pytania nic nie wychodzi")
  }

  @Test func escLockPasswordManagerAndFailure() {
    let fake = "AKIA" + String(repeating: "Q", count: 16)
    var e = GlaukaLookSession()
    _ = e.trigger(serviceLook: "image")
    _ = e.shotReady(name: "n1", text: fake, frontApp: nil)
    #expect(e.cancel() == [.deleteShot] && e.phase == .idle)
    var l = GlaukaLookSession()
    _ = l.trigger(serviceLook: "image")
    _ = l.shotReady(name: "n1", text: fake, frontApp: nil)
    #expect(l.lock() == [.deleteShot] && l.phase == .idle && l.shot == nil)
    var p = GlaukaLookSession()
    _ = p.trigger(serviceLook: "image")
    #expect(p.shotReady(name: "n1", text: "", frontApp: "com.bitwarden.desktop") == [.deleteShot, .say("I don't look at password managers.")])
    var f = GlaukaLookSession()
    _ = f.trigger(serviceLook: "image")
    #expect(f.shotFailed("Glauka needs Screen Recording.") == [.say("Glauka needs Screen Recording.")] && f.phase == .idle)
    // Spóźniony zrzut po Esc: tylko skasowany.
    #expect(f.shotReady(name: "late", text: "x", frontApp: nil) == [.deleteShot])
  }

  /// §16.6: przy Look jedynym klawiszem jest Esc (bez modyfikatorów); Enter, spacja i ⌘↵ nigdy nie trafiają do Look.
  @Test func onlyEscapeRoutes() {
    for src in [GlaukaLoopKeyPolicy.Source.owl, .other] {
      #expect(GlaukaLoopKeyPolicy.routes(keyCode: 53, modifiers: false, source: src, lookActive: true))
      #expect(!GlaukaLoopKeyPolicy.routes(keyCode: 53, modifiers: false, source: src, lookActive: false))
      for k: UInt16 in [36, 76, 49] {
        #expect(!GlaukaLoopKeyPolicy.routes(keyCode: k, modifiers: false, source: src, lookActive: true))
        #expect(!GlaukaLoopKeyPolicy.routes(keyCode: k, modifiers: true, source: src, lookActive: true))
      }
    }
    #expect(GlaukaLoopKeyPolicy.escapeEverywhere(.askingSecret(kinds: ["aws"])))
    #expect(!GlaukaLoopKeyPolicy.escapeEverywhere(.shooting) && !GlaukaLoopKeyPolicy.escapeEverywhere(.sent))
  }

  // Z1 (17.11): wspólny plik przypadków z usługą (`core/packages/daemon/src/core/fixtures/glauka-secrets.json`).
  private static func sharedRows() throws -> [(text: String, secret: Bool)] {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let f = root.appendingPathComponent("core/packages/daemon/src/core/fixtures/glauka-secrets.json")
    // Znacznik „⟪⟫” rozcina atrapy sekretów (skan H3 eksportu publicznego); usuwany przed parsowaniem.
    let raw = try String(contentsOf: f, encoding: .utf8).replacingOccurrences(of: "⟪⟫", with: "")
    let o = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
    let rows = (o?["rows"] as? [[String: Any]]) ?? []
    return rows.compactMap { r in
      guard let t = r["text"] as? String, let s = r["secret"] as? Bool else { return nil }
      return (t, s)
    }
  }

  @Test func sharedSecretRows() throws {
    let rows = try Self.sharedRows()
    #expect(rows.count >= 20)
    for r in rows {
      let d = GlaukaLookDecision.decide(frontBundle: "md.obsidian", text: r.text, serviceLook: "image")
      if r.secret {
        guard case .ask = d else { Issue.record("brak pytania: \(r.text.prefix(20))"); continue }
        #expect(GlaukaLookPolicy.mask(r.text) != r.text)
      } else {
        #expect(d == .send(noImage: false), "fałszywe pytanie: \(r.text.prefix(20))")
      }
    }
  }

  @Test func fullCommitHashMaskedButNotAsked() {
    let hash = "3f9a2c1b7d4e5f60718293a4b5c6d7e8f9012345"
    #expect(GlaukaLookPolicy.secrets(in: "commit \(hash)").isEmpty)
    #expect(GlaukaLookPolicy.mask("commit \(hash)") == "commit [hidden]")
    #expect(GlaukaLookPolicy.mask("DB_PASSWORD=Fake-pass-2030") == "DB_PASSWORD=[hidden]")
  }

  @Test func secretOkOnlyForSendAnyway() {
    let any = GlaukaLookPayload.make(shot: "s1", text: "DB_PASSWORD=x123", frontApp: nil, noImage: false, choice: .anyway)
    #expect(any?.secretOk == true && any?.json["secretOk"] as? Bool == true)
    let plain = GlaukaLookPayload.make(shot: "s1", text: "FAIL", frontApp: nil, noImage: false)
    #expect(plain?.secretOk == false && plain?.json["secretOk"] == nil)
    let only = GlaukaLookPayload.make(shot: "s1", text: "DB_PASSWORD=x123", frontApp: nil, noImage: false, choice: .textOnly)
    #expect(only?.secretOk == false && only?.shot == nil)
  }

}
