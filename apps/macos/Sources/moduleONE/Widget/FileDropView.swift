// Plik niesiony nad panelem przy wcięciu (ROZSTRZYGNIECIA 49). Ten widok leży nad wszystkim w skorupie, niczego nie rysuje
// i nie bierze myszy; AppKit znajduje go tylko dla przeciąganego pliku (szuka celu po typach, nie przez `hitTest`).
//
// Jeden cel przez całe przeciąganie, a stronie podaje je dalej on sam. Gdyby strona była osobnym celem, AppKit szukałby jej
// dopiero przy ruchu myszy: plik puszczony bez ruchu nad panelem, który właśnie urósł, by przepadł, a wejście z pasa nad
// stronę wyglądałoby jak wyjście z panelu.
//
// Sam niczego nie przyjmuje: poza stroną operacja jest pusta, nad stroną taka, jaką strona odpowie. Tekst i linki idą obok
// niego, prosto do strony.
import Cocoa
import MOCore

final class FileDropView: NSView {
  enum Event: Equatable {
    /// Plik nad panelem (punkt ekranu); także bez ruchu, co chwilę.
    case over(CGPoint)
    case left
    /// Strona przyjęła plik.
    case dropped
    /// Koniec przeciągania, gdziekolwiek był. `stays`: puszczony nad panelem, a nie przerwany.
    case ended(stays: Bool)
  }

  var onFile: ((Event) -> Void)?
  /// Punkt okna leży na panelu.
  var inPanel: (CGPoint) -> Bool = { _ in false }
  /// Strona pod punktem okna, gdy ją widać.
  var pageAt: (CGPoint) -> FullViewHost? = { _ in nil }
  /// Przycisk myszy dalej wciśnięty: przeciąganie skończył Escape, nie człowiek puszczający plik.
  var pressed: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

  /// Strona, która wie o pliku.
  private weak var host: FullViewHost?
  private weak var web: NSView?

  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL])
  }

  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { carry(sender) }
  /// AppKit woła to także przy nieruchomej myszy, więc strona dostaje plik, gdy tylko pod nim stanie.
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { carry(sender) }

  private func carry(_ sender: NSDraggingInfo) -> NSDragOperation {
    let p = sender.draggingLocation
    guard inPanel(p) else {
      leavePage(sender)
      onFile?(.left)
      return []
    }
    onFile?(.over(window?.convertPoint(toScreen: p) ?? p))
    let now = pageAt(p)
    if now?.web !== web { leavePage(sender) }
    guard let now else { return [] }
    guard web == nil else { return now.web.draggingUpdated(sender) }
    (host, web) = (now, now.web)
    now.carriesFile = true
    return now.web.draggingEntered(sender)
  }

  private func leavePage(_ sender: NSDraggingInfo?) {
    web?.draggingExited(sender)
    forgetPage()
  }

  private func forgetPage() {
    host?.carriesFile = false
    (host, web) = (nil, nil)
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    leavePage(sender)
    onFile?(.left)
  }

  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { web?.prepareForDragOperation(sender) ?? false }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let web else { return false }
    onFile?(.dropped)
    defer { forgetPage() }
    return web.performDragOperation(sender)
  }

  /// AppKit mówi to każdemu celowi, nad którym plik był, także gdy skończył gdzie indziej.
  override func draggingEnded(_ sender: NSDraggingInfo) {
    leavePage(sender)
    onFile?(.ended(stays: !pressed() && inPanel(sender.draggingLocation)))
  }
}
