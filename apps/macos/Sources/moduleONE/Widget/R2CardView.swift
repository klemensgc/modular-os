// Karta pytania i zgody pod wcięciem: nagłówek z kropką, nazwą
// pogrubioną (klik = terminal) i czasem krojem maszynowym; pytanie krojem zwykłym 15 pt do trzech wierszy,
// dłuższe z przyciskiem „Show more”; opcje jako kafle 36 pt z plakietką cyfry, pierwsza z pomarańczową obwódką; zgoda
// „Allow Bash?”, polecenie krojem maszynowym w bloku i dwie pigułki: Allow (kremowa) i Deny (obrys). Allow przy
// całym poleceniu na karcie, długie przewija się w bloku (`WidgetOpenCard.approveAction`); inaczej w tym miejscu „Open terminal”. Mikrofon tylko
// z dodatkiem dyktowania. Pod kaflami pole własnej odpowiedzi „Type your own answer…” (decyzja 1, 2.13.0): pisanie
// zaczyna wyłącznie klik w pole, Enter nic nie wysyła, tekst wysyła tylko klik „Next”/„Send” (`CardAnswerField`).
// Wymiary z `R2CardLayout` (MOCore), wysokość liczy MOCore, widok rysuje w tych ramkach.
// Pytanie od osoby (`person`) to ta sama karta z danymi osoby w miejscu agenta (WP-KARTA-PYTANIA).
// Każda akcja idzie jedną drogą: `OpenLineView.perform`. Etykiety po angielsku.
import MOCore
import SwiftUI

private typealias C = R2CardLayout

/// Kroje karty i listy: zwykły dla treści, maszynowy tylko dla polecenia i liczników.
enum R2UI {
  static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { WidgetUI.sans(size, weight) }
  /// Licznik (czas, „3/5”) i polecenie: krój maszynowy 12 pt.
  static func counter() -> Font { SurfaceUI.body() }
}

struct R2CardView: View {
  let open: WidgetOpenLine
  var recording = false
  var voiceLine: String?
  var animate = true
  let actions: WidgetActions
  /// Wybór wielokrotny (tylko UI do wysłania).
  @Binding var picked: Set<Int>
  /// Zaznaczenia odłożone przez tekst w polu (wracają, gdy tekst zniknie; `WidgetQuestionDraft.picksAfterText`).
  @State private var picksAside: WidgetQuestionDraft.PicksAside?

  private var row: WidgetListRow { open.row }
  private var g: WidgetCardGeometry { open.card }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      VStack(alignment: .leading, spacing: 0) {
        switch open.content {
        case let .question(q): question(q)
        case let .permission(p): permission(p)
        case let .person(f): person(f)
        // Pytanie aplikacji rysuje `AppAskCardView` (`OpenLineView`); tu nie trafia.
        case .appAsk: EmptyView()
        }
      }
      .frame(height: g.body, alignment: .top)
      .padding(.horizontal, C.pad)
      .padding(.bottom, C.pad)
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(RoundedRectangle(cornerRadius: C.radius, style: .continuous).fill(WidgetUI.card))
    .overlay(RoundedRectangle(cornerRadius: C.radius, style: .continuous).strokeBorder(WidgetUI.cardLine, lineWidth: 1))
    // Cała karta: prawy klik w tło karty daje to samo menu co nagłówek („Hide” na początku). Osobny klucz: ramki
    // wierszy (najechanie) widzą tylko nagłówek.
    .background(GeometryReader { geo in
      Color.clear.preference(key: WidgetCardFramesKey.self, value: [row.id: geo.frame(in: .named(WidgetView.space))])
    })
  }

  // MARK: nagłówek

  private var header: some View {
    HStack(spacing: 8) {
      let name = Text(verbatim: open.line.name).font(R2UI.text(14, .semibold)).foregroundStyle(WidgetUI.tx).lineLimit(1)
      if case let .person(f) = open.content {
        // Osoba w miejscu agenta: jej sowa zamiast kropki, bez terminala.
        Group {
          if f.computer { Image(systemName: "desktopcomputer").font(.system(size: 14, weight: .medium)).foregroundStyle(SurfaceUI.text) }
          else { PersonHead(head: MPHead(metal: f.metal, outline: false)) }
        }
        .frame(width: C.personOwl.width, height: C.personOwl.height)
        .accessibilityHidden(true)
        // Długie nazwisko się skraca, to, co osoba zrobiła, nigdy.
        HStack(spacing: 3) {
          name
          Text(verbatim: f.says).font(R2UI.text(14, .semibold)).foregroundStyle(WidgetUI.tx).fixedSize()
        }
        .layoutPriority(1)
        .help(f.headline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(f.headline)
      } else {
        WidgetDotView(hue: open.line.hue, dimmed: open.line.dimDot).frame(width: 9)
        Button { act(.terminal) } label: { name }
          .buttonStyle(.plain)
          .layoutPriority(1)
          .help("Open terminal")
          .accessibilityLabel(open.line.name)
      }
      if open.line.pin == .on { PinMark(animate: animate) }
      Spacer(minLength: 6)
      // Pinezka w nagłówku karty: ta sama akcja co pinezka wiersza (przypnij / odepnij).
      if open.line.kind == .agent, !open.line.gone, let id = open.line.agentId {
        RowPinToggle(pin: open.line.pin, animate: animate) { actions.pin(id) }
          .help(RowPinToggle.hint(open.line.pin))
      }
      if case let .question(q) = open.content, q.steps > 1, q.inTerminal || q.multiPart {
        Text(verbatim: "\(q.step + 1) of \(q.steps)").font(R2UI.counter()).foregroundStyle(WidgetUI.dim).fixedSize()
      } else if let c = row.corner {
        // Ta sama podpowiedź co na minutach zwiniętego wiersza.
        Text(verbatim: c).font(R2UI.counter()).foregroundStyle(WidgetUI.dim).fixedSize().help(open.line.face?.ageHelp ?? "")
      }
    }
    .padding(.horizontal, C.pad)
    .frame(height: C.header)
    .contentShape(Rectangle())
    // Klik w resztę nagłówka = z powrotem do listy.
    .onTapGesture { actions.openHeader() }
    .background(GeometryReader { geo in
      Color.clear.preference(key: WidgetRowFramesKey.self, value: [row.id: geo.frame(in: .named(WidgetView.space))])
    })
  }

  private func act(_ a: WidgetOpenCard.Action) {
    OpenLineView.perform(a, open: open, picked: picked.sorted(), actions: actions)
  }

  // MARK: pytanie

  private var sentOption: Int? {
    switch row.send {
    case let .sending(o), let .sent(o): return o
    default: return nil
    }
  }

  private var busy: Bool {
    if case .sending = row.send { return true }
    if case .sent = row.send { return true }
    return false
  }

  @ViewBuilder private func question(_ q: WidgetAgentQuestion) -> some View {
    questionText(q.text)
    if !q.options.isEmpty {
      Color.clear.frame(height: C.gap)
      if g.scrolls {
        ScrollView(.vertical) { tiles(q) }.scrollIndicators(.visible).frame(height: g.optionsHeight)
      } else {
        tiles(q)
      }
    }
    if g.field > 0 {
      Color.clear.frame(height: C.gap)
      CardAnswerField(q: q, act: act) { words in
        let next = WidgetQuestionDraft.picksAfterText(words: words, part: WidgetQuestionDraft.partKey(q), picked: picked,
                                                      aside: &picksAside)
        if next != picked { picked = next }
      }
        .frame(height: g.field)
    }
    if g.footer {
      Color.clear.frame(height: C.gap)
      footer(q)
    }
  }

  /// Pytanie z „Show more”, to samo w karcie agenta i osoby.
  @ViewBuilder private func questionText(_ t: String) -> some View {
    Text(verbatim: t).font(R2UI.text(15, .medium)).foregroundStyle(WidgetUI.tx)
      .lineLimit(g.questionLines).truncationMode(.tail)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .frame(height: C.questionLine * CGFloat(g.questionLines), alignment: .topLeading)
      .help(t)
    if g.questionMore {
      Button { actions.showMore(row.id) } label: {
        Text("Show more").font(R2UI.text(13, .medium)).foregroundStyle(WidgetUI.tx2)
          .frame(height: C.showMore).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Show the whole question")
    }
  }

  private func tiles(_ q: WidgetAgentQuestion) -> some View {
    VStack(spacing: C.optionGap) {
      ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in
        let lines = i < g.optionLines.count ? g.optionLines[i] : WidgetOptionLines(label: 1, desc: o.description.isEmpty ? 0 : 1)
        let h = i < g.options.count ? g.options[i] : C.option
        if q.inTerminal {
          // Pytanie do przeczytania: odpowiedź z karty nie trafiłaby do agenta, więc kafle bez akcji.
          OptionTile(index: i, option: o, lines: lines, height: h, focused: false, chosen: false, sent: false)
            .opacity(0.8)
        } else {
          // Część pytania wieloczęściowego, do której wrócono („Back”): jej wcześniejszy wybór zostaje zaznaczony.
          let before = !q.multi && q.stepAnswer == .option(i)
          Button {
            if q.multi {
              picksAside = nil
              if picked.contains(i) { picked.remove(i) } else {
                picked.insert(i)
                // Ostatnia czynność wygrywa: zaznaczenie kafla czyści tekst tej części.
                if q.fieldText != nil { act(.fieldText("")) }
              }
            } else {
              act(.option(i))
            }
          } label: {
            OptionTile(index: i, option: o, lines: lines, height: h,
                       focused: i == 0 && row.send == nil && picked.isEmpty && q.answerable && !q.multi && q.stepAnswer == nil,
                       chosen: sentOption == i || picked.contains(i) || before, sent: sentOption == i && busy)
          }
          .buttonStyle(.plain)
          // Odpowiedź tylko kursorem: kafel nie bierze fokusu, więc ani Enter, ani spacja go nie naciśnie.
          .focusable(false)
          .disabled(!q.answerable || busy)
          .opacity(busy && sentOption != nil && sentOption != i ? 0.3 : 1)
          .help(o.description.isEmpty ? o.label : "\(o.label) — \(o.description)")
          .accessibilityLabel("Option \(i + 1): \(o.label)")
        }
      }
    }
    .animation(animate ? .easeOut(duration: 0.06) : nil, value: row.send)
  }

  @ViewBuilder private func footer(_ q: WidgetAgentQuestion) -> some View {
    HStack(spacing: 10) {
      if case let .failed(t) = row.send {
        Text(verbatim: t).font(R2UI.text(13)).foregroundStyle(WidgetUI.dim).lineLimit(1)
      } else if case .sent = row.send {
        HStack(spacing: 6) {
          CheckGlyph().stroke(WidgetUI.green, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .frame(width: 14, height: 14)
          Text("Answer sent").font(R2UI.text(13)).foregroundStyle(WidgetUI.tx2)
        }
      } else if case .sending = row.send {
        Text("Sending…").font(R2UI.text(13)).foregroundStyle(WidgetUI.dim)
      } else if q.inTerminal || (q.steps > 1 && !q.multiPart) {
        Button("Answer in terminal") { act(.terminal) }
          .moButton(.secondary, size: .small)
      } else {
        // Pytanie wieloczęściowe: „Back” od drugiej części; wybór w kaflu przechodzi dalej, w ostatniej części wysyła.
        if q.multiPart, q.step > 0 {
          Button("Back") { act(.back) }
            .moButton(.secondary, size: .small, arrow: false)
            .focusable(false)
            .help("Previous question")
        }
        if g.dictation {
          R2MicButton(recording: recording) { act(.speak) }
          Text(verbatim: recording ? (voiceLine.flatMap { $0.isEmpty ? nil : $0 } ?? (q.multiPart ? "Listening… click to save" : "Listening… click to send"))
                                   : WidgetQuestionDraft.saidLine(q) ?? "Say your answer")
            .font(R2UI.text(13)).foregroundStyle(WidgetUI.dim).lineLimit(1).truncationMode(recording ? .head : .tail)
        }
      }
      Spacer(minLength: 0)
      let textButton = WidgetQuestionDraft.textButton(q)
      if let t = textButton, !busy, !recording {
        // Tekst w polu: „Next” albo „Send” wysyła wyłącznie kliknięcie (przycisk bez fokusu i bez skrótu).
        Button(t) { act(.sendText) }
          .moButton(.secondary, size: .small)
          .focusable(false)
      } else if WidgetQuestionDraft.sendsParts(q), !busy, !recording {
        // Ostatnia część z odpowiedzią z dyktowania: komplet wysyła wyłącznie kliknięcie „Send”.
        Button("Send") { act(.sendParts) }
          .moButton(.secondary, size: .small)
          .focusable(false)
      }
      if q.multi, !picked.isEmpty, !busy, textButton == nil {
        Button(Self.pickedTitle(q, count: picked.count)) { act(.sendPicked) }
          .moButton(.secondary, size: .small)
          .focusable(false)
      }
    }
    .frame(height: C.footer)
  }

  /// Przycisk zaznaczonych opcji: „Send N”, a w części pytania wieloczęściowego „Next” (dalej) albo „Send” (komplet).
  static func pickedTitle(_ q: WidgetAgentQuestion, count: Int) -> String {
    guard q.multiPart else { return "Send \(count)" }
    return q.lastStep ? "Send" : "Next"
  }

  // MARK: zgoda

  @ViewBuilder private func permission(_ p: WidgetPermission) -> some View {
    let cmd = OpenLineView.shownCommand(open) ?? {
      var c = WidgetOpenCard.command(p, chars: 40)
      c.fullyShown = false
      return c
    }()
    Text(verbatim: p.tool.isEmpty ? "Allow this?" : "Allow \(p.tool)?")
      .font(R2UI.text(15, .medium)).foregroundStyle(WidgetUI.tx).lineLimit(1)
      .frame(height: C.titleLine, alignment: .leading)
      .help(p.description ?? "")
    Color.clear.frame(height: C.gap)
    block(cmd)
    Color.clear.frame(height: C.gap)
    decision(cmd)
  }

  /// Blok polecenia zgody albo propozycji dla osoby.
  private func block(_ cmd: WidgetOpenCard.Command) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if cmd.answerInCodex {
        // Zamiast polecenia zdanie (krój zwykły): Codex pokazuje całość u siebie.
        Text(verbatim: WidgetPermission.tooLongCodexText).font(R2UI.text(13)).foregroundStyle(WidgetUI.dim)
          .lineLimit(1).frame(height: C.commandLine, alignment: .leading)
      } else {
        if cmd.lines.count > g.commandLines {
          scrolling(C.commandLine * CGFloat(g.commandLines)) { commandLines(cmd) }
        } else {
          commandLines(cmd)
        }
      }
    }
    .padding(.horizontal, C.commandPadH).padding(.vertical, C.commandPadV)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: C.commandRadius, style: .continuous).fill(WidgetUI.command))
    .overlay(RoundedRectangle(cornerRadius: C.commandRadius, style: .continuous).strokeBorder(WidgetUI.cardLine, lineWidth: 1))
    .help(cmd.full)
  }

  /// Dłuższa treść przewija się w swoim miejscu; zanik na dole mówi, że jest dalszy ciąg.
  private func scrolling<T: View>(_ height: CGFloat, @ViewBuilder _ text: () -> T) -> some View {
    ScrollView(.vertical) {
      text()
      Color.clear.frame(height: MoreFade.height)
    }
    .scrollIndicators(.visible)
    .frame(height: height)
    .mask(MoreFade(on: true))
  }

  private func commandLines(_ cmd: WidgetOpenCard.Command) -> some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      ForEach(Array(cmd.lines.enumerated()), id: \.offset) { _, l in
        // Całe polecenie: wiersz w swojej szerokości, bez ściskania i bez cięcia (zmierzony, mieści się).
        Text(verbatim: l).font(R2UI.counter()).foregroundStyle(WidgetUI.tx2)
          .lineLimit(1).truncationMode(.tail)
          .fixedSize(horizontal: cmd.fullyShown, vertical: false)
          .frame(height: C.commandLine, alignment: .leading)
      }
    }
  }

  @ViewBuilder private func decision(_ cmd: WidgetOpenCard.Command) -> some View {
    HStack(spacing: 8) {
      if case let .failed(t) = row.send {
        Text(verbatim: t).font(R2UI.text(13)).foregroundStyle(WidgetUI.dim).lineLimit(1)
      } else if case let .sent(o) = row.send {
        CheckGlyph().stroke(o == 1 ? WidgetUI.green : WidgetUI.dim,
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          .frame(width: 14, height: 14)
        Text(o == 1 ? "Allowed" : "Denied").font(R2UI.text(13)).foregroundStyle(WidgetUI.tx2)
      } else {
        if let approve = WidgetOpenCard.approveAction(cmd), let title = WidgetOpenCard.approveTitle(cmd) {
          if approve == .allow {
            Button(title) { act(approve) }
              .moButton(.primary, size: .small, arrow: false)
              .accessibilityLabel(title)
          } else {
            Button(title) { act(approve) }
              .moButton(.secondary, size: .small)
              .accessibilityLabel(title)
          }
        } else {
          // Zgoda Codexa dla polecenia uciętego przez usługę: bez Allow; odpowiedź w terminalu Codexa.
          Button("Open terminal") { act(.terminal) }
            .moButton(.secondary, size: .small)
        }
        Button("Deny") { act(.deny) }
          .moButton(.secondary, size: .small)
          .accessibilityLabel("Deny")
      }
      Spacer(minLength: 0)
    }
    .disabled(busy)
    .frame(height: C.action)
  }
}

// MARK: osoba

private extension R2CardView {
  /// Pytanie od osoby i propozycja superagenta: pytanie karty pytania, blok i przyciski karty zgody. Dochodzą tylko wiersze,
  /// których tamte karty nie mają: dokąd idzie polecenie, jakie pliki i jedno zdanie.
  @ViewBuilder func person(_ f: PersonCardFace) -> some View {
    if g.questionLines > 0 {
      if !g.questionMore, f.lines.question > g.questionLines {
        // Pytanie od osoby bywa dłuższe niż cała karta: rozwinięte przewija się do końca.
        scrolling(C.questionLine * CGFloat(g.questionLines)) {
          Text(verbatim: f.question).font(R2UI.text(15, .medium)).foregroundStyle(WidgetUI.tx)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .topLeading)
        }
      } else {
        questionText(f.question)
      }
      Color.clear.frame(height: C.gap)
    }
    if f.target != nil || open.command != nil || f.files != nil || f.line != nil {
      VStack(alignment: .leading, spacing: C.personNear) {
        if let t = f.target {
          small(t, lines: 1, WidgetUI.tx2).truncationMode(.middle)
        }
        if let c = open.command { block(c).accessibilityElement(children: .ignore).accessibilityLabel(c.full) }
        if let n = f.files {
          if f.lines.files > C.personFiles(f) {
            scrolling(C.askCardLine * CGFloat(C.personFiles(f))) { small(n, lines: nil, WidgetUI.tx2) }
          } else {
            small(n, lines: C.personFiles(f), WidgetUI.tx2)
          }
        }
        if let l = f.line { small(l, lines: C.personLine(f), WidgetUI.tx2) }
      }
      Color.clear.frame(height: C.gap)
    }
    HStack(spacing: 8) {
      ForEach(f.buttons, id: \.action) { b in
        Button(b.title) { actions.personCard(f, b.action) }
          .moButton(b.primary ? .primary : .secondary, size: .small, arrow: false)
          .focusable(false)
          .accessibilityLabel(b.title)
      }
      Spacer(minLength: 0)
    }
    .disabled(f.busy)
    .frame(height: C.action)
  }

  @ViewBuilder func small(_ t: String, lines: Int?, _ color: Color) -> some View {
    Text(verbatim: t).font(R2UI.text(13)).foregroundStyle(color).lineLimit(lines)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .frame(height: lines.map { C.askCardLine * CGFloat($0) }, alignment: .topLeading)
      .help(t)
  }
}

/// Kafel opcji: plakietka cyfry (albo ✓ wybranej), tytuł, szary opis pod nim; pierwsza opcja z pomarańczową obwódką.
struct OptionTile: View {
  let index: Int
  let option: WidgetQuestionOption
  let lines: WidgetOptionLines
  let height: CGFloat
  var focused = false
  var chosen = false
  var sent = false

  var body: some View {
    HStack(alignment: .center, spacing: C.badgeGap) {
      ZStack {
        RoundedRectangle(cornerRadius: C.badgeRadius, style: .continuous).fill(WidgetUI.badge)
        if chosen {
          CheckGlyph().stroke(WidgetUI.green, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 14, height: 14)
        } else {
          Text("\(index + 1)").font(R2UI.counter().weight(.medium)).foregroundStyle(WidgetUI.badgeText)
        }
      }
      .frame(width: C.badge, height: C.badge)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: option.label).font(R2UI.text(14)).foregroundStyle(WidgetUI.tx)
          .lineLimit(max(1, lines.label)).truncationMode(.tail)
          .frame(height: C.optionLabelLine * CGFloat(max(1, lines.label)), alignment: .leading)
        if lines.desc > 0 {
          Text(verbatim: option.description).font(R2UI.text(13)).foregroundStyle(WidgetUI.dim)
            .lineLimit(lines.desc).truncationMode(.tail)
            .frame(height: C.optionDescLine * CGFloat(lines.desc), alignment: .leading)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.leading, C.optionLead)
    .padding(.trailing, C.optionTrail)
    .frame(height: height)
    .background(RoundedRectangle(cornerRadius: C.optionRadius, style: .continuous)
      .fill(chosen && sent ? WidgetUI.chosen : WidgetUI.option))
    .overlay(RoundedRectangle(cornerRadius: C.optionRadius, style: .continuous)
      .strokeBorder(WidgetUI.cu.opacity(focused ? 0.75 : 0), lineWidth: 1.5))
    .contentShape(Rectangle())
  }
}

/// Pole własnej odpowiedzi w karcie (decyzja 1): wygląda jak pole „+” w mniejszym rozmiarze. Bez pisania pole nie
/// przyjmuje kliknięć samo — klik łapie warstwa nad nim (`fieldBegin`, z uzbrojeniem karty w kontrolerze), kontroler
/// daje panelowi klawiaturę, a dopiero wtedy pole bierze fokus. Nigdy fokusu przy pojawieniu się karty. Enter nic nie
/// robi (`onSubmit` pusty; panel i tak połyka Return w trakcie pisania), Esc i utrata fokusu kończą pisanie z zapisem.
struct CardAnswerField: View {
  let q: WidgetAgentQuestion
  let act: (WidgetOpenCard.Action) -> Void
  /// Każda zmiana tekstu (true = niepusty): wybór wielokrotny odkłada zaznaczenia, a pusty tekst je przywraca.
  var onText: (_ words: Bool) -> Void = { _ in }
  @FocusState private var focused: Bool
  /// Pole dostało fokus w tym pisaniu (utrata fokusu dopiero potem kończy pisanie).
  @State private var hadFocus = false

  var body: some View {
    let editing = q.fieldEditing
    TextField("", text: Binding(get: { q.fieldText ?? "" }, set: { t in
      act(.fieldText(t))
      onText(!t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }), prompt: Text(verbatim: WidgetAnswerField.placeholder).foregroundColor(WidgetUI.dim), axis: .vertical)
      .textFieldStyle(.plain)
      .font(WidgetUI.sans(R2CardLayout.fieldSize))
      .foregroundStyle(WidgetUI.tx)
      .lineLimit(1...R2CardLayout.fieldLinesMax)
      .focused($focused)
      // Enter niczego nie wysyła ani nie zatwierdza.
      .onSubmit {}
      .onExitCommand { act(.fieldEnd) }
      .allowsHitTesting(editing)
      .padding(.horizontal, R2CardLayout.fieldPadH)
      .padding(.vertical, (R2CardLayout.field - R2CardLayout.fieldLine) / 2)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(RoundedRectangle(cornerRadius: R2CardLayout.fieldRadius, style: .continuous).fill(WidgetUI.command))
      .overlay(RoundedRectangle(cornerRadius: R2CardLayout.fieldRadius, style: .continuous)
        .strokeBorder(editing ? WidgetUI.tx2.opacity(0.5) : WidgetUI.cardLine, lineWidth: 1))
      .overlay {
        // Jedyny początek pisania: świadomy klik w pole.
        if !editing {
          Color.clear.contentShape(Rectangle()).onTapGesture { act(.fieldBegin) }
        }
      }
      .help(q.fieldText ?? WidgetAnswerField.placeholder)
      .accessibilityLabel(WidgetAnswerField.placeholder)
      .onChange(of: editing) { _, on in
        if on {
          // Klawiaturę panel dostał w tym samym kliknięciu; fokus dopiero po nim.
          DispatchQueue.main.async { focused = true }
        } else {
          hadFocus = false
          focused = false
        }
      }
      .onChange(of: focused) { _, f in
        if f {
          hadFocus = true
        } else if hadFocus, editing {
          hadFocus = false
          act(.fieldEnd)
        }
      }
  }
}

/// Mikrofon w karcie (28 pt, tylko z dodatkiem dyktowania): obrys, bez wypełnienia; nagrywa = kwadrat stopu.
struct R2MicButton: View {
  var recording = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        Circle().fill(recording ? WidgetUI.cu.opacity(0.12) : WidgetUI.micFill)
        Circle().strokeBorder(recording ? WidgetUI.cu : WidgetUI.micRing, lineWidth: recording ? 1.5 : 1)
        if recording {
          RoundedRectangle(cornerRadius: 2).fill(WidgetUI.cu).frame(width: 9, height: 9)
        } else {
          WidgetMicGlyph().stroke(WidgetUI.tx2, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .frame(width: 11, height: 13)
        }
      }
      .frame(width: 28, height: 28)
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(recording ? "Stop and send answer" : "Answer by voice")
  }
}
