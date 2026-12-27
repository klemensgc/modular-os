// Rozmowa z osobą na miejscu listy (WP-ROZMOWA §1): imię, dymki od najstarszego i najwyżej jeden mały wiersz pod dymkiem.
// Pole pod spodem to zwykłe „+” (`PlusAgentView`). Co pokazać, liczy MOCore (`PersonThread`); tu rysunek i pomiar.
// Wysokość dymka mierzy ten sam krój, a całość stoi w przewijanym polu, więc różnica pomiaru niczego nie ucina.
import AppKit
import MOCore
import SwiftUI
import UniformTypeIdentifiers

enum PersonThreadLayout {
  static let header: CGFloat = 32
  /// Dymek przecięty na brzegu gaśnie, zamiast urywać się w pół litery.
  static let fade: CGFloat = 22
  static let gap: CGFloat = 6
  static let padH: CGFloat = 11
  static let padV: CGFloat = 7
  static let radius: CGFloat = 12
  static let textSize: CGFloat = 13
  static let spacing: CGFloat = 2
  static let line: CGFloat = 20
  static let thumb: CGFloat = 34
  static let file: CGFloat = 48
  /// Dymek nie zajmuje całej szerokości, żeby strona mówiła, czyj jest.
  static let share: CGFloat = 0.82

  static func bubbleMax(_ width: CGFloat) -> CGFloat { (PlusAgentLayout.inner(width) * share).rounded(.down) }

  static func height(_ b: ThreadBubble, width: CGFloat) -> CGFloat {
    guard !b.file else { return fileHeight(b) + status(b, width: width) }
    let text = bubbleMax(width) - 2 * padH - 2
    let lineHeight = NSLayoutManager().defaultLineHeight(for: PlusAgentLayout.nsFont(textSize)) + spacing
    return ceil(CGFloat(PlusAgentLayout.lines(b.text, size: textSize, width: text)) * lineHeight - spacing) + 2 * padV + status(b, width: width)
  }

  /// Sama nazwa bez miejsca i miniatury ma wysokość jednej linii tekstu.
  static func fileHeight(_ b: ThreadBubble) -> CGFloat { b.place == nil && b.path.map(FileThumb.shows) != true ? 30 : file }

  /// Mały wiersz pod dymkiem; zdanie superagenta może mieć kilka linii.
  static func status(_ b: ThreadBubble, width: CGFloat) -> CGFloat {
    guard let l = b.line else { return 0 }
    let action = b.action.map { PlusAgentLayout.textWidth($0.title, size: 12) + 14 } ?? 0
    return line + CGFloat(PlusAgentLayout.lines(l, size: 12, width: PlusAgentLayout.inner(width) - action) - 1) * 15
  }

  /// Cała rozmowa: nagłówek, dymki i odstępy.
  static func height(_ t: PersonThread, width: CGFloat) -> CGFloat {
    header + t.bubbles.reduce(0) { $0 + height($1, width: width) + gap }
  }
}

struct PersonThreadView: View {
  let thread: PersonThread
  let width: CGFloat
  let height: CGFloat
  let actions: WidgetActions

  private typealias L = PersonThreadLayout

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: thread.name).font(WidgetUI.sans(14, .semibold)).foregroundStyle(WidgetUI.tx).lineLimit(1).truncationMode(.middle)
        if thread.computer { Text(verbatim: "shared computer").font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.dim) }
        if thread.online { Text(verbatim: "online").font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.green) }
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      .padding(.horizontal, PlusAgentLayout.edge)
      .frame(height: L.header, alignment: .center)
      // Rozmowa stoi na dole, a gdy osoba czeka, na pytaniu, na które idzie odpowiedź (reszta pod nim).
      ScrollViewReader { scroll in
        ScrollView(.vertical) {
          VStack(spacing: L.gap) {
            ForEach(thread.bubbles) { ThreadBubbleView(bubble: $0, name: thread.name, width: width, actions: actions).background(ThreadCut()).id($0.id) }
            Color.clear.frame(height: 0).id("end")
          }
          .padding(.horizontal, PlusAgentLayout.edge)
        }
        .scrollIndicators(.automatic)
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.bottom)
        .onChange(of: thread.bubbles.first(where: \.asks)?.id, initial: true) { _, id in
          scroll.scrollTo(id ?? "end", anchor: id == nil ? .bottom : .top)
        }
      }
      .modifier(ThreadFade())
      .frame(height: max(0, height - L.header))
    }
    .frame(width: width, height: height, alignment: .topLeading)
  }
}

/// Ile dymka przecina górny i dolny brzeg rozmowy.
private struct ThreadCut: View {
  struct Key: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
      let n = nextValue()
      value = CGSize(width: max(value.width, n.width), height: max(value.height, n.height))
    }
  }

  var body: some View {
    GeometryReader { g in
      let f = g.frame(in: .named(ThreadFade.space)), end = g.bounds(of: .named(ThreadFade.space))?.height ?? .infinity
      Color.clear.preference(key: Key.self, value: CGSize(width: Self.cut(f.minY, f.maxY), height: Self.cut(end - f.maxY, end - f.minY)))
    }
  }

  /// Zanik rośnie i maleje razem z tym, co wystaje, więc przewijanie nie miga.
  private static func cut(_ out: CGFloat, _ inside: CGFloat) -> CGFloat { max(0, min(PersonThreadLayout.fade, -out, inside)) }
}

private struct ThreadFade: ViewModifier {
  static let space = "thread"
  @State private var cut = CGSize.zero

  func body(content: Content) -> some View {
    content.coordinateSpace(.named(Self.space))
      .onPreferenceChange(ThreadCut.Key.self) { cut = $0 }
      .mask {
        VStack(spacing: 0) {
          LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: cut.width)
          Rectangle()
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: cut.height)
        }
      }
  }
}

struct ThreadBubbleView: View {
  let bubble: ThreadBubble
  let name: String
  let width: CGFloat
  let actions: WidgetActions

  private typealias L = PersonThreadLayout

  private var ink: Color { bubble.mine ? WidgetUI.shell : WidgetUI.tx }
  private var quiet: Color { bubble.mine ? WidgetUI.shell.opacity(0.6) : WidgetUI.dim }

  var body: some View {
    VStack(alignment: bubble.mine ? .trailing : .leading, spacing: 0) {
      if bubble.file { file } else { text }
      if let l = bubble.line {
        HStack(alignment: .lastTextBaseline, spacing: 6) {
          Text(verbatim: l).font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.dim).multilineTextAlignment(bubble.mine ? .trailing : .leading)
          if let a = bubble.action { word(a.title, WidgetUI.tx, underline: true) { actions.threadAction(a) } }
        }
        .frame(height: L.status(bubble, width: width))
      }
    }
    .frame(maxWidth: .infinity, alignment: bubble.mine ? .trailing : .leading)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(bubble.mine ? "You" : name): \(bubble.text)")
  }

  private var text: some View {
    Text(linked).font(WidgetUI.sans(L.textSize)).foregroundStyle(ink).tint(ink).lineSpacing(L.spacing)
      .textSelection(.enabled)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, L.padH)
      .padding(.vertical, L.padV)
      .background(shape)
      .frame(maxWidth: L.bubbleMax(width), alignment: bubble.mine ? .trailing : .leading)
      .help(bubble.at.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
  }

  /// Adresy podkreślone w kolorze tekstu; otwiera je przeglądarka.
  private var linked: AttributedString {
    var t = AttributedString(bubble.text)
    for l in bubble.links {
      guard let r = Range(l.range, in: t) else { continue }
      t[r].link = l.url
      t[r].underlineStyle = .single
    }
    return t
  }

  private var file: some View {
    HStack(spacing: 10) {
      if let p = bubble.path, FileThumb.shows(p) { FileThumb(path: p) }
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: bubble.text).font(WidgetUI.sans(13, .semibold)).foregroundStyle(ink).lineLimit(1).truncationMode(.middle)
        if let p = bubble.place { Text(verbatim: p).font(WidgetUI.sans(12)).foregroundStyle(quiet).lineLimit(1).truncationMode(.tail) }
      }
      .help([bubble.text, bubble.place].compactMap { $0 }.joined(separator: "\n"))
      if bubble.line == nil, let a = bubble.action {
        word(a.title, ink) { actions.threadAction(a) }
      } else if let p = bubble.path {
        word("Show", ink) { actions.showFile(p) }
      }
    }
    .padding(.horizontal, L.padH)
    .frame(height: L.fileHeight(bubble))
    .background(shape)
    .frame(maxWidth: L.bubbleMax(width), alignment: bubble.mine ? .trailing : .leading)
  }

  private var shape: some View {
    let fill = bubble.mine ? WidgetUI.tx : bubble.asks ? WidgetTokens.threadAsk.color : WidgetUI.line
    return RoundedRectangle(cornerRadius: L.radius, style: .continuous).fill(fill)
  }

  private func word(_ s: String, _ color: Color, underline: Bool = false, _ tap: @escaping () -> Void) -> some View {
    Button(action: tap) {
      Text(verbatim: s).font(WidgetUI.sans(underline ? 12 : 13, underline ? .regular : .semibold)).underline(underline).foregroundStyle(color)
        .lineLimit(1).fixedSize()
        .padding(.leading, 4).frame(height: L.line).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
  }
}

/// Miniatura obrazka; inny plik i taki, którego już nie ma, jej nie ma (`shows`). Obraz czyta kolejka w tle, od razu pomniejszony.
struct FileThumb: View {
  let path: String
  @State private var image: CGImage?

  var body: some View {
    Group {
      if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() } else { WidgetUI.command }
    }
    .frame(width: PersonThreadLayout.thumb, height: PersonThreadLayout.thumb)
    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    .task(id: path) { image = await Task.detached { FileThumb.load(path) }.value }
  }

  static func shows(_ path: String) -> Bool {
    UTType(filenameExtension: (path as NSString).pathExtension)?.conforms(to: .image) == true && FileManager.default.fileExists(atPath: path)
  }

  nonisolated static func load(_ path: String) -> CGImage? {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                   kCGImageSourceThumbnailMaxPixelSize: 136] as CFDictionary
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(s, 0, options)
  }
}
