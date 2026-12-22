// Raport diagnostyczny do schowka („Copy details for support” w oknie „Report a problem”): wiersze `StatusModel` i 400 ostatnich
// linii logu po redakcji (`LogTail`, `Redaction`: `~`, `<user>`, `<owner>`, sekrety, tytuły okien). Bez treści poleceń,
// transkrypcji, zrzutów i tytułów sesji; imię właściciela tylko jako `ownerNameSet`. Nic nie wysyła. Log bez ścieżek.
import AppKit
import MOCore

enum ReportExporter {
  /// Raport z bieżącego Stanu.
  static func make(_ model: StatusModel = .shared) -> DiagnosticReport {
    let paths = StatusModel.supervisor?.paths ?? AppConfig.paths
    let lines = LogTail.tail(files: [(.app, AppLog.path), (.daemon, paths.daemonLog), (.daemonStderr, paths.daemonStderrLog)])
    let redaction = Redaction(home: NSHomeDirectory(), userName: NSUserName(), ownerName: model.ownerNameForRedaction)
    let info = Bundle.main.infoDictionary ?? [:]
    return DiagnosticReport.make(rows: model.rows, log: lines, redaction: redaction,
                                 buildInfo: BuildInfoLoad.load(resourcesDirectory: Bundle.main.resourceURL),
                                 appVersion: info["CFBundleShortVersionString"] as? String,
                                 appBuild: info["CFBundleVersion"] as? String, projectCount: nil,
                                 generatedAt: Date().timeIntervalSince1970 * 1000)
  }

  /// Świeży odczyt i raport w schowku.
  static func copy(_ model: StatusModel = .shared, done: @escaping () -> Void = {}) {
    model.refresh {
      let r = make(model)
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(r.text(), forType: .string)
      log("raport skopiowany (\(r.rows.count) wierszy, \(r.log.count) linii logu)")
      done()
    }
  }
}
