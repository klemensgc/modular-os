import AppKit
import SwiftUI

/// Gospodarz widoku: okno ma rozmiar treści z marginesem na cień, przy zmianie wysokości górna krawędź stoi (okna
/// bez paska: Sejf). Pierwsze kliknięcie w nieaktywne okno już trafia w wiersz.
final class FitHostingView<V: View>: NSHostingView<V> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func invalidateIntrinsicContentSize() {
    super.invalidateIntrinsicContentSize()
    DispatchQueue.main.async { [weak self] in self?.fit() }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    fit()
  }

  func fit() {
    guard let w = window else { return }
    let size = fittingSize
    guard size.width > 1, size.height > 1, abs(w.frame.height - size.height) > 0.5 || abs(w.frame.width - size.width) > 0.5 else { return }
    let top = w.frame.maxY
    w.setFrame(NSRect(x: w.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
  }
}
