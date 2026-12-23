// Ustawienia wcięcia z prototypu B (`NotchLayout`, `NotchLayoutStore`, WP-NOTCH-DOPASOWANIE §7): wartości domyślne,
// zły zapis = domyślne bez wyjątku, Project i Task nigdy oba wyłączone, zapis przeżywa nowy magazyn (izolowana domena
// ustawień), obserwator budzi się tylko przy zmianie, „Reset” nie rusza kluczy „Visible in the notch”.
import Foundation
import Testing
@testable import MOCore

/// Izolowany magazyn ustawień (osobna domena, sprzątana po teście).
private final class Defaults {
  let name = "test.notch.layout.\(UUID().uuidString)"
  let d: UserDefaults
  init() { d = UserDefaults(suiteName: name)! }
  deinit { d.removePersistentDomain(forName: name) }
}

@Suite("Wcięcie · ustawienia (NotchLayout)")
struct NotchLayoutTests {
  @Test func domyslneUstawienia() {
    let l = NotchLayout.default
    #expect(l.agents == .both && l.order == .newest && l.quiet == .fold && l.plus == .project && l.plusEngine == .claude)
    #expect(l.row == NotchLayout.Row(logo: true, project: true, task: true, status: false, age: true, question: true))
    let st = NotchLayoutStore(storage: Defaults().d)
    #expect(st.value == .default)
    // Brak klucza = domyślne; magazyn bez `UserDefaults` też.
    #expect(NotchLayoutStore(storage: nil).value == .default)
  }

  @Test func zlyJsonDajeDomyslne() {
    for bad in [nil, "", "{", "[]", "null", "42", "{\"agents\":7}", "{\"v\":1,\"order\":\"oldest\"}"] {
      #expect(NotchLayout.decode(bad) == .default, "\(bad ?? "nil")")
    }
    // Brakujące pola = domyślne, znane zostają.
    let part = NotchLayout.decode("{\"v\":1,\"agents\":\"codex\",\"row\":{\"status\":true}}")
    #expect(part.agents == .codex && part.order == .newest && part.row.status && part.row.logo && part.row.question)
    // Własny układ zachowuje swój wybór „+”; zapis bez tego pola bierze domyślny.
    for own in NotchLayout.Plus.allCases {
      #expect(NotchLayout.decode("{\"v\":1,\"plus\":\"\(own.rawValue)\"}").plus == own)
    }
    #expect(part.plus == .project)
    let fx = Defaults()
    fx.d.set("not json", forKey: NotchLayoutStore.layoutKey)
    #expect(NotchLayoutStore(storage: fx.d).value == .default)
  }

  /// „Quiet after” (K0-135): stary zapis bez pola i nieznana wartość = domyślna; zapis zostaje w wersji 1 z dawnymi
  /// polami, więc starsza aplikacja czyta resztę bez zmian.
  @Test func czasDoCiszyZgodnyWsteczIWPrzod() {
    let old = NotchLayout.decode("{\"v\":1,\"quiet\":\"hide\",\"order\":\"needs\"}")
    #expect(old.quietAfter == .standard && old.quiet == .hide && old.order == .needs)
    for bad in ["\"2d\"", "7", "null", "{}"] {
      let l = NotchLayout.decode("{\"v\":1,\"quiet\":\"keep\",\"quietAfter\":\(bad)}")
      #expect(l.quietAfter == .standard && l.quiet == .keep, "\(bad)")
    }
    for a in NotchLayout.QuietAfter.allCases {
      let l = NotchLayout(quiet: .hide, quietAfter: a)
      #expect(NotchLayout.decode(l.json) == l && l.json.contains("\"v\":1") && l.json.contains("\"quiet\":\"hide\""))
    }
    #expect(NotchLayout.QuietAfter.allCases.map(\.ms) == [3_600_000, 14_400_000, 43_200_000, nil])
    #expect(WidgetQuiet.after == NotchLayout.QuietAfter.standard.ms)
  }

  @Test func projektIZadanieNigdyObaWylaczone() {
    var r = NotchLayout.Row.default
    r = r.toggling(.project)
    #expect(!r.project && r.task)
    r = r.toggling(.task)
    #expect(r.project && !r.task, "wyłączenie ostatniego włącza drugi")
    r = r.toggling(.project)
    #expect(!r.project && r.task)
    // Zapis z obu wyłączonych (ręczna edycja) i set() normalizują.
    #expect(NotchLayout.decode("{\"row\":{\"project\":false,\"task\":false}}").row.project)
    let st = NotchLayoutStore(storage: nil)
    st.update { $0.row.project = false; $0.row.task = false }
    #expect(st.value.row.project || st.value.row.task)
  }

  @Test func zapisPrzetrwaNowyStore() {
    let fx = Defaults()
    let a = NotchLayoutStore(storage: fx.d)
    let want = NotchLayout(agents: .codex, order: .needs, quiet: .keep, plus: .project, plusEngine: .codex,
                           row: NotchLayout.Row(logo: false, project: true, task: false, status: true, age: false, question: false))
    a.set(want)
    let b = NotchLayoutStore(storage: fx.d)
    #expect(b.value == want)
    // JSON v1 z kluczem wersji.
    let raw = fx.d.string(forKey: NotchLayoutStore.layoutKey) ?? ""
    // Wybór równy dawnemu domyślnemu też jest zapisany, więc zmiana domyślnych go nie rusza.
    a.update { $0.plus = .superagent }
    #expect(NotchLayoutStore(storage: fx.d).value.plus == .superagent)
    #expect(raw.contains("\"v\":1") && raw.contains("\"agents\":\"codex\"") && raw.contains("\"plusEngine\":\"codex\""))
  }

  @Test func obserwatorTylkoPrzyZmianieIResetBezVisibleInTheNotch() {
    let fx = Defaults()
    fx.d.set(["peer_0000000000000011"], forKey: NotchVisibilityStore.macsKey)
    let st = NotchLayoutStore(storage: fx.d)
    var calls = 0
    let id = st.observe { calls += 1 }
    st.set(.default)
    #expect(calls == 0)
    st.update { $0.order = .needs }
    #expect(calls == 1 && st.value.order == .needs)
    st.reset()
    #expect(calls == 2 && st.value == .default)
    st.removeObserver(id)
    st.update { $0.quiet = .hide }
    #expect(calls == 2)
    // Klucze „Visible in the notch” nietknięte (ta sama domena, NotchVisibilityStore czyta je jak dotąd).
    let v = NotchVisibilityStore(storage: fx.d).value
    #expect(v.hiddenMacs == ["peer_0000000000000011"])
  }

  @Test func filtrSilnikaWUstawieniach() {
    var codex = WidgetAgent(id: "c:1", group: "working")
    codex.provider = "codex"
    var app = WidgetAgent(id: "c:2", group: "working")
    app.client = "codex-app"
    let claude = WidgetAgent(id: "p:1", group: "working")
    let only = NotchLayout(agents: .claude)
    #expect(only.shows(claude) && !only.shows(codex) && !only.shows(app) && only.shows(nil))
    #expect(NotchLayout(agents: .codex).shows(app) && !NotchLayout(agents: .codex).shows(claude))
    #expect(NotchLayout.default.shows(codex) && NotchLayout.default.shows(claude))
  }
}
