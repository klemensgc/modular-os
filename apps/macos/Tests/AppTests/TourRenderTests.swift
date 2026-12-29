// Kadry kart oprowadzenia (WP-ONBOARDING-WCIECIE §9): każda karta w każdym stanie na klatce końcowej, kluczowe chwile
// ruchu, Codex, Mac bez wcięcia i szeroki pas. ImageRenderer 2×, bez okien. Pliki PNG tylko z MO_ZRZUTY=<katalog>;
// bez niego test pilnuje, że karty oprowadzenia są równej wysokości, przyciski się mieszczą, a obrazek nie jest pusty.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite("Oprowadzenie · kadry", .serialized)
struct TourRenderTests {
  private static let band: CGFloat = 32

  init() {
    // Testy nie mają paczki aplikacji: ten sam arkusz sowy z repo.
    TourGlauka.file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Resources/Pets/glauka/spritesheet.webp")
  }

  private func context(_ edit: (inout TourContext) -> Void = { _ in }) -> TourContext {
    var c = TourContext()
    c.network = .on
    c.base = .idle
    edit(&c)
    return c
  }

  private func panel(_ card: TourCard, width: CGFloat = TourPanelView.width, camera: Bool = true) -> TourPanelModel {
    let m = TourPanelModel(card: card, bandHeight: camera ? Self.band : 24) { _ in }
    m.camera = camera
    m.width = width
    return m
  }

  @discardableResult
  private func image(_ m: TourPanelModel, _ name: String, at t: Double = .infinity) throws -> CGImage {
    let view = TourPanelView(model: m).environment(\.tourClock, t).environment(\.colorScheme, .dark)
      .padding(.horizontal, 40).padding(.bottom, 30).background(Color(white: 0.55))
    let r = ImageRenderer(content: view)
    r.scale = 2
    let img = try #require(r.cgImage)
    if let dir = ProcessInfo.processInfo.environment["MO_ZRZUTY"], !dir.isEmpty {
      try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
      try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
    return img
  }

  /// Wszystkie karty oprowadzenia ze stanami.
  private var cards: [(String, TourCard)] {
    var out: [(String, TourCard)] = [
      ("1-kropki", TourCopy.card(.dots, context())),
      ("1-kropki-wylaczone", TourCopy.card(.dots, context { $0.notchOn = false })),
      ("1-kropki-bez-silnika", TourCopy.card(.dots, context { $0.engineAbsent = true })),
      ("2-polecenia", TourCopy.card(.skills, context())),
      ("2-polecenia-codex", TourCopy.card(.skills, context { $0.client = "codex" })),
      ("3-tailscale", TourCopy.card(.tailscale, context())),
      ("3-tailscale-brak", TourCopy.card(.tailscale, context { $0.network = .missing })),
      ("3-tailscale-wylaczony", TourCopy.card(.tailscale, context { $0.network = .signedOut })),
      ("3-tailscale-czeka-na-zgode", TourCopy.card(.tailscale, context { $0.network = .needsApproval })),
      ("3-tailscale-nikogo", TourCopy.card(.tailscale, context { $0.network = .alone })),
      ("3-tailscale-nie-wiadomo", TourCopy.card(.tailscale, context { $0.network = .unknown })),
      ("4-sowa", TourCopy.card(.owl, context())),
      ("4-sowa-powiadomienie", TourCopy.card(.owl, context { $0.notchOn = false; $0.notifies = true })),
      ("4-sowa-sama-rozmowa", TourCopy.card(.owl, context { $0.notchOn = false; $0.client = "codex" })),
      ("5a-baza", TourCopy.card(.base, context())),
      ("5a-baza-codex", TourCopy.card(.base, context { $0.client = "codex" })),
      ("5a-baza-starszy-silnik", TourCopy.card(.base, context { $0.base = .legacy })),
      ("5b-budowa-poczatek", TourCopy.card(.base, context { $0.base = .building(done: 0, total: 0) })),
      ("5b-budowa", TourCopy.card(.base, context { $0.base = .building(done: 3, total: 10) })),
      ("5b-budowa-7-z-10", TourCopy.card(.base, context { $0.base = .building(done: 7, total: 10) })),
      ("5b-budowa-zatrzymywana", TourCopy.card(.base, context { $0.base = .building(done: 3, total: 10); $0.stopping = true })),
      ("5b-wstrzymana", TourCopy.card(.base, context { $0.base = .paused(done: 4, total: 10) })),
      ("5b-wstrzymana-poczatek", TourCopy.card(.base, context { $0.base = .paused(done: 0, total: 10) })),
      ("5a-baza-tylko-aplikacja", TourCopy.card(.base, context { $0.onlyClaudeApp = true })),
      ("5d-no-client-tylko-aplikacja", TourCopy.card(.base, context { $0.base = .needs(.noClient, saved: false); $0.onlyClaudeApp = true })),
      ("5c-gotowa", TourCopy.card(.base, context { $0.base = .ready })),
      ("5e-bez-silnika", TourCopy.card(.base, context { $0.engineAbsent = true; $0.base = .noEngine })),
    ]
    out += TourNeed.allCases.flatMap { n in [("", true), ("-pusto", false)].map { name, saved in
      ("5d-\(n.rawValue)\(name)", TourCopy.card(.base, context { $0.base = .needs(n, saved: saved) }))
    } }
    return out
  }

  @Test func kazdaKartaRownejWysokosciIZObrazkiem() throws {
    #expect(TourGlauka.sheet != nil, "prawdziwa sowa z arkusza")
    var heights: [String: Int] = [:]
    for (name, card) in cards {
      let img = try image(panel(card), name)
      heights[name] = img.height
      #expect(img.width == Int(2 * (TourPanelView.width + 2 * TourPanelView.ear + 80)), "\(name): treść nie rozpycha karty")
      #expect(try ink(img) > 0.004, "\(name): obrazek pusty")
    }
    #expect(Set(heights.values).count == 1, "„Next” stoi w miejscu: \(heights)")
    try image(panel(TourCopy.whereToOpen), "6-gdzie-otwierac")
  }

  @Test func przyciskiMieszczaSieWKarcie() {
    for (name, card) in cards {
      let bare = HStack(spacing: TourCardView.buttonGap) {
        ForEach(Array(card.buttons.enumerated()), id: \.offset) { _, b in
          Button(b.title) {}.moButton(b.style == .quiet ? .quiet : .primary, size: .small)
        }
      }
      let w = NSHostingView(rootView: bare).fittingSize.width + TourCardView.footerGap + CGFloat(card.steps) * 11
      // Na większości Maków nie ma Inter Tight: krój systemowy jest szerszy i też musi się zmieścić.
      let system = card.buttons.reduce(CGFloat(card.buttons.count - 1) * TourCardView.buttonGap) { sum, b in
        let font = NSFont.systemFont(ofSize: 14, weight: b.style == .quiet ? .medium : .semibold)
        return sum + (b.title as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + (b.style == .quiet ? 0 : 28)
      } + TourCardView.footerGap + CGFloat(card.steps) * 11
      #expect(max(w, system) <= TourPanelView.width - 2 * TourCardView.side, "\(name): \(w), \(system)")
    }
  }

  @Test func chwileRuchu() throws {
    let moments: [(String, TourCard, [Double])] = [
      ("1", TourCopy.card(.dots, context()), [0, 0.9, 1.7, 2.4, 2.9, 3.1]),
      ("2", TourCopy.card(.skills, context()), [0.8, 1.7, 3.6]),
      ("3", TourCopy.card(.tailscale, context()), [0.8, 1.8, 3]),
      ("4", TourCopy.card(.owl, context()), [0.7, 1.3, 2.5, 2.8]),
      ("4p", TourCopy.card(.owl, context { $0.notchOn = false; $0.notifies = true }), [0.8, 2]),
      ("5a", TourCopy.card(.base, context()), [0, 0.9, 1.5]),
      ("5b", TourCopy.card(.base, context { $0.base = .building(done: 0, total: 0) }), [0.8, 1.2]),
      ("1w", TourCopy.card(.dots, context { $0.notchOn = false }), [0, 0.3]),
    ]
    for (name, card, times) in moments {
      for t in times { try image(panel(card), "ruch-\(name)-\(String(format: "%.1f", t))", at: t) }
    }
    // Karta w połowie wyrastania z pasa i szeroka, gdy pas z kropkami jest szeroki.
    let half = panel(TourCopy.card(.dots, context()))
    half.open = 0.5
    try image(half, "ruch-wyrastanie")
    try image(panel(TourCopy.card(.dots, context()), width: 600), "szeroka-1-kropki")
    try image(panel(TourCopy.card(.owl, context()), width: 600), "szeroka-4-sowa")
    // Mac bez wcięcia: niższy pas i obrazek bez kamery.
    try image(panel(TourCopy.card(.dots, context()), camera: false), "bez-wciecia-1-kropki")
    try image(panel(TourCopy.card(.dots, context { $0.notchOn = false }), camera: false), "bez-wciecia-1-kropki-wylaczone")
    try image(panel(TourCopy.card(.owl, context()), camera: false), "bez-wciecia-4-sowa")
    try image(panel(TourCopy.card(.owl, context { $0.notchOn = false; $0.notifies = true }), camera: false), "bez-wciecia-4-powiadomienie")
    try image(panel(TourCopy.card(.base, context { $0.engineAbsent = true; $0.base = .noEngine }, note: TourCopy.pressEnter)), "5e-po-set-up")
    // Długie zdanie po nieudanym kliknięciu nie ucina karty.
    try image(panel(TourCopy.card(.base, context(), note: "Superagent did not answer. Check that Claude Code is installed and signed in, then click the button once more.")), "dlugi-blad")
  }

  /// Udział narysowanych punktów w pasie obrazka.
  private func ink(_ img: CGImage) throws -> Double {
    let rep = NSBitmapImageRep(cgImage: img)
    var lit = 0, all = 0
    let top = Int(2 * (Self.band + 54)), bottom = top + Int(2 * TourCardView.picture)
    for y in stride(from: top, to: bottom, by: 3) {
      for x in stride(from: 120, to: img.width - 120, by: 3) {
        all += 1
        if let c = rep.colorAt(x: x, y: y), c.brightnessComponent > 0.2 { lit += 1 }
      }
    }
    return Double(lit) / Double(max(1, all))
  }
}
