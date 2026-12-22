// Tryb tej kopii aplikacji i decyzja startu (pierwsze uruchomienie gotowej aplikacji z obrazu .dmg). Czyste funkcje bez
// procesów i bez AppKit.
//
// Tryb wynika WYŁĄCZNIE z paczki: `.readyApp`, gdy aplikacja leży w bundlu `.app`, a jej `BUILDINFO.json` niesie
// odcisk drzewa eksportu (`exportTree`, tylko `make-app.sh --przenosny` z `zbuduj-dmg.sh`). Obecność katalogu źródeł
// na dysku nie zmienia trybu: kopia z obrazu na Macu z klonem źródeł nadal jest gotową aplikacją, a kopia zbudowana ze
// źródeł bez klonu nadal jest budową ze źródeł.
//
// Start gotowej aplikacji (`ReadyAppStart.decide`): usługa (proces potomny aplikacji) rusza razem z nią. Przy
// instalacji ze źródeł na tym Macu najpierw jeden wybór („Use this app” / „Keep the source build”), a do tego czasu ta
// kopia nie startuje usługi i niczego nie przepina.
import Foundation

public enum InstallMode: String, Equatable, Sendable {
  /// Gotowa aplikacja z obrazu .dmg: bez kroków budowy, aktualizacje tylko przez Sparkle.
  case readyApp
  /// Aplikacja zbudowana na tym Macu ze źródeł (`start.sh`, `scripts/zbuduj.sh`) albo uruchomiona spoza bundla.
  case sourceBuild

  /// `isAppBundle`: rozszerzenie bundla to `.app`. `buildInfo`: odczyt `Contents/Resources/BUILDINFO.json`.
  public static func detect(isAppBundle: Bool, buildInfo: BuildInfoLoad) -> InstallMode {
    guard isAppBundle, let b = buildInfo.info, b.exportTree != nil else { return .sourceBuild }
    return .readyApp
  }
}

/// Co aplikacja robi z usługą przy starcie. Od 3.0 usługa rusza razem z aplikacją, bez osobnego gestu.
public enum ReadyAppStart: Equatable, Sendable {
  case normal
  /// Na tym Macu jest też budowa ze źródeł, a nikt jeszcze nie wybrał tej kopii: usługa nie startuje, a wiersz
  /// „Use this app” stoi przy wcięciu i w Settings › General.
  case chooseFirst

  public var startsService: Bool { self == .normal }

  public static func decide(mode: InstallMode, collision: SourceInstallCollision, choice: SourceInstallChoice?) -> ReadyAppStart {
    mode == .readyApp && collision.isPresent && choice != .useThisApp ? .chooseFirst : .normal
  }
}
