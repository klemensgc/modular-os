// Autopilot Glauki, etap 1, pakiet F3-APP (projekt §2 stan 1b, §10 „Treść zrzutu”, „Sekrety na zrzucie”): co wolno
// wysłać z Look. WP-SUPERAGENT-CC §16.2: Look rusza wyłącznie kliknięciem (menu sowy „Look at my screen”, oko w kapsule),
// bez skrótu i bez nasłuchu, i idzie do sesji dnia Superagenta; pytanie o sekret tylko kursorem (Enter i spacja nic
// nie wybierają; pętla „patrzy i słucha” usunięta w 2.10.0). Aplikacja zawsze czyta tekst ze zrzutu lokalnie (Vision) i puszcza go przez
// reguły sekretów: trafienie = pytanie „Send text only / Send anyway / Cancel” (domyślnie sam tekst po maskowaniu).
// Menedżery haseł na wierzchu = zdanie bez zrzutu. Usługa w trybie `look:"text"` = zawsze bez obrazu.
// Czyste typy, bez AppKit i Vision. Logi tylko klasami (rodzaj sekretu, liczby), nigdy tekst.
import Foundation

public enum GlaukaLookPolicy {
  /// Programy, na które Glauka nie patrzy (identyfikatory pakietów; porównanie bez wielkości liter, także prefiks).
  public static let passwordManagers: [String] = [
    "com.1password.1password", "com.agilebits.onepassword", "com.bitwarden.desktop", "com.lastpass.lastpass",
    "com.dashlane.dashlane", "com.apple.keychainaccess", "com.apple.passwords", "org.keepassxc.keepassxc",
    "com.callpod.keepermac", "in.sinew.enpass", "com.nordpass.macos", "com.protonmail.pass", "me.proton.pass",
  ]

  public static let refuseSentence = "I don't look at password managers."
  public static let secretQuestion = "This shot seems to show a key."
  /// Z17d: drugi wiersz pytania o sekret.
  public static let secretNote = "Text only hides the key and sends no picture."
  /// Z17d: wybór wyróżniony (pomarańczowy). §16.2: wybiera go tylko kursor, nigdy Enter.
  public static let secretDefault: GlaukaSecretChoice = .textOnly
  /// Z17b: pusta lista adresatów w karcie.
  public static let noAgents = "No agents to send to. Copy the prompt instead."
  /// Limit tekstu ze zrzutu w żądaniu (§13: `look.text` do 6000 znaków).
  public static let maxText = 6000

  public static func isPasswordManager(_ bundleId: String?) -> Bool {
    guard let b = bundleId?.lowercased(), !b.isEmpty else { return false }
    return passwordManagers.contains { b == $0 || b.hasPrefix($0 + ".") || b.hasPrefix($0) }
  }

  /// Reguła sekretu: wzorzec, szablon zamiany (grupy zostają, np. nazwa zmiennej) i opcjonalny filtr trafienia
  /// (entropia dla `hex`/`base64`). `strong == false` = tylko maskowanie, bez pytania (pełny hash commita).
  public struct Rule: Sendable {
    public let kind: String
    public let pattern: String
    public let template: String
    public let strong: Bool
    public let accept: (@Sendable (String) -> Bool)?
  }

  /// Entropia Shannona (bity na znak), jak `entropy` w `journal-mask.ts`.
  public static func entropy(_ s: String) -> Double {
    guard !s.isEmpty else { return 0 }
    var counts: [Character: Int] = [:]
    for c in s { counts[c, default: 0] += 1 }
    let n = Double(s.count)
    return counts.values.reduce(0) { h, k in let p = Double(k) / n; return h - p * log2(p) }
  }

  /// Port 1:1 `RULES` z `core/packages/daemon/src/core/journal-mask.ts` (Z1, 17.11) plus to, co aplikacja ma ponad
  /// usługę: sam nagłówek klucza prywatnego (zrzut ucina blok), ASIA, goły `bearer`. Kolejność jak w usłudze.
  public static let rules: [Rule] = [
    Rule(kind: "private-key", pattern: #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----(?:[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----)?"#,
         template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "api-key", pattern: #"\bsk-ant-[A-Za-z0-9_\-]{8,}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "api-key", pattern: #"\bsk-(?:proj-)?[A-Za-z0-9_\-]{20,}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "github", pattern: #"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{16,}|\bgithub_pat_[A-Za-z0-9_]{20,}"#,
         template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "gitlab", pattern: #"\bglpat-[A-Za-z0-9_\-]{20}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "huggingface", pattern: #"\bhf_[A-Za-z0-9]{30,}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "npm", pattern: #"\bnpm_[A-Za-z0-9]{36}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "slack", pattern: #"\bxox[abprs]-[A-Za-z0-9\-]{8,}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "aws", pattern: #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "google", pattern: #"\bAIza[0-9A-Za-z_\-]{35}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "jwt", pattern: #"\beyJ[A-Za-z0-9_\-]{4,}\.eyJ[A-Za-z0-9_\-]{4,}\.[A-Za-z0-9_\-]{4,}"#,
         template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "slack-webhook", pattern: #"hooks\.slack\.com/services/[^\s"'<>]+"#, template: "hooks.slack.com/services/[hidden]",
         strong: true, accept: nil),
    Rule(kind: "sendgrid-key", pattern: #"\bSG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}"#, template: "[hidden]", strong: true, accept: nil),
    Rule(kind: "digitalocean-token", pattern: #"\bdo[por]_v1_[A-Za-z0-9]{20,}"#, template: "[hidden]", strong: true, accept: nil),
    // Runda 4: webhook Discorda, token bota Telegrama (`123456:AA…`), sekret webhooka Stripe `whsec_`
    Rule(kind: "discord-webhook", pattern: #"discord(?:app)?\.com/api/webhooks/[^\s"'<>]+"#,
         template: "discord.com/api/webhooks/[hidden]", strong: true, accept: nil),
    Rule(kind: "telegram-token", pattern: #"(?<![A-Za-z0-9_])(?:bot)?\d{6,}:AA[A-Za-z0-9_\-]{30,}"#, template: "[hidden]",
         strong: true, accept: nil),
    Rule(kind: "secret-key", pattern: #"\bwhsec_[A-Za-z0-9]{24,}"#, template: "[hidden]", strong: true, accept: nil),
    // Odbiór 2 #2: pusta nazwa użytkownika (`redis://:hasło@host`)
    Rule(kind: "url-credentials", pattern: #"://[^\s/:@]*:[^\s/@]+@"#, template: "://[hidden]@", strong: true, accept: nil),
    // Runda 4: sam token jako nazwa użytkownika (`https://TOKEN@github.com/…`), od 20 znaków
    Rule(kind: "url-credentials", pattern: #"://(?!\[hidden\])[A-Za-z0-9_\-]{20,}@"#, template: "://[hidden]@", strong: true,
         accept: nil),
    Rule(kind: "bearer", pattern: #"(?i)\b(Authorization\s*:\s*(?:Basic|Bearer|Token|Digest))\s+\S+"#, template: "$1 [hidden]", strong: true, accept: nil),
    Rule(kind: "bearer", pattern: #"(?i)\b(bearer)\s+(?!\[hidden\])[A-Za-z0-9._\-]{20,}"#, template: "$1 [hidden]", strong: true,
         accept: nil),
    // Odbiór 2 #1: `mysql -uroot -pHASŁO prod`
    Rule(kind: "db-password", pattern: #"((?<![\w\-])(?:mysql|mysqldump|mysqladmin|mariadb)\b[^\n]*?\s-p)(?!\[hidden\])([^\s\-]\S{2,})"#,
         template: "$1[hidden]", strong: true, accept: nil),
    // Odbiór 2 #4: `docker login -u me -p HASŁO registry`
    Rule(kind: "docker-password", pattern: #"(?i)(\bdocker\s+login\b[^\n]*?\s(?:-p|--password)(?:\s+|=))(?!\[hidden\])([^\s\-]\S*)"#,
         template: "$1[hidden]", strong: true, accept: nil),
    // Runda 4: `sshpass -p HASŁO`, `mongosh -u a -p HASŁO`, `redis-cli -a HASŁO`
    Rule(kind: "cli-password",
         pattern: #"((?<![\w\-])(?:sshpass\s+-p\s*|(?:mongo|mongosh|mongodump|mongorestore)\b[^\n]*?\s(?:-p|--password)(?:\s+|=)|redis-cli\b[^\n]*?\s(?:-a|--pass)(?:\s+|=)))(?!\[hidden\])([^\s\-]\S{2,})"#,
         template: "$1[hidden]", strong: true, accept: nil),
    // Runda 4: `curl -u user:HASŁO`
    Rule(kind: "curl-password", pattern: #"(\bcurl\b[^\n]*?\s(?:-u|--user)(?:\s+|=)["']?[^\s:"']+:)(?!\[hidden\])([^\s"']{3,})"#,
         template: "$1[hidden]", strong: true, accept: nil),
    // Odbiór 2 #5: wpis ~/.netrc
    Rule(kind: "netrc", pattern: #"(?im)(^[ \t]*(?:machine[ \t]+\S+|default)\b[^\n]*(?:\n(?![ \t]*(?:machine|default)\b)[^\n]*){0,3}?\bpassword[ \t]+)(?!\[hidden\])(\S+)"#,
         template: "$1[hidden]", strong: true, accept: nil),
    // Odbiór 2 #3: `OPENAI_KEY=…`, `STRIPE_KEY=…` (WIELKIE litery)
    Rule(kind: "assignment", pattern: #"(?<![A-Za-z0-9_])([A-Z][A-Z0-9_]*_KEY)(["']?\s*[:=]\s*["']?)(?!\[hidden\])(?=[^\s"',;}]*[A-Za-z0-9])([^\s"',;}]{3,})"#,
         template: "$1$2[hidden]", strong: true, accept: nil),
    Rule(kind: "secret-key", pattern: #"(?<![A-Za-z0-9])(?:sk|rk|pk)_(?:live_|test_)?[A-Za-z0-9]{20,}"#, template: "[hidden]",
         strong: true, accept: nil),
    Rule(kind: "assignment",
         pattern: #"(?i)(?<![A-Za-z0-9])([A-Za-z0-9_.\-]*?(?:password|passwd|passphrase|pass|pwd|secret|token|api[ _\-]?key|access[_\-]?key|private[_\-]?key|account[_\-]?key|credentials?|auth(?!or)|cookie|session(?:id)?|hasło|haslo|klucz)[A-Za-z0-9_\-]*)(?<!type)(?<!name)(["']?\s*[:=]\s*["']?|\t+)(?!\[hidden\])(?=[^\s"',;}]*[A-Za-z0-9])([^\s"',;}]{3,})"#,
         template: "$1$2[hidden]", strong: true, accept: nil),
    Rule(kind: "phrase",
         pattern: #"(?i)(?<![\p{L}\p{N}_])((?:password|passphrase|hasło|haslo|api[ \-]?key|klucz(?: api| do [\p{L}\p{N}_.\-]+)?)\s+(?:is|was|to|jest|=)\s+)(?!\[hidden\])([^\s"',;]{3,})"#,
         template: "$1[hidden]", strong: true, accept: nil),
    Rule(kind: "hex", pattern: #"(?<![0-9a-fA-F])[0-9a-fA-F]{40,}(?![0-9a-fA-F])"#, template: "[hidden]", strong: false,
         accept: { entropy($0.lowercased()) >= 3 }),
    Rule(kind: "base64", pattern: #"[A-Za-z0-9+/_\-]{40,}={0,2}"#, template: "[hidden]", strong: false,
         accept: { m in
           if m.contains("/") && m.rangeOfCharacter(from: CharacterSet(charactersIn: "+=")) == nil { return false }
           return entropy(m) >= 4.2 && m.rangeOfCharacter(from: .decimalDigits) != nil
             && m.rangeOfCharacter(from: .uppercaseLetters) != nil && m.rangeOfCharacter(from: .lowercaseLetters) != nil
         }),
  ]

  private static let compiled: [(rule: Rule, re: NSRegularExpression)] = rules.compactMap { r in
    (try? NSRegularExpression(pattern: r.pattern)).map { (r, $0) }
  }

  private static func hits(_ c: (rule: Rule, re: NSRegularExpression), in text: String) -> [NSTextCheckingResult] {
    let ns = text as NSString
    return c.re.matches(in: text, range: NSRange(location: 0, length: ns.length)).filter { m in
      c.rule.accept.map { $0(ns.substring(with: m.range)) } ?? true
    }
  }

  /// Odbiór 2 #7: wiersz złamany ukośnikiem wstecznym skleja się przed regułami (jak `joinContinued` w usłudze).
  static func joinContinued(_ s: String) -> String {
    s.replacingOccurrences(of: #"\\\r?\n[ \t]*"#, with: "", options: .regularExpression)
  }

  /// Rodzaje sekretów, o które pytamy (bez `hex`/`base64`, bez powtórzeń, w kolejności reguł).
  public static func secrets(in raw: String) -> [String] {
    let text = joinContinued(raw)
    var out: [String] = []
    for c in compiled where c.rule.strong && !out.contains(c.rule.kind) {
      if !hits(c, in: text).isEmpty { out.append(c.rule.kind) }
    }
    return out
  }

  /// Tekst po maskowaniu wszystkimi regułami: trafienie → `[hidden]` (nazwa zmiennej i separator zostają).
  public static func mask(_ text: String) -> String {
    let joined = joinContinued(text)
    var s = joined
    for c in compiled {
      let ms = hits(c, in: s)
      guard !ms.isEmpty else { continue }
      let out = NSMutableString(string: s)
      for m in ms.reversed() {
        out.replaceCharacters(in: m.range, with: c.re.replacementString(for: m, in: s, offset: 0, template: c.rule.template))
      }
      s = out as String
    }
    return s == joined ? text : s
  }

  public static func clipText(_ s: String) -> String { s.count <= maxText ? s : String(s.prefix(maxText)) }
}

/// Decyzja przed wysłaniem zrzutu do usługi.
public enum GlaukaLookDecision: Equatable, Sendable {
  /// Menedżer haseł na wierzchu: zdanie, bez zrzutu.
  case refuse(String)
  /// Sekret w tekście: pytanie (domyślnie sam tekst po maskowaniu).
  case ask(kinds: [String])
  /// Wysyłka; `noImage` = sam tekst (usługa w trybie tekstowym albo wybór „Send text only”).
  case send(noImage: Bool)

  public static func decide(frontBundle: String?, text: String, serviceLook: String?) -> GlaukaLookDecision {
    if GlaukaLookPolicy.isPasswordManager(frontBundle) { return .refuse(GlaukaLookPolicy.refuseSentence) }
    let kinds = GlaukaLookPolicy.secrets(in: text)
    if !kinds.isEmpty { return .ask(kinds: kinds) }
    return .send(noImage: serviceLook == "text")
  }
}

/// Odpowiedź na pytanie o sekret.
public enum GlaukaSecretChoice: String, Equatable, Sendable { case textOnly, anyway, cancel }

/// Look do sesji dnia (`SuperagentSessionRequest.look`, WP-SUPERAGENT-CC §16.2): zrzut, tekst, aplikacja z przodu.
public struct GlaukaLookPayload: Equatable, Sendable {
  public var shot: String?
  public var text: String
  public var frontApp: String?
  public var noImage: Bool
  /// Z1: `true` tylko po „Send anyway” — bez tego usługa przy sekrecie w tekście wymusza tryb tekstowy.
  public var secretOk: Bool

  public init(shot: String?, text: String, frontApp: String?, noImage: Bool, secretOk: Bool = false) {
    self.shot = shot; self.text = text; self.frontApp = frontApp; self.noImage = noImage; self.secretOk = secretOk
  }

  /// Sekret: „Send text only” (domyślne) = bez obrazu i tekst maskowany; „Send anyway” = jak jest.
  public static func make(shot: String?, text: String, frontApp: String?, noImage: Bool,
                          choice: GlaukaSecretChoice? = nil) -> GlaukaLookPayload? {
    switch choice {
    case .cancel?: return nil
    case .textOnly?:
      return GlaukaLookPayload(shot: nil, text: GlaukaLookPolicy.clipText(GlaukaLookPolicy.mask(text)), frontApp: frontApp,
                               noImage: true)
    default:
      return GlaukaLookPayload(shot: noImage ? nil : shot, text: GlaukaLookPolicy.clipText(text), frontApp: frontApp,
                               noImage: noImage || shot == nil, secretOk: choice == .anyway)
    }
  }

  public var json: [String: Any] {
    var o: [String: Any] = ["text": text, "noImage": noImage]
    if secretOk { o["secretOk"] = true }
    if let s = shot { o["shot"] = s }
    if let f = frontApp { o["frontApp"] = f }
    return o
  }
}

// MARK: - Look z kliknięcia (WP-SUPERAGENT-CC §16.2)

public enum GlaukaLookPhase: Equatable, Sendable {
  case idle
  /// Zrzut w toku.
  case shooting
  /// Sekret na zrzucie: pytanie przed wysłaniem (odpowiada tylko kursor).
  case askingSecret(kinds: [String])
  /// Wysłane do sesji dnia (czeka na wynik trasy).
  case sent
}

public enum GlaukaLookEffect: Equatable, Sendable {
  case deleteShot
  case submit(GlaukaLookPayload)
  case say(String)
}

/// Look z kliknięcia: zrzut → reguły (menedżer haseł = zdanie, sekret = pytanie kursorem) → wysyłka do sesji dnia.
/// Bez mikrofonu, bez słów i bez skrótu.
public struct GlaukaLookSession: Equatable, Sendable {
  public private(set) var phase: GlaukaLookPhase = .idle
  public private(set) var shot: String?
  public private(set) var text = ""
  public private(set) var frontApp: String?
  public private(set) var serviceLook: String?

  public init() {}

  public var active: Bool { phase != .idle && phase != .sent }

  /// Kliknięcie „Look at my screen” albo oka: zrzut rusza. W trakcie Look kolejne kliknięcie nic nie robi.
  public mutating func trigger(serviceLook: String?) -> [GlaukaLookEffect] {
    switch phase {
    case .idle, .sent:
      self = GlaukaLookSession()
      phase = .shooting
      self.serviceLook = serviceLook
      return []
    case .shooting, .askingSecret:
      return []
    }
  }

  /// Zrzut gotowy: menedżer haseł = zdanie bez zrzutu, sekret = pytanie, inaczej wysyłka od razu.
  public mutating func shotReady(name: String?, text: String, frontApp: String?) -> [GlaukaLookEffect] {
    guard phase == .shooting else { return name == nil ? [] : [.deleteShot] }
    shot = name
    self.text = text
    self.frontApp = frontApp
    switch GlaukaLookDecision.decide(frontBundle: frontApp, text: text, serviceLook: serviceLook) {
    case let .refuse(s):
      phase = .idle
      return (name == nil ? [] : [.deleteShot]) + [.say(s)]
    case let .ask(kinds):
      phase = .askingSecret(kinds: kinds)
      return []
    case let .send(noImage):
      guard let look = GlaukaLookPayload.make(shot: shot, text: text, frontApp: frontApp, noImage: noImage) else {
        phase = .idle
        return shot == nil ? [] : [.deleteShot]
      }
      phase = .sent
      return (noImage && shot != nil ? [.deleteShot] : []) + [.submit(look)]
    }
  }

  /// Zrzut się nie udał (brak zgody, błąd): zdanie, koniec.
  public mutating func shotFailed(_ sentence: String) -> [GlaukaLookEffect] {
    guard active else { return [] }
    phase = .idle
    return [.say(sentence)]
  }

  /// Odpowiedź na pytanie o sekret — wyłącznie kliknięciem w pigułkę.
  public mutating func answerSecret(_ c: GlaukaSecretChoice) -> [GlaukaLookEffect] {
    guard case .askingSecret = phase else { return [] }
    guard let look = GlaukaLookPayload.make(shot: shot, text: text, frontApp: frontApp, noImage: serviceLook == "text",
                                            choice: c) else {
      phase = .idle
      return shot == nil ? [] : [.deleteShot]
    }
    phase = .sent
    return (look.shot == nil && shot != nil ? [.deleteShot] : []) + [.submit(look)]
  }

  /// Z10b: blokada ekranu albo zmiana sesji — Look gaśnie bez wysyłki, zrzut kasowany.
  public mutating func lock() -> [GlaukaLookEffect] {
    guard active else { return shot == nil ? [] : [.deleteShot] }
    phase = .idle
    let fx: [GlaukaLookEffect] = shot == nil ? [] : [.deleteShot]
    shot = nil
    return fx
  }

  /// Esc (także globalny przy pytaniu o sekret) albo „Cancel”: zrzut kasowany, nic nie idzie.
  public mutating func cancel() -> [GlaukaLookEffect] {
    guard active else { return [] }
    phase = .idle
    return shot == nil ? [] : [.deleteShot]
  }

  public mutating func finish() { phase = .idle }
}

/// Klawisze przy Look (WP-SUPERAGENT-CC §16.2, §16.6): pytanie o sekret odpowiada tylko na kursor; jedyny klawisz to
/// Esc, który anuluje (niczego nie wysyła) — także z innego programu, bo fokus zostaje zwykle tam, skąd zrobiono zrzut.
public enum GlaukaLoopKeyPolicy {
  /// Okno modularOS, z którego przyszedł klawisz: okno postaci albo inne.
  public enum Source: Equatable, Sendable { case owl, other }

  /// Czy klawisz idzie do Look: wyłącznie Esc bez modyfikatorów przy trwającym Look (Enter i spacja nigdy).
  public static func routes(keyCode: UInt16, modifiers: Bool, source: Source, lookActive: Bool) -> Bool {
    lookActive && keyCode == 53 && !modifiers
  }

  /// Esc z innego programu (skrót globalny) tylko przy pytaniu o sekret; skrót zdejmowany z końcem pytania.
  public static func escapeEverywhere(_ phase: GlaukaLookPhase) -> Bool {
    if case .askingSecret = phase { return true }
    return false
  }
}
