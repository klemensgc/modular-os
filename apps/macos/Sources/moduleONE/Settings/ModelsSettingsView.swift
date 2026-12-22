// Akcje sekcji Settings › models (wiersze: `SettingsRows.models`).
import MOCore

struct ModelsSettingsActions {
  /// Wybór modelu albo wysiłku z listy.
  var pick: (ModelsPane.Row, String) -> Void = { _, _ in }
  /// „Details” przy „Calls today” i powrót „‹ Models”.
  var showCalls: (Bool) -> Void = { _ in }
}
