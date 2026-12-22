// Wygenerowane przez core/packages/daemon/scripts/gen-agent-ops-swift.mjs z core/packages/shared/agent/operations.json.
// Nie edytuj ręcznie: zmień listę i uruchom generator (test usługi sprawdza świeżość: --check).
import Foundation

/// Klucz operacji polecenia `modularos-app`. Klucz nie zmienia się po wydaniu.
public enum AgentOpKey: String, CaseIterable, Sendable {
  case notchWidget = "notch.widget"
  case notchDots = "notch.dots"
  case notchLayout = "notch.layout"
  case notchUnpinAll = "notch.unpin-all"
  case notchSound = "notch.sound"
  case notchInterruptAfter = "notch.interrupt-after"
  case notchBanners = "notch.banners"
  case notchWelcomeBack = "notch.welcome-back"
  case sessionPinned = "session.pinned"
  case sessionHidden = "session.hidden"
  case sessionPlace = "session.place"
  case listClearFinished = "list.clear-finished"
  case listShowHidden = "list.show-hidden"
  case plusAddFolder = "plus.add-folder"
  case agentsMayChange = "agents.may-change"
  case agentsHooks = "agents.hooks"
  case agentsTerminalApp = "agents.terminal-app"
  case modelsReadingModel = "models.reading-model"
  case modelsReadingEffort = "models.reading-effort"
  case modelsCallsToday = "models.calls-today"
  case macClaudeCode = "mac.claude-code"
  case macCodex = "mac.codex"
  case macObsidian = "mac.obsidian"
  case macObsidianPlugin = "mac.obsidian-plugin"
  case macTerminalControl = "mac.terminal-control"
  case macTerminal = "mac.terminal"
  case macIterm = "mac.iterm"
  case macWarp = "mac.warp"
  case macGhostty = "mac.ghostty"
  case macVscode = "mac.vscode"
  case macCursor = "mac.cursor"
  case macClaudeApp = "mac.claude-app"
  case macCodexApp = "mac.codex-app"
  case macSessionsTerminal = "mac.sessions.terminal"
  case macSessionsObsidian = "mac.sessions.obsidian"
  case macSessionsClaudeApp = "mac.sessions.claude-app"
  case macSessionsCodexApp = "mac.sessions.codex-app"
  case macSessionsOther = "mac.sessions.other"
  case pluginsCodex = "plugins.codex"
  case pluginsPhone = "plugins.phone"
  case pluginsOtherMacs = "plugins.other-macs"
  case pluginsVoice = "plugins.voice"
  case pluginsDictation = "plugins.dictation"
  case pluginsObsidian = "plugins.obsidian"
  case pluginsSecrets = "plugins.secrets"
  case pluginsGlauka = "plugins.glauka"
  case glaukaShowShortcut = "glauka.show-shortcut"
  case glaukaWriteShortcut = "glauka.write-shortcut"
  case glaukaNeverSendImages = "glauka.never-send-images"
  case glaukaHideFromSharing = "glauka.hide-from-sharing"
  case glaukaComments = "glauka.comments"
  case voiceVoice = "voice.voice"
  case voiceKey = "voice.key"
  case voiceKeepListening = "voice.keep-listening"
  case voiceJournal = "voice.journal"
  case voiceSpeechModel = "voice.speech-model"
  case voiceTest = "voice.test"
  case remoteAccess = "remote.access"
  case remotePush = "remote.push"
  case remotePrivateNetworkOnly = "remote.private-network-only"
  case remotePassword = "remote.password"
  case remoteAddress = "remote.address"
  case remoteUnlock = "remote.unlock"
  case remoteApproveDevice = "remote.approve-device"
  case remoteReset = "remote.reset"
  case remoteStatus = "remote.status"
  case multiplayerOn = "multiplayer.on"
  case multiplayerOwnControl = "multiplayer.own-control"
  case multiplayerAcceptRequests = "multiplayer.accept-requests"
  case multiplayerReach = "multiplayer.reach"
  case multiplayerTailscale = "multiplayer.tailscale"
  case multiplayerListening = "multiplayer.listening"
  case multiplayerMacsPaired = "multiplayer.macs.paired"
  case multiplayerMacsWaitingForYou = "multiplayer.macs.waiting-for-you"
  case multiplayerMacsCompareCode = "multiplayer.macs.compare-code"
  case multiplayerMacsWaitingForThem = "multiplayer.macs.waiting-for-them"
  case multiplayerMacsPaused = "multiplayer.macs.paused"
  case multiplayerPair = "multiplayer.pair"
  case multiplayerConfirm = "multiplayer.confirm"
  case multiplayerReset = "multiplayer.reset"
  case multiplayerNearby = "multiplayer.nearby"
  case multiplayerNewKey = "multiplayer.new-key"
  case multiplayerTrustNewKey = "multiplayer.trust-new-key"
  case multiplayerTailscaleIdentity = "multiplayer.tailscale-identity"
  case generalOpenAtLogin = "general.open-at-login"
  case generalLanguage = "general.language"
  case ownerName = "owner.name"
  case generalKeyboardHints = "general.keyboard-hints"
  case generalMode = "general.mode"
  case generalRestart = "general.restart"
  case deviceConnected = "device.connected"
  case deviceDriver = "device.driver"
  case deviceInputMonitoring = "device.input-monitoring"
  case deviceDisconnect = "device.disconnect"
  case updateCheck = "update.check"
  case updateInstall = "update.install"
  case updateBackground = "update.background"
  case updatePrevious = "update.previous"
  case reports = "reports"
  case reportsInstallId = "reports.install-id"
  case reportsResetId = "reports.reset-id"
  case aboutReport = "about.report"
}

public enum AgentOpKind: String, Sendable { case set, `do`, status }
public enum AgentOpType: String, Sendable { case `enum`, int, text }
/// `local` od razu; `exposes` po kliknięciu pytania aplikacji; `secret` tylko „set / not set”; `person-only` tylko
/// odczyt i ekran do otwarcia.
public enum AgentOpClass: String, Sendable { case local, exposes, secret, personOnly = "person-only" }
/// Jak wartość wychodzi: `personal` tylko przez jawne `get KEY`, `secret` nigdy.
public enum AgentOpValueKind: String, Sendable { case plain, personal, secret }

public struct AgentOpSpec: Equatable, Sendable {
  public let key: AgentOpKey
  public let kind: AgentOpKind
  public let type: AgentOpType?
  public let values: [String]
  public let min: Int?
  public let max: Int?
  public let pattern: String?
  public let page: String
  public let label: String
  public let opClass: AgentOpClass
  /// Wartości wymagające pytania aplikacji; pusta lista przy `exposes` = każda wartość.
  public let exposesWhen: [String]
  /// Wartości dla wołającego z agentem; pusta lista = wszystkie z `values`.
  public let agentValues: [String]
  public let card: String?
  public let button: String?
  public let value: AgentOpValueKind
  public let show: String?

  /// Zmiana na `value` wymaga kliknięcia w pytanie aplikacji.
  public func needsAsk(_ value: String) -> Bool {
    opClass == .exposes && (exposesWhen.isEmpty || exposesWhen.contains(value))
  }
}

public enum AgentOperations {
  public static let schema = 1
  /// Strony: id → droga w aplikacji.
  public static let pages: [String: [String]] = [
    "notch": ["Settings…", "Notch"],
    "notifications": ["Settings…", "Notifications"],
    "session": ["Notch"],
    "plus": ["Notch", "+"],
    "agents": ["Settings…", "Agents"],
    "plugins": ["Settings…", "Plugins"],
    "glauka": ["Settings…", "Plugins", "Owl"],
    "voice": ["Settings…", "Plugins", "Voice"],
    "phone": ["Settings…", "Plugins", "Phone"],
    "other-macs": ["Settings…", "Plugins", "Other Macs"],
    "general": ["Settings…", "General"],
    "about": ["Settings…", "About"],
  ]
  /// Ekrany, które `modularos-app show` może otworzyć.
  public static let screens: [String] = ["notch", "notifications", "agents", "plugins", "glauka", "voice", "phone", "other-macs", "general", "about", "tailscale", "add-folder", "report"]
  public static let specs: [AgentOpKey: AgentOpSpec] = [
    .notchWidget: AgentOpSpec(
      key: .notchWidget, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "notch", label: "widget in the notch",
      opClass: .exposes, exposesWhen: ["off"], agentValues: [],
      card: "The notch widget turns off. Questions from modularOS and Allow cards stop showing at the top of the screen.", button: "Turn off", value: .plain, show: nil),
    .notchDots: AgentOpSpec(
      key: .notchDots, kind: .set, type: .`enum`, values: ["auto", "obsidian-tabs", "projects", "agents"],
      min: nil, max: nil, pattern: nil, page: "notch", label: "dots show",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .notchLayout: AgentOpSpec(
      key: .notchLayout, kind: .set, type: .`enum`, values: ["dots-following", "following-dots"],
      min: nil, max: nil, pattern: nil, page: "notch", label: "sides of the notch",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .notchUnpinAll: AgentOpSpec(
      key: .notchUnpinAll, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "notch", label: "Pinned agents",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .notchSound: AgentOpSpec(
      key: .notchSound, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "notifications", label: "sound when an agent needs you",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .notchInterruptAfter: AgentOpSpec(
      key: .notchInterruptAfter, kind: .set, type: .`enum`, values: ["0", "30", "60", "120", "300"],
      min: nil, max: nil, pattern: nil, page: "notifications", label: "interrupt after",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .notchBanners: AgentOpSpec(
      key: .notchBanners, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "notifications", label: "banners",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .notchWelcomeBack: AgentOpSpec(
      key: .notchWelcomeBack, kind: .set, type: .`enum`, values: ["0", "300", "900"],
      min: nil, max: nil, pattern: nil, page: "notifications", label: "welcome-back summary",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .sessionPinned: AgentOpSpec(
      key: .sessionPinned, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "session", label: "Pinned",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .sessionHidden: AgentOpSpec(
      key: .sessionHidden, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "session", label: "Hide",
      opClass: .local, exposesWhen: [], agentValues: ["off"],
      card: nil, button: nil, value: .plain, show: nil),
    .sessionPlace: AgentOpSpec(
      key: .sessionPlace, kind: .status, type: .`enum`, values: ["on-list", "under-others/list-full", "under-others/list-open", "under-others/hidden", "under-others/quiet", "under-others/not-a-card", "under-others/other-project", "closed-by-person", "not-listed"],
      min: nil, max: nil, pattern: nil, page: "session", label: "Place in the list",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .listClearFinished: AgentOpSpec(
      key: .listClearFinished, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "session", label: "clear finished",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .listShowHidden: AgentOpSpec(
      key: .listShowHidden, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "session", label: "Show",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .plusAddFolder: AgentOpSpec(
      key: .plusAddFolder, kind: .status, type: .`enum`, values: ["none", "waiting", "added", "cancelled", "failed"],
      min: nil, max: nil, pattern: nil, page: "plus", label: "Choose folder…",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "add-folder"),
    .agentsMayChange: AgentOpSpec(
      key: .agentsMayChange, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "agents", label: "Let agents change modularOS",
      opClass: .local, exposesWhen: [], agentValues: ["off"],
      card: nil, button: nil, value: .plain, show: nil),
    .agentsHooks: AgentOpSpec(
      key: .agentsHooks, kind: .status, type: .`enum`, values: ["connected", "outdated", "not installed"],
      min: nil, max: nil, pattern: nil, page: "agents", label: "Hooks",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "agents"),
    .agentsTerminalApp: AgentOpSpec(
      key: .agentsTerminalApp, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "agents", label: "Type into Terminal.app windows",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "modularOS can add prompts to sessions that already run in Terminal.app windows, for example from the owl or from your other Mac.", button: "Turn on", value: .plain, show: nil),
    .modelsReadingModel: AgentOpSpec(
      key: .modelsReadingModel, kind: .set, type: .`enum`, values: ["haiku", "sonnet", "opus"],
      min: nil, max: nil, pattern: nil, page: "agents", label: "reading model",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .modelsReadingEffort: AgentOpSpec(
      key: .modelsReadingEffort, kind: .set, type: .`enum`, values: ["low", "medium", "high"],
      min: nil, max: nil, pattern: nil, page: "agents", label: "reading effort",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .modelsCallsToday: AgentOpSpec(
      key: .modelsCallsToday, kind: .status, type: .int, values: [],
      min: nil, max: nil, pattern: nil, page: "agents", label: "calls today",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macClaudeCode: AgentOpSpec(
      key: .macClaudeCode, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Claude Code",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macCodex: AgentOpSpec(
      key: .macCodex, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Codex",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macObsidian: AgentOpSpec(
      key: .macObsidian, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Obsidian",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macObsidianPlugin: AgentOpSpec(
      key: .macObsidianPlugin, kind: .status, type: .`enum`, values: ["connected", "not connected"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Obsidian plugin",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macTerminalControl: AgentOpSpec(
      key: .macTerminalControl, kind: .status, type: .`enum`, values: ["allowed", "not allowed", "not asked"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Jump to terminal",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "general"),
    .macTerminal: AgentOpSpec(
      key: .macTerminal, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Terminal",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macIterm: AgentOpSpec(
      key: .macIterm, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "iTerm",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macWarp: AgentOpSpec(
      key: .macWarp, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Warp",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macGhostty: AgentOpSpec(
      key: .macGhostty, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Ghostty",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macVscode: AgentOpSpec(
      key: .macVscode, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "VS Code",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macCursor: AgentOpSpec(
      key: .macCursor, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Cursor",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macClaudeApp: AgentOpSpec(
      key: .macClaudeApp, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Claude app",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macCodexApp: AgentOpSpec(
      key: .macCodexApp, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Codex app",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macSessionsTerminal: AgentOpSpec(
      key: .macSessionsTerminal, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "general", label: "Sessions in a terminal",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macSessionsObsidian: AgentOpSpec(
      key: .macSessionsObsidian, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "general", label: "Sessions in Obsidian",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macSessionsClaudeApp: AgentOpSpec(
      key: .macSessionsClaudeApp, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "general", label: "Sessions in the Claude app",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macSessionsCodexApp: AgentOpSpec(
      key: .macSessionsCodexApp, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "general", label: "Sessions in the Codex app",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .macSessionsOther: AgentOpSpec(
      key: .macSessionsOther, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "general", label: "Other sessions",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .pluginsCodex: AgentOpSpec(
      key: .pluginsCodex, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Codex",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .pluginsPhone: AgentOpSpec(
      key: .pluginsPhone, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Phone",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "Phone turns on. Remote access you set up before comes back, so a signed-in phone can prompt your agents.", button: "Turn on", value: .plain, show: nil),
    .pluginsOtherMacs: AgentOpSpec(
      key: .pluginsOtherMacs, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Other Macs",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .pluginsVoice: AgentOpSpec(
      key: .pluginsVoice, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Voice",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .pluginsDictation: AgentOpSpec(
      key: .pluginsDictation, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Dictation",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .pluginsObsidian: AgentOpSpec(
      key: .pluginsObsidian, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Obsidian",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .pluginsSecrets: AgentOpSpec(
      key: .pluginsSecrets, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Secrets",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "Secrets turns on. Agents can ask to use keys saved in Secrets, and access you allowed before works again until its time runs out. Each new request waits for your click.", button: "Turn on Secrets", value: .plain, show: nil),
    .pluginsGlauka: AgentOpSpec(
      key: .pluginsGlauka, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "plugins", label: "Owl",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "The owl turns on. What you write or say to it, and Look after your click, go to your superagent, on your Claude account.", button: "Turn on", value: .plain, show: nil),
    .glaukaShowShortcut: AgentOpSpec(
      key: .glaukaShowShortcut, kind: .set, type: .`enum`, values: ["default", "off"],
      min: nil, max: nil, pattern: nil, page: "glauka", label: "Show and hide shortcut",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .glaukaWriteShortcut: AgentOpSpec(
      key: .glaukaWriteShortcut, kind: .set, type: .`enum`, values: ["default", "off"],
      min: nil, max: nil, pattern: nil, page: "glauka", label: "Write shortcut",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .glaukaNeverSendImages: AgentOpSpec(
      key: .glaukaNeverSendImages, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "glauka", label: "never send images",
      opClass: .exposes, exposesWhen: ["off"], agentValues: [],
      card: "Look will give your superagent pictures of your screen: a copy on this Mac, deleted after a day.", button: "Send pictures", value: .plain, show: nil),
    .glaukaHideFromSharing: AgentOpSpec(
      key: .glaukaHideFromSharing, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "glauka", label: "hide from screen sharing",
      opClass: .exposes, exposesWhen: ["off"], agentValues: [],
      card: "The owl will show in screen sharing and recordings.", button: "Show", value: .plain, show: nil),
    .glaukaComments: AgentOpSpec(
      key: .glaukaComments, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "glauka", label: "comments after events",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .voiceVoice: AgentOpSpec(
      key: .voiceVoice, kind: .set, type: .`enum`, values: ["cloud", "mac", "off"],
      min: nil, max: nil, pattern: nil, page: "voice", label: "The owl's voice",
      opClass: .exposes, exposesWhen: ["cloud"], agentValues: [],
      card: "ElevenLabs will speak for the owl. The text of each reply goes to ElevenLabs.", button: "Use ElevenLabs", value: .plain, show: nil),
    .voiceKey: AgentOpSpec(
      key: .voiceKey, kind: .status, type: .`enum`, values: ["set", "not set"],
      min: nil, max: nil, pattern: nil, page: "voice", label: "ElevenLabs key",
      opClass: .secret, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .secret, show: nil),
    .voiceKeepListening: AgentOpSpec(
      key: .voiceKeepListening, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "voice", label: "keep listening after a reply",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .voiceJournal: AgentOpSpec(
      key: .voiceJournal, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "voice", label: "keep a work journal",
      opClass: .exposes, exposesWhen: ["off"], agentValues: [],
      card: "modularOS stops keeping a work journal on this Mac.", button: "Turn off", value: .plain, show: nil),
    .voiceSpeechModel: AgentOpSpec(
      key: .voiceSpeechModel, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "voice", label: "speech model",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .voiceTest: AgentOpSpec(
      key: .voiceTest, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "voice", label: "test voice",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .remoteAccess: AgentOpSpec(
      key: .remoteAccess, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "remote access",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "This opens a second door to modularOS. It still listens only on this Mac; your private network carries it to your phone. Anyone who signs in can answer and prompt your agents, which means running commands on this Mac. Nothing goes through our servers.", button: "Turn On", value: .plain, show: nil),
    .remotePush: AgentOpSpec(
      key: .remotePush, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "phone notifications",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "Your phone will get notifications from this Mac.", button: "Turn on", value: .plain, show: nil),
    .remotePrivateNetworkOnly: AgentOpSpec(
      key: .remotePrivateNetworkOnly, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "private network only",
      opClass: .exposes, exposesWhen: ["off"], agentValues: [],
      card: "Turning it off lets any network that reaches this Mac's address open the sign-in page.", button: "Turn off", value: .plain, show: nil),
    .remotePassword: AgentOpSpec(
      key: .remotePassword, kind: .status, type: .`enum`, values: ["set", "not set"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "password",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .secret, show: "phone"),
    .remoteAddress: AgentOpSpec(
      key: .remoteAddress, kind: .status, type: .`enum`, values: ["set", "not set"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "address",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .secret, show: "phone"),
    .remoteUnlock: AgentOpSpec(
      key: .remoteUnlock, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "phone", label: "sign-in locked",
      opClass: .exposes, exposesWhen: [], agentValues: [],
      card: "Unlocking lets anyone who reaches the sign-in page try passwords again.", button: "Unlock", value: .plain, show: nil),
    .remoteApproveDevice: AgentOpSpec(
      key: .remoteApproveDevice, kind: .status, type: .`enum`, values: ["waiting", "none"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "allow",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "phone"),
    .remoteReset: AgentOpSpec(
      key: .remoteReset, kind: .status, type: .`enum`, values: ["available", "none"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "reset remote access…",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "phone"),
    .remoteStatus: AgentOpSpec(
      key: .remoteStatus, kind: .status, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "phone", label: "Status",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerOn: AgentOpSpec(
      key: .multiplayerOn, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Turn on",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "This Mac will listen for your other Macs over Tailscale. Macs you paired before can reach it again.", button: "Turn on", value: .plain, show: nil),
    .multiplayerOwnControl: AgentOpSpec(
      key: .multiplayerOwnControl, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Prompts from your Macs",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "Prompts from your Macs that have a role will be typed straight into your agents' terminals here. No one is asked.", button: "Turn on", value: .plain, show: nil),
    .multiplayerAcceptRequests: AgentOpSpec(
      key: .multiplayerAcceptRequests, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "New Macs can ask to pair",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "Your other Macs will be able to ask to pair with this Mac.", button: "Turn on", value: .plain, show: nil),
    .multiplayerReach: AgentOpSpec(
      key: .multiplayerReach, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Reachable",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "Your paired Macs will be able to reach this Mac over Tailscale.", button: "Turn on", value: .plain, show: nil),
    .multiplayerTailscale: AgentOpSpec(
      key: .multiplayerTailscale, kind: .status, type: .`enum`, values: ["not installed", "installed", "needs sign-in", "connected"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Tailscale",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerListening: AgentOpSpec(
      key: .multiplayerListening, kind: .status, type: .`enum`, values: ["listening", "no address", "off"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Listening",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerMacsPaired: AgentOpSpec(
      key: .multiplayerMacsPaired, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "other-macs", label: "Your other Macs",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerMacsWaitingForYou: AgentOpSpec(
      key: .multiplayerMacsWaitingForYou, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "other-macs", label: "Your other Macs",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerMacsCompareCode: AgentOpSpec(
      key: .multiplayerMacsCompareCode, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "other-macs", label: "Your other Macs",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerMacsWaitingForThem: AgentOpSpec(
      key: .multiplayerMacsWaitingForThem, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "other-macs", label: "Your other Macs",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerMacsPaused: AgentOpSpec(
      key: .multiplayerMacsPaused, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "other-macs", label: "Your other Macs",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerPair: AgentOpSpec(
      key: .multiplayerPair, kind: .status, type: .`enum`, values: ["waiting", "none"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Pair a Mac",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "other-macs"),
    .multiplayerConfirm: AgentOpSpec(
      key: .multiplayerConfirm, kind: .status, type: .`enum`, values: ["waiting", "none"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "code",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "other-macs"),
    .multiplayerReset: AgentOpSpec(
      key: .multiplayerReset, kind: .status, type: .`enum`, values: ["none"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "reset key",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "other-macs"),
    .multiplayerNearby: AgentOpSpec(
      key: .multiplayerNearby, kind: .status, type: .int, values: [],
      min: 0, max: nil, pattern: nil, page: "other-macs", label: "Pair a Mac",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerNewKey: AgentOpSpec(
      key: .multiplayerNewKey, kind: .status, type: .`enum`, values: ["waiting", "none"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "key changed",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .multiplayerTrustNewKey: AgentOpSpec(
      key: .multiplayerTrustNewKey, kind: .status, type: .`enum`, values: ["waiting", "none"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Trust new key",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "other-macs"),
    .multiplayerTailscaleIdentity: AgentOpSpec(
      key: .multiplayerTailscaleIdentity, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "other-macs", label: "Confirm with Tailscale",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "Tailscale will confirm that the other Mac is yours. Trust new key and pairing then need one click, without comparing codes.", button: "Turn on", value: .plain, show: nil),
    .generalOpenAtLogin: AgentOpSpec(
      key: .generalOpenAtLogin, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "general", label: "open at login",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .generalLanguage: AgentOpSpec(
      key: .generalLanguage, kind: .set, type: .`enum`, values: ["en", "pl"],
      min: nil, max: nil, pattern: nil, page: "general", label: "language",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .ownerName: AgentOpSpec(
      key: .ownerName, kind: .set, type: .text, values: [],
      min: nil, max: 30, pattern: "^[\\p{L}][\\p{L} '’-]{0,29}$", page: "general", label: "your name",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .personal, show: nil),
    .generalKeyboardHints: AgentOpSpec(
      key: .generalKeyboardHints, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "general", label: "show keyboard hints",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .generalMode: AgentOpSpec(
      key: .generalMode, kind: .set, type: .`enum`, values: ["notch", "device", "board"],
      min: nil, max: nil, pattern: nil, page: "general", label: "mode",
      opClass: .exposes, exposesWhen: [], agentValues: [],
      card: "modularOS switches the mode. Switching to or from the device needs a restart.", button: "Switch", value: .plain, show: nil),
    .generalRestart: AgentOpSpec(
      key: .generalRestart, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "general", label: "restart to apply",
      opClass: .exposes, exposesWhen: [], agentValues: [],
      card: "modularOS restarts so the new mode starts. It asks first if agents are working.", button: "Restart", value: .plain, show: nil),
    .deviceConnected: AgentOpSpec(
      key: .deviceConnected, kind: .status, type: .`enum`, values: ["connected", "not connected"],
      min: nil, max: nil, pattern: nil, page: "general", label: "moduleONE",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .deviceDriver: AgentOpSpec(
      key: .deviceDriver, kind: .status, type: .`enum`, values: ["installed", "not installed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Display driver",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "general"),
    .deviceInputMonitoring: AgentOpSpec(
      key: .deviceInputMonitoring, kind: .status, type: .`enum`, values: ["allowed", "not allowed"],
      min: nil, max: nil, pattern: nil, page: "general", label: "Input Monitoring",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "general"),
    .deviceDisconnect: AgentOpSpec(
      key: .deviceDisconnect, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "general", label: "disconnect moduleONE",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .updateCheck: AgentOpSpec(
      key: .updateCheck, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "about", label: "updates",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .updateInstall: AgentOpSpec(
      key: .updateInstall, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "about", label: "updates",
      opClass: .exposes, exposesWhen: [], agentValues: [],
      card: "modularOS shows the ready update. It asks again before it restarts.", button: "Show update", value: .plain, show: nil),
    .updateBackground: AgentOpSpec(
      key: .updateBackground, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "about", label: "Prepare updates in the background",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .updatePrevious: AgentOpSpec(
      key: .updatePrevious, kind: .status, type: .`enum`, values: ["available", "none"],
      min: nil, max: nil, pattern: nil, page: "about", label: "previous version",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "about"),
    .reports: AgentOpSpec(
      key: .reports, kind: .set, type: .`enum`, values: ["on", "off"],
      min: nil, max: nil, pattern: nil, page: "about", label: "send usage and error reports",
      opClass: .exposes, exposesWhen: ["on"], agentValues: [],
      card: "modularOS will send usage and error reports to its authors. It never sends your prompts, your code, file names, paths, or the names of your machines and networks.", button: "Turn on", value: .plain, show: nil),
    .reportsInstallId: AgentOpSpec(
      key: .reportsInstallId, kind: .status, type: .`enum`, values: ["set", "not set"],
      min: nil, max: nil, pattern: nil, page: "about", label: "installation ID",
      opClass: .secret, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .secret, show: nil),
    .reportsResetId: AgentOpSpec(
      key: .reportsResetId, kind: .`do`, type: nil, values: [],
      min: nil, max: nil, pattern: nil, page: "about", label: "installation ID",
      opClass: .local, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: nil),
    .aboutReport: AgentOpSpec(
      key: .aboutReport, kind: .status, type: .`enum`, values: ["none"],
      min: nil, max: nil, pattern: nil, page: "about", label: "report a problem…",
      opClass: .personOnly, exposesWhen: [], agentValues: [],
      card: nil, button: nil, value: .plain, show: "report"),
  ]

  public static func spec(_ key: AgentOpKey) -> AgentOpSpec { specs[key]! }
}
