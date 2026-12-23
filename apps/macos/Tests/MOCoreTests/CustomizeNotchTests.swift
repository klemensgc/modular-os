// Tryb dopasowania „Customize your notch” (WP-NOTCH-DOPASOWANIE §8, §11 P3, §15, decyzja 6a): sześć pytań,
// teksty dosłownie z prototypu B, podpowiedzi zależne od wyboru, „Reset” bez ruszania „Visible
// in the notch”, powiązanie wcięcie ↔ pytanie (`hlOf`), podgląd na próbę tylko od strony pytań,
// sesje przykładowe w prawdziwym wcięciu (9 sesji → 6 wierszy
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
  @Test func szescPytanWPanelu() {
    #expect(CustomizeQuestion.allCases.map(\.title) == ["Which agents?", "What comes first?", "What about quiet sessions?",
                                                          "What should + do?", "What does a row show?",
                                                          "How are agents named?"])
    #expect(CustomizeQuestion.name.options.map(\.label) == ["Project · task", "Task only", "Project only"])
    #expect(CustomizeQuestion.agents.options.map(\.label) == ["Claude Code", "Codex", "Both"])
    #expect(CustomizeQuestion.order.options.map(\.label) == ["Newest", "Needs you"])
    #expect(CustomizeQuestion.quiet.options.map(\.label) == ["Fold into Others", "Keep in the list", "Hide"])
    #expect(CustomizeQuestion.plus.options.map(\.label) == ["Talk to Superagent", "New agent in a project", "Off"])
    // Project i Task ustawia pytanie 6 (jeden przełącznik jednej rzeczy).
    #expect(CustomizeNotch.parts.map(\.label) == ["Logo", "Status", "Age", "Question line"])
    // Domyślne: Both, Newest, Fold into Others, New agent in a project.
    let d = NotchLayout.default
    #expect([CustomizeQuestion.agents, .order, .quiet, .plus].map { $0.selected(d) } == ["both", "newest", "fold", "project"])
    #expect(CustomizeQuestion.agents.menuLabel == "Agents" && CustomizeQuestion.order.menuLabel == "First")
    #expect(CustomizeNotchCopy.title == "Customize your notch" && CustomizeNotchCopy.menuItem == "Customize notch…")
  }

  @Test func podpowiedziZaleznaOdWyboru() {
    var l = NotchLayout.default
    #expect(CustomizeNotch.hint(.agents, l) == "Both in one list. The small logo tells them apart.")
    #expect(CustomizeNotch.hint(.order, l) == "The session that moved last sits on top.")
    #expect(CustomizeNotch.hint(.order, l, trial: "needs") == "Sessions waiting for your answer go first, then newest.")
    #expect(CustomizeNotch.hint(.quiet, l) == "Finished over 4 hours ago: one line at the bottom.")
    #expect(CustomizeNotch.hint(.plus, l) == "Pick a project. A new Claude Code agent starts right away.")
    l.plus = .superagent
    #expect(CustomizeNotch.hint(.plus, l) == "What you write goes to your superagent.")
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
    // Opisy odpowiedzi (pytanie 4 bez nazwy silnika).
    #expect(CustomizeQuestion.plus.options.map(\.detail) == ["What you write goes to your superagent.",
                                                             "Pick a project. A new agent starts right away.",
                                                             "No + in the notch."])
  }

  @Test func resetNieRuszaVisibleInTheNotch() {
    let box = Suite()
    let store = NotchLayoutStore(storage: box.d)
    let vis = NotchVisibilityStore(storage: box.d)
    vis.setMac("peer_0000000000000011", hidden: true)
    store.set(CustomizeQuestion.order.choosing("needs", in: store.value))
    store.set(CustomizeQuestion.quiet.choosing("keep", in: store.value))
    store.set(CustomizeQuestion.agents.choosing("nonsense", in: store.value))
    #expect(store.value.order == .needs && store.value.quiet == .keep && store.value.agents == .both)
    #expect(NotchLayoutStore(storage: box.d).value == store.value, "zapis od razu")
    store.reset()
    #expect(store.value == .default)
    #expect(NotchVisibilityStore(storage: box.d).value == NotchVisibility(hiddenMacs: ["peer_0000000000000011"]))
  }

  @Test func silnikTylkoDlaNowegoAgenta() {
    var l = NotchLayout.default
    for plus in [NotchLayout.Plus.superagent, .off] {
      l.plus = plus
      #expect(CustomizeNotch.engine(l) == nil && CustomizeNotch.engineMenu(l, engines: [.claude, .codex]).isEmpty)
      #expect(CustomizeNotch.pickEngine(.codex, in: l) == l)
    }
    l.plus = .project
    #expect(CustomizeNotch.engineMenu(l, engines: [.claude]).map(\.engine) == [.claude])
    let picked = CustomizeNotch.pickEngine(.codex, in: l)
    #expect(picked.plusEngine == .codex && CustomizeNotch.engine(picked) == .codex)
    #expect(CustomizeNotch.engineMenu(picked, engines: [.claude, .codex]).map(\.on) == [false, true])
    // Jeden silnik na Macu: pigułka i zdanie mówią o nim, zapis zostaje.
    let onlyCodex = CustomizeNotch.onThisMac(l, engines: [.codex])
    #expect(l.plusEngine == .claude && CustomizeNotch.engine(onlyCodex) == .codex)
    #expect(CustomizeNotch.hint(.plus, onlyCodex) == "Pick a project. A new Codex agent starts right away.")
    #expect(CustomizeNotch.engine(CustomizeNotch.onThisMac(picked, engines: [.claude])) == .claude)
    #expect(CustomizeNotch.onThisMac(picked, engines: []) == picked && CustomizeNotch.onThisMac(picked, engines: [.claude, .codex]) == picked)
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
    var w = CustomizeState()
    let l = NotchLayout.default
    w.hover(CustomizeMark.dot.link)
    #expect(w.on(.order) && !w.on(.agents))
    #expect(w.lit(.order, part: "needs") && !w.lit(.order, part: "newest"))
    #expect(w.mark(l) == .dot)
    w.hover(CustomizeMark.age.link)
    #expect(w.lit(.order, part: "newest") && w.mark(l) == .age)
    w.hover(CustomizeMark.name.link)
    #expect(w.on(.name) && !w.on(.row) && w.mark(l) == .name)
    w.hover(CustomizeMark.logo.link)
    #expect(w.on(.agents) && w.mark(l) == .logo)
    w.hover(CustomizeMark.others.link)
    #expect(w.on(.quiet))
    w.hover(CustomizeMark.plus.link)
    #expect(w.on(.plus))
    // Zejście z elementu, na który wszedł już inny, niczego nie zdejmuje; wyjście z panelu i wcięcia zdejmuje wszystko.
    w.leave(CustomizeMark.dot.link)
    #expect(w.on(.plus))
    w.leave(CustomizeMark.plus.link)
    #expect(w.link == nil && w.mark(l) == nil)
    w.hover(CustomizeLink(.order, part: "needs"))
    w.leave(CustomizeLink(.order, part: "needs"), parent: CustomizeLink(.order))
    #expect(w.link == CustomizeLink(.order))
    w.leaveAll()
    #expect(w.link == nil)
  }

  @Test func podgladNaProbeTylkoOdStronyPytan() {
    var w = CustomizeState()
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
    var w = CustomizeState()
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
    #expect(["g", "h", "i"].allSatisfy { CustomizeNotchDemo.quiet($0) } && !CustomizeNotchDemo.quiet("d"))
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

  /// „Quiet after” (K0-135): lista, podświetlenie cichych i zdanie pod pytaniem idą za wyborem.
  @Test func czasDoCiszy() {
    let q = CustomizeQuestion.quiet
    #expect(CustomizeNotch.quietAfter.map(\.label) == ["1 hour", "4 hours", "12 hours", "Never"])
    #expect(CustomizeNotch.quietAfter.map(\.after) == NotchLayout.QuietAfter.allCases)
    let quiet: [NotchLayout.QuietAfter: [String]] = [.hour1: ["f", "g", "h", "i"], .hours4: ["g", "h", "i"], .hours12: ["h", "i"], .never: []]
    for (after, ids) in quiet {
      let b = CustomizeNotchDemo.body(NotchLayout(quietAfter: after), drawerOpen: true)
      #expect(b.drawer.map(\.id) == ids, "\(after)")
      #expect(CustomizeNotchDemo.quietIds(b, after: after) == Set(ids), "\(after)")
    }
    func hint(_ a: NotchLayout.QuietAfter, _ v: NotchLayout.Quiet = .fold) -> String {
      CustomizeNotch.hint(q, NotchLayout(quiet: v, quietAfter: a))
    }
    #expect(hint(.hour1) == "Finished over an hour ago: one line at the bottom.")
    #expect(hint(.hours4) == "Finished over 4 hours ago: one line at the bottom.")
    #expect(hint(.hours12) == "Finished over 12 hours ago: one line at the bottom.")
    for v in NotchLayout.Quiet.allCases { #expect(hint(.never, v) == CustomizeNotch.neverQuiet) }
    #expect(hint(.hours4, .hide) == "Quiet sessions leave the notch. Nothing gets closed.")
    // Zdania odpowiedzi nie mówią o czasie na sztywno.
    #expect(q.options.allSatisfy { !$0.detail.contains("hour") })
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
    let size = C.panelSize(visible: 0, waiting: false)
    #expect(size == CGSize(width: 420, height: 30 + C.questions))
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
    // Sekcja „Visible in the notch” i linia czekających dokładają wysokość.
    #expect(C.panelSize(visible: C.visibleSection(note: false), waiting: true).height
              == 30 + C.questions + C.visibleSection(note: false) + C.waitingLine)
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
