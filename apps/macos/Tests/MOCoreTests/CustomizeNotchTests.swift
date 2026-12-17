// Tryb dopasowania „Customize your notch” (WP-NOTCH-DOPASOWANIE §8, §11 P3, §15, decyzja 6a): sześć pytań w trybie z menu
// i cztery w onboardingu, teksty dosłownie z prototypu B, podpowiedzi zależne od wyboru, „Reset” bez ruszania „Visible
// in the notch”, powiązanie wcięcie ↔ pytanie (`hlOf`), podgląd na próbę tylko od strony pytań, onboarding czterema
// kliknięciami ze znacznikiem `notch.customize.onboarded`, sesje przykładowe w prawdziwym wcięciu (9 sesji → 6 wierszy
// i „Others · 3”) bez usługi, panel obok wcięcia (prawa strona, góra skorupy, lewa przy braku miejsca, `visibleFrame`)
// i linia „N need you”. Izolowane `UserDefaults(suiteName:)`; nic nie otwiera okna.
import Foundation
import Testing
@testable import MOCore

private final class Suite {
  let name = "customize-notch-tests-\(UUID().uuidString)"
  lazy var d = UserDefaults(suiteName: name)!
  deinit { UserDefaults().removePersistentDomain(forName: name) }
}

private func agentIds(_ b: WidgetLinesBody) -> [String] { b.lines.filter { $0.kind == .agent }.map(\.id) }

@Suite("Customize your notch")
struct CustomizeNotchTests {
  @Test func szescPytanWOknieCzteryWOnboardingu() {
    #expect(CustomizeMode.full.questions.map(\.title) == ["Which agents?", "What comes first?", "What about quiet sessions?",
                                                          "What should + do?", "What does a row show?",
                                                          "How are agents named?"])
    #expect(CustomizeMode.onboarding.questions == [.agents, .order, .quiet, .plus])
    #expect(CustomizeMode.full.bodyHeight == 594 && CustomizeMode.onboarding.bodyHeight == 408)
    #expect(CustomizeQuestion.name.options.map(\.label) == ["Project · task", "Task only", "Project only"])
    #expect(CustomizeQuestion.agents.options.map(\.label) == ["Claude Code", "Codex", "Both"])
    #expect(CustomizeQuestion.order.options.map(\.label) == ["Newest", "Needs you"])
    #expect(CustomizeQuestion.quiet.options.map(\.label) == ["Fold into Others", "Keep in the list", "Hide"])
    #expect(CustomizeQuestion.plus.options.map(\.label) == ["Talk to Superagent", "New agent in a project", "Off"])
    // Project i Task ustawia pytanie 6 (jeden przełącznik jednej rzeczy).
    #expect(CustomizeNotch.parts.map(\.label) == ["Logo", "Status", "Age", "Question line"])
    // Domyślne: Both, Newest, Fold into Others, Talk to Superagent.
    let d = NotchLayout.default
    #expect(CustomizeMode.onboarding.questions.map { $0.answer(d) } == ["Both", "Newest", "Fold into Others", "Talk to Superagent"])
    #expect(CustomizeQuestion.agents.menuLabel == "Agents" && CustomizeQuestion.order.menuLabel == "First")
    #expect(CustomizeNotchCopy.title == "Customize your notch" && CustomizeNotchCopy.menuItem == "Customize notch…")
    #expect(CustomizeNotchCopy.step(1, of: 4) == "Step 2 of 4")
  }

  @Test func podpowiedziZaleznaOdWyboru() {
    var l = NotchLayout.default
    #expect(CustomizeNotch.hint(.agents, l) == "Both in one list. The small logo tells them apart.")
    #expect(CustomizeNotch.hint(.order, l) == "The session that moved last sits on top.")
    #expect(CustomizeNotch.hint(.order, l, trial: "needs") == "Sessions waiting for your answer go first, then newest.")
    #expect(CustomizeNotch.hint(.quiet, l) == "Finished over an hour ago: one line at the bottom.")
    #expect(CustomizeNotch.hint(.plus, l) == "Your Superagent runs on Claude Code and knows your sessions.")
    #expect(CustomizeNotch.hint(.row, l) == "Status is off: the dot already says it, so nothing gets cut.")
    #expect(CustomizeNotch.hint(.row, l, trial: "status") == "With status on, long rows get cut at the end.")
    l.agents = .codex
    l.quiet = .hide
    l.plus = .project
    l.plusEngine = .codex
    #expect(CustomizeNotch.hint(.agents, l) == "Only Codex sessions. Claude Code keeps working, unseen.")
    #expect(CustomizeNotch.hint(.quiet, l) == "Quiet sessions leave the notch. Nothing gets closed.")
    #expect(CustomizeNotch.hint(.plus, l) == "Pick a project. A new Codex agent starts right away.")
    l.plus = .off
    #expect(CustomizeNotch.hint(.plus, l) == "No + in the notch.")
    l.row = l.row.toggling(.age)
    #expect(CustomizeNotch.hint(.row, l) == "Click a part to show or hide it.")
    l.row.status = true
    #expect(CustomizeNotch.hint(.row, l) == "With status on, long rows get cut at the end.")
    // Opisy w onboardingu (pytanie 4 bez nazwy silnika).
    #expect(CustomizeQuestion.plus.options.map(\.detail) == ["Your Superagent knows your sessions and takes over.",
                                                             "Pick a project. A new agent starts right away.",
                                                             "No + in the notch."])
  }

  @Test func resetNieRuszaVisibleInTheNotch() {
    let box = Suite()
    let store = NotchLayoutStore(storage: box.d)
    let vis = NotchVisibilityStore(storage: box.d)
    vis.setPeople(hidden: true)
    vis.setMac("peer_0000000000000011", hidden: true)
    store.set(CustomizeQuestion.order.choosing("needs", in: store.value))
    store.set(CustomizeQuestion.quiet.choosing("keep", in: store.value))
    store.set(CustomizeQuestion.agents.choosing("nonsense", in: store.value))
    #expect(store.value.order == .needs && store.value.quiet == .keep && store.value.agents == .both)
    #expect(NotchLayoutStore(storage: box.d).value == store.value, "zapis od razu")
    store.reset()
    #expect(store.value == .default)
    #expect(NotchVisibilityStore(storage: box.d).value == NotchVisibility(hiddenMacs: ["peer_0000000000000011"], peopleHidden: true))
  }

  @Test func silnikPigulkiISoon() {
    var l = NotchLayout.default
    let sa = CustomizeNotch.engineMenu(l, codex: true)
    #expect(sa.map(\.engine) == [.claude, .codex] && sa.map(\.enabled) == [true, false] && sa.map(\.on) == [true, false])
    #expect(CustomizeNotch.pickEngine(.codex, in: l) == l, "Superagent zawsze na Claude Code")
    #expect(CustomizeNotch.engine(l) == .claude)
    l.plus = .project
    #expect(CustomizeNotch.engineMenu(l, codex: false).map(\.engine) == [.claude])
    let picked = CustomizeNotch.pickEngine(.codex, in: l)
    #expect(picked.plusEngine == .codex && CustomizeNotch.engine(picked) == .codex)
    #expect(CustomizeNotch.engineMenu(picked, codex: true).map(\.on) == [false, true])
    l.plus = .off
    #expect(CustomizeNotch.engine(l) == nil && CustomizeNotch.engineMenu(l, codex: true).isEmpty)
    #expect(CustomizeNotchCopy.soon == "Soon")
  }

  @Test func linkPytanieDoWciecia() {
    let o = NotchLayout.Order.newest
    #expect(CustomizeLink(.agents).mark(order: o) == .logo)
    #expect(CustomizeLink(.order, part: "needs").mark(order: o) == .dot)
    #expect(CustomizeLink(.order, part: "newest").mark(order: o) == .age)
    #expect(CustomizeLink(.order).mark(order: o) == .age && CustomizeLink(.order).mark(order: .needs) == .dot)
    #expect(CustomizeLink(.quiet).mark(order: o) == .others)
    #expect(CustomizeLink(.plus).mark(order: o) == .plus)
    #expect(CustomizeLink(.row).mark(order: o) == .row)
    let parts: [(String, CustomizeMark)] = [("logo", .logo), ("status", .status), ("age", .age), ("question", .ask)]
    for (p, m) in parts { #expect(CustomizeLink(.row, part: p).mark(order: o) == m, "\(p)") }
    // Pytanie 6 i jego odpowiedzi: nazwa wiersza.
    #expect(CustomizeLink(.name).mark(order: o) == .name)
    for n in NotchLayout.Naming.allCases { #expect(CustomizeLink(.name, part: n.rawValue).mark(order: o) == .name) }
    // Odstępy pierścienia z prototypu.
    #expect(CustomizeMark.dot.ringInset == (4, 11) && CustomizeMark.others.ringInset == (-7, -1))
    #expect(CustomizeMark.name.ringEach && !CustomizeMark.dot.ringEach)
  }

  @Test func linkWciecieDoPytania() {
    var w = CustomizeState(mode: .full)
    let l = NotchLayout.default
    w.hover(CustomizeMark.dot.link)
    #expect(w.on(.order, l) && !w.on(.agents, l))
    #expect(w.lit(.order, part: "needs", l) && !w.lit(.order, part: "newest", l))
    #expect(w.mark(l) == .dot)
    w.hover(CustomizeMark.age.link)
    #expect(w.lit(.order, part: "newest", l) && w.mark(l) == .age)
    w.hover(CustomizeMark.name.link)
    #expect(w.on(.name, l) && !w.on(.row, l) && w.mark(l) == .name)
    w.hover(CustomizeMark.logo.link)
    #expect(w.on(.agents, l) && w.mark(l) == .logo)
    w.hover(CustomizeMark.others.link)
    #expect(w.on(.quiet, l))
    w.hover(CustomizeMark.plus.link)
    #expect(w.on(.plus, l))
    // Zejście z elementu, na który wszedł już inny, niczego nie zdejmuje; wyjście z panelu i wcięcia zdejmuje wszystko.
    w.leave(CustomizeMark.dot.link)
    #expect(w.on(.plus, l))
    w.leave(CustomizeMark.plus.link)
    #expect(w.link == nil && w.mark(l) == nil)
    w.hover(CustomizeLink(.order, part: "needs"))
    w.leave(CustomizeLink(.order, part: "needs"), parent: CustomizeLink(.order))
    #expect(w.link == CustomizeLink(.order))
    w.leaveAll()
    #expect(w.link == nil)
  }

  @Test func podgladNaProbeTylkoOdStronyPytan() {
    var w = CustomizeState(mode: .full)
    let l = NotchLayout.default
    // Od strony pytań: „Needs you” pokazuje nową kolejność na próbę i podpowiedź za nią.
    w.hover(CustomizeLink(.order, part: "needs"))
    #expect(w.preview(l).order == .needs && w.previewing)
    #expect(w.hint(.order, l) == "Sessions waiting for your answer go first, then newest.")
    #expect(w.mark(l) == .dot, "pierścień na kolumnie kropek stanu")
    // Od strony wcięcia: kropka stanu wskazuje pytanie 2 i „Needs you”, ale wiersze nie skaczą pod kursorem.
    w.hover(CustomizeMark.dot.link)
    #expect(w.preview(l) == l && !w.previewing)
    #expect(w.hint(.order, l) == "The session that moved last sits on top.")
    // Pytanie 5: wyłączona część pokazuje się na próbę (tylko od strony pytań).
    w.hover(CustomizeLink(.row, part: "status"))
    #expect(w.preview(l).row.status && !l.row.status)
    #expect(w.hint(.row, l) == "With status on, long rows get cut at the end.")
    w.hover(CustomizeMark.status.link)
    #expect(!w.preview(l).row.status)
    // Bez części nic na próbę.
    w.hover(CustomizeLink(.quiet))
    #expect(w.preview(l) == l)
  }

  @Test func klikPrzelacznikaWylaczaPodglad() {
    var w = CustomizeState(mode: .full)
    var l = NotchLayout.default
    w.hover(CustomizeLink(.row, part: "age"))
    l.row = l.row.toggling(.age)
    w.toggled()
    #expect(!w.preview(l).row.age, "po kliku wyłączona część nie wraca na próbę pod kursorem")
    // Ruch kursora (inne wskazanie) przywraca podgląd.
    w.hover(CustomizeLink(.row, part: "status"))
    w.hover(CustomizeLink(.row, part: "age"))
    #expect(w.preview(l).row.age)
    // Project i Task nigdy oba wyłączone (zapis sprzed 2.14.1 mógł je mieć jako przełączniki).
    var r = NotchLayout.Row.default.toggling(.project)
    r = r.toggling(.task)
    #expect(r.project || r.task)
  }

  @Test func onboardingCzteryKlikniecia() {
    var w = CustomizeState(mode: .onboarding)
    let l = NotchLayout.default
    #expect(w.primary == "Next" && !w.showsBack)
    #expect(w.base(l) == CustomizeLink(.agents) && w.mark(l) == .logo, "stałe podświetlenie bieżącego kroku")
    #expect(w.next().isEmpty && w.step == 1)
    #expect(w.base(l) == CustomizeLink(.order, part: "newest") && w.mark(l) == .age && w.showsBack)
    #expect(w.preview(l) == l)
    #expect(w.next().isEmpty && w.next().isEmpty && w.step == 3 && w.primary == "Done")
    #expect(w.next() == [.markOnboarded] && w.finished)
    #expect(w.base(l) == nil && w.mark(l) == nil && w.primary == "Done" && !w.showsBack)
    #expect(w.primaryTap() == [.close])
    // Ekran końcowy: cztery pytania z odpowiedziami, przy „+” z silnikiem.
    #expect(CustomizeMode.onboarding.questions.map { CustomizeNotch.finishAnswer($0, l) }
              == ["Both", "Newest", "Fold into Others", "Talk to Superagent · Claude Code"])
    var off = l
    off.plus = .off
    #expect(CustomizeNotch.finishAnswer(.plus, off) == "Off")
    // „Back” i klik w zwinięte pytanie.
    var b = CustomizeState(mode: .onboarding)
    _ = b.next()
    _ = b.next()
    b.back()
    #expect(b.step == 1)
    b.go(to: 3)
    #expect(b.step == 3 && b.primary == "Done")
    b.go(to: 9)
    #expect(b.step == 3)
    // Tryb z menu: „Done” kończy tryb, bez kroków.
    var f = CustomizeState(mode: .full)
    #expect(f.primary == "Done" && f.primaryTap() == [.close] && f.next().isEmpty && f.base(l) == nil)
  }

  @Test func doneZapisujeOnboarded() {
    let box = Suite()
    let store = NotchLayoutStore(storage: box.d)
    var w = CustomizeState(mode: .onboarding)
    var calls = 0
    store.observe { calls += 1 }
    for _ in 0..<4 {
      for e in w.primaryTap() where e == .markOnboarded { store.setOnboarded() }
    }
    #expect(store.onboarded && NotchLayoutStore(storage: box.d).onboarded && calls == 1)
    #expect(store.value == .default, "domyślne odpowiedzi: nic nie zmienione")
    // Ponowne wejście w innym trybie zaczyna od początku; ten sam tryb zostaje.
    w.open(.full)
    #expect(w.mode == .full && !w.finished)
    w.hover(CustomizeLink(.agents))
    w.open(.full)
    #expect(w.link == CustomizeLink(.agents))
  }

  /// Krok „Customize your notch” listy „Get started” zaraz po Connect: tytuł i jeden przycisk „Customize” (bez zdania),
  /// zrobiony dopiero po „Done” w kroku 4 (`notch.customize.onboarded`); „What's new” poziom 7 z tym samym przyciskiem.
  @Test func krokGetStartedZrobionyPoOnboardingu() {
    #expect(HubStepID.core.prefix(2) == [.connect, .notch] && HubStepID.notch.title == "Customize your notch")
    #expect(HubStepID.notch.group == .start && !HubStepID.hidden.contains(.notch))
    var f = HubFacts(hooks: .current)
    let row = HubChecklist.make(f).rows.first { $0.id == .notch }
    #expect(row?.mark == .todo && row?.text == "" && row?.button == HubButton("Customize", .customizeNotch, role: .primary))
    #expect(HubSteps.nextUp(f) == .notch, "następna pozycja po Connect; nic nie otwiera się samo")
    f.notchOnboarded = true
    let done = HubChecklist.make(f).rows.first { $0.id == .notch }
    #expect(done?.mark == .done && done?.button?.action == .customizeNotch)
    #expect(HubChecklist.make(f).sub == "2 of \(HubStepID.core.count) done. Take them in any order.")
    // „What's new”.
    #expect(WhatsNew.currentLevel == 7)
    let seven = WhatsNew.pending(seenLevel: 6)
    #expect(seven.map(\.title) == ["Customize your notch"])
    #expect(seven.first?.text == "Pick which agents show, what comes first and what + does. Newest sessions now sit on top.")
    #expect(seven.first?.action == HubButton("Customize", .customizeNotch))
    // Liczba pozycji listy w tekście liczona.
    #expect(WhatsNew.all.first { $0.title == "Get started" }?.text.hasPrefix("One list of six things to set up") == true)
    #expect(HubCopy.number(6) == "six" && HubCopy.number(13) == "13")
    #expect(GetStartedKeys.takesKeyboardFocus(.hub(.customizeNotch)))
  }

  @Test func sesjePrzykladoweTaSamaLogika() {
    #expect(CustomizeNotchDemo.sessions.count == 9)
    let b = CustomizeNotchDemo.body(.default)
    #expect(agentIds(b) == ["a", "b", "c", "d", "e", "f"])
    #expect(b.more?.count == 3 && b.more?.others == "Others · 3")
    #expect(b.lines.allSatisfy { $0.face != nil })
    #expect(b.lines.compactMap(\.face).map(\.engine) == [.codex, .claude, .codex, .claude, .claude, .codex])
    #expect(b.lines.first { $0.id == "c" }?.face?.ask == "SQLite or plain files for the local cache?")
    #expect(b.lines.first { $0.id == "a" }?.face?.age == "1m")
    // Każda odpowiedź zmienia sesje przykładowe tą samą logiką co sesje usługi.
    #expect(agentIds(CustomizeNotchDemo.body(NotchLayout(order: .needs))) == ["c", "e", "a", "b", "d", "f"])
    #expect(agentIds(CustomizeNotchDemo.body(NotchLayout(agents: .codex))) == ["a", "c", "f"])
    let keep = CustomizeNotchDemo.body(NotchLayout(quiet: .keep))
    #expect(agentIds(keep) == ["a", "b", "c", "d", "e", "f", "g", "h", "i"] && keep.more == nil)
    #expect(["g", "h", "i"].allSatisfy(CustomizeNotchDemo.quiet) && !CustomizeNotchDemo.quiet("d"))
    let hide = CustomizeNotchDemo.body(NotchLayout(quiet: .hide))
    #expect(agentIds(hide).count == 6 && hide.more == nil)
    let open = CustomizeNotchDemo.body(.default, drawerOpen: true)
    #expect(open.drawer.map(\.id) == ["g", "h", "i"])
    #expect(CustomizeNotchDemo.quietIds(open) == ["g", "h", "i"] && CustomizeNotchDemo.quietIds(b).isEmpty)
    // Części wiersza: status włączony, bez logo.
    var r = NotchLayout.Row.default
    r.status = true
    r.logo = false
    let parts = CustomizeNotchDemo.body(NotchLayout(row: r))
    #expect(parts.lines.first { $0.id == "a" }?.face?.status != nil && parts.lines.allSatisfy { $0.face?.logo == false })
  }

  @Test func sesjePrzykladoweBezUslugi() {
    let s = CustomizeNotchDemo.snapshot()
    #expect(s.spawnAvailable == false && s.glauka == false)
    // Te same nazwy co prototyp B; nic z tego Maca.
    #expect(Set(CustomizeNotchDemo.sessions.map(\.project)) == ["landing", "billing-api", "research", "mobile-app"])
    // Sesje przykładowe liczą się zawsze tak samo (stały zegar).
    #expect(CustomizeNotchDemo.body(.default) == CustomizeNotchDemo.body(.default))
  }

  /// Prawdziwe wcięcie w trybie dopasowania: stan widoku rozwinięty, lista = te same wiersze co `body`, „+” w pasie
  /// tylko przy „+” włączonym, miary ekranu z kontekstu wcięcia, nic z prawdziwych sesji (notka). Duże wartości stanu
  /// widoku liczą się w osobnych funkcjach (stos wątku testu jest mały).
  @Test func wciecieNaSesjachPrzykladowych() {
    #expect(demoExpanded(.default))
    #expect(demoPlus(.default) == (true, true))
    #expect(demoPlus(NotchLayout(plus: .off)) == (false, false))
    // Strony pasa z ustawień tego Maca („Following · Dots”): „+” po stronie kropek, tu po prawej; notka prawdziwego
    // wcięcia nie przechodzi do sesji przykładowych.
    #expect(demoFollowingDots() == (true, true, true))
    #expect(demoDrawer() == ["g", "h", "i"])
  }
  /// Panel obok wcięcia: domyślnie po prawej skorupy z odstępem, góra na górze skorupy (pod paskiem menu: w
  /// `visibleFrame`); przy braku miejsca po prawej — po lewej; przy braku miejsca nigdzie — po stronie z większym
  /// miejscem, wciśnięty w `visibleFrame`; za wysoki — przycięty do jego wysokości.
  @Test func panelObokWciecia() {
    typealias C = CustomizeNotchLayout
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 945)          // pasek menu 37 pt
    let shell = CGRect(x: 576, y: 982 - 330, width: 360, height: 330)   // rozwinięte wcięcie od góry ekranu
    let size = C.panelSize(mode: .full, visible: 0, waiting: false)
    #expect(size == CGSize(width: 420, height: 30 + 594))
    let r = C.place(size: size, shell: shell, visible: visible)
    #expect(r.side == .right && r.frame.minX == shell.maxX + C.gap && r.frame.maxY == visible.maxY)
    #expect(r.frame.size == size && visible.contains(r.frame))
    // Bez paska menu (ukrywany): góra panelu = góra skorupy.
    let full = C.place(size: size, shell: shell, visible: screen)
    #expect(full.frame.maxY == shell.maxY)
    // Wcięcie przy prawej krawędzi (ekran zewnętrzny z pasem zastępczym): po lewej.
    let right = CGRect(x: 1100, y: 982 - 330, width: 360, height: 330)
    let l = C.place(size: size, shell: right, visible: visible)
    #expect(l.side == .left && l.frame.maxX == right.minX - C.gap && visible.contains(l.frame))
    // Wąski ekran: nigdzie się nie mieści — strona z większym miejscem, w `visibleFrame`.
    let narrow = CGRect(x: 0, y: 0, width: 900, height: 700)
    let mid = CGRect(x: 250, y: 700 - 300, width: 360, height: 300)
    let n = C.place(size: size, shell: mid, visible: narrow)
    #expect(n.side == .right && n.frame.maxX == narrow.maxX && narrow.contains(n.frame))
    // Wąski, ale wysoki ekran: pod skorupą, cały panel, bez nachodzenia na wiersze przykładowe.
    let tallNarrow = CGRect(x: 0, y: 0, width: 900, height: 1200)
    let midTall = CGRect(x: 270, y: 1200 - 300, width: 360, height: 300)
    let b = C.place(size: size, shell: midTall, visible: tallNarrow)
    #expect(b.side == .below && b.frame.size == size && tallNarrow.contains(b.frame))
    #expect(!b.frame.intersects(midTall) && b.frame.maxY == midTall.minY - C.gap)
    // Za wysoki: przycięty, dół na dole widocznego obszaru.
    let tall = C.place(size: CGSize(width: 420, height: 2000), shell: shell, visible: visible)
    #expect(tall.frame.height == visible.height && tall.frame.minY == visible.minY)
    // Onboarding niższy; sekcja „Visible in the notch” i linia czekających dokładają wysokość.
    #expect(C.panelSize(mode: .onboarding, visible: 0, waiting: false).height == C.header + 408)
    #expect(C.panelSize(mode: .full, visible: C.visibleSection(note: false), waiting: true).height
              == 30 + 594 + C.visibleSection(note: false) + C.waitingLine)
  }

  @Test func liniaCzekajacychWPanelu() {
    #expect(CustomizeNotchCopy.waiting(0) == nil)
    #expect(CustomizeNotchCopy.waiting(1) == "1 needs you — Done to see them")
    #expect(CustomizeNotchCopy.waiting(3) == "3 need you — Done to see them")
    #expect(CustomizeNotchCopy.sample == "Sample sessions")
  }
}

// MARK: - pomocnicze (stan widoku wcięcia liczony poza ramką testu)

private func demoExpanded(_ l: NotchLayout) -> Bool {
  let v = CustomizeNotchDemo.viewState(l)
  guard v.presentation == .expanded, v.mine, v.body?.kind == .lines, let lines = v.body?.lines else { return false }
  // Same wiersze (jak w prototypie): bez karty pytania w liście i bez lease widza.
  guard lines.open == nil, lines.inlineCardId == nil, !WidgetLease.wants(v) else { return false }
  return lines == CustomizeNotchDemo.body(l)
}

private func demoPlus(_ l: NotchLayout) -> (inBand: Bool, visible: Bool) {
  let v = CustomizeNotchDemo.viewState(l)
  return ((v.left + v.right).contains(.plus), v.plusVisible)
}

private func demoFollowingDots() -> (sides: Bool, plusRight: Bool, noNote: Bool) {
  var fit = WidgetR3Context()
  fit.sides = .followingDots
  fit.note = WidgetNote(text: "Real note")
  let v = CustomizeNotchDemo.viewState(.default, fit: fit)
  return (v.sides == .followingDots, v.right.contains(.plus), v.body?.lines?.looseNote == nil)
}

private func demoDrawer() -> [String] {
  CustomizeNotchDemo.viewState(.default, drawerOpen: true).body?.lines?.drawer.map(\.id) ?? []
}
