// Wiersz osoby nad listą agentów (WP-3.0 §8): kropka, kto, co, a przy osobie, która wróciła, „Send again”. Ta sama
// wysokość i te same kroje co wiersze obok; pytanie nie ma tu odpowiedzi, klik prowadzi do rozmowy.
import MOCore
import SwiftUI

private typealias L = WidgetLineLayout

struct EngineRowView: View {
  let row: EngineRow
  var more = 0
  let actions: WidgetActions
  @State private var hovered: Bool

  /// `hovered` na starcie tylko do obrazów z testów.
  init(row: EngineRow, more: Int = 0, actions: WidgetActions, hovered: Bool = false) {
    self.row = row
    self.more = more
    self.actions = actions
    _hovered = State(initialValue: hovered)
  }

  var body: some View {
    HStack(spacing: L.gap) {
      LineDot(hue: row.hue, hollow: row.hue == .dim, ring: WidgetUI.dim).frame(width: L.dot)
      // Tytuł ma pierwszeństwo przed tekstem, ale bardzo długa nazwa traci środek, zamiast rozepchnąć kartę.
      Text(verbatim: row.title).font(R2UI.text(13, .semibold)).foregroundStyle(SurfaceUI.text).lineLimit(1).truncationMode(.middle)
        .layoutPriority(1)
      Text(verbatim: row.text).font(R2UI.text(13)).foregroundStyle(SurfaceUI.value).lineLimit(1).truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
      if !row.resend.isEmpty {
        Button { actions.sendAgain(row) } label: {
          Text(verbatim: EngineRows.sendAgain).font(R2UI.text(13, .semibold)).foregroundStyle(SurfaceUI.text)
            .lineLimit(1).fixedSize()
            .frame(height: L.line).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel("Send again to \(row.title)")
      }
      // Miejsce jest zawsze, żeby tekst nie skakał pod kursorem; sam krzyżyk dopiero po najechaniu.
      if !row.keys.isEmpty {
        Button { actions.hidePerson(row) } label: {
          Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(SurfaceUI.muted)
            .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .opacity(hovered ? 1 : 0)
        .help("Hide")
        .accessibilityLabel("Hide \(row.title)")
      }
      if more > 0 { Text(verbatim: "+\(more)").font(R2UI.counter()).foregroundStyle(SurfaceUI.muted) }
    }
    .padding(.horizontal, L.rowEdge)
    .frame(height: L.line)
    .background(
      RoundedRectangle(cornerRadius: L.rowHighlightRadius, style: .continuous)
        .fill(hovered ? SurfaceUI.highlight : Color.clear)
        .padding(.horizontal, L.rowEdge - L.rowHighlightOutset)
    )
    .contentShape(Rectangle())
    .onTapGesture { actions.personRow(row) }
    .onHover { hovered = $0 }
    .help(row.tip)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(row.title), \(row.text)")
    .accessibilityAddTraits(.isButton)
  }
}

/// Wiersz „co jeszcze ustawić” (`NotchSetup`), w kroju wierszy ludzi; klik prowadzi do tej jednej rzeczy.
struct NotchSetupRow: View {
  let setup: NotchSetup
  var open: (NotchSetup) -> Void = { _ in }
  var close: (NotchSetup) -> Void = { _ in }
  @State private var hovered = false

  var body: some View {
    HStack(spacing: L.gap) {
      LineDot(hue: .amber, hollow: false, ring: WidgetUI.dim).frame(width: L.dot)
      Text(verbatim: setup.title).font(R2UI.text(13, .semibold)).foregroundStyle(SurfaceUI.text).lineLimit(1).fixedSize()
      Text(verbatim: setup.text).font(R2UI.text(13)).foregroundStyle(SurfaceUI.value).lineLimit(1).truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
      if setup.closable {
        Button { close(setup) } label: {
          Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(SurfaceUI.muted)
            .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Don’t show this again")
        .accessibilityLabel("Don’t show this again")
      } else {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(SurfaceUI.muted)
      }
    }
    .padding(.horizontal, L.rowEdge)
    .frame(height: L.line)
    .background(
      RoundedRectangle(cornerRadius: L.rowHighlightRadius, style: .continuous)
        .fill(hovered ? SurfaceUI.highlight : Color.clear)
        .padding(.horizontal, L.rowEdge - L.rowHighlightOutset)
    )
    .contentShape(Rectangle())
    .onTapGesture { open(setup) }
    .onHover { hovered = $0 }
    .accessibilityElement(children: setup.closable ? .contain : .ignore)
    .accessibilityLabel("\(setup.title). \(setup.text)")
    .accessibilityAddTraits(.isButton)
  }
}
