// Kolory, kroje i linia okien klasycznych: krój systemowy, kolory z `WindowTokens.Classic`; bursztyn i czerwień wyłącznie
// dla zdań „czeka” i „błąd”.
import MOCore
import SwiftUI

/// Kolory i kroje okien klasycznych (te same tokeny co Ustawienia).
enum ClassicUI {
  typealias T = WindowTokens.Classic
  static let fill = T.fill.color
  static let line = T.line.color
  static let text = T.text.color
  static let muted = T.muted.color
  static let control = T.control.color
  static let controlLine = T.controlLine.color
  static let amber = WidgetTokens.amber.color
  static let red = WidgetTokens.red.color

  static func body(_ w: Font.Weight = .regular) -> Font { WidgetUI.sans(T.bodySize, w) }
  static func help() -> Font { .system(size: T.helpSize) }
  static func title() -> Font { WidgetUI.sans(T.titleSize, .bold) }
  /// Pismo maszynowe: wyłącznie w pudełku polecenia (`ClassicCommandBox`).
  static func command() -> Font { .system(size: 11.5, design: .monospaced) }
}

/// Linia między wierszami.
struct ClassicDivider: View {
  var body: some View { Rectangle().fill(ClassicUI.line).frame(height: 1) }
}
