// Wiersz Glauki w rozwiniętym widgecie (WP-DESKTOP DT-13; K0-79): medalion 28 pt (mina spokoju albo porażki) i jedno
// zdanie w `--tx2`, po prawej przyciski z `WidgetTrailing` („Show log”, „Open board”) albo znaczek głośnika.
// Zdanie liczy `RemarkModel` (komentarz demona albo szablon); wyłącznik Glauki chowa medalion i zdanie, przyciski
// zostają po prawej. Ton widać po minie i po tarczy nad wierszem — bez dodatkowych kolorów w samym wierszu.
import MOCore
import SwiftUI

/// Medalion Glauki 28 pt: kółko `--stage` z cienkim obrysem bieli 14%, twarz powiększona 1,18 i obniżona o 6%
/// (makieta `.med img{transform:scale(1.18) translateY(6%)}`).
struct WidgetMedallion: View {
  var face: RemarkFace = .calm
  var size: CGFloat = WidgetLayout.medallion

  var body: some View {
    ZStack {
      WidgetUI.stage
      if let img = GlaukaMedallion.image(for: face) {
        Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
          .scaleEffect(1.18).offset(y: size * 0.06)
      }
    }
    .frame(width: size, height: size)
    .clipShape(Circle())
    .overlay(Circle().strokeBorder(WidgetUI.medallionRing, lineWidth: 1))
    .accessibilityLabel("Owl")
  }
}

/// Akcja tekstowa w pomarańczu („Answer”, „Show log”) albo cicha („Open board”): wspólny `MOButtonStyle` `.quiet`.
struct WidgetTextAction: View {
  let title: String
  var accent = true
  let action: () -> Void

  var body: some View {
    Button(title, action: action).moButton(.quiet, size: .small, accent: accent)
  }
}

/// Wiersz Glauki.
struct GlaukaLine: View {
  let line: GlaukaRemarkLine?
  let trailing: WidgetTrailing
  let actions: WidgetActions

  var body: some View {
    HStack(spacing: 10) {
      if let line {
        WidgetMedallion(face: line.face)
        Text(line.text)
          .font(WidgetUI.sans(14))
          .foregroundStyle(WidgetUI.tx2)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Spacer(minLength: 0)
      }
      if let s = trailing.showLog {
        WidgetTextAction(title: "Show log") { actions.showLog(s.agentId, s.alarmKey) }
      }
      if trailing.openBoard {
        WidgetTextAction(title: "Open board", accent: false) { actions.openBoard() }
          .padding(.trailing, 6)
      }
      if trailing.speaker {
        WidgetSpeakerGlyph().accessibilityLabel("Sound played")
      }
    }
    .frame(height: WidgetLayout.row)
  }
}
