// Klucz głosu w Ustawieniach › Voice (GLOS, 14.11) jako dane:
// dostawca (ElevenLabs / głos Maca), stan klucza (maska `sk_…••••` + Remove, nigdy wartość), przełącznik „Allow
// superagent to use this key” (domyślnie wyłączony), wynik „Test voice”. Teksty po angielsku (K0-87). Okna rysują
// to w `Sources/moduleONE/Settings`; samo pole na klucz (`SecureField`) żyje tylko w widoku i oddaje
// tekst prosto do sejfu — wartość nie przechodzi przez `OnbAction`, stan ani log. Bez AppKit.
import Foundation

/// Wynik przycisku „Test voice”.
public enum VoiceTestState: Equatable, Sendable {
  case idle
  /// Pierwsza wypowiedź jeszcze trwa.
  case playing(SpeechEngineKind)
  /// Zagrał głos Maca zamiast chmury (powód: klasa błędu chmury; nil = brak klucza albo wybrany głos Maca).
  case fellBack(CloudSpeechFailure?)
}

/// Stan sekcji klucza głosu.
public struct VoiceKeyPane: Equatable, Sendable {
  public var provider: KeyProvider
  /// Ustawienia › Voice: głos z chmury (a nie Maca).
  public var cloudVoice: Bool
  public var key: KeyStatus
  public var test: VoiceTestState
  /// Ostatni zapis z pola nie przeszedł (zły format) — podpis pod polem.
  public var invalid: KeyFormatProblem?

  public init(provider: KeyProvider = .elevenlabs, cloudVoice: Bool = true, key: KeyStatus = .none,
              test: VoiceTestState = .idle, invalid: KeyFormatProblem? = nil) {
    self.provider = provider
    self.cloudVoice = cloudVoice
    self.key = key
    self.test = test
    self.invalid = invalid
  }

  /// Wypowiedzi pójdą do chmury.
  public var usesCloud: Bool { cloudVoice && key.masked != nil }
}

public enum VoicePaneCopy {
  public static let sectionLead = "How the owl sounds, and when it speaks."
  public static let keyPlaceholder = "Paste API key"

  public static let providers: [(id: String, label: String)] = [("cloud", "ElevenLabs"), ("mac", "This Mac")]

  // WP-GLAUKA-ROZMOWA §10: głos odpowiedzi Glauki, nasłuch po odpowiedzi, dziennik pracy demona.
  public static let replyVoices: [(id: String, label: String)] = [("cloud", "ElevenLabs"), ("mac", "Mac"), ("off", "Off")]
  public static let cloudPrivacy = "The superagent's answer is sent to ElevenLabs to be read aloud. Nothing else is sent."
  public static let keepListeningSub = "After the owl speaks, the microphone stays open for 6 seconds so you can go on. A click stops it."
  public static let journalSub = "Local text files in ~/.modular-context/journal. What your agents did, by day. It stays on this Mac."

  public static func replyVoiceSub(_ v: ReplyVoice, hasKey: Bool) -> String {
    switch v {
    case .cloud: return hasKey ? cloudPrivacy : cloudPrivacy + " Until you add a key, the owl uses this Mac's voice."
    case .mac: return "The voice built into macOS. Nothing leaves this Mac."
    case .off: return "Answers stay in text only."
    }
  }

  public static func providerSub(_ p: VoiceKeyPane) -> String {
    if !p.cloudVoice { return "The voice built into macOS. Nothing leaves this Mac." }
    if p.key.masked == nil { return "Natural voice. Needs your ElevenLabs API key; until then the owl uses this Mac's voice." }
    return "Natural voice. Answers the owl reads aloud are sent to ElevenLabs."
  }

  public static func keySub(_ p: VoiceKeyPane) -> String {
    if let bad = p.invalid {
      switch bad {
      case .empty: return "Paste the key first."
      case .tooShort, .tooLong, .characters: return "That doesn't look like an API key. Copy it again from ElevenLabs."
      }
    }
    switch p.key {
    case .none: return "Kept in the macOS keychain. Only modularOS can read it."
    case .stored: return "In the keychain. Only modularOS can read it."
    case .unreadable: return "modularOS can't read the saved key, so the owl uses this Mac's voice. Remove it and paste it again."
    }
  }

  public static func testLine(_ t: VoiceTestState) -> String? {
    switch t {
    case .idle: return nil
    case .playing(.cloud): return "Playing with ElevenLabs…"
    case .playing(.apple): return "Playing with this Mac's voice…"
    case .fellBack(nil): return "Played with this Mac's voice."
    case .fellBack(.auth?): return "ElevenLabs refused the key. Played with this Mac's voice."
    case .fellBack(.quota?): return "ElevenLabs quota is used up. Played with this Mac's voice."
    case .fellBack(.network?), .fellBack(.timeout?): return "ElevenLabs didn't answer. Played with this Mac's voice."
    case .fellBack(_?): return "ElevenLabs didn't work. Played with this Mac's voice."
    }
  }

  /// Zdanie „Test voice” w języku czytania.
  public static func sample(language: String) -> String {
    language == "en" ? "Hi, it's your owl. This is how I sound when I read your answers."
      : "Cześć, tu sowa. Tak brzmię, kiedy czytam ci odpowiedzi."
  }
}
