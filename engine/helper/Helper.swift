// modularOS helper. The only place a person's gesture is recorded.
// Usage: Helper notify|info|back <id>, Helper status, Helper check, Helper manage, Helper digest
// <item file>, or no arguments (launched by macOS when a notification is clicked). Everything shown
// is read from files by id. Gestures become files in the queue; the listener acts on them.
// No network, no keychain, no telemetry.
import AppKit
import CryptoKit
import UserNotifications

let env = ProcessInfo.processInfo.environment
// HOME first, like os.homedir() in the Node part, so a test HOME relocates everything.
let home = (env["HOME"].flatMap { $0.isEmpty ? nil : $0 }) ?? NSHomeDirectory()
let dataDir = home + "/Library/Application Support/modularos-engine"
let queueDir = dataDir + "/queue"
let inboxDir = home + "/modularos-superagent/inbox"
let toolPath = home + "/.local/bin/modularos"
let fm = FileManager.default

let isoFrac = ISO8601DateFormatter() // the form of JavaScript toISOString()
isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
let isoPlain = ISO8601DateFormatter()
func parseISO(_ s: String) -> Date? { isoFrac.date(from: s) ?? isoPlain.date(from: s) }
// The test clock counts only in a relocated HOME, as in the Node part (util.testing).
let testing = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } != home
func now() -> Date { (testing ? env["MODULAROS_TEST_NOW"].flatMap(parseISO) : nil) ?? Date() }

func validId(_ s: String?) -> String? {
    s.flatMap { $0.range(of: "^[0-9a-f]{12}$", options: .regularExpression) != nil ? $0 : nil }
}

func readJSON(_ path: String) -> Any? {
    fm.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) }
}

func str(_ d: [String: Any]?, _ k: String) -> String { d?[k] as? String ?? "" }

// Temporary file in the same folder, then rename(2): readers never see half a file.
@discardableResult
func atomicWrite(_ path: String, _ data: Data) -> Bool {
    let dir = (path as NSString).deletingLastPathComponent
    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true,
                            attributes: [.posixPermissions: 0o700])
    let tmp = dir + "/.tmp-\(getpid())-" + (path as NSString).lastPathComponent
    guard fm.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
    if rename(tmp, path) != 0 { unlink(tmp); return false }
    return true
}

// A gesture file: queue/<name>, holding the person's text or the time of the gesture.
func gesture(_ name: String, _ text: String? = nil) {
    atomicWrite(queueDir + "/" + name, Data((text ?? isoFrac.string(from: now())).utf8))
}

// For doctor and the app: helper.json in the data dir, for example {"notifications":"allowed","alertStyle":"banner"}.
// The style is the person's choice in System Settings; no program can change it.
@discardableResult
func report(_ s: UNNotificationSettings) -> Bool {
    let ok = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    let known = ok || s.authorizationStatus == .denied
    let style = !ok ? "null" : ["\"none\"", "\"banner\"", "\"alert\""][min(s.alertStyle.rawValue, 2)]
    atomicWrite(dataDir + "/helper.json", Data("{\"notifications\":\"\(ok ? "allowed" : known ? "denied" : "unknown")\",\"alertStyle\":\(style)}\n".utf8))
    return ok
}

func questionText(_ id: String) -> String {
    guard let s = try? String(contentsOfFile: inboxDir + "/\(id)/question.md", encoding: .utf8) else { return "" }
    var lines = s.components(separatedBy: "\n")
    if lines.last == "" { lines.removeLast() }
    if lines.first?.contains("[[modularos-generated]]") == true { lines.removeFirst() }
    if lines.first?.hasPrefix("<<<QUESTION") == true { lines.removeFirst() }
    if lines.last?.hasPrefix("QUESTION>>>") == true { lines.removeLast() }
    return lines.joined(separator: "\n")
}

// What the person approves, the same as digest() in src/tailnet.mjs: sha256 of the sha256 of each
// field, one per line. Computed from the item the window showed; written into <id>.send.
func hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
func digest(_ item: [String: Any]) -> String {
    let to = item["to"] as? [String: Any]
    let list = { (k: String) in (item[k] as? [String] ?? []).joined(separator: "\n") }
    let f = [str(item, "kind"), str(item, "re"), str(to, "node"), str(to, "login"), str(to, "name"), str(to, "device"),
             str(item, "text"), list("attachments"), list("attachmentSums")]
    return hex(Data(f.map { hex(Data($0.utf8)) }.joined(separator: "\n").utf8))
}
func sendGesture(_ id: String, _ item: [String: Any]) {
    gesture("\(id).send", isoFrac.string(from: now()) + " " + digest(item))
}

// Takes one exclusion out of exclusions.json ({"paths":[...]}). A file that does not parse is left alone.
func removeExclusion(_ path: String, _ gone: String) {
    guard var obj = readJSON(path) as? [String: Any], let paths = obj["paths"] as? [Any] else { return }
    obj["paths"] = paths.filter { ($0 as? String) != gone }
    if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) { atomicWrite(path, d) }
}

// The superagent's conversation about one question, file or answer; Process, no shell.
func openSession(_ id: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: toolPath)
    p.arguments = ["app", "open", id]
    p.environment = env.merging(["HOME": home]) { $1 }
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run(); p.waitUntilExit() } catch { NSLog("modularos helper: open failed") }
}

final class Helper: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSWindowDelegate {
    let mode: String
    let id: String?
    var window: NSWindow?
    var actions: [() -> Void] = []

    init(mode: String, id: String?) { self.mode = mode; self.id = id }

    func applicationDidFinishLaunching(_ n: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [],
            textInputButtonTitle: "Send", textInputPlaceholder: "Your own answer")
        let later = UNNotificationAction(identifier: "later", title: "Later", options: [])
        let accept = UNNotificationAction(identifier: "accept", title: "Accept", options: [])
        let again = UNNotificationAction(identifier: "again", title: "Send again", options: [])
        let notNow = UNNotificationAction(identifier: "not-now", title: "Not now", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "question", actions: [reply, later], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "offer", actions: [accept], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "back", actions: [again, notNow], intentIdentifiers: [], options: []),
        ])
        if mode.isEmpty || mode.hasPrefix("-") {
            // Started by a notification click: wait briefly for the response, then leave.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { exit(0) }
            return
        }
        if mode == "status" { return status(center, ask: true) }
        if mode == "check" { return status(center, ask: false) }
        if mode == "manage" { return manage() }
        guard let id = id else { fail("usage: Helper notify|info|back <id>") }
        switch mode {
        case "notify": notify(id)
        case "info": info(id)
        case "back": back(id)
        default: fail("unknown mode")
        }
    }

    func fail(_ msg: String) -> Never {
        FileHandle.standardError.write(Data("modularos helper: \(msg)\n".utf8))
        exit(1)
    }

    // MARK: notifications

    func post(_ ident: String, _ c: UNMutableNotificationContent) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { _, _ in
            center.getNotificationSettings { s in
                guard report(s) else { FileHandle.standardError.write(Data("notifications not allowed\n".utf8)); exit(3) }
                center.add(UNNotificationRequest(identifier: ident, content: c, trigger: nil)) { err in
                    exit(err == nil ? 0 : 1)
                }
            }
        }
    }

    func notify(_ id: String) {
        guard let meta = readJSON(inboxDir + "/\(id)/meta.json") as? [String: Any] else { fail("no question") }
        let from = meta["from"] as? [String: Any]
        let text = questionText(id).trimmingCharacters(in: .whitespacesAndNewlines)
        let c = UNMutableNotificationContent()
        c.title = "Question from " + (str(from, "name").isEmpty ? str(from, "login") : str(from, "name"))
        c.subtitle = "\(str(from, "login")), \(str(from, "device"))"
            + (meta["firstContact"] as? Bool == true ? " · first contact" : "")
        c.body = text.count > 120 ? String(text.prefix(120)) + "…" : text
        c.categoryIdentifier = "question"
        c.userInfo = ["id": id]
        post("q-" + id, c) // same identifier: a daily re-notification replaces the old one
    }

    func info(_ id: String) {
        guard let item = readJSON(queueDir + "/\(id).json") as? [String: Any] else { fail("no item") }
        let c = UNMutableNotificationContent()
        c.title = "modularOS"
        c.body = str(item, "note").isEmpty ? "Your message was not sent." : str(item, "note")
        c.categoryIdentifier = ["offer": "offer", "received": "file"][str(item, "state")] ?? "own"
        c.userInfo = ["id": id]
        post("i-" + id, c)
    }

    // Somebody who could not be reached for a day is back; everything for them goes out again with one click.
    func back(_ id: String) {
        guard let item = readJSON(queueDir + "/\(id).json") as? [String: Any] else { fail("no item") }
        let to = item["to"] as? [String: Any], n = waiting(id).count
        let c = UNMutableNotificationContent()
        c.title = (str(to, "name").isEmpty ? str(to, "device") : str(to, "name")) + " is back"
        c.body = "Not delivered: " + String(str(item, "text").prefix(120)) + (n > 1 ? " (and \(n - 1) more)" : "")
        c.categoryIdentifier = "back"
        c.userInfo = ["id": id]
        post("b-" + str(to, "node"), c)
    }

    // Everything undelivered to the same Mac as this item.
    func waiting(_ id: String) -> [(String, [String: Any])] {
        let all = ((try? fm.contentsOfDirectory(atPath: queueDir)) ?? []).compactMap { f -> (String, [String: Any])? in
            guard f.hasSuffix(".json"), let i = validId(String(f.dropLast(5))), let d = readJSON(queueDir + "/" + f) as? [String: Any] else { return nil }
            return str(d, "state") == "undelivered" ? (i, d) : nil
        }
        let node = { (d: [String: Any]) in str(d["to"] as? [String: Any], "node") }
        guard let me = all.first(where: { $0.0 == id }) else { return [] }
        return all.filter { node($0.1) == node(me.1) }
    }

    // ask: the first time, macOS shows its question. The background process only looks.
    func status(_ center: UNUserNotificationCenter, ask: Bool) {
        center.getNotificationSettings { s in
            if ask && s.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert]) { _, _ in self.status(center, ask: false) }
            } else {
                let ok = report(s)
                print(ok ? "allowed" : "not allowed")
                exit(ok ? 0 : 1)
            }
        }
    }

    func handle(_ r: UNNotificationResponse) {
        let c = r.notification.request.content
        guard let id = validId(c.userInfo["id"] as? String) else { return }
        switch (c.categoryIdentifier, r.actionIdentifier) {
        case ("question", UNNotificationDefaultActionIdentifier):
            gesture("\(id).open")
            openSession(id)
        case ("question", "reply"):
            let t = ((r as? UNTextInputNotificationResponse)?.userText ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { gesture("reply-\(id).txt", t) }
        case ("question", "later"):
            gesture("\(id).later")
        case ("offer", "accept"):
            gesture("\(id).accept")
        case ("file", UNNotificationDefaultActionIdentifier):
            if let item = readJSON(queueDir + "/\(id).json") as? [String: Any] {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: str(item, "path"))])
            }
        case ("back", "again"):
            for (i, item) in waiting(id) { sendGesture(i, item) }
        case ("offer", UNNotificationDefaultActionIdentifier), ("own", UNNotificationDefaultActionIdentifier), ("back", UNNotificationDefaultActionIdentifier):
            openSession(id)
        default:
            break
        }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                                withCompletionHandler h: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.handle(r)
            h()
            exit(0)
        }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void) {
        h([.banner, .list])
    }

    // MARK: the window

    // The one place an exclusion is taken away (plan R6): the person's Remove.
    func manage() {
        let exFile = dataDir + "/exclusions.json"
        let ex = (readJSON(exFile) as? [String: Any])?["paths"] as? [String] ?? []
        let rows: [(String, () -> Void)] = ex.map { p in ("Excluded: \(p)", { removeExclusion(exFile, p) }) }
        showWindow(header: rows.isEmpty ? "No exclusions." : "Exclusions. Remove takes one away.",
                   buttons: [("Close", { exit(0) })], rows: rows)
    }

    func showWindow(header: String, buttons: [(String, () -> Void)], rows: [(String, () -> Void)] = []) {
        // One window at a time: a second helper waits here until the first window is gone.
        let lock = open(dataDir + "/window.lock", O_CREAT | O_RDWR, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        NSApp.setActivationPolicy(.regular)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 480),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "modularOS"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentMinSize = NSSize(width: 460, height: 340)

        let head = NSTextField(wrappingLabelWithString: header)
        head.font = .boldSystemFont(ofSize: 14)
        var views: [NSView] = [head]

        // No key equivalents, no default button, no focus: Enter and space do nothing.
        actions = buttons.map { $0.1 } + rows.map { $0.1 }
        func button(_ title: String, _ tag: Int) -> NSButton {
            let btn = NSButton(title: title, target: self, action: #selector(press(_:)))
            btn.tag = tag
            btn.keyEquivalent = ""
            btn.refusesFirstResponder = true
            btn.isEnabled = false // a window that appears under a moving click gets no click
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { btn.isEnabled = true }
            return btn
        }
        views += rows.enumerated().map { i, r in NSStackView(views: [NSTextField(wrappingLabelWithString: r.0), button("Remove", buttons.count + i)]) }
        let row = NSStackView()
        row.setViews(buttons.enumerated().map { i, b in button(b.0, i) }, in: .trailing)
        views.append(row)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        w.contentView = content
        var cons = [stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                    stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                    stack.topAnchor.constraint(equalTo: content.topAnchor),
                    stack.bottomAnchor.constraint(equalTo: content.bottomAnchor)]
        cons += views.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32) }
        NSLayoutConstraint.activate(cons)

        w.level = .floating
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        NSApp.activate()
    }

    @objc func press(_ b: NSButton) {
        actions[b.tag]()
        b.title = "Removed" // manage: the window stays for the next Remove; Close ends it
        b.isEnabled = false
    }

    // Closing the window is not a gesture: nothing is written.
    func windowWillClose(_ n: Notification) { exit(0) }
}

let args = Array(CommandLine.arguments.dropFirst())
// digest <queue item file>: prints the digest and ends before any AppKit object exists (tests
// compare it with digest() in src/tailnet.mjs).
if args.first == "digest" {
    guard args.count == 2, let item = readJSON(args[1]) as? [String: Any] else { exit(1) }
    print(digest(item))
    exit(0)
}
let app = NSApplication.shared
let helper = Helper(mode: args.first ?? "", id: validId(args.count > 1 ? args[1] : nil))
app.delegate = helper
app.setActivationPolicy(.accessory)
app.run()
