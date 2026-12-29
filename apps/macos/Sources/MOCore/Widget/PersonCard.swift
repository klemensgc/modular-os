// Karta osoby pod wcięciem (WP-KARTA-PYTANIA §1): co superagent proponuje zrobić z pytaniem albo plikiem. To ta sama karta
// co pytanie i zgoda agenta (`R2CardView`), tylko z innymi danymi: osoba z sową w miejscu agenta, jej pytanie, propozycja w
// bloku polecenia i przyciski tej karty. Tu czysta logika: teksty, wymiary i to, która karta stoi na liście. Dane i
// kliknięcia trzyma `Engine/PersonCards.swift`.
import CoreGraphics
import Foundation

/// Przycisk karty.
public enum PersonCardAction: String, Equatable, Sendable {
  case allow, edit, answer, open, later
}

public struct PersonCardButton: Equatable, Sendable {
  public var action: PersonCardAction
  public var title: String
  /// Kremowy przycisk, jak „Allow”; pozostałe jak „Deny”.
  public var primary = false
}

/// Wiersze tekstów karty zmierzone krojem (`PersonCards.measure`), bez limitów.
public struct PersonCardLines: Equatable, Sendable {
  public var question = 0
  public var files = 0
  public var line = 0
  public init(question: Int = 0, files: Int = 0, line: Int = 0) {
    self.question = question
    self.files = files
    self.line = line
  }
}

/// Wszystko, co karta rysuje.
public struct PersonCardFace: Equatable, Sendable {
  /// Gdzie ma wejść polecenie: nazwa z listy aplikacji, nigdy z propozycji.
  public enum Target: Equatable, Sendable {
    case open(title: String, project: String?)
    /// Lista sesji właśnie się wczytuje.
    case unknown
    case gone
  }

  public var id: String
  public var sum: String
  public var kind: EngineState.Proposal.Kind
  public var slug: String
  /// Barwa sowy; `computer` = znak komputera zamiast niej.
  public var metal: String
  public var computer: Bool
  /// „Ann Lee” i „asks”.
  public var name: String
  public var says: String
  public var age: String?
  public var question: String
  public var target: String?
  public var body: String?
  public var files: String?
  /// Jedno zdanie nad przyciskami.
  public var line: String?
  public var buttons: [PersonCardButton]
  /// Klik poszedł do silnika.
  public var busy = false
  public var lines = PersonCardLines()

  public static let rowPrefix = "person:"
  public static func rowId(_ id: String) -> String { rowPrefix + id }
  public var rowId: String { Self.rowId(id) }
  public var headline: String { "\(name) \(says)" }
  /// Teksty do pomiaru: zmiana któregokolwiek to nowy pomiar.
  public var measureKey: String { [question, files ?? "", line ?? ""].joined(separator: "\u{1F}") }

  static let fileInTitle = 24
  static let notNow = "Not now", stop = "Stop"
  static let comesBack = "Its answer comes back here for your OK."
  static let nothingYet = "Your superagent has no answer yet."
  static let loading = "Loading your conversations…"

  /// `note` = zdanie po nieudanym kliknięciu, `wait` = co mówi droga do sesji.
  public static func make(_ p: EngineState.Proposal, title: String, target: Target = .unknown, wait: PassDelivery.Wait? = nil,
                          note: String? = nil, busy: Bool = false, now: Date) -> PersonCardFace {
    var f = PersonCardFace(id: p.id, sum: p.sum, kind: p.kind, slug: p.person.slug, metal: EngineRows.metal(p.person.slug), computer: p.person.computer,
                           name: title, says: "asks", age: p.at.map { WidgetShortClock.text(ms: now.timeIntervalSince($0) * 1000) },
                           question: visible(p.question), buttons: [], busy: busy)
    if let file = p.file.map(visible) {
      // Nagłówek ma jeden wiersz: dłuższa nazwa stoi w całości pod nim.
      if file.count <= fileInTitle { f.says = "sent \(file)" } else { (f.says, f.question) = ("sent a file", file) }
    }
    if !p.files.isEmpty {
      f.files = "With " + (p.files.count > 2 ? "\(p.files.count) files: " : "") + p.files.map(visible).joined(separator: ", ")
    }
    let later = PersonCardButton(action: .later, title: notNow)
    let allow = PersonCardButton(action: .allow, title: "Allow", primary: true)
    switch p.kind {
    case .answer:
      f.body = visible(p.text)
      f.buttons = [allow, PersonCardButton(action: .edit, title: "Edit"), later]
    case .pass:
      f.body = visible(p.text)
      f.line = p.tail == nil ? nil : comesBack
      f.buttons = [allow, later]
      var short = ""
      switch target {
      case let .open(t, project):
        short = clip(visible(t), 40)
        f.target = "For “\(visible(t))”" + (project.map { " · \(visible($0))" } ?? "")
      // Bez nazwy rozmowy człowiek nie wie, na co się zgadza.
      case .unknown: (f.line, f.buttons) = (loading, [later])
      case .gone: (f.line, f.buttons) = (PassDelivery.closed, [later])
      }
      if p.state == .allowed {
        // Pierwsza próba trwa chwilę: do jej wyniku karta stoi, jak stała, z wygaszonymi przyciskami.
        if let wait {
          if !short.isEmpty { f.line = wait == .never ? "modularOS can't type into “\(short)”." : "Goes in as soon as “\(short)” is free." }
          f.buttons = [PersonCardButton(action: .later, title: stop)]
        } else if case .open = target {
          f.busy = true
        } else {
          f.buttons = [PersonCardButton(action: .later, title: stop)]
        }
      }
    case .admit:
      f.says = "asks you for the first time"
      f.line = "Let your superagent look into questions from \(p.person.first)?"
      f.buttons = [allow, later]
    case .stuck:
      f.line = p.why.map { $0.last.map { ".!?…".contains($0) } == true ? $0 : $0 + "." } ?? nothingYet
      f.buttons = [PersonCardButton(action: .answer, title: "Answer", primary: true),
                   PersonCardButton(action: .open, title: "Open conversation"), later]
    }
    if let note { f.line = note }
    return f
  }

  /// Cudzy tekst jako dane, tak samo jak polecenie na karcie zgody: znak, którego nie widać, stoi jako „�”.
  public static func visible(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.map { u in
      u == "\t" ? " " : u == "\r" ? "\n" : WidgetOpenCard.hidden.contains(u) ? "\u{FFFD}" : u
    }))
  }

  static func clip(_ s: String, _ max: Int) -> String { s.count <= max ? s : String(s.prefix(max - 1)) + "…" }
}

public extension R2CardLayout {
  static let personOwl = CGSize(width: 24, height: 20)
  /// Wiersze pod pytaniem i pod blokiem (cel, pliki, zdanie) krojem 13 pt i ich odstęp od bloku.
  static let personNear: CGFloat = 6
  static let personFilesMax = 2
  static let personLineMax = 3

  /// Karta osoby: pytanie jak w karcie pytania („Show more” od czwartego wiersza), propozycja w bloku karty zgody. Za
  /// mało miejsca: najpierw maleje blok (i tak się przewija), potem rozwinięte pytanie.
  static func personGeometry(_ f: PersonCardFace, listWidth: CGFloat, cellWidth: CGFloat?, full: Bool,
                             room: CGFloat) -> (card: WidgetCardGeometry, command: WidgetOpenCard.Command?) {
    var g = WidgetCardGeometry()
    var cmd: WidgetOpenCard.Command?
    if !f.question.isEmpty {
      let all = max(1, f.lines.question)
      g.questionMore = all > WidgetLineLayout.maxQuestionLines && !full
      g.questionLines = min(full ? questionFullMax : WidgetLineLayout.maxQuestionLines, all)
    }
    if let b = f.body {
      let cw = commandWidth(inner: innerWidth(listWidth: listWidth))
      var c = WidgetOpenCard.command(WidgetPermission(tool: "", command: b), chars: max(8, Int((cw / max(1, cellWidth ?? SurfaceTokens.charWidth)).rounded(.down))))
      c.lineWidth = cw
      // Niewidoczny znak zwykłego tekstu (np. w emoji) stoi jako „�” i nie odbiera zgody, bo nic się tu nie uruchamia.
      c.fullyShown = true
      cmd = c
      g.commandLines = min(WidgetLineLayout.maxCommandLines, max(1, c.lines.count))
    }
    func natural() -> CGFloat {
      var parts: [CGFloat] = []
      if g.questionLines > 0 { parts.append(questionLine * CGFloat(g.questionLines) + (g.questionMore ? showMore : 0)) }
      var block: [CGFloat] = []
      if f.target != nil { block.append(askCardLine) }
      if cmd != nil { block.append(commandLine * CGFloat(g.commandLines) + 2 * commandPadV) }
      if f.files != nil { block.append(askCardLine * CGFloat(personFiles(f))) }
      if f.line != nil { block.append(askCardLine * CGFloat(personLine(f))) }
      if !block.isEmpty { parts.append(block.reduce(0, +) + personNear * CGFloat(block.count - 1)) }
      parts.append(action)
      return parts.reduce(0, +) + gap * CGFloat(parts.count - 1)
    }
    while header + natural() + pad > room, g.commandLines > 3 { g.commandLines -= 1 }
    while header + natural() + pad > room, g.questionLines > 1 { g.questionLines -= 1 }
    g.body = natural()
    g.card = header + g.body + pad
    return (g, cmd)
  }

  static func personFiles(_ f: PersonCardFace) -> Int { min(personFilesMax, max(1, f.lines.files)) }
  static func personLine(_ f: PersonCardFace) -> Int { min(personLineMax, max(1, f.lines.line)) }
}

public extension WidgetLines {
  /// Karta osoby jako rozłożona linia; `alone` = stoi sama pod pasem, inaczej nad listą.
  static func personCard(_ f: PersonCardFace, r3: WidgetR3Context, alone: Bool) -> WidgetOpenLine {
    let bodyMax = WidgetLineLayout.bodyMax(band: r3.bandHeight, ceiling: r3.ceiling)
    let chrome = alone ? WidgetLineLayout.cardPadTop + WidgetLineLayout.cardPadBottom : 2 * WidgetLineLayout.inlineCardGap
    // Pod kartą zostają osoby, dwa wiersze agentów i „Others”.
    let people = CGFloat(min(r3.people.count, EngineRows.shown) + (r3.setup == nil ? 0 : 1)) * WidgetLineLayout.line
    let list = WidgetLineLayout.listPadTop + people + 2 * WidgetLineLayout.listRow + WidgetLineLayout.othersRow
      + WidgetLineLayout.listPadBottom
    let room = bodyMax - chrome - (alone ? 0 : list)
    var line = WidgetLine(id: f.rowId, kind: .agent, agentId: nil, name: f.name, hue: .amber, sentence: f.says)
    line.action = .none
    // `.waiting`, nie pytanie: karta osoby nie trzyma dzierżawy widza u usługi.
    let row = WidgetListRow(id: f.rowId, name: f.name, state: .waiting, status: f.says, corner: f.age, card: .waiting(f.says),
                            send: f.busy ? .sending(option: nil) : nil)
    line.row = row
    let (g, cmd) = R2CardLayout.geometry(.person(f), row: row, listWidth: r3.listWidth, cellWidth: r3.cellWidth, measure: nil,
                                         full: r3.showMore.contains(row.id), dictation: false, room: room)
    let h = chrome + g.card
    var o = WidgetOpenLine(line: line, row: row, content: .person(f),
                           geometry: WidgetOpenGeometry(height: h, questionLines: g.questionLines, questionGap: R2CardLayout.gap,
                                                        padBottom: WidgetLineLayout.cardPadBottom, optionsScroll: false),
                           commandLines: g.commandLines, height: h, command: cmd)
    o.card = g
    return o
  }
}

public extension WidgetViewState {
  /// Karta osoby na ekranie: sama (`alone`) albo nad listą, policzoną już z miejscem na nią (`r3.ceiling`).
  func withPersonCard(_ o: WidgetOpenLine?, alone: Bool, keepOpen: Bool) -> WidgetViewState {
    guard let o, var b = body else { return self }
    var lines: WidgetLinesBody
    if alone {
      lines = WidgetLinesBody(mode: .open(o.row.id))
      lines.keepOpen = keepOpen
    } else {
      guard let l = b.lines, l.mode == .lines else { return self }
      lines = l
      lines.inlineCardId = nil
      lines.personOnTop = true
    }
    lines.open = o
    lines.height += o.height
    var s = self
    b.kind = .lines
    b.lines = lines
    s.body = b
    return s
  }
}

/// Która karta osoby stoi na rozwiniętej liście. Karta, która już stoi (osoby albo agenta), zostaje do końca; pod
/// kursorem nowa nie wchodzi na listę, najwyżej na miejsce tej, która właśnie zeszła.
public struct PersonCardSlot: Equatable, Sendable {
  public private(set) var shown: String?
  private var opened = false
  private var agentStood = false

  public init() {}

  /// `first` = najstarsza karta, przy czekającym agencie tylko taka, która sama czeka na klik; `agentCard` = na liście stoi karta agenta, `holds` = kursor nad listą.
  public mutating func pick(first: String?, alive: Set<String>, agentCard: Bool, holds: Bool) -> String? {
    let fresh = !opened, freed = shown != nil || agentStood
    opened = true
    if let s = shown, alive.contains(s) { return s }
    let agent = agentCard && !fresh && shown == nil
    shown = agent || !(fresh || freed || !holds) ? nil : first
    agentStood = agentCard && shown == nil
    return shown
  }

  /// Sama karta (rozłożona bez listy): `person` = osoby, nil = agenta.
  public mutating func alone(_ person: String?) {
    opened = true
    shown = person
    agentStood = person == nil
  }

  /// Lista zwinięta albo zasłonięta: następne rozwinięcie wybiera od nowa.
  public mutating func reset() { self = PersonCardSlot() }
}

/// Które karty już się same pokazały: każda nowa treść rozkłada się raz, zawsze najstarszą kartą.
public struct PersonCardNews: Equatable, Sendable {
  private var shown: Set<String> = []
  private var known: Set<String> = []

  public init() {}

  /// `keys` = karty czekające na klik, najstarsza pierwsza.
  public func waits(_ keys: [String]) -> Bool {
    guard let first = keys.first else { return false }
    return !shown.contains(first) || !known.isSuperset(of: keys)
  }

  public mutating func showed(_ key: String, of keys: [String]) {
    shown = shown.intersection(keys).union([key])
    known = Set(keys)
  }
}
