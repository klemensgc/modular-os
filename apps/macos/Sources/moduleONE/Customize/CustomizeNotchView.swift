// Panel „Customize your notch” obok prawdziwego wcięcia (WP-NOTCH-DOPASOWANIE §8.2, §8.4, §8.5, decyzja 6a):
// nagłówek z tytułem i „×”, pytania, nad stopką cicha linia „N need you — Done to see them”, gdy prawdziwy agent czeka.
// Sześć pytań (szóste: nazwa agentów ze wskazówką o ołówku), sekcja „Visible in the notch”, stopka „Changes apply right
// away.” · „Reset” · „Done”. Czerń wcięcia, rogi jak wcięcie. Wszystkie przyciski `.focusable(false)` i bez skrótów klawiszy: Enter ani
// spacja nic nie klikają (panel i tak nigdy nie bierze klawiatury).
import AppKit
import MOCore
import SwiftUI

struct CustomizeNotchView: View {
  @ObservedObject var model: CustomizeNotchModel

  /// Wysokość sekcji „Visible in the notch” (0 = bez sekcji).
  static func visibleHeight(_ v: NotchMenu?) -> CGFloat {
    guard let v else { return 0 }
    return CustomizeNotchLayout.visibleSection(note: v.note != nil)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      pane
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .frame(width: CustomizeNotchLayout.panelWidth)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(RoundedRectangle(cornerRadius: CustomizeNotchLayout.radius, style: .continuous).fill(WidgetUI.shell))
    .clipShape(RoundedRectangle(cornerRadius: CustomizeNotchLayout.radius, style: .continuous))
    .onHover { if !$0 { model.leave(.pane) } }
    .environment(\.colorScheme, .dark)
  }

  /// Tytuł panelu i małe „×” (kończy tryb jak „Done”).
  private var header: some View {
    HStack(spacing: 6) {
      Text(verbatim: CustomizeNotchCopy.title).font(WidgetUI.sans(13, .semibold)).foregroundStyle(WidgetUI.tx2)
        .lineLimit(1)
      Spacer(minLength: 0)
      if let fit = model.fitToNotch {
        OptionButton(title: NotchVisibilityCopy.keepMenuBarClear, selected: fit, lit: false, multi: true,
                     hoverKey: nil, link: nil, model: model) { model.toggleVisible(.position) }
          .help("Keep menu bar icons clear. Hover over the notch to see agent dots.")
      } else if let black = model.blackNotch {
        OptionButton(title: NotchVisibilityCopy.blackNotch, selected: black, lit: false, multi: true,
                     hoverKey: nil, link: nil, model: model) { model.toggleVisible(.blackNotch) }
          .help(NotchVisibilityCopy.blackNotchHelp)
      }
      CloseButton { model.close() }
    }
    .padding(.leading, 24)
    .padding(.trailing, 10)
    .frame(height: CustomizeNotchLayout.header)
  }

  @ViewBuilder private var pane: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(CustomizeQuestion.allCases) { q in QuestionBlock(q: q, model: model) }
      if let v = model.visibility { VisibleSection(menu: v, model: model) }
      Spacer(minLength: 0)
      if let w = CustomizeNotchCopy.waiting(model.waiting) {
        Text(verbatim: w).font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.tx2)
          .lineLimit(1)
          .padding(.leading, 10)
          .frame(height: CustomizeNotchLayout.waitingLine, alignment: .center)
          .transition(.opacity)
      }
      footer
    }
    .padding(.top, 6)
    .padding(.horizontal, 14)
    .padding(.bottom, 14)
  }

  private var footer: some View {
    HStack(spacing: 6) {
      Text(verbatim: CustomizeNotchCopy.applies)
        .font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.faint)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
      TextButton(title: CustomizeNotchCopy.reset) { model.reset() }
      PrimaryButton(title: CustomizeNotchCopy.done) { model.close() }
    }
    .padding(.leading, 10)
    .padding(.trailing, 6)
  }
}

// MARK: - pytanie (tryb z menu)

/// Blok pytania: numer (mono 11, w akcencie przy wskazaniu), tytuł 13 półgruby, przy pytaniu 4 pigułka silnika,
/// odpowiedzi 25 pt i podpowiedź pod nimi. Tło `#151412`, gdy pytanie jest wskazane (z wcięcia albo kursorem).
private struct QuestionBlock: View {
  let q: CustomizeQuestion
  @ObservedObject var model: CustomizeNotchModel

  var body: some View {
    let on = model.state.on(q)
    VStack(alignment: .leading, spacing: 0) {
      QuestionHead(q: q, on: on, model: model)
      HStack(spacing: 3) {
        if q == .row {
          ForEach(CustomizeNotch.parts, id: \.part) { p in
            OptionButton(title: p.label, selected: model.layout.row.shows(p.part),
                         lit: model.state.lit(.row, part: p.part.rawValue), multi: true,
                         hoverKey: "o:5:" + p.part.rawValue, link: CustomizeLink(.row, part: p.part.rawValue),
                         model: model) { model.toggle(p.part) }
          }
        } else {
          ForEach(q.options) { o in
            OptionButton(title: o.label, selected: q.selected(model.layout) == o.value,
                         lit: q.linksOptions && model.state.lit(q, part: o.value), multi: false,
                         hoverKey: q.linksOptions ? "o:\(q.rawValue):" + o.value : nil,
                         link: q.linksOptions ? CustomizeLink(q, part: o.value) : nil,
                         model: model) { model.choose(q, o.value) }
          }
        }
      }
      .padding(.leading, 15)
      .padding(.top, 7)
      if q == .quiet { QuietAfterRow(model: model) }
      Text(verbatim: model.state.hint(q, model.onThisMac))
        .font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.dim)
        .lineLimit(1).minimumScaleFactor(0.95)
        .padding(.leading, 18)
        .padding(.top, 6)
      if q == .name {
        // Własna nazwa jednej sesji (2.14.1): ołówek działa przy prawdziwych sesjach, nie przy przykładowych.
        Text(verbatim: CustomizeNotchCopy.renameTip)
          .font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.faint)
          .lineLimit(1)
          .padding(.leading, 18)
          .frame(height: 16, alignment: .bottom)
      }
    }
    .padding(EdgeInsets(top: 7, leading: 10, bottom: 9, trailing: 10))
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? WidgetUI.questionOn : Color.clear))
    .animation(.easeOut(duration: 0.15), value: on)
    .contentShape(Rectangle())
    .onHover { model.hover("q:\(q.rawValue)", CustomizeLink(q), depth: 1, $0) }
  }
}

/// Drugi rząd pytania 3 („Quiet after”): po jakim czasie skończony agent uchodzi za cichego.
private struct QuietAfterRow: View {
  @ObservedObject var model: CustomizeNotchModel

  var body: some View {
    HStack(spacing: 3) {
      Text(verbatim: CustomizeNotchCopy.quietAfter).font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.faint)
        .lineLimit(1).fixedSize()
        .padding(.leading, 3).padding(.trailing, 5)
      ForEach(CustomizeNotch.quietAfter, id: \.after) { o in
        OptionButton(title: o.label, selected: model.layout.quietAfter == o.after, lit: false, multi: false,
                     hoverKey: nil, link: nil, model: model) { model.choose(o.after) }
          .accessibilityLabel("\(CustomizeNotchCopy.quietAfter) \(o.label)")
      }
    }
    .padding(.leading, 15)
    .padding(.top, 4)
  }
}

/// Numer, tytuł i (pytanie 4) pigułka silnika z logo.
private struct QuestionHead: View {
  let q: CustomizeQuestion
  let on: Bool
  @ObservedObject var model: CustomizeNotchModel

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(verbatim: "\(q.rawValue)").font(WidgetUI.termMono())
        .foregroundStyle(on ? WidgetUI.cu : WidgetUI.faint)
        .frame(width: 10, alignment: .leading)
      Text(verbatim: q.title).font(WidgetUI.sans(13, .semibold)).foregroundStyle(WidgetUI.tx)
        .lineLimit(1)
      Spacer(minLength: 0)
      if q == .plus, let e = CustomizeNotch.engine(model.onThisMac) {
        EngineChip(engine: e, model: model)
      }
    }
  }
}

/// Pigułka silnika w nagłówku pytania 4: logo, nazwa, strzałka. Klik otwiera menu
/// dostępnych silników; wybór zapisuje `plusEngine`.
private struct EngineChip: View {
  let engine: WidgetEngine
  @ObservedObject var model: CustomizeNotchModel
  @State private var hover = false

  var body: some View {
    Button(action: open) {
      HStack(spacing: 5) {
        EngineLogo(engine: engine, size: WidgetRowFaceLayout.pillLogo)
        Text(verbatim: engine.title).font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.tx2).lineLimit(1)
        CustomizeChevronGlyph().stroke(WidgetUI.dim, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
          .frame(width: 8, height: 8)
      }
      .padding(.horizontal, 8)
      .frame(height: 22)
      .background(Capsule().fill(hover ? WidgetUI.rowHi : Color.clear))
      .overlay(Capsule().strokeBorder(WidgetUI.line, lineWidth: 1))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .onHover { hover = $0 }
    .accessibilityLabel("Engine: \(engine.title)")
  }

  private func open() {
    let menu = NSMenu()
    menu.autoenablesItems = false
    for e in CustomizeNotch.engineMenu(model.onThisMac, engines: model.engines()) {
      let t = WidgetMenuTarget { [model] in model.pickEngine(e.engine) }
      let item = NSMenuItem(title: e.engine.title, action: #selector(WidgetMenuTarget.fire), keyEquivalent: "")
      item.target = t
      item.representedObject = t                    // menu trzyma cel, póki żyje
      item.image = EngineLogo.menuImage(e.engine)
      item.state = e.on ? .on : .off
      menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }
}

/// Odpowiedź (25 pt, promień 7): pod kursorem `tx` na `rowHi`, wybrana na `line` półgrubo, wskazana z wcięcia
/// (`lit`) z obwódką w akcencie 60%.
private struct OptionButton: View {
  let title: String
  let selected: Bool
  let lit: Bool
  let multi: Bool
  let hoverKey: String?
  let link: CustomizeLink?
  @ObservedObject var model: CustomizeNotchModel
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) {
      Text(verbatim: title)
        .font(WidgetUI.sans(12, selected ? .semibold : .regular))
        .foregroundStyle(selected || lit || hover ? WidgetUI.tx : WidgetUI.dim)
        .lineLimit(1).fixedSize()
        .padding(.horizontal, multi ? 8 : 10)
        .frame(height: CustomizeNotchLayout.option)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(selected ? WidgetUI.line : hover ? WidgetUI.rowHi : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
          .strokeBorder(WidgetUI.cu.opacity(lit ? 0.6 : 0), lineWidth: 1))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .onHover { inside in
      hover = inside
      if let hoverKey, let link { model.hover(hoverKey, link, depth: 2, inside) }
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

// MARK: - „Visible in the notch” (§8.4)

/// Sowa People i Twoje Maki jako przełączniki (wybrany = widać przy wcięciu); przy wyłączonym dodatku Other Macs
/// Maki są wyszarzone, a pod nimi stoi jedno zdanie. Zapis przez `NotchVisibilityStore` (te same klucze co dawne
/// podmenu).
private struct VisibleSection: View {
  let menu: NotchMenu
  @ObservedObject var model: CustomizeNotchModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Color.clear.frame(width: 10, height: 1)
        Text(verbatim: CustomizeNotchCopy.visibleTitle).font(WidgetUI.sans(13, .semibold)).foregroundStyle(WidgetUI.tx)
      }
      .frame(height: 17)
      HStack(spacing: 3) {
        ForEach(Array(menu.items.enumerated()), id: \.offset) { _, i in
          OptionButton(title: i.title, selected: i.checked, lit: false, multi: true, hoverKey: nil, link: nil,
                       model: model) { model.toggleVisible(i) }
            .disabled(!i.enabled)
            .opacity(i.enabled ? 1 : 0.5)
        }
      }
      .padding(.leading, 15)
      .padding(.top, 7)
      if let note = menu.note {
        Text(verbatim: note).font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.dim)
          .lineLimit(1).truncationMode(.tail)
          .padding(.leading, 18)
          .frame(height: 22, alignment: .bottom)
      }
    }
    .padding(EdgeInsets(top: 7, leading: 10, bottom: 9, trailing: 10))
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: - przyciski stopki i nagłówka

/// „×” w nagłówku panelu: 18 pt, `dim`, pod kursorem `tx` na `rowHi`.
private struct CloseButton: View {
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) {
      CustomizeCloseGlyph().stroke(hover ? WidgetUI.tx : WidgetUI.dim, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        .frame(width: 9, height: 9)
        .frame(width: 22, height: 22)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hover ? WidgetUI.rowHi : Color.clear))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .onHover { hover = $0 }
    .help(CustomizeNotchCopy.close)
    .accessibilityLabel(CustomizeNotchCopy.close)
  }
}

/// „Reset” / „Back”: tekst 12.5 `dim`, 28 pt.
private struct TextButton: View {
  let title: String
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) {
      Text(verbatim: title).font(WidgetUI.sans(12.5)).foregroundStyle(hover ? WidgetUI.tx : WidgetUI.dim)
        .padding(.horizontal, 10).frame(height: CustomizeNotchLayout.footer)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .onHover { hover = $0 }
  }
}

/// „Done” / „Next”: krem, tekst w czerni karty, 28 pt, promień 8.
private struct PrimaryButton: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(verbatim: title).font(WidgetUI.sans(12.5, .semibold)).foregroundStyle(WidgetUI.card)
        .padding(.horizontal, 16).frame(height: CustomizeNotchLayout.footer)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(WidgetUI.tx))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
  }
}
