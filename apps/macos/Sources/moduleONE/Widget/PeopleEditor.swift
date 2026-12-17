import AppKit
import MOCore
import SwiftUI

/// Jedno natywne pole na rozmowę. Edycja zmienia wyłącznie szkic, wysyłką nadal kieruje panel.
struct PeopleEditor: NSViewRepresentable {
  var text: String
  let placeholder: String
  let editable: Bool
  let edit: (String) -> String?

  static var font: NSFont { RightSurfaceMessageCard.nsFont(13) }
  static func height(_ text: String, width: CGFloat) -> CGFloat {
    let line = ceil(font.ascender - font.descender + font.leading)
    let bounds = (text + " ").boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
    return min(CGFloat(RightMessageTokens.fieldLines) * line, max(line * 2, ceil(bounds.height)))
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    let field = PeopleTextView()
    field.drawsBackground = false
    field.isRichText = false
    field.importsGraphics = false
    field.allowsUndo = true
    field.isAutomaticQuoteSubstitutionEnabled = false
    field.isAutomaticDashSubstitutionEnabled = false
    field.isAutomaticTextReplacementEnabled = false
    field.isAutomaticSpellingCorrectionEnabled = false
    field.textContainerInset = .zero
    field.textContainer?.lineFragmentPadding = 0
    field.textContainer?.widthTracksTextView = true
    field.isHorizontallyResizable = false
    field.isVerticallyResizable = true
    field.autoresizingMask = [.width]
    field.font = Self.font
    field.textColor = NSColor(WidgetUI.tx)
    field.insertionPointColor = NSColor(WidgetUI.tx)
    field.selectedTextAttributes = [.backgroundColor: NSColor(WidgetUI.tx), .foregroundColor: NSColor(WidgetUI.stage)]
    field.apply(self)
    scroll.documentView = field
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    (scroll.documentView as? PeopleTextView)?.apply(self)
  }

  static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
    (scroll.documentView as? PeopleTextView)?.undoManager?.removeAllActions()
  }
}

final class PeopleTextView: NSTextView {
  private let history = UndoManager()
  override var undoManager: UndoManager? { history }
  private var model: PeopleEditor?

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if isEditable { window?.makeFirstResponder(self) }
  }

  func apply(_ value: PeopleEditor) {
    let enabled = model?.editable != true && value.editable
    model = value
    if isEditable != value.editable { isEditable = value.editable }
    if enabled { window?.makeFirstResponder(self) }
    setAccessibilityLabel(value.placeholder)
    // Odczyty statusu odświeżają widok co sekundę. Zapis do string zgubiłby zaznaczenie i składany znak.
    guard !hasMarkedText(), string != value.text else { return }
    string = value.text
    history.removeAllActions()
    setSelectedRange(NSRange(location: string.utf16.count, length: 0))
    scrollRangeToVisible(selectedRange())
  }

  override func didChangeText() {
    super.didChangeText()
    guard !hasMarkedText(), let model, string != model.text else { return }
    let accepted = model.edit(string) ?? model.text
    self.model?.text = accepted
    if accepted != string {
      let caret = min(selectedRange().location, accepted.utf16.count)
      string = accepted
      history.removeAllActions()
      setSelectedRange(NSRange(location: caret, length: 0))
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    if string.isEmpty, let model {
      model.placeholder.draw(at: .init(x: 2, y: 0), withAttributes: [.font: PeopleEditor.font, .foregroundColor: NSColor(WidgetUI.dim)])
    }
  }
}
