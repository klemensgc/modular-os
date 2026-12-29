// Widok widgetu (WP-DESKTOP DT-6; K0-76…K0-81): czarna skorupa z „uszami” przy wcięciu, pas z kropkami i — po
// rozwinięciu — treść (`ExpandedView`). Skorupę rysuje SwiftUI (a nie `NotchShellView`), żeby rozwinięcie i zwinięcie
// były jednym ruchem kształtu: panel ma już docelowy (większy) rozmiar, a skorupa rośnie do niego W DÓŁ — pas
// i górna krawędź stoją (ROZWIJANIE 16.11); przy zwijaniu panel zmniejsza się dopiero po animacji (`WidgetController`).
//
// Skorupa w spoczynku jest niesymetryczna, a okno panelu ma stałą szerokość wyśrodkowaną na wcięciu.
// Skorupa leży w oknie w `WidgetCanvas.shellX` i zmiana skrzydeł przesuwa jej krawędzie krótką sprężyną (ok. 0,25 s,
// `wingSpring`) bez ruszania okna; rozwinięcie i zwinięcie zostają przy `spring`.
//
// Klik w skorupę poza przyciskami (`actions.shellTap`) to klik maszyny stanów (przypnij / odepnij) — tylko w treści
// sprzed R2. Kierunek A (WP-MINIMAL-A): treść = `WidgetLinesView` (linie 26 pt, „More”, rozłożona linia, linia
// samoczynna), przewija się tylko lista w „More” i opcje pytania ponad sufit.
// Widok nie liczy niczego sam: dane z `WidgetViewState` (MOCore), wymiary z `WidgetCanvas`.
import AppKit
import MOCore
import SwiftUI

/// Akcje widoku (wątek główny). Domyślnie nic nie robią (zrzuty, podgląd).
struct WidgetActions {
  // Treść sprzed R2 (stary demon, `ExpandedView`).
  /// Klik w skorupę poza przyciskami → `WidgetEvent.click`.
  var shellTap: () -> Void = {}
  /// Klik w kropkę alarmu → ack.
  var ackAlarm: (_ key: String) -> Void = { _ in }
  /// „Answer”: agent i alarm do potwierdzenia (nil = linia „kto czeka”).
  var answer: (_ agentId: String, _ alarmKey: String?) -> Void = { _, _ in }
  /// „Show log”: agent i alarm do potwierdzenia.
  var showLog: (_ agentId: String, _ alarmKey: String?) -> Void = { _, _ in }
  var openBoard: () -> Void = {}
  /// „1 OF N” → następny alarm.
  var nextAlarm: () -> Void = {}

  // Pas (R2, R3, FOLLOW).
  /// Klik w pas poza elementami: terminal najpilniejszego (D3); stary demon = `shellTap`.
  var bandTap: () -> Void = {}
  /// Klik w samą kamerę przypina lub zwija panel bez otwierania terminala.
  var toggleKeepOpen: () -> Void = {}
  /// Klik w lewe skrzydło: terminal przypiętego (D5).
  var leftWing: () -> Void = {}
  /// Klik w kropkę tabu / grupy.
  var focusTab: (_ tabId: String) -> Void = { _ in }
  /// Klik w sowę osoby przy wcięciu: rozmowa z nią (drugi klik zamyka).
  var talk: (_ slug: String) -> Void = { _ in }
  /// Klik w głowę osoby przy starszym silniku: rozmowa superagenta z tą rzeczą.
  var personAsk: (_ questionId: String) -> Void = { _ in }
  /// Mały napis pod dymkiem („Open”, „Send again”) i „Show” przy pliku.
  var threadAction: (_ action: ThreadAction) -> Void = { _ in }
  var showFile: (_ path: String) -> Void = { _ in }
  /// Klik w wiersz osoby nad agentami: rozmowa z nią.
  var personRow: (_ row: EngineRow) -> Void = { _ in }
  /// Przycisk na karcie osoby.
  var personCard: (_ face: PersonCardFace, _ action: PersonCardAction) -> Void = { _, _ in }
  /// „Send again” w wierszu osoby, która wróciła.
  var sendAgain: (_ row: EngineRow) -> Void = { _ in }
  /// Krzyżyk w wierszu osoby.
  var hidePerson: (_ row: EngineRow) -> Void = { _ in }
  /// Wiersz „co jeszcze ustawić” pod ludźmi.
  var setup: (NotchSetup) -> Void = { _ in }
  /// Krzyżyk w tym wierszu (tylko `NotchSetup.closable`).
  var setupClose: (NotchSetup) -> Void = { _ in }
  /// Klik w znak Twojego Maca: prawa powierzchnia tego Maca (lista albo podgląd, `MacSignCell.click`).
  var macSign: (_ cell: MacSignCell) -> Void = { _ in }
  /// Klik w `+N` za znakami: lista z rozwiniętym pierwszym ukrytym Makiem.
  var macMore: (_ firstHidden: String?) -> Void = { _ in }
  /// Klik w wiersz pochodzenia `From <Mac>` (Mac docelowy): karta sterowania tego zadania po prawej.
  var trail: (_ taskId: String) -> Void = { _ in }
  /// Klik w kropkę przegranego, znak końca (= terminal agenta workflowu) albo wiersz śledzonych.
  var leftTarget: (_ target: WidgetLeftTarget) -> Void = { _ in }
  /// Dwuklik w znak workflowu (albo „Dismiss” z menu): zdjęcie znaku z pasa.
  var dismissWorkflow: (_ sign: WidgetWorkflowSign) -> Void = { _ in }
  /// Klik w znak końca workflowu: pierwszy od razu terminal, drugi klik dwukliku (`clickCount` ≥ 2) zdejmuje znak.
  var endMarkClick: (_ endId: String, _ clickCount: Int) -> Void = { _, _ in }

  // Kierunek A (WP-MINIMAL-A).
  /// Klik w linię: terminal, rozłożenie albo lista (`WidgetLine.action`).
  var lineTap: (_ line: WidgetLine) -> Void = { _ in }
  /// Klik w nazwę w nagłówku rozłożonej linii: terminal agenta.
  var focus: (_ agentId: String) -> Void = { _ in }
  /// Klik w resztę nagłówka rozłożonej linii: z powrotem do linii.
  var openHeader: () -> Void = {}
  /// „Show more” pod pytaniem dłuższym niż trzy wiersze: pytanie w całości w tej samej karcie.
  var showMore: (_ agentId: String) -> Void = { _ in }
  /// Pinezka Follow pod kursorem (D5).
  var pin: (_ agentId: String) -> Void = { _ in }
  /// „More · N” i „‹” w widoku „More”.
  var more: () -> Void = {}
  /// Ikona pod listą: pełny widok, a w nim z powrotem lista.
  var window: () -> Void = {}
  /// „Show” pod pełnym widokiem: lista z kartą, która czeka.
  var showAsk: () -> Void = {}
  var back: () -> Void = {}
  /// Opcje pytania (indeksy od 0) i identyfikator decyzji.
  var answerOption: (_ agentId: String, _ options: [Int], _ requestId: String?) -> Void = { _, _, _ in }
  /// Wiersz głosu: dyktowanie odpowiedzi dla agenta.
  var answerVoice: (_ agentId: String, _ requestId: String?) -> Void = { _, _ in }
  /// Pytanie wieloczęściowe: „Back” do poprzedniej części tej decyzji.
  var answerBack: (_ agentId: String, _ requestId: String?) -> Void = { _, _ in }
  /// Pytanie wieloczęściowe: wybór w części `step` (ta, która stała na karcie przy kliknięciu).
  var answerPart: (_ agentId: String, _ options: [Int], _ requestId: String?, _ step: Int) -> Void = { _, _, _, _ in }
  /// Pytanie wieloczęściowe: „Send” kompletu ze szkicu, kliknięty w części `step`.
  var answerSend: (_ agentId: String, _ requestId: String?, _ step: Int) -> Void = { _, _, _ in }
  /// Pole własnej odpowiedzi (decyzja 1): klik w pole części `step` (jedyny początek pisania), tekst pola, koniec
  /// pisania (Esc, fokus poza polem) i „Next”/„Send” przy tekście (wysyła wyłącznie klik).
  var answerFieldBegin: (_ agentId: String, _ requestId: String?, _ step: Int) -> Void = { _, _, _ in }
  var answerFieldText: (_ agentId: String, _ text: String) -> Void = { _, _ in }
  var answerFieldEnd: (_ agentId: String) -> Void = { _ in }
  var answerTextSend: (_ agentId: String, _ requestId: String?, _ step: Int) -> Void = { _, _, _ in }
  /// Własna nazwa wiersza (2.14.1): klik ołówka (jedyny początek pisania), tekst pola, zapis (Enter) i anulowanie (Esc).
  var renameBegin: (_ agentId: String) -> Void = { _ in }
  var renameText: (_ agentId: String, _ text: String) -> Void = { _, _ in }
  var renameCommit: (_ agentId: String) -> Void = { _ in }
  var renameCancel: (_ agentId: String) -> Void = { _ in }
  var permission: (_ agentId: String, _ allow: Bool, _ requestId: String?) -> Void = { _, _, _ in }
  /// Ramki linii (układ `WidgetView.space`): najechanie i prawy klik.
  var rowFrames: (_ frames: [String: CGRect]) -> Void = { _ in }
  /// Ramki całych kart pytania albo zgody (id wiersza → ramka): tylko prawy klik w tło karty.
  var cardFrames: (_ frames: [String: CGRect]) -> Void = { _ in }
  /// „Clear finished” (`POST /api/tidy`).
  var tidy: () -> Void = {}
  /// Chip projektu (nil / „” = „All”), „+N” (menu z resztą projektów), ramki chipów.
  var selectChip: (_ projectId: String?) -> Void = { _ in }
  var moreChips: () -> Void = {}
  var chipFrames: (_ frames: [String: CGRect]) -> Void = { _ in }
  /// WIDGET-R4: przycisk Glauki (start / stop rozmowy głosem).
  var glauka: () -> Void = {}

  // „+” przy kropkach: nowy agent albo wiadomość do Superagenta (`WidgetPlus`, MOCore). Agenta uruchamia wyłącznie
  // `plusStart` (kliknięcie „Start”); Enter (`plusSubmit`) wysyła tylko do Superagenta, nigdy nie uruchamia agenta.
  /// Klik w „+” w pasie: pole albo zamknięcie.
  var plus: () -> Void = {}
  /// Pole otwarte (znak „+” jaśniejszy).
  var plusOpen: () -> Bool = { false }
  var plusType: (_ text: String) -> Void = { _ in }
  /// Wybór celu (`true`: „Superagent” i foldery) albo narzędzia (`false`): zwykłe menu pod kursorem.
  var plusMenu: (_ folders: Bool) -> Void = { _ in }
  /// „Send” (cel „Superagent”): tekst do sesji dnia Superagenta.
  var plusSend: () -> Void = {}
  /// Enter w polu: wysyłka do Superagenta albo „Start” pola przewodnika; przy folderze nic.
  var plusSubmit: () -> Void = {}
  /// „Draft it” przy pytaniu osoby.
  var plusDraft: () -> Void = {}
  /// „Cancel” i Esc.
  var plusCancel: () -> Void = {}
  /// „Start” — jedyna akcja, która uruchamia agenta.
  var plusStart: () -> Void = {}
}

/// Przycisk Glauki na ekranie (WIDGET-R4): wariant i czy Glauka słucha (pulsujący pierścień).
struct WidgetGlaukaButtonState: Equatable {
  var variant: WidgetGlaukaButtonVariant
  var listening: Bool
}

/// Wymiary skorupy (pt). Zmiana jest animowana.
struct WidgetCanvas: Equatable {
  var shellWidth: CGFloat
  var shellHeight: CGFloat
  var bandHeight: CGFloat
  var radius: CGFloat
  var ear: CGFloat = 9
  /// Szerokość lewego i prawego skrzydła pasa (osobno, ANIM) i bok pasa.
  var leftWing: CGFloat = 0
  var rightWing: CGFloat = 0
  var bandPadding: CGFloat = 18
  /// Lewa krawędź korpusu skorupy w oknie panelu (pt). Domyślnie `ear`: okno = skorupa + uszy (zrzuty).
  var shellX: CGFloat = 9
  /// Jaki ruch ma zmiana: rozwinięcie/zwinięcie (`shell`) albo sama zmiana skrzydeł (`wing`, krótszy ruch).
  var motion: Motion = .shell
  /// Lewa krawędź lewego i prawego skrzydła w oknie panelu (pt), przyklejone do wcięcia (R2, D1: te same punkty
  /// ekranu w spoczynku i po rozwinięciu; `NotchGeometry.wingAnchors`). nil = przy bokach skorupy (zrzuty sprzed R2).
  var leftWingX: CGFloat?
  var rightWingX: CGFloat?
  /// W trybie kompaktowym odcinek paska zajęty przez kamerę, w punktach od góry panelu.
  var camera: CGRect?

  enum Motion: Equatable { case shell, wing }
}

/// Kształt skorupy w polu `shell + 2 × ear`: prostokąt z zaokrąglonymi dolnymi rogami i wklęsłymi „uszami” u góry
/// (makieta `.fl/.fr`: ćwiartka koła o środku w dolnym zewnętrznym rogu kwadratu ucha). Układ y w dół.
struct NotchShellShape: Shape {
  var radius: CGFloat
  var ear: CGFloat
  var roundTop = false

  var animatableData: CGFloat {
    get { radius }
    set { radius = newValue }
  }

  func path(in rect: CGRect) -> Path {
    var p = Path()
    let s = rect.insetBy(dx: ear, dy: 0)
    guard s.width > 0, s.height > 0 else { return p }
    let r = max(0, min(radius, s.width / 2, s.height))
    if roundTop { return Path(roundedRect: s, cornerRadius: r) }
    p.move(to: CGPoint(x: s.minX, y: s.minY))
    p.addLine(to: CGPoint(x: s.maxX, y: s.minY))
    p.addLine(to: CGPoint(x: s.maxX, y: s.maxY - r))
    p.addRelativeArc(center: CGPoint(x: s.maxX - r, y: s.maxY - r), radius: r, startAngle: .degrees(0),
                     delta: .degrees(90))
    p.addLine(to: CGPoint(x: s.minX + r, y: s.maxY))
    p.addRelativeArc(center: CGPoint(x: s.minX + r, y: s.maxY - r), radius: r, startAngle: .degrees(90),
                     delta: .degrees(90))
    p.closeSubpath()
    guard ear > 0, s.height >= ear else { return p }
    p.move(to: CGPoint(x: s.minX - ear, y: s.minY))
    p.addLine(to: CGPoint(x: s.minX, y: s.minY))
    p.addLine(to: CGPoint(x: s.minX, y: s.minY + ear))
    p.addRelativeArc(center: CGPoint(x: s.minX - ear, y: s.minY + ear), radius: ear, startAngle: .degrees(0),
                     delta: .degrees(-90))
    p.closeSubpath()
    p.move(to: CGPoint(x: s.maxX + ear, y: s.minY))
    p.addLine(to: CGPoint(x: s.maxX, y: s.minY))
    p.addLine(to: CGPoint(x: s.maxX, y: s.minY + ear))
    p.addRelativeArc(center: CGPoint(x: s.maxX + ear, y: s.minY + ear), radius: ear, startAngle: .degrees(180),
                     delta: .degrees(90))
    p.closeSubpath()
    return p
  }
}

/// Sam korpus skorupy (bez uszu): przycięcie treści i pole kliknięcia.
struct NotchBodyShape: Shape {
  var radius: CGFloat
  var roundTop = false

  var animatableData: CGFloat {
    get { radius }
    set { radius = newValue }
  }

  func path(in rect: CGRect) -> Path {
    NotchShellShape(radius: radius, ear: 0, roundTop: roundTop).path(in: rect)
  }
}

struct WidgetView: View {
  let state: WidgetViewState
  let canvas: WidgetCanvas
  /// Animacje (pierścień bez miary, pulsowanie, sprężyna). Zrzuty: false.
  var animate = true
  var actions = WidgetActions()
  /// Wiersz głosu nagrywa dla tego agenta; częściowa transkrypcja albo notka mikrofonu.
  var voiceTarget: String?
  var voiceLine: String?
  /// R3: duch przeciąganej kropki.
  var ghost: WidgetGhost?
  /// Jak treść pojawia się pod pasem (ROZWIJANIE, przełącznik `widget.reveal.style`).
  var reveal: WidgetRevealStyle = .curtain
  /// WIDGET-R4: przycisk Glauki (nil = brak).
  var glauka: WidgetGlaukaButtonState?
  /// „+”: pole albo karta nowego agenta nad listą (nil = zamknięte).
  var plus: WidgetPlus?
  /// Rozmowa z osobą na miejscu listy, nad polem „+” (nil = zamknięta), i jej wysokość.
  var thread: PersonThread?
  var threadHeight: CGFloat = 0
  /// Tryb dopasowania (nil = zwykłe wcięcie): znaczniki podświetleń w środowisku, pierścienie nad wcięciem i podpis
  /// „Sample sessions” pod sesjami przykładowymi.
  var customize: CustomizeMarkContext?
  /// Pełny widok: treść rysuje strona nad tym widokiem (`FullViewHost`), tu zostaje pas i wiersz pod stroną: zdanie
  /// aplikacji (nil = brak) i ikona zwijania w rogu.
  var full = false
  var fullNote: FullViewNote?

  /// Układ współrzędnych ramek wierszy (host panelu, y w dół).
  static let space = "widget"

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let camera = canvas.camera {
        // W spoczynku wszystkie znaki są poza drzewem widoku. Dotknięcie wycięcia nigdy
        // nie uruchamia akcji jednej z niewidocznych kropek.
        NotchBodyShape(radius: state.presentation == .resting ? canvas.radius : 0)
          .fill(WidgetUI.shell)
          .frame(width: camera.width, height: camera.height)
          .contentShape(Rectangle())
          .onTapGesture(perform: actions.toggleKeepOpen)
          .accessibilityElement()
          .accessibilityLabel(state.pinned ? "Collapse agents" : "Keep agents open")
          .accessibilityAddTraits(.isButton)
          .accessibilityAction { actions.toggleKeepOpen() }
          .accessibilityHidden(customize != nil)
          .offset(x: camera.minX)
          .transaction { $0.animation = nil }
        // Również w trakcie animacji nic poza kamerą nie wchodzi na pasek menu.
        ZStack(alignment: .topLeading) {
          if state.presentation == .expanded {
            contents.transition(.opacity.combined(with: .offset(y: -10)))
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
      } else {
        contents
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .coordinateSpace(name: WidgetView.space)
    .animation(animate ? (canvas.motion == .wing ? WidgetView.wingMotion : WidgetView.shellMotion) : nil, value: canvas)
    .animation(animate ? WidgetView.shellMotion : nil, value: state.body?.kind)
    .animation(animate ? WidgetMotion.sine(0.14) : nil, value: state.tabHover)
    .environment(\.colorScheme, .dark)
  }

  private var contents: some View {
    ZStack(alignment: .topLeading) {
      NotchShellShape(radius: canvas.radius, ear: canvas.ear, roundTop: canvas.camera != nil)
        .fill(WidgetUI.shell)
        .frame(width: canvas.shellWidth + 2 * canvas.ear, height: canvas.shellHeight)
        .offset(x: canvas.shellX - canvas.ear)
      VStack(spacing: 0) {
        // Pas: klik poza elementami skrzydeł (D3: terminal najpilniejszego; stary demon: przypnij/odepnij).
        Color.clear.frame(height: canvas.bandHeight).contentShape(Rectangle())
          .onTapGesture { actions.bandTap() }
        // ROZWIJANIE (16.11): stałe pole treści pod pasem, zawsze obecne (w spoczynku 0 pt). Jego ramka rośnie razem
        // ze skorupą, a przycięcie do niej chowa treść pod pasem — treść nigdy nie wchodzi na pas ani nad niego.
        // Kontener treści (VStack, nie Group) wchodzi i wychodzi tylko przy rozwinięciu/zwinięciu, więc styl
        // odsłaniania (`reveal`) dotyczy wyłącznie tego ruchu; zmiana rodzaju treści w rozwiniętym to zwykłe przenikanie.
        ZStack(alignment: .top) {
          if full {
            HStack(spacing: 8) {
              if let n = fullNote { FullViewNoteView(note: n, show: actions.showAsk) }
              Spacer(minLength: 0)
              FullViewButton(open: true, action: actions.window)
            }
            .frame(height: WidgetLineLayout.windowRow)
            .padding(.bottom, WidgetLineLayout.listPadBottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .transition(.opacity)
          } else if let t = thread, let p = plus, state.presentation == .expanded {
            VStack(spacing: 0) {
              PersonThreadView(thread: t, width: canvas.shellWidth, height: threadHeight, actions: actions)
              PlusAgentView(plus: p, width: canvas.shellWidth, animate: animate, actions: actions)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .transition(revealTransition)
          } else if let b = state.body {
            // „+” zawsze nad listą, także przy otwartej karcie: lista jest o jego wysokość niższa (`WidgetPlusStack`).
            VStack(spacing: 0) {
              if let p = plus, p.open {
                PlusAgentView(plus: p, width: canvas.shellWidth, animate: animate, actions: actions)
              }
              if let l = b.lines {
                WidgetLinesView(body_: l, voiceTarget: voiceTarget, voiceLine: voiceLine, animate: animate,
                                actions: actions)
                if customize != nil { sampleCaption }
              } else {
                ExpandedView(body_: b, animate: animate, actions: actions)
              }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .transition(revealTransition)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
      }
      .frame(width: canvas.shellWidth, height: canvas.shellHeight, alignment: .top)
      .clipShape(NotchBodyShape(radius: canvas.radius, roundTop: canvas.camera != nil))
      .contentShape(NotchBodyShape(radius: canvas.radius, roundTop: canvas.camera != nil))
      .onTapGesture { actions.shellTap() }
      .offset(x: canvas.shellX)
      // Skrzydła pasa poza przycięciem skorupy, w stałych punktach okna (D1): skorupa rośnie wokół nich.
      // `state.left/right` to strony FIZYCZNE; stronę śledzonych wskazuje `state.sides`.
      WidgetWingView(items: state.left, side: .left, pinned: false, animate: animate, mine: mine,
                     leftKind: state.leftKind, followHere: state.sides.followOnLeft,
                     plusVisible: state.plusVisible, actions: actions)
        .frame(width: canvas.leftWing, height: canvas.bandHeight, alignment: .trailing)
        .offset(x: leftX)
      WidgetWingView(items: state.right, side: .right, pinned: state.pinned && !mine, animate: animate, mine: mine,
                     leftKind: state.leftKind, followHere: !state.sides.followOnLeft,
                     plusVisible: state.plusVisible, actions: actions)
        .frame(width: canvas.rightWing, height: canvas.bandHeight, alignment: .trailing)
        .offset(x: rightX)
      if let th = state.tabHover { tabLabel(th) }
      if let g = ghost { ghostDot(g) }
      if let gb = glauka, state.body != nil { glaukaButton(gb) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    // Tryb dopasowania: pierścień 1 pt w akcencie wokół części, którą zmienia wskazane pytanie (bez trybu nikt nie
    // zgłasza ramek, więc nic się nie rysuje).
    .overlayPreferenceValue(CustomizeAnchorsKey.self) { anchors in
      CustomizeRings(mark: customize?.highlight, anchors: anchors)
        .animation(animate ? .easeOut(duration: CustomizeNotchStyle.ringIn) : nil, value: customize?.highlight)
    }
    .environment(\.customizeMark, customize ?? CustomizeMarkContext())
  }

  /// Wejście i wyjście treści przy rozwinięciu/zwinięciu (`WidgetRevealStyle`): kurtyna = treść stoi pod pasem
  /// i tylko nabiera krycia; szuflada = treść przesunięta o własną wysokość w górę (pod pas, przycięta polem treści)
  /// i jedzie w dół po tej samej krzywej co dolna krawędź skorupy, więc jej dół trzyma się dołu skorupy.
  private var revealTransition: AnyTransition {
    switch reveal {
    case .curtain: return .opacity
    case .drawer: return .move(edge: .top)
    }
  }

  /// Tryb rundy 2 (demon z `mine`).
  private var mine: Bool { state.mine }

  /// Cichy podpis pod sesjami przykładowymi trybu dopasowania (wysokość w MOCore, `CustomizeNotchLayout`).
  private var sampleCaption: some View {
    Text(verbatim: CustomizeNotchCopy.sample)
      .font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.faint)
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, WidgetLineLayout.rowEdge)
      .frame(height: CustomizeNotchLayout.sampleCaption, alignment: .top)
      .allowsHitTesting(false)
      .accessibilityLabel(CustomizeNotchCopy.sample)
  }

  /// WIDGET-R4: przycisk Glauki w punkcie z MOCore (`WidgetGlaukaButton.frame`), nad treścią; garb wystaje pod skorupę.
  private func glaukaButton(_ gb: WidgetGlaukaButtonState) -> some View {
    let f = WidgetGlaukaButton.frame(shellWidth: canvas.shellWidth, shellHeight: canvas.shellHeight, variant: gb.variant)
    return GlaukaButtonView(listening: gb.listening, bump: gb.variant == .bump, animate: animate, action: actions.glauka)
      .frame(width: f.width, height: f.height)
      .offset(x: canvas.shellX + f.minX, y: f.minY)
      // Zawsze nad skorupą: wstawiany z przejściem widok bez `zIndex` potrafił na chwilę trafić pod kształt skorupy
      // (zrzut 2a/2d: górna połowa garbu zakryta).
      .zIndex(10)
      .transition(.opacity)
  }

  /// Duch kropki pod kursorem w trakcie przeciągania (S1): punkt w układzie okna (y w dół), na wysokości pasa.
  private func ghostDot(_ g: WidgetGhost) -> some View {
    WidgetDotView(hue: g.hue)
      .shadow(color: g.hue.color.opacity(0.8), radius: 5)
      .position(x: g.x, y: canvas.bandHeight / 2)
      .allowsHitTesting(false)
  }

  private var leftX: CGFloat { canvas.leftWingX ?? canvas.shellX + canvas.bandPadding }
  private var rightX: CGFloat {
    canvas.rightWingX ?? canvas.shellX + canvas.shellWidth - canvas.bandPadding - canvas.rightWing
  }

  /// Etykieta pod pasem (D4): pod kropką grupy i pod stroną śledzonych — kto i co się dzieje
  /// („Following: Deck — working”). Środek nad elementem, ale nigdy poza oknem panelu (długi tekst przesuwa się do
  /// środka zamiast ucinać się na krawędzi okna).
  private func tabLabel(_ th: WidgetTabHover) -> some View {
    // FOLLOW §5.1: kropki mogą stać po lewej („Dots · Following”); nazwa liczy pozycję z ramki tej kropki.
    let left = th.side == .left
    let items = left ? state.left : state.right
    let zone = left ? CGRect(x: leftX + canvas.leftWing - WidgetBandLayout.width(items), y: 0,
                             width: WidgetBandLayout.width(items), height: canvas.bandHeight)
      : CGRect(x: rightX, y: 0, width: canvas.rightWing, height: canvas.bandHeight)
    let frames = WidgetBandLayout.frames(items, in: zone, leading: left)
    let cx = th.x ?? (th.index < frames.count ? frames[th.index].midX : zone.midX)
    let font = NSFont(name: "Inter Tight", size: 13) ?? .systemFont(ofSize: 13)
    let w = ceil((th.name as NSString).size(withAttributes: [.font: font]).width) + 16 + 2
    return GeometryReader { geo in
      Text(verbatim: th.name)
        .font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.tx2).lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: WidgetListLayout.tabLabel)
        .background(Capsule().fill(WidgetUI.shell))
        .overlay(Capsule().strokeBorder(WidgetUI.hairline, lineWidth: 1))
        .fixedSize()
        .position(x: min(max(cx, w / 2 + 4), max(w / 2 + 4, geo.size.width - w / 2 - 4)),
                  y: canvas.bandHeight + WidgetListLayout.tabLabelGap + WidgetListLayout.tabLabel / 2)
    }
    .allowsHitTesting(false)
    .transition(.opacity)
  }

  /// Rozwinięcie i zwinięcie skorupy (R3 S4): easeInOutCubic — wolny start, szybki środek, wolny koniec. TEMPO 16.11:
  /// 0,20 s (było 0,40 s), czas bierze się z `WidgetCurve.expand`.
  /// Wcześniej (R2, D1) ease-in-out sine 0,32 s: za mało różnicy prędkości, by oko ją zobaczyło (`WidgetCurve`).
  static let shellMotion = WidgetMotion.curve(.expand)
  /// Zmiana szerokości skrzydeł w spoczynku (ANIM: ok. 0,25 s), ta sama krzywa.
  static let wingMotion = WidgetMotion.sine(0.25)
  /// Sprężyny sprzed R2 (zrzuty, zgodność).
  static let spring = Animation.spring(response: 0.34, dampingFraction: 0.86)
  /// Czas, po którym panel może się zmniejszyć po zwinięciu (ruch skorupy już stoi): z krzywej, nie stała.
  static let settleMs = WidgetCurve.expand.settleMs
}

/// Dane żywego widoku (kontroler przestawia, SwiftUI odświeża).
final class WidgetStore: ObservableObject {
  @Published var state = WidgetViewState.empty
  @Published var canvas = WidgetCanvas(shellWidth: 276, shellHeight: 32, bandHeight: 32, radius: 14)
  /// Wiersz głosu nagrywa dla tego agenta; częściowa transkrypcja albo notka mikrofonu.
  @Published var voiceTarget: String?
  @Published var voiceLine: String?
  /// R3: duch przeciąganej kropki.
  @Published var ghost: WidgetGhost?
  /// Styl odsłaniania treści (ROZWIJANIE; kontroler czyta `widget.reveal.style` przy każdym rozwinięciu).
  @Published var reveal: WidgetRevealStyle = .curtain
  /// WIDGET-R4: przycisk Glauki (nil = brak).
  @Published var glauka: WidgetGlaukaButtonState?
  /// „+”: stan pola i karty nowego agenta (nil = zamknięte).
  @Published var plus: WidgetPlus?
  /// Rozmowa z osobą (nil = zamknięta) i jej wysokość.
  @Published var thread: PersonThread?
  @Published var threadHeight: CGFloat = 0
  /// Tryb dopasowania (nil = zwykłe wcięcie): znaczniki podświetleń; ustawia kontroler przy każdym przeliczeniu.
  @Published var customize: CustomizeMarkContext?
  /// Pełny widok otwarty.
  @Published var full = false
  @Published var fullNote: FullViewNote?
  /// Akcje wcięcia w trybie dopasowania (`CustomizeNotchActions`: kliknięcia w przykładowe wiersze nic nie robią).
  var customizeActions = WidgetActions()
}

/// Duch kropki taba w trakcie przeciągania (x w oknie panelu).
struct WidgetGhost: Equatable {
  var x: CGFloat
  var hue: WidgetHue
}

struct WidgetHostRoot: View {
  @ObservedObject var store: WidgetStore
  let actions: WidgetActions

  var body: some View {
    WidgetView(state: store.state, canvas: store.canvas, actions: Self.actions(actions, store: store), voiceTarget: store.voiceTarget,
               voiceLine: store.voiceLine,
               ghost: store.ghost, reveal: store.reveal, glauka: store.glauka, plus: store.plus, thread: store.thread, threadHeight: store.threadHeight,
               customize: store.customize, full: store.full, fullNote: store.fullNote)
  }

  /// Akcje, które dostaje widok: w trybie dopasowania bezczynne akcje sesji przykładowych, inaczej akcje kontrolera.
  static func actions(_ base: WidgetActions, store: WidgetStore) -> WidgetActions {
    store.customize != nil ? store.customizeActions : base
  }
}

/// Host SwiftUI w panelu: pierwszy klik działa bez aktywacji aplikacji (panel nieaktywujący, K0-76).
final class WidgetHostingView: NSHostingView<WidgetHostRoot> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
