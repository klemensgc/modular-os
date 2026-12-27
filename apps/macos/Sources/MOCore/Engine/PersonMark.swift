// Głowa osoby przy wcięciu: barwa i znak czekającego pytania albo osoby, która wróciła do sieci.
import Foundation

/// Głowa osoby: barwa rzeźby, zarys (przed zawarciem pary), przygaszenie (nieosiągalny Mac).
public struct MPHead: Equatable, Sendable {
  public var metal: String
  public var outline: Bool
  public var faded: Bool

  public init(metal: String, outline: Bool, faded: Bool = false) {
    self.metal = metal
    self.outline = outline
    self.faded = faded
  }
}

public enum MultiplayerPeopleLook {
  /// Barwy głów.
  public static let metals = ["patina", "amethyst", "steel", "moss", "garnet", "copper"]
  /// Klucze z wersji 2: ślad, że Multiplayer był tu używany (`MultiplayerArming`), i zamiar zaproszenia Maca.
  public static let intentKey = "multiplayer.people.intent"
  public static let metalKey = "multiplayer.people.metal"
}

/// Rzeczy od ludzi słowami: lista `waiting` niesie pytania i pliki do przyjęcia, więc liczba ma mówić prawdę o obu.
public enum PeopleWaitingCopy {
  static func things(_ n: Int, files: Int) -> String {
    let word = files == 0 ? "question" : files == n ? "file" : "thing"
    return "\(n) \(word)\(n == 1 ? "" : "s")" + (files > 0 && files < n ? " from people" : "")
  }

  /// Menu paska: „1 question is waiting for you”, „2 files are waiting for you”, „3 things from people are waiting for you”.
  public static func menu(_ n: Int, files: Int) -> String {
    things(n, files: files) + (n == 1 ? " is waiting for you" : " are waiting for you")
  }
}

/// Znak przy wcięciu: czyja głowa, jaka barwa, ile pytań czeka i które otworzyć klikiem.
public struct MultiplayerBandAsk: Equatable, Sendable {
  public var peerId: String
  public var metal: String
  public var count: Int
  /// Ile z `count` to pliki.
  public var files: Int
  public var questionId: String
  /// Osoba wróciła do sieci (zielona kropka) zamiast czekającego pytania (`?`).
  public var back: Bool
  /// Imię i nazwisko (podpowiedź); puste = starszy silnik.
  public var name: String
  /// Nieprzeczytana odpowiedź od tej osoby.
  public var unread: Bool
  /// Wspólny komputer: znak komputera, nigdy głowa.
  public var computer: Bool
  /// Zielona kropka: osoba wróciła albo odpowiedziała. Czekające pytanie ma pierwszeństwo.
  public var green: Bool { count == 0 && unread || back }

  public init(peerId: String, metal: String, count: Int, files: Int = 0, questionId: String, back: Bool = false, name: String = "", unread: Bool = false, computer: Bool = false) {
    self.computer = computer
    self.back = back
    self.name = name
    self.unread = unread
    self.files = files
    self.peerId = peerId
    self.metal = metal
    self.count = count
    self.questionId = questionId
  }

  /// Etykieta dla czytnika ekranu.
  public var spoken: String {
    if !name.isEmpty { return name + (count > 0 ? ", \(PeopleWaitingCopy.menu(count, files: files))" : unread ? ", new answer" : "") }
    if back { return "A person is back on your network" }
    if count == 1 { return files == 1 ? "A file from a person" : "A question from a person" }
    let t = PeopleWaitingCopy.things(count, files: files)
    return t.hasSuffix(" from people") ? t : t + " from people"
  }
}
