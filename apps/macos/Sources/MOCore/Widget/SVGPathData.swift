// Mały parser atrybutu `d` ścieżki SVG (WP-NOTCH-DOPASOWANIE §6.1): logo silników w wierszu i w menu rysujemy
// z danych zapisanych w aplikacji (`EngineLogoPaths`), bez plików z sieci i bez zasobów. Obsługuje komendy
// M L H V C S Q T A Z w formie bezwzględnej i względnej, liczby w zapisie zwartym (`-2.647.08`, `1e-3`) i flagi łuku
// bez separatorów; łuki zamienia na krzywe Béziera trzeciego stopnia (co najwyżej 90° na odcinek). Bez AppKit.
import CoreGraphics
import Foundation

public enum SVGPathData {
  /// Element ścieżki po rozwinięciu skrótów (`H`, `V`, `S`, `T`, `A` → linie i krzywe, wszystko bezwzględne).
  public enum Element: Equatable, Sendable {
    case move(CGPoint)
    case line(CGPoint)
    case quad(CGPoint, CGPoint)
    case cubic(CGPoint, CGPoint, CGPoint)
    case close
  }

  public enum Failure: Error, Equatable {
    /// Nieznana komenda albo liczba w miejscu, gdzie powinna stać komenda.
    case badCommand(Int)
    /// Brakująca albo zła liczba (pozycja w tekście).
    case badNumber(Int)
    /// Ścieżka nie zaczyna się od `M`/`m`.
    case missingMove
  }

  /// Elementy ścieżki `d`.
  public static func elements(_ d: String) throws -> [Element] {
    var s = Scanner(Array(d.utf8))
    var out: [Element] = []
    var cur = CGPoint.zero, start = CGPoint.zero
    // Ostatni punkt kontrolny (do `S` i `T`): nil po komendzie innego rodzaju.
    var lastCubic: CGPoint?, lastQuad: CGPoint?
    var cmd: UInt8?
    s.skipSeparators()
    while !s.isAtEnd {
      if let c = s.command() {
        cmd = c
      } else if cmd == nil {
        throw Failure.badCommand(s.i)
      }
      guard let c = cmd else { throw Failure.badCommand(s.i) }
      if out.isEmpty, c != UInt8(ascii: "M"), c != UInt8(ascii: "m") { throw Failure.missingMove }
      let rel = c >= UInt8(ascii: "a")
      func pt() throws -> CGPoint {
        let x = try s.number(), y = try s.number()
        return rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
      }
      var cubicCtl: CGPoint?, quadCtl: CGPoint?
      switch c | 0x20 {
      case UInt8(ascii: "m"):
        cur = try pt()
        start = cur
        out.append(.move(cur))
        // Kolejne pary po `M` to linie (`L`/`l`).
        cmd = rel ? UInt8(ascii: "l") : UInt8(ascii: "L")
      case UInt8(ascii: "l"):
        cur = try pt()
        out.append(.line(cur))
      case UInt8(ascii: "h"):
        let x = try s.number()
        cur = CGPoint(x: rel ? cur.x + x : x, y: cur.y)
        out.append(.line(cur))
      case UInt8(ascii: "v"):
        let y = try s.number()
        cur = CGPoint(x: cur.x, y: rel ? cur.y + y : y)
        out.append(.line(cur))
      case UInt8(ascii: "c"):
        let c1 = try pt(), c2 = try pt(), p = try pt()
        out.append(.cubic(c1, c2, p))
        cubicCtl = c2
        cur = p
      case UInt8(ascii: "s"):
        let c1 = lastCubic.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
        let c2 = try pt(), p = try pt()
        out.append(.cubic(c1, c2, p))
        cubicCtl = c2
        cur = p
      case UInt8(ascii: "q"):
        let c1 = try pt(), p = try pt()
        out.append(.quad(c1, p))
        quadCtl = c1
        cur = p
      case UInt8(ascii: "t"):
        let c1 = lastQuad.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
        let p = try pt()
        out.append(.quad(c1, p))
        quadCtl = c1
        cur = p
      case UInt8(ascii: "a"):
        let rx = try s.number(), ry = try s.number(), rot = try s.number()
        let large = try s.flag(), sweep = try s.flag()
        let p = try pt()
        out += arc(from: cur, to: p, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep)
        cur = p
      case UInt8(ascii: "z"):
        out.append(.close)
        cur = start
        cmd = nil
      default:
        throw Failure.badCommand(s.i)
      }
      lastCubic = cubicCtl
      lastQuad = quadCtl
      s.skipSeparators()
      // Po `Z` musi stać komenda; po innych może stać kolejna porcja liczb tej samej komendy.
      if cmd == nil, !s.isAtEnd, s.peekIsNumber { throw Failure.badCommand(s.i) }
    }
    return out
  }

  /// Ścieżka Core Graphics (wypełnienie nonzero, jak domyślne w SVG).
  public static func path(_ d: String) throws -> CGPath {
    let p = CGMutablePath()
    for e in try elements(d) {
      switch e {
      case let .move(a): p.move(to: a)
      case let .line(a): p.addLine(to: a)
      case let .quad(c, a): p.addQuadCurve(to: a, control: c)
      case let .cubic(c1, c2, a): p.addCurve(to: a, control1: c1, control2: c2)
      case .close: p.closeSubpath()
      }
    }
    return p
  }

  // MARK: łuk → krzywe

  /// Łuk eliptyczny SVG (parametry punktów końcowych, W3C SVG 1.1 F.6.5) jako krzywe Béziera po ≤ 90°.
  static func arc(from p0: CGPoint, to p1: CGPoint, rx rxIn: CGFloat, ry ryIn: CGFloat, rotation deg: CGFloat,
                  large: Bool, sweep: Bool) -> [Element] {
    if p0 == p1 { return [] }
    var rx = abs(rxIn), ry = abs(ryIn)
    if rx == 0 || ry == 0 { return [.line(p1)] }
    let phi = deg * .pi / 180, cp = cos(phi), sp = sin(phi)
    let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
    let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
    // Za mały promień: skala w górę (F.6.6).
    let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
    if lambda > 1 {
      let k = lambda.squareRoot()
      rx *= k
      ry *= k
    }
    let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
    let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
    var coef = den == 0 ? 0 : (max(0, num) / den).squareRoot()
    if large == sweep { coef = -coef }
    let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
    let cx = cp * cx1 - sp * cy1 + (p0.x + p1.x) / 2
    let cy = sp * cx1 + cp * cy1 + (p0.y + p1.y) / 2
    func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
      atan2(ux * vy - uy * vx, ux * vx + uy * vy)
    }
    let ux = (x1 - cx1) / rx, uy = (y1 - cy1) / ry
    let vx = (-x1 - cx1) / rx, vy = (-y1 - cy1) / ry
    let theta1 = angle(1, 0, ux, uy)
    var delta = angle(ux, uy, vx, vy)
    if !sweep && delta > 0 { delta -= 2 * .pi }
    if sweep && delta < 0 { delta += 2 * .pi }
    let n = max(1, Int((abs(delta) / (.pi / 2) - 1e-9).rounded(.up)))
    let step = delta / CGFloat(n)
    let t = 4 / 3 * tan(step / 4)
    func onEllipse(_ a: CGFloat) -> CGPoint {
      let x = rx * cos(a), y = ry * sin(a)
      return CGPoint(x: cx + cp * x - sp * y, y: cy + sp * x + cp * y)
    }
    func derivative(_ a: CGFloat) -> CGPoint {
      let x = -rx * sin(a), y = ry * cos(a)
      return CGPoint(x: cp * x - sp * y, y: sp * x + cp * y)
    }
    var out: [Element] = []
    var a = theta1
    var from = p0
    for i in 0..<n {
      let b = a + step
      let to = i == n - 1 ? p1 : onEllipse(b)
      let da = derivative(a), db = derivative(b)
      let c1 = CGPoint(x: from.x + t * da.x, y: from.y + t * da.y)
      let c2 = CGPoint(x: to.x - t * db.x, y: to.y - t * db.y)
      out.append(.cubic(c1, c2, to))
      from = to
      a = b
    }
    return out
  }

  // MARK: czytnik

  struct Scanner {
    let b: [UInt8]
    var i = 0
    init(_ b: [UInt8]) { self.b = b }

    var isAtEnd: Bool { i >= b.count }

    var peekIsNumber: Bool {
      guard i < b.count else { return false }
      let c = b[i]
      return (c >= 48 && c <= 57) || c == UInt8(ascii: "-") || c == UInt8(ascii: "+") || c == UInt8(ascii: ".")
    }

    mutating func skipSeparators() {
      while i < b.count, b[i] == 32 || b[i] == 9 || b[i] == 10 || b[i] == 13 || b[i] == 12 || b[i] == UInt8(ascii: ",") {
        i += 1
      }
    }

    /// Litera komendy (przesuwa czytnik) albo nil.
    mutating func command() -> UInt8? {
      guard i < b.count else { return nil }
      let c = b[i]
      guard "MmLlHhVvCcSsQqTtAaZz".utf8.contains(c) else { return nil }
      i += 1
      return c
    }

    /// Flaga łuku: jedna cyfra 0 albo 1 (także bez separatora: `a1 1 0 01.5.5`).
    mutating func flag() throws -> Bool {
      skipSeparators()
      guard i < b.count, b[i] == 48 || b[i] == 49 else { throw Failure.badNumber(i) }
      let v = b[i] == 49
      i += 1
      return v
    }

    /// Liczba: znak, cyfry, część dziesiętna, wykładnik. Druga kropka kończy liczbę (`.08.5` = 0.08, 0.5).
    mutating func number() throws -> CGFloat {
      skipSeparators()
      let s0 = i
      if i < b.count, b[i] == UInt8(ascii: "-") || b[i] == UInt8(ascii: "+") { i += 1 }
      var digits = 0
      while i < b.count, b[i] >= 48 && b[i] <= 57 { i += 1; digits += 1 }
      if i < b.count, b[i] == UInt8(ascii: ".") {
        i += 1
        while i < b.count, b[i] >= 48 && b[i] <= 57 { i += 1; digits += 1 }
      }
      guard digits > 0 else { i = s0; throw Failure.badNumber(s0) }
      if i < b.count, b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") {
        var j = i + 1
        if j < b.count, b[j] == UInt8(ascii: "-") || b[j] == UInt8(ascii: "+") { j += 1 }
        var ed = 0
        while j < b.count, b[j] >= 48 && b[j] <= 57 { j += 1; ed += 1 }
        if ed > 0 { i = j }
      }
      guard let v = Double(String(decoding: b[s0..<i], as: UTF8.self)) else { throw Failure.badNumber(s0) }
      return CGFloat(v)
    }
  }
}
