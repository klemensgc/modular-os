// Panel oprowadzenia (WP-ONBOARDING-WCIECIE §2): przedłużenie wcięcia w dół, na środku ekranu widgetu. Nie aktywuje
// aplikacji, nie bierze klawiatury, nie jest w `WindowRegistry`. Stoi o poziom niżej niż `NotchPanel`, więc kropki i sowy
// rysują się nad nim, a treść zaczyna się pod pasem wcięcia. Ten sam kształt co skorupa wcięcia (`NotchShellShape`), nigdy
// węższy od pasa z kropkami, więc karta jest jego dalszym ciągiem. Wyrasta w dół i tak samo się chowa. Wzór:
// `CustomizeNotchPanel`.
import AppKit
import MOCore
import SwiftUI

final class TourPanelModel: ObservableObject {
  @Published var card: TourCard
  @Published var bandHeight: CGFloat
  @Published var width = TourPanelView.width
  @Published var camera = true
  /// Rozwinięcie karty: 0 = sam pas, 1 = cała karta.
  @Published var open = 1.0
  @Published var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  let act: (TourAction) -> Void

  init(card: TourCard, bandHeight: CGFloat, act: @escaping (TourAction) -> Void) {
    self.card = card
    self.bandHeight = bandHeight
    self.act = act
  }
}

struct TourPanelView: View {
  static let width: CGFloat = 540, radius: CGFloat = 22, ear: CGFloat = 9
  @ObservedObject var model: TourPanelModel

  var body: some View {
    let shape = TourPanelShape(open: model.open, band: model.bandHeight)
    TourCardView(card: model.card, reduceMotion: model.reduceMotion, act: model.act)
      .environment(\.tourCamera, model.camera)
      .opacity(model.open)
      .padding(.top, model.bandHeight)
      .frame(width: model.width)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, Self.ear)
      .background(shape.fill(.black))
      .clipShape(shape)
  }
}

/// Skorupa karty z uszami; `open` ciągnie dolną krawędź od pasa do pełnej wysokości.
struct TourPanelShape: Shape {
  var open: Double
  let band: CGFloat
  var animatableData: Double {
    get { open }
    set { open = newValue }
  }

  func path(in r: CGRect) -> Path {
    let h = band + (r.height - band) * open
    return NotchShellShape(radius: TourPanelView.radius, ear: TourPanelView.ear)
      .path(in: CGRect(x: r.minX, y: r.minY, width: r.width, height: max(0, h)))
  }
}

final class TourPanel: NSPanel {
  static let growth = 0.32, shrink = 0.2
  private let host: TourHostingView
  private let model: TourPanelModel

  init(model: TourPanelModel) {
    self.model = model
    host = TourHostingView(rootView: TourPanelView(model: model))
    super.init(contentRect: NSRect(x: 0, y: 0, width: TourPanelView.width, height: 10), styleMask: [.borderless, .nonactivatingPanel],
               backing: .buffered, defer: true)
    collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    hidesOnDeactivate = false
    isMovable = false
    isMovableByWindowBackground = false
    becomesKeyOnlyIfNeeded = true
    backgroundColor = .clear
    isOpaque = false
    // Bez cienia, jak wcięcie: cień okna nie nadąża za rosnącym kształtem.
    hasShadow = false
    isReleasedWhenClosed = false
    animationBehavior = .none
    appearance = NSAppearance(named: .darkAqua)
    host.sizingOptions = .intrinsicContentSize
    contentView = host
    // Na końcu i bez `isFloatingPanel = true` (ten setter przestawia poziom, jak w `NotchPanel`).
    level = NSWindow.Level(rawValue: NotchPanel.level.rawValue - 1)
  }

  /// Ramka z wysokości treści: góra na krawędzi ekranu, środek na wcięciu, szerokość co najmniej pasa z kropkami (`band`).
  /// Karta, która stoi, tylko się poszerza: kropki przychodzą i odchodzą, a tekst nie skacze.
  func fit(_ g: NotchGeometry, band: CGRect? = nil) {
    let w = max(Self.width(band, g), isVisible ? model.width : 0)
    if model.width != w { model.width = w }
    host.layoutSubtreeIfNeeded()
    let f = Self.frame(height: host.fittingSize.height, width: w, g)
    if frame != f { setFrame(f, display: true) }
  }

  /// Pas z obu stron kamery sięga różnie daleko, a karta zostaje symetryczna; bardzo szeroki pas wystaje poza kartę.
  static func width(_ band: CGRect?, _ g: NotchGeometry) -> CGFloat {
    let reach = band.map { 2 * max(g.notch.midX - $0.minX, $0.maxX - g.notch.midX) } ?? 0
    return min(640, max(TourPanelView.width, reach.rounded(.up)))
  }

  static func frame(height: CGFloat, width: CGFloat = TourPanelView.width, _ g: NotchGeometry) -> CGRect {
    let s = g.screen.frame, w = min(width + 2 * TourPanelView.ear, s.width)
    let x = min(max(s.minX, (g.notch.midX - w / 2).rounded()), s.maxX - w)
    return CGRect(x: x, y: s.maxY - height.rounded(.up), width: w, height: height.rounded(.up))
  }

  // MARK: ruch

  /// Karta wyrasta z pasa; `front` wysuwa panel (jedyne miejsce wysuwania to `TourController`).
  func grow(front: (TourPanel) -> Void) {
    guard !model.reduceMotion else { model.open = 1; return front(self) }
    model.open = 0
    front(self)
    DispatchQueue.main.async { [model] in withAnimation(.spring(response: Self.growth, dampingFraction: 0.92)) { model.open = 1 } }
  }

  /// Karta wraca do pasa i znika.
  func hide() {
    guard isVisible, !model.reduceMotion else { return orderOut(nil) }
    ignoresMouseEvents = true
    withAnimation(.easeIn(duration: Self.shrink)) { model.open = 0 }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.shrink + 0.03) { [self] in orderOut(nil) }
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Pierwszy klik działa bez aktywacji aplikacji.
final class TourHostingView: NSHostingView<TourPanelView> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
