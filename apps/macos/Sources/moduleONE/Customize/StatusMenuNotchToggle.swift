// Przełączniki „Agents” i „First” w menu ikony modularOS (WP-NOTCH-DOPASOWANIE §8.6, prototyp B `.mt`): jeden wiersz
// 28 pt (`NSMenuItem.view`, `NSHostingView`) z etykietą i odpowiedziami po prawej. Klik zapisuje ustawienie od razu
// (`NotchLayoutStore`, wcięcie przelicza się z obserwatora), a menu zostaje otwarte (klik trafia w widok, nie w akcję
// pozycji). Żaden przycisk nie reaguje na Enter ani spację.
import AppKit
import MOCore
import SwiftUI

/// Bieżące ustawienia dla wierszy menu (obserwator magazynu).
final class NotchToggleModel: ObservableObject {
  @Published private(set) var layout: NotchLayout
  let store: NotchLayoutStore
  private var token: UUID?

  init(store: NotchLayoutStore) {
    self.store = store
    layout = store.value
    token = store.observe { [weak self] in self?.layout = store.value }
  }

  deinit { if let token { store.removeObserver(token) } }

  func choose(_ q: CustomizeQuestion, _ value: String) { store.set(q.choosing(value, in: store.value)) }
}

struct StatusMenuNotchToggle: View {
  let question: CustomizeQuestion
  @ObservedObject var model: NotchToggleModel

  var body: some View {
    HStack(spacing: 8) {
      Text(verbatim: question.menuLabel ?? "").font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.dim)
      Spacer(minLength: 8)
      HStack(spacing: 2) {
        ForEach(question.options) { o in
          let on = question.selected(model.layout) == o.value
          Button { model.choose(question, o.value) } label: {
            Text(verbatim: o.label).font(WidgetUI.sans(12, on ? .semibold : .regular))
              .foregroundStyle(on ? WidgetUI.tx : WidgetUI.dim)
              .padding(.horizontal, 8)
              .frame(height: 22)
              .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? WidgetUI.line : Color.clear))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusable(false)
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      }
    }
    .padding(.leading, 21)
    .padding(.trailing, 12)
    .frame(height: CustomizeNotchLayout.menuRow)
  }
}

enum StatusMenuNotchToggles {
  /// Jeden model na aplikację (menu przebudowuje pozycje, model zostaje).
  private static let model = NotchToggleModel(store: .shared)

  /// Podpina widoki przełączników pod budowanie menu (`StatusMenuItems.notchToggleView`).
  static func install() { StatusMenuItems.notchToggleView = { view($0) } }

  static func view(_ e: StatusMenuEntry) -> NSView? {
    let q: CustomizeQuestion
    switch e {
    case .notchAgents: q = .agents
    case .notchOrder: q = .order
    default: return nil
    }
    let v = NSHostingView(rootView: StatusMenuNotchToggle(question: q, model: model))
    v.frame = NSRect(x: 0, y: 0, width: 280, height: CustomizeNotchLayout.menuRow)
    v.autoresizingMask = [.width]
    return v
  }
}
