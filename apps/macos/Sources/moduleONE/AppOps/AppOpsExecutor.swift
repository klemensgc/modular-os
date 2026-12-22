// Aplikacja jako jedyny wykonawca polecenia `modularos` (kontrakt N17 §1, §7): ramki `app.read`, `app.do`, `app.show`
// i `app.log` z host.sock. Usługa niczego nie zmienia sama i jej odpowiedź nie jest dowodem bezpieczeństwa, więc
// aplikacja liczy wszystko drugi raz u siebie. Kolejność `app.do`:
//   (a) `origin` inne niż `local` → `failed` z powodem `not-local`, bez czytania reszty ramki;
//   (b) `AgentSwitch.enabled` fałszywe → `failed` z powodem `switch-off`, niezależnie od tego, co twierdzi usługa;
//   (c) klasa każdej pozycji z `AgentOperations.spec` (pole `ask` może ją tylko podnieść); klucz spoza słownika,
//       `secret`, `person-only` i `status` → odmowa; wartość spoza `values` / `min`…`max` / `pattern` → odmowa;
//       `agentValues` wiąże każdego wołającego poza `terminal`;
//   (d) pozycja wymagająca pytania jest jedyna w paczce i idzie przez `AppAskPresenting`; wykonanie następuje tylko
//       po kliknięciu przycisku karty (i przy wciąż włączonym przełączniku); `declined`, `timeout`, `busy`,
//       `no-notch` niczego nie zmieniają;
//   (e) wykonanie wyczerpującym `switch` po `AgentOpKey` (bez `default`) przez `SettingsApply` i wiązania aplikacji;
//       paczka w całości albo wcale: po błędzie w środku już zastosowane pozycje wracają do wartości sprzed wywołania;
//   (f) `applied` dopiero po odczycie stanu po zmianie (odczyt różny od żądanej wartości = cofnięcie i `failed`);
//       zmiana ze skutkiem asynchronicznym (Other Macs, wejście z Tailscale) czeka na niego w `apply`,
//       zanim padnie ten odczyt; każde `failed` niesie przyczynę z zamkniętej listy `AppOpsCause` (ramka i dziennik);
//   (g) po `applied` szara linia przy wcięciu (`AgentCopy.trail`, bez wartości `personal`, `secret` i tekstu) i wpis
//       w dzienniku aplikacji (`AgentChangeStore`), do którego trafiają też `declined` i `timeout`.
// `app.show` niczego nie zmienia i przy wyłączonym przełączniku też jest odrzucane (`AppShow`). `app.read` oddaje
// wartości z magazynów aplikacji i usługi; `secret` wychodzi wyłącznie jako `set` / `not set`. Hasła
// i klucze nie trafiają do wyniku, dziennika ani schowka. Logika na wątku głównym; log tylko klasami.
// Klucze `session.*` działają wyłącznie na sesji wołającego: cel to `from.sid` z ramki (sesja z werdyktu usługi),
// nigdy wartość pary; ramka bez sesji albo od człowieka w Terminalu → `failed` z powodem `no-session`. Wykonuje je
// lista przy wcięciu (`AppOpsListState`: przypięcie = Follow `agent:<sesja>`, „Show” ukrytej sesji, „clear finished”,
// „Show” wszystkich ukrytych), a `session.place` liczy `WidgetSessionPlaces` z modelu, który rysuje listę.
// Środowisko pracy (`mac.*`) to wyłącznie fakty z zamkniętej listy (`AgentWorkplace`: program jest albo go nie ma,
// liczby sesji według klienta) i stany zgód; żadnych ścieżek, wersji, nazw projektów ani tytułów sesji. Stan Tailscale
// pochodzi z pamięci ostatniego sprawdzenia (`TailscaleStatusCache`), więc odczyt nie czeka na `tailscale` dłużej niż
// `tailscaleWaitMs`.
import AppKit
import MOCore

// MARK: - zależności wykonawcy

/// Odczyt i zmiana ustawień w imieniu polecenia (w aplikacji `AppOpsSettingsBackend`, w testach atrapa).
protocol AppOpsBackend: AnyObject {
  /// Bieżące wartości kluczy w postaci z listy operacji; klucz bez odczytu = brak w słowniku. `done` na wątku głównym.
  func read(_ keys: [AgentOpKey], done: @escaping ([AgentOpKey: String]) -> Void)
  /// Odczyt z sesją wołającego dla kluczy `session.*` (nil = bez sesji: takie klucze bez wartości).
  func read(_ keys: [AgentOpKey], session: String?, done: @escaping ([AgentOpKey: String]) -> Void)
  /// Odmowa pozycji przed wykonaniem (np. pełny limit przypięć); nil = można wykonać.
  func refusal(_ change: AppOpsChange) -> AppOpsReason?
  /// Jedna zmiana (`value` już sprawdzone z listą; dla akcji pusta). `done(true)` = warstwa pod spodem przyjęła.
  func apply(_ change: AppOpsChange, done: @escaping (Bool) -> Void)
  /// Warunek wstępny pozycji z pytaniem, sprawdzany przed kartą (false = i tak by się nie udało, karta nie staje).
  func ready(_ change: AppOpsChange) -> Bool
  /// Jedna zmiana z przyczyną porażki: `done(nil)` = warstwa pod spodem przyjęła, inaczej przyczyna z listy.
  func change(_ change: AppOpsChange, done: @escaping (AppOpsCause?) -> Void)
  /// Przyczyna niespełnionego warunku wstępnego (`ready` = false).
  func notReadyCause(_ change: AppOpsChange) -> AppOpsCause
}

extension AppOpsBackend {
  func ready(_ change: AppOpsChange) -> Bool { true }
  func change(_ change: AppOpsChange, done: @escaping (AppOpsCause?) -> Void) { apply(change) { done($0 ? nil : .applyError) } }
  func notReadyCause(_ change: AppOpsChange) -> AppOpsCause { .notAvailable }
  func read(_ keys: [AgentOpKey], session: String?, done: @escaping ([AgentOpKey: String]) -> Void) { read(keys, done: done) }
  func refusal(_ change: AppOpsChange) -> AppOpsReason? { nil }
}

final class AppOpsExecutor: AppOpsHandling {
  static let shared = AppOpsExecutor()

  var backend: AppOpsBackend
  /// Przełącznik sterowania przez agenta (wiersz i znacznik gestu); sprawdzany przed każdą zmianą i każdym `show`.
  var switchOn: () -> Bool
  /// Kto pokazuje kartę pytania (nil = nie ma gdzie zapytać: `no-notch`).
  var presenter: () -> AppAskPresenting?
  /// Szara linia śladu po zastosowanej zmianie (tekst składa `AppAskTrailLine` wyłącznie z `AgentCopy.trail`).
  var trail: (AppAskTrailLine) -> Void
  var changes: AgentChangeLogging
  var show: AppShow
  var now: () -> Date
  /// Najdłużej trwa jedno `app.do` (usługa czeka 135 s); po tym czasie odpowiedź `failed` i żadna dalsza zmiana.
  var doDeadline: TimeInterval = 130
  /// Zegar terminu w ms: ten sam zegar ciągły co karta pytania (biegnie także w czasie uśpienia Maca, jak termin
  /// usługi). Sprawdzany w każdym kroku, więc krok po wybudzeniu za terminem niczego już nie stosuje.
  var clockMs: () -> Int = { WidgetController.askClockMs() }
  /// Planuje zadanie terminu `app.do` czasem ściennym, który też biegnie we śnie (testy wywołują je same). Zadanie
  /// sprawdza `clockMs` i przed terminem planuje się ponownie na pozostały czas.
  var scheduleDeadline: (TimeInterval, DispatchWorkItem) -> Void = { s, item in
    DispatchQueue.main.asyncAfter(wallDeadline: .now() + s, execute: item)
  }

  init(backend: AppOpsBackend = AppOpsSettingsBackend.shared,
       switchOn: @escaping () -> Bool = { AgentSwitch.standard.enabled },
       presenter: @escaping () -> AppAskPresenting? = { WidgetController.shared },
       trail: ((AppAskTrailLine) -> Void)? = nil,
       changes: AgentChangeLogging = AgentChangeStore.app,
       show: AppShow = AppShow(),
       now: @escaping () -> Date = Date.init) {
    self.backend = backend
    self.switchOn = switchOn
    self.presenter = presenter
    self.changes = changes
    self.show = show
    self.now = now
    self.trail = { _ in }
    self.trail = trail ?? { [weak self] line in self?.presenter()?.showTrail(line) }
  }

  // MARK: ramka

  /// Wywołanie z kolejki klienta host.sock: cała praca na wątku głównym, odpowiedź dokładnie raz.
  func handle(_ frame: AppOpsFrame, reply: @escaping (AppOpsReply) -> Void) {
    let op = frame.op
    let args = frame.argsObject
    DispatchQueue.main.async { [weak self] in
      guard let self else { return reply(.failure("unsupported")) }
      self.run(op, args: args, reply: reply)
    }
  }

  /// Ta sama droga bez kolejki (testy, wątek główny). `modularos show/do` to jawne polecenie człowieka (wprost albo
  /// przez agenta, którego prowadzi): okno z niego wychodzi na wierzch z klawiaturą (`WindowRaiseCause.command`).
  func run(_ op: String, args: Any?, reply: @escaping (AppOpsReply) -> Void) {
    switch op {
    case AppOpsWire.readOp: read(args, reply: reply)
    case AppOpsWire.doOp: WindowRegistry.shared.raising(.command, source: .terminal) { change(args, reply: reply) }
    case AppOpsWire.showOp: WindowRegistry.shared.raising(.command, source: .terminal) { showScreen(args, reply: reply) }
    case AppOpsWire.logOp: reply(.value(AgentChangeLog.logValue(changes.recent(limit: AgentChangeLog.wireLimit))))
    default: reply(.failure("unsupported"))
    }
  }

  // MARK: app.read

  private func read(_ args: Any?, reply: @escaping (AppOpsReply) -> Void) {
    switch AppOpsWire.parseRead(args: args) {
    case let .failure(p): reply(.failure(AppOpsWire.badArgs(p)))
    case let .success(keys):
      // Sesja wołającego tylko z ramki (`from.sid`); klucze `session.*` bez sesji zostają bez wartości.
      let session = AppOpsWire.readCaller(args: args)?.session
      backend.read(keys, session: session) { values in
        var out: [AgentOpKey: String?] = [:]
        for k in keys where AgentOperations.spec(k).kind != .do && (session != nil || !k.actsOnCallerSession) { out[k] = values[k] }
        log("agent.read n=\(keys.count)")
        reply(.value(AppOpsWire.readValue(out)))
      }
    }
  }

  // MARK: app.show

  private func showScreen(_ args: Any?, reply: @escaping (AppOpsReply) -> Void) {
    guard switchOn() else {
      log("agent.show switch-off")
      return reply(.value(AppOpsWire.showValue("failed", reason: .switchOff)))
    }
    switch AppOpsWire.parseShow(args: args) {
    case let .failure(p): reply(.failure(AppOpsWire.badArgs(p)))
    case let .success(r):
      let out = show.show(r)
      log("agent.show \(r.screen) \(out.result)")
      reply(.value(AppOpsWire.showValue(out.result, reason: out.reason)))
    }
  }

  // MARK: app.do

  /// Klasa pozycji policzona w aplikacji (bez udziału usługi).
  enum Refusal: Error, Equatable { case badKey, badValue, agentValue }

  /// Wartość po sprawdzeniu z listą: nil = odmowa. Akcja przyjmuje `""` albo `"run"` i dalej idzie jako `""`.
  static func check(_ c: AppOpsChange, caller: AgentCaller) -> Result<String, Refusal> {
    let spec = AgentOperations.spec(c.key)
    switch spec.opClass {
    case .secret, .personOnly: return .failure(.badKey)
    case .local, .exposes: break
    }
    switch spec.kind {
    case .status: return .failure(.badKey)
    case .do:
      return c.value == "" || c.value == "run" ? .success("") : .failure(.badValue)
    case .set:
      guard valid(spec, c.value) else { return .failure(.badValue) }
      if caller != .terminal, !spec.agentValues.isEmpty, !spec.agentValues.contains(c.value) { return .failure(.agentValue) }
      return .success(c.value)
    }
  }

  static func valid(_ spec: AgentOpSpec, _ v: String) -> Bool {
    switch spec.type {
    case .enum?: return spec.values.contains(v)
    case .int?:
      guard let n = Int(v), String(n) == v else { return false }
      if let lo = spec.min, n < lo { return false }
      if let hi = spec.max, n > hi { return false }
      return spec.values.isEmpty || spec.values.contains(v)
    case .text?:
      if v.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }) {
        return false
      }
      if let hi = spec.max, v.count > hi { return false }
      if let p = spec.pattern {
        guard let re = try? NSRegularExpression(pattern: "^(?:" + p + ")$") else { return false }
        return re.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) != nil
      }
      return true
    case nil: return false
    }
  }

  /// Pozycja wymaga pytania aplikacji: klasa z listy (`needsAsk`) albo prośba usługi przy pozycji z kartą.
  static func needsAsk(_ c: AppOpsChange, value: String, serviceAsked: Bool) -> Bool {
    let spec = AgentOperations.spec(c.key)
    if spec.needsAsk(value) { return true }
    return serviceAsked && spec.card != nil && spec.button != nil
  }

  /// Nazwa folderu z ramki do karty: bez znaków sterujących i znaków kierunku pisma, najwyżej `AgentCopy.folderMax`.
  static func cleanFolder(_ raw: String) -> String {
    let bidi = Set<UInt32>([0x200E, 0x200F, 0x061C]).union(0x202A...0x202E).union(0x2066...0x2069)
    let kept = raw.unicodeScalars.filter { s in
      let cat = s.properties.generalCategory
      return cat != .control && cat != .format && !bidi.contains(s.value) && cat != .lineSeparator && cat != .paragraphSeparator
    }
    return AgentCopy.folderLine(String(String.UnicodeScalarView(kept)))
  }

  private func change(_ args: Any?, reply: @escaping (AppOpsReply) -> Void) {
    var replied = false
    let once: (AppOpsReply) -> Void = { r in
      guard !replied else { return }
      replied = true
      reply(r)
    }
    func fail(_ reason: AppOpsReason?, _ result: AppOpsResult = .failed, cause: AppOpsCause? = nil) {
      once(.value(AppOpsWire.doValue(result, results: [], reason: reason, cause: cause)))
    }
    guard let a = args as? [String: Any] else { return once(.failure(AppOpsWire.badArgs(.shape))) }
    // (a) Zmiana tylko z tego Maca.
    guard (a["origin"] as? String) == "local" else {
      log("agent.do not-local")
      return fail(.notLocal)
    }
    // (b) Przełącznik aplikacji, nie słowo usługi.
    guard switchOn() else {
      log("agent.do switch-off")
      return fail(.switchOff)
    }
    let req: AppOpsDoRequest
    switch AppOpsWire.parseDo(args: a) {
    case let .failure(p): return once(.failure(AppOpsWire.badArgs(p)))
    case let .success(r): req = r
    }
    // Zgłoszenie agenta: osobna droga bez pytania (AppReport.swift).
    if Self.isReport(req) { return acceptReport(req, fail: { fail($0) }, done: once) }
    // (c) Klasa i wartość każdej pozycji.
    var checked: [AppOpsChange] = []
    var asks: [Int] = []
    for (i, c) in req.changes.enumerated() {
      // Klucz sesji: cel wyłącznie z ramki (sesja agenta z werdyktu usługi), nigdy z pary.
      let session = c.key.actsOnCallerSession ? req.from.session : nil
      if c.key.actsOnCallerSession, session == nil {
        log("agent.do no-session")
        return fail(.noSession)
      }
      switch Self.check(c, caller: req.from.agent) {
      case let .failure(r):
        log("agent.do refused \(r)")
        switch r {
        case .badKey: return fail(.badKey)
        case .badValue: return fail(.badValue)
        case .agentValue: return fail(.agentValue)
        }
      case let .success(v):
        let ch = AppOpsChange(key: c.key, value: v, session: session)
        if let r = backend.refusal(ch) {
          log("agent.do refused \(r.rawValue)")
          return fail(r)
        }
        if Self.needsAsk(ch, value: v, serviceAsked: req.ask) { asks.append(i) }
        checked.append(ch)
      }
    }
    // Usługa prosi o pytanie, a w paczce nie ma pozycji z kartą: nie ma czym zapytać, więc nic się nie zmienia.
    if req.ask && asks.isEmpty { return fail(.oneExposes) }
    // (d) Pozycja z pytaniem zawsze sama.
    if !asks.isEmpty && checked.count != 1 { return fail(.oneExposes) }
    // Warunek wstępny przed kartą: człowiek nie klika w coś, co i tak się nie uda (bez restartu do zrobienia, bez
    // gotowej aktualizacji, przy wyłączonym dodatku Phone albo Other Macs).
    if let i = asks.first, !backend.ready(checked[i]) {
      let why = backend.notReadyCause(checked[i])
      log("agent.do not-ready \(checked[i].key.rawValue) \(why.rawValue)")
      return fail(.applyFailed, cause: why)
    }
    // Po terminie usługa już zgłosiła brak odpowiedzi: od tej chwili nic się nie stosuje, a to, co zdążyło wejść,
    // wraca do stanu sprzed wywołania. Wynik w dzienniku (jeden na pozycję paczki) i odpowiedź pochodzą wtedy
    // wyłącznie z terminu. Termin przychodzi z zaplanowanego zadania albo z zegara ciągłego w najbliższym kroku.
    let run = AppOpsRun(deadlineMs: clockMs() + Int(doDeadline * 1000), clock: clockMs)
    let expire = { [weak self] in
      guard !replied, !run.cancelled else { return }
      run.cancelled = true
      log("agent.do deadline")
      self?.record(checked, req.from.agent, .failed, cause: .deadline)
      fail(.applyFailed, cause: .deadline)
    }
    run.expire = expire
    // Zadanie terminu chodzi czasem ściennym (rusza też po wybudzeniu), ale o terminie rozstrzyga zegar ciągły:
    // przestawiony zegar systemowy albo korekta czasu uruchamia je za wcześnie, więc wtedy planuje się od nowa na
    // pozostały czas i niczego nie kończy.
    var deadline: DispatchWorkItem?
    func arm(_ seconds: TimeInterval) {
      let item = DispatchWorkItem {
        guard !replied, !run.cancelled else { deadline = nil; return }
        let left = run.deadlineMs - run.clock()
        guard left <= 0 else {
          log("agent.do deadline-early")
          return arm(TimeInterval(left) / 1000)
        }
        deadline = nil
        expire()
      }
      deadline = item
      scheduleDeadline(seconds, item)
    }
    arm(doDeadline)
    // Jedyne wyjście każdej gałęzi: po terminie ani odpowiedź, ani jej wpis w dzienniku i linia śladu (`commit`).
    let finish: AppOpsFinish = { r, commit in
      deadline?.cancel()
      deadline = nil
      guard !run.cancelled else { return log("agent.do after-deadline finish") }
      commit()
      once(r)
    }
    guard let only = asks.first.map({ checked[$0] }) else {
      execute(checked, caller: req.from.agent, run: run, reply: finish)
      return
    }
    guard let p = presenter() else {
      return finish(.value(AppOpsWire.doValue(.noNotch, results: [], reason: nil))) { [weak self] in
        self?.record(checked, req.from.agent, .noNotch)
      }
    }
    var from = req.from
    from.folder = Self.cleanFolder(from.folder)
    let ask = AppAsk(id: req.id, from: from, spec: AgentOperations.spec(only.key))
    log("agent.do ask \(only.key.rawValue)")
    p.ask(ask) { [weak self] answer in
      let go = {
        // Odpowiedź karty po terminie: wynik i wpis już poszły, kliknięcie niczego nie zmienia.
        guard !run.over else { return log("agent.do answer-after-deadline") }
        guard let self else { return finish(.value(AppOpsWire.doValue(.failed, results: [], reason: nil, cause: .applyError))) {} }
        if let out = Self.askOutcome(answer) {
          return finish(.value(AppOpsWire.doValue(out.result, results: [], reason: out.reason))) {
            if out.result == .declined || out.result == .timeout { self.record(checked, req.from.agent, out.result) }
          }
        }
        // Kliknięcie: przełącznik mógł się zmienić w czasie karty.
        guard self.switchOn() else { return finish(.value(AppOpsWire.doValue(.failed, results: [], reason: .switchOff))) {} }
        self.execute(checked, caller: req.from.agent, run: run, reply: finish)
      }
      if Thread.isMainThread { go() } else { DispatchQueue.main.async(execute: go) }
    }
  }

  /// Odpowiedź karty jako wynik (nil = kliknięcie przycisku, zmiana idzie dalej). Odmowa w oknie po „Not now” to
  /// `cooling-down` (nikt wtedy nie kliknął), pełna kolejka to `busy`.
  static func askOutcome(_ a: AppAskAnswer) -> (result: AppOpsResult, reason: AppOpsReason?)? {
    switch a {
    case .clicked: return nil
    case .notNow: return (.declined, nil)
    case .coolingDown: return (.declined, .coolingDown)
    case .timeout: return (.timeout, nil)
    case .busy: return (.busy, .queueFull)
    case .noNotch: return (.noNotch, nil)
    }
  }

  // MARK: (e) wykonanie, (f) odczyt, (g) ślad

  private func execute(_ list: [AppOpsChange], caller: AgentCaller, run: AppOpsRun,
                       reply: @escaping AppOpsFinish) {
    guard !run.over else { return log("agent.do after-deadline") }
    let keys = list.map(\.key)
    backend.read(keys, session: Self.session(of: list)) { [weak self] before in
      guard let self, !run.over else { return log("agent.do after-deadline") }
      // Paczka kilku zmian musi mieć dokąd wrócić: bez odczytu wartości sprzed zmiany nic się nie zmienia.
      if list.count > 1, list.contains(where: { AgentOperations.spec($0.key).kind == .set && before[$0.key] == nil }) {
        log("agent.do no-before")
        return reply(.value(AppOpsWire.doValue(.failed, results: [], reason: .applyFailed, cause: .noReading))) {}
      }
      self.step(list, index: 0, before: before, caller: caller, run: run, reply: reply)
    }
  }

  private func step(_ list: [AppOpsChange], index: Int, before: [AgentOpKey: String], caller: AgentCaller,
                    run: AppOpsRun, reply: @escaping AppOpsFinish) {
    // Termin minął między krokami (także we śnie Maca): zastosowane dotąd pozycje wracają, bez wpisu i odpowiedzi.
    if run.over {
      log("agent.do after-deadline step=\(index)")
      return rollBack(Array(list[..<index]), before: before) {}
    }
    guard index < list.count else { return verify(list, before: before, caller: caller, run: run, reply: reply) }
    backend.change(list[index]) { [weak self] cause in
      guard let self else { return }
      guard let cause else {
        return self.step(list, index: index + 1, before: before, caller: caller, run: run, reply: reply)
      }
      if run.over { return self.rollBack(Array(list[..<index]), before: before) {} }
      log("agent.do apply-failed \(list[index].key.rawValue) \(cause.rawValue)")
      // Pozycja, która się nie udała, nie jest cofana (np. pęk kluczy czeka na człowieka: przełącznik zostaje).
      self.rollBack(Array(list[..<index]), before: before) {
        reply(.value(AppOpsWire.doValue(.failed, results: [], reason: .applyFailed, cause: cause))) {
          self.record(list, caller, .failed, cause: cause)
        }
      }
    }
  }

  private func verify(_ list: [AppOpsChange], before: [AgentOpKey: String], caller: AgentCaller, run: AppOpsRun,
                      reply: @escaping AppOpsFinish) {
    backend.read(list.map(\.key), session: Self.session(of: list)) { [weak self] after in
      guard let self else { return }
      // Termin minął w czasie odczytu (także we śnie Maca): cała paczka wraca; wynik zostaje ten z terminu.
      if run.over {
        log("agent.do after-deadline verify")
        return self.rollBack(list, before: before) {
          reply(.value(AppOpsWire.doValue(.failed, results: [], reason: .applyFailed, cause: .deadline))) {
            self.record(list, caller, .failed, cause: .deadline)
          }
        }
      }
      let wrong = list.filter { c in AgentOperations.spec(c.key).kind == .set && after[c.key] != c.value }
      guard wrong.isEmpty else {
        log("agent.do not-confirmed n=\(wrong.count)")
        return self.rollBack(list, before: before) {
          reply(.value(AppOpsWire.doValue(.failed, results: [], reason: .applyFailed, cause: .notConfirmed))) {
            self.record(list, caller, .failed, cause: .notConfirmed)
          }
        }
      }
      var results: [(key: AgentOpKey, result: AppOpsResult, undo: String?)] = []
      for c in list {
        let spec = AgentOperations.spec(c.key)
        var undo: String?
        if spec.kind == .set, spec.value == .plain, let b = before[c.key], b != c.value { undo = "modularos-app set \(c.key.rawValue)=\(b)" }
        // Linia undo tylko taka, jaką ten wołający może wykonać (np. agent nie ukrywa sesji z powrotem).
        if caller != .terminal, !spec.agentValues.isEmpty, let b = before[c.key], !spec.agentValues.contains(b) { undo = nil }
        results.append((c.key, .applied, undo))
      }
      reply(.value(AppOpsWire.doValue(.applied, results: results))) {
        for c in list { self.trail(AppAskTrailLine(caller: caller, key: c.key, value: c.value)) }
        self.record(list, caller, .applied)
        log("agent.do applied n=\(list.count)")
      }
    }
  }

  /// Zastosowane pozycje wracają w odwrotnej kolejności do wartości sprzed wywołania (akcji cofnąć się nie da).
  private func rollBack(_ done: [AppOpsChange], before: [AgentOpKey: String], then: @escaping () -> Void) {
    var rest = Array(done.reversed()).filter { AgentOperations.spec($0.key).kind == .set && before[$0.key] != nil }
    func next() {
      guard !rest.isEmpty else { return then() }
      let c = rest.removeFirst()
      backend.apply(AppOpsChange(key: c.key, value: before[c.key]!, session: c.session)) { ok in
        if !ok { log("agent.do rollback-failed \(c.key.rawValue)") }
        next()
      }
    }
    next()
  }

  /// Sesja wołającego paczki (klucze `session.*` niosą tę samą, wziętą z ramki).
  static func session(of list: [AppOpsChange]) -> String? { list.lazy.compactMap(\.session).first }

  /// Szara linia: zdanie `AppAskTrailLine.text` (etykieta z listy, wartość tylko dla zmiany `plain`; akcja bez „to …”).
  static func trailText(_ caller: AgentCaller, _ c: AppOpsChange) -> String {
    AppAskTrailLine(caller: caller, key: c.key, value: c.value).text
  }

  private func record(_ list: [AppOpsChange], _ caller: AgentCaller, _ result: AppOpsResult, cause: AppOpsCause? = nil) {
    let at = now()
    for c in list {
      changes.append(AgentChangeStore.entry(at: at, agent: caller, key: c.key, value: c.value, result: result, cause: cause))
    }
  }
}

/// Wyjście gałęzi `app.do`: odpowiedź i to, co ma się stać razem z nią (wpis w dzienniku, linia śladu).
typealias AppOpsFinish = (AppOpsReply, _ commit: @escaping () -> Void) -> Void

/// Jedno `app.do`: po terminie `cancelled` zatrzymuje każdy następny krok.
final class AppOpsRun {
  var cancelled = false
  /// Termin zegarem ciągłym (ms); `expire` zgłasza go tak samo jak zaplanowane zadanie terminu.
  let deadlineMs: Int
  let clock: () -> Int
  var expire: () -> Void = {}

  init(deadlineMs: Int = .max, clock: @escaping () -> Int = { 0 }) {
    self.deadlineMs = deadlineMs
    self.clock = clock
  }

  /// Termin minął: flaga z zadania terminu albo zegar ciągły za terminem (np. krok tuż po wybudzeniu Maca, zanim
  /// zadanie terminu zdążyło ruszyć). Zegar za terminem zgłasza termin od razu (`expire`).
  var over: Bool {
    if !cancelled, clock() >= deadlineMs { expire() }
    return cancelled
  }
}

// MARK: - wartości ustawień

/// Stan aplikacji i usługi, z którego składa się odczyt kluczy (nil = nie odczytano).
struct AppOpsSnapshot {
  var widget: WidgetSettings?
  var plugins: [PluginID: Bool] = [:]
  var dots: WidgetDotsSetting?
  var rules: NotificationRules?
  var glaukaComments: Bool?
  var journal: Bool?
  var terminalAppSend: Bool?
  var language: String?
  var ownerName: String?
  var models: ModelsSnapshot?
  var neverSendImages: Bool?
  var loginItem: Bool?
  var agentRow: Bool?
  var hooks: HooksState?
  var voiceKey: Bool?
  var remote: RemoteSnapshot?
  var multiplayerOn: Bool?
  var multiplayer: MultiplayerStatus?
  var reach: Bool?
  /// Prośba o parę albo kod czeka na decyzję człowieka na tym Macu (`multiplayer.confirm`).
  var confirmWaiting: Bool?
  /// Zaproszenie z tego Maca czeka na drugą stronę (`multiplayer.pair`).
  var pairWaiting: Bool?
  /// Liczby par według listy i stanu (`multiplayer.macs.*`); nil = nie odczytano albo
  /// Other Macs wyłączone.
  var pairs: MultiplayerRead.Pairs?
  /// Para z nowym kluczem czeka na „Trust new key” (`multiplayer.new-key`, `multiplayer.trust-new-key`).
  var newKeyWaiting: Bool?
  /// Ile Maców sieci odpowiedziało jako modularOS przy ostatnim „Pair a Mac” (nil = jeszcze nie szukano).
  var nearby: Int?
  var deviceConnected: Bool?
  var driverInstalled: Bool?
  var inputMonitoring: Bool?
  var updateBackground: Bool?
  var previousAvailable: Bool?
  var reports: Bool?
  var installId: Bool?
  /// Stan listy przy wcięciu dla sesji wołającego (`session.*`).
  var list: AppOpsListSnapshot?
  /// Środowisko pracy (`mac.*` poza licznikami).
  var mac: AppOpsMacFacts?
  /// Żywe sesje według klienta (`mac.sessions.*`).
  var sessions: [AgentWorkplace.SessionClient: Int]?
  var tailscale: TailscaleState?
  /// Wynik ostatniego wyboru folderu z `show add-folder`.
  var addFolder: AgentAddFolderResult?
}

/// Fakty o tym Macu (`mac.*`): same tak / nie z zamkniętej listy i stan zgody na sterowanie Terminalem.
struct AppOpsMacFacts: Equatable {
  var claudeCode: Bool
  var codex: Bool
  var obsidian: Bool
  /// Wtyczka Obsidian połączona (nil = usługa jeszcze nie podała stanu).
  var obsidianPlugin: Bool?
  /// Zgoda macOS na sterowanie Terminalem (nil = nie wiadomo; wypełnia `AppOpsSettingsBackend.terminalControl`).
  var terminalControl: AgentTerminalControl? = nil
  var apps: [AgentWorkplace.App: Bool]

  /// Odczyt z dysku i z pamięci aplikacji: tylko sprawdzenie, czy plik istnieje, bez uruchamiania programów i bez
  /// pytania macOS o zgodę. Stan Automatyzacji czyta osobno sonda bez monitu (`terminalControl(_:)`).
  static func live() -> AppOpsMacFacts {
    let home = NSHomeDirectory()
    let exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    return AppOpsMacFacts(claudeCode: claudeOnDisk(home: home), codex: CodexPresence.codexDir,
                          obsidian: ["/Applications/Obsidian.app", home + "/Applications/Obsidian.app"].contains(where: exists),
                          obsidianPlugin: StatusMenu.shared.agents?.pluginConnected, terminalControl: nil,
                          apps: AgentWorkplace.installedApps(home: home, exists: exists))
  }

  /// Claude Code w znanych miejscach instalacji (także każda wersja Node z nvm), bez uruchamiania powłoki.
  static func claudeOnDisk(home: String, exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                           list: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] })
    -> Bool {
    var paths = [home + "/.local/bin/claude", home + "/.claude/local/claude", home + "/.npm-global/bin/claude",
                 home + "/.bun/bin/claude", home + "/.volta/bin/claude", home + "/.asdf/shims/claude",
                 "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    let nvm = home + "/.nvm/versions/node"
    paths += list(nvm).sorted().map { nvm + "/" + $0 + "/bin/claude" }
    return paths.contains(where: exists)
  }

  /// Stan zgody z sondy Automatyzacji. Tylko odpowiedź macOS wprost: „jeszcze nie pytano” to `not asked`, zgoda
  /// i odmowa to `allowed` / `not allowed`; reszta (np. Terminal nie działa, więc macOS nie odpowiada) = nil, bez
  /// zgadywania.
  static func terminalControl(_ s: PermissionStatus) -> AgentTerminalControl? {
    switch s {
    case .allowed: return .allowed
    case .denied, .restricted, .notAllowed: return .notAllowed
    case .notDetermined: return .notAsked
    default: return nil
    }
  }
}

/// Sesja wołającego na liście przy wcięciu (nil = nie odczytano).
struct AppOpsListSnapshot: Equatable {
  var pinned: Bool?
  var hidden: Bool?
  var place: WidgetSessionPlace?
}

/// Lista przy wcięciu jako wykonawca kluczy `session.*` i `list.*` (w aplikacji `WidgetController`, w testach atrapa).
/// Każda metoda dostaje sesję wołającego z ramki; żadna nie wybiera sesji sama.
protocol AppOpsListState: AnyObject {
  func listSnapshot(session sid: String) -> AppOpsListSnapshot
  /// Przypięcie tej sesji przekroczyłoby limit żywych przypiętych.
  func pinFull(session sid: String) -> Bool
  /// Przypięcie = Follow `agent:<sesja>`; `done(true)` = usługa przyjęła.
  func pinSession(_ sid: String, on: Bool, done: @escaping (Bool) -> Void)
  /// „Show” jednej ukrytej sesji (ukrywa tylko człowiek).
  func showSession(_ sid: String, done: @escaping (Bool) -> Void)
  /// „clear finished” bez filtra projektu.
  func clearFinished(done: @escaping (Bool) -> Void)
  /// „Show” wszystkich ukrytych gestem „Hide”.
  func showAllHidden(done: @escaping (Bool) -> Void)
}

enum AppOpsValues {
  static func onOff(_ b: Bool?) -> String? { b.map { $0 ? "on" : "off" } }
  static func word(_ b: Bool?, _ yes: String, _ no: String) -> String? { b.map { $0 ? yes : no } }

  /// `default` / `off` dla skrótu Glauki; inny skrót niż domyślny nie ma wartości na liście (brak odczytu).
  static func hotkey(_ cur: GlaukaHotkey??, _ def: GlaukaHotkey) -> String? {
    guard let cur else { return nil }
    guard let h = cur else { return "off" }
    return h == def ? "default" : nil
  }

  /// Wartość klucza w postaci z listy operacji; akcja i brak odczytu = nil.
  /// Klucz liczby par własnych Maków (`multiplayer.macs.<stan>`); nil = inny klucz.
  static func pairState(_ k: AgentOpKey) -> MultiplayerRead.PairState? {
    let prefix = "multiplayer.macs."
    return k.rawValue.hasPrefix(prefix) ? MultiplayerRead.PairState(rawValue: String(k.rawValue.dropFirst(prefix.count))) : nil
  }

  /// Wartość klucza w postaci z listy operacji; akcja i brak odczytu = nil.
  static func value(_ k: AgentOpKey, _ s: AppOpsSnapshot) -> String? {
    let w = s.widget
    let rec = s.remote?.vault.record
    switch k {
    case .notchWidget: return onOff(w?.widgetEnabled)
    case .notchDots: return s.dots?.rawValue
    case .notchLayout: return w?.sides.rawValue
    case .notchUnpinAll: return nil
    case .notchSound: return onOff(w?.soundsOn)
    case .notchInterruptAfter: return s.rules.map { String($0.minTurnMs / 1000) }
    case .notchBanners: return onOff(s.rules?.banners)
    case .notchWelcomeBack: return s.rules.map { String($0.awayAfterMs / 1000) }
    case .sessionPinned: return onOff(s.list?.pinned)
    case .sessionHidden: return onOff(s.list?.hidden)
    case .sessionPlace: return s.list?.place?.rawValue
    case .listClearFinished, .listShowHidden: return nil
    case .plusAddFolder: return s.addFolder?.rawValue
    case .agentsMayChange: return onOff(s.agentRow)
    case .agentsHooks:
      switch s.hooks {
      case .current?: return "connected"
      case .outdated?: return "outdated"
      case .missing?, .skipped?: return "not installed"
      case .failed?, nil: return nil
      }
    case .agentsTerminalApp: return onOff(s.terminalAppSend)
    case .modelsReadingModel: return s.models?.reading.model
    case .modelsReadingEffort: return s.models?.reading.effort
    case .modelsCallsToday: return s.models?.calls.map { String($0.day) }
    case .macClaudeCode: return word(s.mac?.claudeCode, "installed", "not installed")
    case .macCodex: return word(s.mac?.codex, "installed", "not installed")
    case .macObsidian: return word(s.mac?.obsidian, "installed", "not installed")
    case .macObsidianPlugin: return word(s.mac?.obsidianPlugin, "connected", "not connected")
    case .macTerminalControl: return s.mac?.terminalControl?.rawValue
    case .macTerminal, .macIterm, .macWarp, .macGhostty, .macVscode, .macCursor, .macClaudeApp, .macCodexApp:
      guard let app = AgentWorkplace.App.allCases.first(where: { $0.key == k }) else { return nil }
      return s.mac.map { $0.apps[app] == true ? "installed" : "not installed" }
    case .macSessionsTerminal, .macSessionsObsidian, .macSessionsClaudeApp, .macSessionsCodexApp, .macSessionsOther:
      guard let c = AgentWorkplace.SessionClient.allCases.first(where: { $0.key == k }) else { return nil }
      return s.sessions.map { String(max(0, $0[c] ?? 0)) }
    case .pluginsCodex: return onOff(s.plugins[.codex])
    case .pluginsPhone: return onOff(s.plugins[.phone])
    case .pluginsOtherMacs: return onOff(s.plugins[.otherMacs])
    case .pluginsVoice: return onOff(s.plugins[.voice])
    case .pluginsDictation: return onOff(s.plugins[.dictation])
    case .pluginsObsidian: return onOff(s.plugins[.obsidian])
    case .pluginsSecrets: return onOff(s.plugins[.secrets])
    case .pluginsGlauka: return onOff(s.plugins[.glauka])
    case .glaukaShowShortcut: return hotkey(w.map { $0.toggleHotkey }, .toggleDefault)
    case .glaukaWriteShortcut: return hotkey(w.map { $0.writeHotkey }, .writeDefault)
    case .glaukaNeverSendImages: return onOff(s.neverSendImages)
    case .glaukaHideFromSharing: return onOff(w?.hideGlaukaFromCapture)
    case .glaukaComments: return onOff(s.glaukaComments)
    case .voiceVoice:
      guard let w, let key = s.voiceKey else { return nil }
      return ReplyVoice.resolved(w.replyVoice, hasKey: key, cloudVoice: w.cloudVoice).rawValue
    case .voiceKey: return word(s.voiceKey, "set", "not set")
    case .voiceKeepListening: return onOff(w?.keepListening)
    case .voiceJournal: return onOff(s.journal)
    case .voiceSpeechModel, .voiceTest: return nil
    case .remoteAccess: return s.remote.map { onOff($0.vault.enabled)! }
    case .remotePush: return s.remote.map { _ in onOff(rec?.push.enabled ?? false)! }
    case .remotePrivateNetworkOnly: return s.remote.map { _ in onOff(rec?.tailnetOnly ?? true)! }
    case .remotePassword: return s.remote.map { _ in rec?.account.password != nil ? "set" : "not set" }
    case .remoteAddress: return s.remote.map { _ in rec?.origin != nil ? "set" : "not set" }
    case .remoteUnlock: return nil
    case .remoteApproveDevice: return s.remote.map { $0.pending.isEmpty ? "none" : "waiting" }
    case .remoteReset:
      return s.remote.map { r in
        RemotePane.showsReset(RemotePaneInput(vault: r.vault, pending: r.pending, serviceSupportsRemote: r.serviceSupportsRemote, now: 0))
          ? "available" : "none"
      }
    case .remoteStatus: return s.remote.map { $0.vault.enabled && $0.status?.gate == "listening" ? "on" : "off" }
    case .multiplayerOn: return onOff(s.multiplayerOn)
    case .multiplayerOwnControl: return onOff(s.multiplayer?.ownControl)
    case .multiplayerAcceptRequests: return onOff(s.multiplayer?.acceptRequests)
    case .multiplayerReach: return onOff(s.reach)
    case .multiplayerTailscale: return MultiplayerRead.tailscale(s.tailscale)
    case .multiplayerListening:
      return MultiplayerRead.listening(pluginOn: s.plugins[.otherMacs], onThisMac: s.multiplayerOn, status: s.multiplayer)
    case .multiplayerPair: return word(s.pairWaiting, "waiting", "none")
    case .multiplayerConfirm: return word(s.confirmWaiting, "waiting", "none")
    case .multiplayerMacsPaired, .multiplayerMacsWaitingForYou, .multiplayerMacsCompareCode, .multiplayerMacsWaitingForThem,
         .multiplayerMacsPaused:
      guard let p = s.pairs, let st = AppOpsValues.pairState(k) else { return nil }
      return String(max(0, p.macs[st] ?? 0))
    case .multiplayerReset: return "none"
    // Liczba Maców sieci z ostatniego „Pair a Mac” (bez nazw i adresów), nowy klucz i flaga.
    case .multiplayerNearby: return s.nearby.map(String.init)
    case .multiplayerNewKey, .multiplayerTrustNewKey: return word(s.newKeyWaiting, "waiting", "none")
    case .multiplayerTailscaleIdentity: return onOff(MultiplayerFlags.identityOn(UserDefaults.standard))
    case .generalOpenAtLogin: return onOff(s.loginItem)
    case .generalLanguage: return s.language
    case .ownerName: return s.ownerName
    case .generalKeyboardHints: return onOff(w?.keyHints)
    case .generalMode: return w?.appMode.rawValue
    case .generalRestart: return nil
    case .deviceConnected: return word(s.deviceConnected, "connected", "not connected")
    case .deviceDriver: return word(s.driverInstalled, "installed", "not installed")
    case .deviceInputMonitoring: return word(s.inputMonitoring, "allowed", "not allowed")
    case .deviceDisconnect: return nil
    case .updateCheck, .updateInstall: return nil
    case .updateBackground: return onOff(s.updateBackground)
    case .updatePrevious: return word(s.previousAvailable, "available", "none")
    case .reports: return onOff(s.reports)
    case .reportsInstallId: return word(s.installId, "set", "not set")
    case .reportsResetId: return nil
    case .aboutReport: return "none"
    }
  }
}

// MARK: - wiązanie z aplikacją

/// Odczyt i zmiana przez `SettingsApply` i wiązania aplikacji (zdalny dostęp, Other Macs, raporty, aktualizacje).
/// Wątek główny. W przebiegu testów nic nie idzie na port usługi.
final class AppOpsSettingsBackend: AppOpsBackend {
  static let shared = AppOpsSettingsBackend()

  /// Zapis ustawień (testy: własny egzemplarz z magazynem w katalogu tymczasowym i atrapą usługi).
  lazy var apply: SettingsApply = SettingsApply.shared
  var port: () -> Int = { AppConfig.paths.port }
  /// Odczyt `GET` z usługi zamiast `LocalHTTP` (testy: atrapa usługi o prawdziwym kształcie odpowiedzi); nil body =
  /// brak odpowiedzi 200. Ustawiony działa także w przebiegu testów.
  var getService: ((_ path: String, _ headers: [String: String], _ done: @escaping (Data?) -> Void) -> Void)?
  /// Kontroler Other Macs i znacznik gestu (testy: kontroler na atrapie pęku kluczy).
  var multiplayer: () -> MultiplayerController = { MultiplayerWiring.shared.controller }
  var multiplayerGesture: () -> Void = { MultiplayerWiring.shared.gesture() }
  /// Aktualizacje z gita działają (aplikacja zbudowana ze źródeł). Aplikacja z .dmg sprawdza przez Sparkle („Check for
  /// Updates…” w menu), którego okna polecenie nie otwiera.
  var gitUpdates: () -> Bool = { GitUpdater.shared.enabled }
  /// Najdłużej czeka `multiplayer.on=on` na skutek gestu (`AgentMultiplayerConfirm`).
  var multiplayerLimit: TimeInterval = AgentMultiplayerConfirm.limit
  /// Najdłużej czeka odczyt z usługi (`app.read` ma 3 s).
  static let readMs = 2_000

  private lazy var mpClient = MultiplayerClient(transport: LocalMultiplayerTransport(port: { AppConfig.paths.port }))

  // MARK: odczyt

  /// Lista przy wcięciu (klucze `session.*` i `list.*`).
  var list: () -> AppOpsListState? = { WidgetController.shared }
  /// Wynik ostatniego wyboru folderu (`plus.add-folder`).
  var addFolderResult: () -> AgentAddFolderResult = { AppShow.liveAddFolder.result }
  /// Fakty o tym Macu (`mac.*`).
  var macFacts: () -> AppOpsMacFacts = AppOpsMacFacts.live
  /// Sonda zgody Automatyzacji dla Terminala (`mac.terminal-control`): `AEDeterminePermissionToAutomateTarget` z
  /// `askUserIfNeeded = false`, więc macOS nigdy nie pokazuje przy niej pytania. W przebiegu testów nigdy prawdziwa
  /// sonda (nil = nie wiadomo).
  var terminalProbe: (@escaping (PermissionStatus?) -> Void) -> Void = { done in
    guard !TestRun.isActive else { return done(nil) }
    Permissions.shared.automationStatus(.terminal) { done($0) }
  }
  /// Najdłużej czeka odczyt `mac.terminal-control` (sonda czeka na Terminal; bez odpowiedzi = nie wiadomo).
  static let terminalWaitMs = 1_500
  /// Lista agentów dla liczników sesji; nil = `GET /api/agents?monitor=1` usługi.
  var agentsSnapshot: ((@escaping (AgentsSnapshot?) -> Void) -> Void)?
  /// Pamięć stanu Tailscale: świeży wynik od razu, inaczej sprawdzenie w tle i najwyżej `tailscaleWaitMs` czekania.
  var tailscale = TailscaleStatusCache(probe: AppOpsSettingsBackend.probeTailscale)
  /// Najdłużej czeka odczyt `multiplayer.tailscale` (sprawdzenie trwa do 3 s, odczyt usługi ma 3 s na całość).
  static let tailscaleWaitMs = 1_500
  /// Status i pary usługi dla liczb par i `multiplayer.confirm`; nil = `GET status` i `GET peers` usługi.
  var multiplayerPairs: ((@escaping (MultiplayerStatus?, [MultiplayerPeer]?) -> Void) -> Void)?
  /// Klucz wymaga odczytu par (liczby, `multiplayer.pair`, `multiplayer.confirm`).
  static func readsPairs(_ k: AgentOpKey) -> Bool {
    k == .multiplayerPair || k == .multiplayerConfirm || k == .multiplayerNewKey || k == .multiplayerTrustNewKey
      || AppOpsValues.pairState(k) != nil
  }

  /// Jedno sprawdzenie Tailscale (`status --json`); w przebiegu testów nigdy prawdziwy program.
  static func probeTailscale() -> TailscaleState? {
    guard !TestRun.isActive else { return nil }
    return TailscaleProbe(runner: ProcessTailscaleRunner(), pathEnv: RemoteWiring.shared.loginPath).state()
  }

  func read(_ keys: [AgentOpKey], done: @escaping ([AgentOpKey: String]) -> Void) { read(keys, session: nil, done: done) }

  func read(_ keys: [AgentOpKey], session: String?, done: @escaping ([AgentOpKey: String]) -> Void) {
    let rest = keys.filter { !$0.isListState }
    let mine = keys.contains(where: \.actsOnCallerSession) ? session.flatMap { sid in list()?.listSnapshot(session: sid) } : nil
    let finish = { (s0: AppOpsSnapshot) in
      var s = s0
      s.list = mine
      var out: [AgentOpKey: String] = [:]
      for k in keys { if let v = AppOpsValues.value(k, s) { out[k] = v } }
      done(out)
    }
    // Sam stan listy: bez migawki ustawień.
    if rest.isEmpty { return finish(AppOpsSnapshot()) }
    snapshot(rest, done: finish)
  }

  func refusal(_ c: AppOpsChange) -> AppOpsReason? {
    guard c.key == .sessionPinned, c.value == "on", let sid = c.session, let l = list() else { return nil }
    return l.listSnapshot(session: sid).pinned != true && l.pinFull(session: sid) ? .pinLimit : nil
  }

  /// Migawka tylko z tych źródeł, których klucze są potrzebne; źródła sieciowe równolegle, z limitem czasu.
  func snapshot(_ keys: [AgentOpKey], done: @escaping (AppOpsSnapshot) -> Void) {
    var s = AppOpsSnapshot()
    let need = Set(keys.map { $0.rawValue.split(separator: ".").first.map(String.init) ?? $0.rawValue })
    func wants(_ ks: AgentOpKey...) -> Bool { ks.contains { keys.contains($0) } }
    // Lokalnie, od razu.
    s.widget = apply.store.value
    for id in PluginID.allCases { s.plugins[id] = apply.plugins.isOn(id) }
    s.neverSendImages = GlaukaDeskPrefs.shared.neverSendImages
    let sw = AgentSwitch.standard
    s.agentRow = sw.row
    s.hooks = HooksMonitor.shared.snapshot.verdict?.state
    if need.contains("voice") {
      let k = AppKeys.shared.elevenlabs
      s.voiceKey = k.present
    }
    if need.contains("remote") { s.remote = RemoteWiring.shared.snapshot }
    if need.contains("multiplayer") {
      s.multiplayerOn = multiplayer().status.enabledOnThisMac
      if wants(.multiplayerReach) { s.reach = entrance().health == .reachable }
      // Pary czyta się tylko przy włączonym dodatku i gestach tu (jak strona); inaczej nic nie czeka, a liczb nie ma.
      if keys.contains(where: Self.readsPairs), !(s.plugins[.otherMacs] == true && s.multiplayerOn == true) {
        s.confirmWaiting = false
        s.pairWaiting = false
      }
    }
    if need.contains("general") { s.loginItem = Permissions.shared.status(.loginItem) == .allowed }
    if need.contains("mac") { s.mac = macFacts() }
    if wants(.plusAddFolder) { s.addFolder = addFolderResult() }
    if need.contains("device") {
      s.deviceConnected = ModuleDevice.usbPresence == .present
      s.inputMonitoring = Permissions.shared.status(.inputMonitoring) == .allowed
    }
    if need.contains("update") { s.updateBackground = GitUpdater.shared.prepareInBackground }
    if keys.contains(.reports) || keys.contains(.reportsInstallId) {
      if let c = TelemetryWiring.shared.client {
        let i = c.aboutInput()
        if case let .record(r) = i.vault { s.reports = r.enabled && !i.lockFile && !i.fileOff && i.envVar == nil } else { s.reports = false }
        s.installId = c.lastStatus?.installId != nil
      }
    }
    // Sieć i procesy: równolegle, każde z limitem czasu.
    let g = DispatchGroup()
    let local = TestRun.isActive
    func get(_ path: String, headers: [String: String] = [:], _ f: @escaping (Data) -> Void) {
      if let fetch = getService {
        g.enter()
        return fetch(path, headers) { body in
          let deliver = {
            if let body { f(body) }
            g.leave()
          }
          if Thread.isMainThread { deliver() } else { DispatchQueue.main.async(execute: deliver) }
        }
      }
      guard !local else { return }
      g.enter()
      LocalHTTP.shared.get(port: port(), path: path, headers: headers, timeoutMs: Self.readMs) { r in
        DispatchQueue.main.async {
          if case let .response(200, body) = r { f(body) }
          g.leave()
        }
      }
    }
    if wants(.notchDots, .notchInterruptAfter, .notchBanners, .notchWelcomeBack, .glaukaComments, .voiceJournal, .agentsTerminalApp) {
      // Pola tablicy stoją pod `settings` (kształt pilnuje wzorzec usługi, `DockSettingsRead`).
      get("/api/settings") { body in
        let r = DockSettingsRead.parse(body)
        s.dots = r.dots
        s.rules = r.rules
        s.glaukaComments = r.glaukaComments
        s.journal = r.journal
        s.terminalAppSend = r.terminalAppSend
      }
    }
    if wants(.generalLanguage, .ownerName) {
      get("/api/config", headers: ["X-MC-Dock": "1"]) { body in
        if let cfg = try? DaemonConfigView.decode(body) {
          s.language = cfg.language
          s.ownerName = cfg.ownerName ?? ""
        }
      }
    }
    if need.contains("models"), !local {
      g.enter()
      apply.postToService("/api/glauka/models", Data(#"{"op":"get"}"#.utf8)) { status, data in
        if status == 200 { s.models = ModelsSnapshot.decode(data) }
        g.leave()
      }
    }
    // Zgoda na sterowanie Terminalem: sonda bez monitu, najwyżej `terminalWaitMs`; spóźniona odpowiedź się nie liczy.
    if wants(.macTerminalControl) {
      g.enter()
      var once = false
      let finish: (PermissionStatus?) -> Void = { st in
        guard !once else { return }
        once = true
        if let v = st.flatMap(AppOpsMacFacts.terminalControl) { s.mac?.terminalControl = v }
        g.leave()
      }
      terminalProbe { st in
        if Thread.isMainThread { finish(st) } else { DispatchQueue.main.async { finish(st) } }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Self.terminalWaitMs)) { finish(nil) }
    }
    // Stan Tailscale z pamięci (w testach sprawdzenie nie uruchamia programu: `probeTailscale`).
    if wants(.multiplayerTailscale) {
      g.enter()
      tailscale.read(waitMs: Self.tailscaleWaitMs) { st in
        s.tailscale = st
        g.leave()
      }
    }
    if keys.contains(where: { $0.rawValue.hasPrefix("mac.sessions.") }) {
      if let read = agentsSnapshot {
        g.enter()
        read { snap in
          s.sessions = snap.map(AgentWorkplace.sessionCounts)
          g.leave()
        }
      } else {
        get(AgentsSnapshot.path) { body in
          if let snap = try? AgentsSnapshot.decode(body) { s.sessions = AgentWorkplace.sessionCounts(snap) }
        }
      }
    }
    // Nasłuch pyta usługę tylko przy dodatku włączonym na tym Macu (inaczej wartość `off` bez pytania).
    let listening = wants(.multiplayerListening) && s.plugins[.otherMacs] == true && s.multiplayerOn == true
    if wants(.multiplayerOwnControl, .multiplayerAcceptRequests) || listening, !local {
      g.enter()
      mpClient.status { r in
        DispatchQueue.main.async {
          if case let .success(st) = r { s.multiplayer = st }
          g.leave()
        }
      }
    }
    if keys.contains(.multiplayerNearby) {
      // Lokalnie jak `apply.store` wyżej: stan pudełka „Pair a Mac” w pamięci aplikacji, bez sieci.
      let b = MultiplayerNearbyBox.shared
      s.nearby = b.looked ? b.rows.filter { $0.state == .ready }.count : nil
    }
    if keys.contains(where: Self.readsPairs), s.plugins[.otherMacs] == true, s.multiplayerOn == true {
      let take = { (st: MultiplayerStatus?, peers: [MultiplayerPeer]?) in
        let r = MultiplayerRead.reading(peers, status: st)
        s.pairs = r.pairs
        s.confirmWaiting = r.confirmWaiting
        s.pairWaiting = r.pairWaiting
        s.newKeyWaiting = peers.map { $0.contains { $0.state == "key-changed" } }
      }
      if let read = multiplayerPairs {
        g.enter()
        read { st, peers in
          let deliver = { take(st, peers); g.leave() }
          if Thread.isMainThread { deliver() } else { DispatchQueue.main.async(execute: deliver) }
        }
      } else if !local {
        g.enter()
        mpClient.status { r in
          let st = try? r.get()
          self.mpClient.peers { pr in
            let peers = try? pr.get()
            DispatchQueue.main.async {
              take(st, peers)
              g.leave()
            }
          }
        }
      }
    }
    if wants(.updatePrevious), !local {
      g.enter()
      GitUpdater.shared.restoreCandidate { c in
        s.previousAvailable = c != nil
        g.leave()
      }
    }
    var finished = false
    let end = {
      guard !finished else { return }
      finished = true
      done(s)
    }
    g.notify(queue: .main, execute: end)
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Self.readMs + 500), execute: end)
  }

  // MARK: zmiana

  /// Warunki wstępne tych samych gałęzi co w `apply` (tam sprawdzane drugi raz, już po kliknięciu).
  func ready(_ c: AppOpsChange) -> Bool {
    switch c.key {
    case .generalRestart: return AppModeWiring.shared.restartNeeded
    case .updateInstall:
      if case .ready = GitUpdater.shared.backgroundState { return true }
      return false
    case .remoteAccess, .remotePush, .remotePrivateNetworkOnly, .remoteUnlock: return apply.plugins.isOn(.phone)
    case .multiplayerOn, .multiplayerOwnControl, .multiplayerAcceptRequests, .multiplayerReach: return apply.plugins.isOn(.otherMacs)
    default: return true
    }
  }

  /// Dodatek, bez którego zmiana nie ma drogi (nil = żaden).
  static func plugin(of k: AgentOpKey) -> PluginID? {
    switch k {
    case .remoteAccess, .remotePush, .remotePrivateNetworkOnly, .remoteUnlock: return .phone
    case .multiplayerOn, .multiplayerOwnControl, .multiplayerAcceptRequests, .multiplayerReach: return .otherMacs
    default: return nil
    }
  }

  /// Zmiana idzie przez usługę (porażka = usługa nie przyjęła albo nie odpowiedziała).
  static func viaService(_ k: AgentOpKey) -> Bool {
    switch k {
    case .notchDots, .notchInterruptAfter, .notchBanners, .notchWelcomeBack, .notchUnpinAll, .agentsTerminalApp,
         .modelsReadingModel, .modelsReadingEffort, .glaukaComments,
         .voiceJournal, .generalLanguage, .ownerName, .multiplayerOwnControl,
         .multiplayerAcceptRequests, .sessionPinned:
      return true
    default: return false
    }
  }

  func notReadyCause(_ c: AppOpsChange) -> AppOpsCause {
    if let p = Self.plugin(of: c.key), !apply.plugins.isOn(p) { return .pluginOff }
    return .notAvailable
  }

  func change(_ c: AppOpsChange, done: @escaping (AppOpsCause?) -> Void) {
    // Aplikacja z .dmg: sprawdzenie z gita nie istnieje, więc prawdziwa przyczyna zamiast „didn't work”.
    if c.key == .updateCheck, !gitUpdates() { return done(.notAvailable) }
    if let p = Self.plugin(of: c.key), !apply.plugins.isOn(p) { return done(.pluginOff) }
    if c.key == .multiplayerOn, c.value == "on" { return multiplayerOn(done) }
    apply(c) { ok in done(ok ? nil : Self.viaService(c.key) ? .serviceRefused : .applyError) }
  }

  /// `multiplayer.on=on`: gest jak „Turn on” w panelu i czekanie na jego skutek (`AgentMultiplayerConfirm`).
  private func multiplayerOn(_ done: @escaping (AppOpsCause?) -> Void) {
    multiplayerGesture()
    AgentMultiplayerConfirm.enable(multiplayer(), limit: multiplayerLimit, done: done)
  }

  func apply(_ c: AppOpsChange, done: @escaping (Bool) -> Void) {
    let v = c.value
    let on = v == "on"
    let a = apply
    switch c.key {
    case .notchWidget: a.setWidget(on); done(true)
    case .notchDots:
      guard let d = WidgetDotsSetting(rawValue: v) else { return done(false) }
      a.setDots(d) { done($0.ok) }
    case .notchLayout:
      guard let x = WidgetSides(rawValue: v) else { return done(false) }
      a.setSides(x); done(true)
    case .notchUnpinAll: a.clearFocus(done: done)
    case .notchSound: a.setSounds(on); done(true)
    case .notchInterruptAfter:
      guard let n = Int(v) else { return done(false) }
      a.setMinTurn(n * 1000) { r, _ in done(r != nil) }
    case .notchBanners: a.setBanners(on) { r, _ in done(r != nil) }
    case .notchWelcomeBack:
      guard let n = Int(v) else { return done(false) }
      a.setAway(n * 1000) { r, _ in done(r != nil) }
    case .sessionPinned, .sessionHidden, .listClearFinished, .listShowHidden: listChange(c, done)
    case .agentsMayChange: AgentSwitch.standard.row = on; done(true)
    case .agentsTerminalApp: terminalApp(on, done)
    case .modelsReadingModel: models(ModelsPatch(model: v), done)
    case .modelsReadingEffort: models(ModelsPatch(effort: v), done)
    case .pluginsCodex: plugin(.codex, on, done)
    case .pluginsOtherMacs: plugin(.otherMacs, on, done)
    case .pluginsPhone: plugin(.phone, on, done)
    case .pluginsVoice: plugin(.voice, on, done)
    case .pluginsDictation: plugin(.dictation, on, done)
    case .pluginsObsidian: plugin(.obsidian, on, done)
    case .pluginsSecrets: plugin(.secrets, on, done)
    case .pluginsGlauka: plugin(.glauka, on, done)
    case .glaukaShowShortcut: a.setToggleHotkey(v == "off" ? nil : .toggleDefault); done(true)
    case .glaukaWriteShortcut: a.setWriteHotkey(v == "off" ? nil : .writeDefault); done(true)
    case .glaukaNeverSendImages: a.setNeverSendImages(on); done(true)
    case .glaukaHideFromSharing: a.setHideFromCapture(on); done(true)
    case .glaukaComments: a.setGlauka(on) { done($0 == on) }
    case .voiceVoice:
      guard let rv = ReplyVoice(rawValue: v) else { return done(false) }
      a.setReplyVoice(rv); done(true)
    case .voiceKeepListening: a.setKeepListening(on); done(true)
    case .voiceJournal: a.setJournal(on) { done($0 == on) }
    case .voiceSpeechModel:
      // Wynik od razu po starcie pobierania; model już na tym Macu też jest stanem, o który proszono.
      if a.downloadSpeechModel() { return done(true) }
      done(a.speechModel().asset == .installed)
    case .voiceTest: WidgetVoice.shared.testVoice(); done(true)
    case .remoteAccess:
      guard a.plugins.isOn(.phone) else { return done(false) }
      // Ta sama droga co „Turn on” w panelu: odczyt pęku, potem zapis. Hasła nie ustawia.
      RemoteWiring.shared.setEnabled(on) { done(RemoteWiring.shared.snapshot.vault.enabled == on) }
    case .remotePush:
      guard a.plugins.isOn(.phone) else { return done(false) }
      done(RemoteWiring.shared.controller.setPush(on) == nil)
    case .remotePrivateNetworkOnly:
      guard a.plugins.isOn(.phone) else { return done(false) }
      done(RemoteWiring.shared.controller.setTailnetOnly(on) == nil)
    case .remoteUnlock:
      guard a.plugins.isOn(.phone) else { return done(false) }
      done(RemoteWiring.shared.controller.unlock() == nil)
    case .multiplayerOn:
      guard a.plugins.isOn(.otherMacs) else { return done(false) }
      if on {
        multiplayerOn { cause in
          if cause == nil { self.entrance().switched(true) }
          done(cause == nil)
        }
      } else {
        let ok = multiplayer().disableFromPanel() == nil
        // Ten sam gest co przełącznik strony: wejście otwarte stąd schodzi razem z nim.
        if ok { entrance().switched(false) }
        done(ok)
      }
    case .multiplayerTailscaleIdentity:
      // Tylko flaga aplikacji; każde „Trust new key” i „Pair” dalej wymaga kliknięcia człowieka, a usługa sprawdza
      // login i klucz sama. Włączenie po kliknięciu karty (klasa z listy).
      MultiplayerFlags.setIdentity(on, UserDefaults.standard)
      MultiplayerSettingsClassic.tailscaleIdentity = on
      done(true)
    case .multiplayerOwnControl:
      guard a.plugins.isOn(.otherMacs), !TestRun.isActive else { return done(false) }
      mpClient.setOwnControl(on) { r in DispatchQueue.main.async { if case .ok = r { done(true) } else { done(false) } } }
    case .multiplayerAcceptRequests:
      guard a.plugins.isOn(.otherMacs), !TestRun.isActive else { return done(false) }
      mpClient.setAcceptRequests(on) { r in DispatchQueue.main.async { if case .ok = r { done(true) } else { done(false) } } }
    case .multiplayerReach:
      guard a.plugins.isOn(.otherMacs) else { return done(false) }
      reach(on, done)
    case .generalOpenAtLogin: done(a.setLoginItem(on) == on)
    case .generalLanguage: if !a.setLanguage(v, done: done) { done(false) }
    case .ownerName: if !a.setOwnerName(v, done: { r in if case .saved = r { done(true) } else { done(false) } }) { done(false) }
    case .generalKeyboardHints: a.setKeyHints(on); done(true)
    case .generalMode:
      guard let m = AppMode(rawValue: v) else { return done(false) }
      a.setMode(m); done(true)
    case .generalRestart:
      // Tylko po kliknięciu karty (klasa z listy); restart pyta jeszcze o pracę w toku.
      guard AppModeWiring.shared.restartNeeded else { return done(false) }
      done(true)
      let intent = WindowRegistry.shared.intent()
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { WindowRegistry.shared.raising(intent) { a.restartForMode() } }
    case .deviceDisconnect:
      // Odłączenie modułu robi integrator okna (domknięcie `onDisconnectModule`); bez okna nie ma tej drogi.
      done(false)
    case .updateCheck:
      // Sprawdzenie bez okna z wynikiem (`manual: false`): wynik czyta `modularos get`.
      GitUpdater.shared.checkNow(manual: false); done(GitUpdater.shared.enabled)
    case .updateInstall:
      // Gotowa wersja: własne okno pytania o restart aplikacji; restart dopiero po kliknięciu w tym oknie.
      guard case .ready = GitUpdater.shared.backgroundState else { return done(false) }
      GitUpdater.shared.showRestartPrompt()
      done(true)
    case .updateBackground: a.setUpdateInBackground(on); done(true)
    case .reports: a.setReports(on); done(true)
    case .reportsResetId:
      guard TelemetryWiring.shared.client != nil else { return done(false) }
      a.resetInstallId(done: done)
    // Odczyt bez zmiany (status, sekret, tylko człowiek): wykonawca odrzuca je wcześniej.
    case .agentsHooks, .modelsCallsToday, .voiceKey, .remotePassword, .remoteAddress, .remoteApproveDevice, .remoteReset,
         .remoteStatus, .multiplayerPair, .multiplayerConfirm, .multiplayerReset, .multiplayerTailscale, .multiplayerListening,
         .multiplayerMacsPaired, .multiplayerMacsWaitingForYou, .multiplayerMacsCompareCode, .multiplayerMacsWaitingForThem,
         .multiplayerMacsPaused, .multiplayerNearby, .multiplayerNewKey, .multiplayerTrustNewKey, .deviceConnected,
         .deviceDriver, .deviceInputMonitoring, .updatePrevious, .reportsInstallId, .aboutReport, .sessionPlace, .plusAddFolder,
         .macClaudeCode, .macCodex, .macObsidian, .macObsidianPlugin, .macTerminalControl, .macTerminal, .macIterm, .macWarp,
         .macGhostty, .macVscode, .macCursor, .macClaudeApp, .macCodexApp, .macSessionsTerminal, .macSessionsObsidian,
         .macSessionsClaudeApp, .macSessionsCodexApp, .macSessionsOther:
      done(false)
    }
  }

  /// Zmiana stanu listy: klucz sesji zawsze na sesji z ramki (`c.session`), bez niej nic się nie dzieje.
  private func listChange(_ c: AppOpsChange, _ done: @escaping (Bool) -> Void) {
    guard let l = list() else { return done(false) }
    if c.key.actsOnCallerSession, c.session == nil { return done(false) }
    switch c.key {
    case .sessionPinned: l.pinSession(c.session!, on: c.value == "on", done: done)
    // Ukrywa tylko człowiek: `on` nie ma tu drogi także wtedy, gdyby ominęło sprawdzenie wartości.
    case .sessionHidden: c.value == "off" ? l.showSession(c.session!, done: done) : done(false)
    case .listClearFinished: l.clearFinished(done: done)
    case .listShowHidden: l.showAllHidden(done: done)
    default: done(false)
    }
  }

  private func plugin(_ id: PluginID, _ on: Bool, _ done: @escaping (Bool) -> Void) {
    guard apply.plugins.info(id).available else { return done(false) }
    apply.setPlugin(id, on)
    done(apply.plugins.isOn(id) == on)
  }

  /// Kanał „wpisz do terminala” do kart Terminal.app: ta sama droga zapisu co wiersz okna
  /// (`SettingsApply.setTerminalAppSend`); wynik z odpowiedzi usługi (brak pola rozstrzyga odczyt po zmianie).
  private func terminalApp(_ on: Bool, _ done: @escaping (Bool) -> Void) {
    apply.setTerminalAppSend(on) { v in done(v == on) }
  }

  private func models(_ p: ModelsPatch, _ done: @escaping (Bool) -> Void) {
    apply.setModels(p) { _, ok in done(ok) }
  }

  /// Strażnik wejścia (ten sam, który rysuje linię zdrowia strony).
  var entrance: () -> MultiplayerServeGuard = { EntranceBox.shared.entrance }

  /// Najdłużej czeka `reach` na stan strażnika po kliknięciu karty: ten sam budżet co włączenie
  /// Other Macs, żeby karta (`AgentCopy.askSeconds`) i czekanie zmieściły się w terminie `app.do` (`doDeadline`).
  static let reachLimit: TimeInterval = AgentMultiplayerConfirm.limit
  /// Co ile sprawdza stan modelu.
  static let reachEvery: TimeInterval = 0.5

  /// `reach on` / `reach off` (nazwa operacji polecenia `modularos` bez zmian). `on` zdejmuje znacznik
  /// `multiplayer.serveGuardOff` i szturcha strażnika: wynik po jego odczycie. `off` zapisuje znacznik i zdejmuje port
  /// 8443 (jedyna droga, żeby wejście stało zamknięte przy włączonym dodatku): wynik po poleceniu. Najwyżej
  /// `reachLimit`.
  private func reach(_ on: Bool, _ done: @escaping (Bool) -> Void) {
    guard !TestRun.isActive else { return done(false) }
    let e = entrance()
    e.hold(closed: !on)
    var left = Int((Self.reachLimit / Self.reachEvery).rounded(.down))
    func poll() {
      if on {
        switch e.health {
        case .reachable: return done(true)
        case .tailscaleMissing, .needsLogin, .foreign, .failed, .unknown, .off, .closed: return done(false)
        case .checking, .fixing: break
        }
      } else {
        switch e.serve.state {
        case .off, .idle: return done(true)
        case .failed: return done(false)
        case .working, .on: break
        }
      }
      left -= 1
      guard left > 0 else { return done(false) }
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.reachEvery, execute: poll)
    }
    poll()
  }

}
