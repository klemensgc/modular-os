// Settings › About: wiersze z modelu `AboutPane.classic` (MOCore, z testami); klik robi tę samą akcję
// (`AboutSettingsActions.perform`) co klawisz okna (`AboutPane.action`).
import AppKit
import MOCore
import SwiftUI

struct AboutSettingsActions {
  var perform: (AboutAction) -> Void = { _ in }
  var focus: (AboutRow) -> Void = { _ in }
}

/// Settings › About w oknie klasycznym: te same wiersze co pozostałe strony (nazwa, opis zawsze widoczny, kontrolka
/// i przyciski po prawej, linia między wierszami), czcionka systemowa w palecie wcięcia; bez linii klawiszy. Model
/// (`AboutPane.classic`) bierze przełącznik i przyciski z linii klawiszy kolumny, więc klik robi tę samą akcję
/// (`AboutSettingsActions.perform`) co klawisz.
struct AboutClassicView: View {
  let model: AboutClassicModel
  var actions = AboutSettingsActions()
  typealias UI = SettingsClassicUI

  /// Klik w przełącznik albo przycisk wiersza.
  static func click(_ a: AboutAction, _ actions: AboutSettingsActions) { actions.perform(a) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(model.rows.enumerated()), id: \.element.id) { i, r in
        if i > 0 { Rectangle().fill(UI.rowLine).frame(height: 1) }
        row(r)
      }
      Text(verbatim: model.footer).font(UI.help()).foregroundStyle(UI.muted).padding(.top, 10)
    }
  }

  private func row(_ r: AboutClassicRow) -> some View {
    HStack(alignment: .center, spacing: WindowTokens.Classic.rowGap) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: r.title).font(UI.body(.semibold)).foregroundStyle(r.dimmed ? UI.muted : UI.text)
          .fixedSize(horizontal: false, vertical: true)
        ForEach(Array(r.help.enumerated()), id: \.offset) { _, h in
          Text(verbatim: h.text).font(UI.help()).foregroundStyle(tone(h.tone))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      ForEach(Array(r.buttons.filter(\.quiet).enumerated()), id: \.offset) { _, b in button(b) }
      control(r)
      ForEach(Array(r.buttons.filter { !$0.quiet }.enumerated()), id: \.offset) { _, b in button(b) }
    }
    .padding(.vertical, WindowTokens.Classic.rowPad)
    .opacity(r.dimmed ? 0.55 : 1)
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder private func control(_ r: AboutClassicRow) -> some View {
    switch r.control {
    case .none:
      EmptyView()
    case let .value(v):
      Text(verbatim: v).font(UI.body()).foregroundStyle(UI.muted).lineLimit(1).truncationMode(.tail)
        .frame(maxWidth: 200, alignment: .trailing)
        .textSelection(.enabled)
    case let .toggle(on, action):
      Toggle(isOn: Binding(get: { on }, set: { _ in Self.click(action, actions) })) { Text(verbatim: r.title) }
        .toggleStyle(SettingsSwitchStyle())
        .accessibilityLabel(r.title)
    }
  }

  private func button(_ b: AboutClassicButton) -> some View {
    Button { Self.click(b.action, actions) } label: { Text(verbatim: b.word) }
      .moButton(b.quiet ? .quiet : .secondary, size: .small, arrow: false)
      .fixedSize()
  }

  private func tone(_ t: MPTone) -> Color {
    switch t {
    case .red: return SurfaceUI.failed
    case .amber: return SurfaceUI.waiting
    case .tx: return UI.text
    default: return UI.muted
    }
  }
}
