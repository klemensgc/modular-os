// Znak maszyny: obrys bryły Maca z etykietą (mini 23 × 13 pt, Studio 19 × 21 pt, laptop: ekran 21 × 14 pt
// i podstawa 27 × 1,75 pt) w komórce 27 × 22 pt. Ten sam znak w pasie (skala 1) i w wierszu listy po prawej
// (`macSignListScale`). Trzy barwy obrysu: zwykła, przy otwartej powierzchni tego Maca i bez kontaktu.
// Prawe skrzydło pasa (`MacWingView`): znaki Twoich Maków co 8 pt, przy każdym własny znak stanu (kropka 7 pt
// w czarnym pierścieniu albo bursztynowy krążek `?`), głowa osoby z pytaniem i `+N`. Co pokazać, liczy MOCore
// (`MacWing`, `MacBandMark.pick`); tu tylko rysunek i klik. Sowa People (`PeopleOwlMark`): rzeźbiona głowa sowy
// z zasobów (`PersonHead`, barwa copper), zielona kropka przy nieotwartej odpowiedzi, bursztynowy krążek z liczbą
// czekających pytań; klik idzie drogą kliku głowy osoby z identyfikatorem `MacWingOwl.tapId`.
import MOCore
import SwiftUI

/// Barwa obrysu znaku.
enum MachineSignTone: Equatable {
  case normal, open, away

  var line: Color {
    switch self {
    case .normal: return SurfaceTokens.macSignLine.color
    case .open: return SurfaceTokens.macSignOpen.color
    case .away: return SurfaceTokens.macSignAway.color
    }
  }

  var label: Color { self == .away ? SurfaceTokens.macSignAwayLabel.color : SurfaceUI.text }
}

/// Bryła Maca z etykietą w komórce `macCell` (przeskalowanej o `scale`).
struct MachineSign: View {
  let kind: MachineKind
  let label: String
  var tone: MachineSignTone = .normal
  var scale: CGFloat = 1

  var body: some View {
    let cell = SurfaceTokens.macCell
    Canvas { g, _ in
      g.scaleBy(x: scale, y: scale)
      let w = SurfaceTokens.macSignStroke
      let style = StrokeStyle(lineWidth: w)
      switch kind {
      case .mini, .studio:
        let s: SurfaceTokens.MacSign = kind == .mini ? .mini : .studio
        let r = CGRect(origin: s.origin, size: s.body).insetBy(dx: w / 2, dy: w / 2)
        g.stroke(Path(roundedRect: r, cornerRadius: s.radius - w / 2, style: .continuous), with: .color(tone.line),
                 style: style)
      case .laptop:
        let scr = SurfaceTokens.laptopScreen, base = SurfaceTokens.laptopBase
        let top = (cell.height - scr.height - base.height - 1) / 2
        let r = CGRect(x: (cell.width - scr.width) / 2, y: top, width: scr.width, height: scr.height)
        g.stroke(Path(roundedRect: r.insetBy(dx: w / 2, dy: w / 2), cornerRadius: 2.5, style: .continuous),
                 with: .color(tone.line), style: style)
        g.fill(Path(roundedRect: CGRect(x: 0, y: r.maxY + 1, width: base.width, height: base.height),
                    cornerRadius: base.height / 2), with: .color(tone.line))
      }
    }
    .overlay(alignment: .center) {
      Text(verbatim: label).font(SurfaceUI.key(.semibold)).foregroundStyle(tone.label).lineLimit(1).fixedSize()
        .scaleEffect(scale)
        .offset(y: kind == .laptop ? -1.5 * scale : 0)
    }
    .frame(width: cell.width * scale, height: cell.height * scale)
    .accessibilityHidden(true)
  }
}

// MARK: - prawe skrzydło

/// Znaki Twoich Maków w pasie (podpowiedź z nazwą Maca), głowa osoby z pytaniem i `+N`.
struct MacWingView: View {
  let wing: MacWing
  var animate = true
  var tapMac: (MacSignCell) -> Void = { _ in }
  var tapPerson: (MultiplayerBandAsk) -> Void = { _ in }
  var tapMore: (String?) -> Void = { _ in }

  var body: some View {
    HStack(spacing: SurfaceTokens.macCellGap) {
      ForEach(Array(wing.cells.enumerated()), id: \.offset) { _, c in
        switch c {
        case let .mac(m):
          MacSignCellView(cell: m, animate: animate)
            .contentShape(Rectangle())
            .onTapGesture { tapMac(m) }
            .help(m.name)
            .accessibilityElement()
            .accessibilityLabel(MacWingView.spoken(m))
            .accessibilityAddTraits(.isButton)
        case let .person(a):
          PersonAskMark(metal: a.metal, count: a.count, green: a.green, computer: a.computer)
            .contentShape(Rectangle())
            .onTapGesture { tapPerson(a) }
            .help(a.name)
            .accessibilityElement()
            .accessibilityLabel(a.spoken)
            .accessibilityAddTraits(.isButton)
        }
      }
      if wing.more > 0 {
        Text(verbatim: "+\(wing.more)").font(SurfaceUI.body(.medium)).foregroundStyle(SurfaceUI.value)
          .lineLimit(1).fixedSize()
          .frame(width: MacWing.moreWidth(wing.more), height: SurfaceTokens.macCell.height, alignment: .leading)
          .contentShape(Rectangle())
          .onTapGesture { tapMore(wing.firstHidden) }
          .accessibilityLabel("\(wing.more) more")
          .accessibilityAddTraits(.isButton)
      }
    }
    .fixedSize()
  }

  /// Opis dla czytnika: nazwa Maca i jego stan.
  static func spoken(_ c: MacSignCell) -> String {
    var s = c.name.isEmpty ? "Mac \(c.label)" : c.name
    switch c.mark?.rank {
    case .ask?: s += ", needs approval"
    case .refused?: s += ", refused"
    case .answer?: s += ", answer"
    case .working?: s += ", working"
    case nil: break
    }
    if !c.reachable { s += ", asleep" }
    return s
  }
}

/// Jedna komórka: znak maszyny i znak stanu w prawym dolnym rogu, wystający poza komórkę.
struct MacSignCellView: View {
  let cell: MacSignCell
  var animate = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    MachineSign(kind: cell.kind, label: cell.label, tone: cell.open ? .open : (cell.reachable ? .normal : .away))
      .overlay(alignment: .bottomTrailing) { mark }
  }

  @ViewBuilder private var mark: some View {
    if let m = cell.mark {
      if m.rank == .ask {
        ZStack {
          Circle().fill(Color.black)
            .frame(width: WidgetPersonAskLayout.badge + 2 * WidgetPersonAskLayout.badgeRing,
                   height: WidgetPersonAskLayout.badge + 2 * WidgetPersonAskLayout.badgeRing)
          Circle().fill(SurfaceUI.waiting).frame(width: WidgetPersonAskLayout.badge, height: WidgetPersonAskLayout.badge)
          Text(verbatim: "?").font(.system(size: WidgetPersonAskLayout.badgeGlyph, weight: .heavy, design: .rounded))
            .foregroundStyle(Color.black)
        }
        .offset(x: WidgetPersonAskLayout.badgeOut.width, y: WidgetPersonAskLayout.badgeOut.height)
      } else {
        let d = SurfaceTokens.bandDot, ring = SurfaceTokens.bandDotRing
        ZStack {
          Circle().fill(Color.black).frame(width: d + 2 * ring, height: d + 2 * ring)
          if m.rank == .working, animate, !reduceMotion {
            BreathingDot(hue: m.rank.hue, animate: true)
          } else {
            Circle().fill(m.rank.hue.color).frame(width: d, height: d)
          }
        }
        .offset(x: SurfaceTokens.bandDotOut.width + ring, y: SurfaceTokens.bandDotOut.height + ring)
      }
    }
  }
}

/// Głowa osoby albo znak wspólnego komputera: pyta (bursztynowe `?` albo liczba), odpowiedziała albo wróciła (zielona kropka), inaczej sama głowa;
/// komórka 27 × 22 pt.
struct PersonAskMark: View {
  let metal: String
  var count = 1
  var green = false
  var computer = false

  var body: some View {
    head
      .frame(width: WidgetPersonAskLayout.width, height: WidgetPersonAskLayout.height)
      .overlay(alignment: .bottomTrailing) { if green || count > 0 { badge } }
  }

  @ViewBuilder private var head: some View {
    if computer {
      Image(systemName: "desktopcomputer").font(.system(size: 15, weight: .medium)).foregroundStyle(SurfaceUI.text)
    } else {
      PersonHead(head: MPHead(metal: metal, outline: false))
    }
  }

  private var badge: some View {
    let d = green ? WidgetPersonAskLayout.dot : WidgetPersonAskLayout.badge, ring = 2 * WidgetPersonAskLayout.badgeRing
    return ZStack {
      Circle().fill(Color.black).frame(width: d + ring, height: d + ring)
      Circle().fill(green ? WidgetHue.green.color : MPSurface.amber).frame(width: d, height: d)
      if !green {
        Text(count > 1 ? (count > 9 ? "9+" : "\(count)") : "?")
          .font(.system(size: count > 9 ? 7 : WidgetPersonAskLayout.badgeGlyph, weight: .heavy, design: .rounded))
          .foregroundStyle(Color.black)
      }
    }
    .offset(x: WidgetPersonAskLayout.badgeOut.width, y: WidgetPersonAskLayout.badgeOut.height)
  }
}
