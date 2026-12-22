// Obserwacja `app.json` silnika: odczyt co 5 s, a zdarzenie katalogu tylko go przyspiesza. Kolejność startu silnika
// i aplikacji nie ma znaczenia: obserwator zakłada się od nowa, gdy katalog powstanie albo zmieni i-węzeł. Dysk czyta
// własna kolejka, wynik (nil = nie ma pliku) wraca na wątek główny.
import Foundation

public final class EngineWatch: @unchecked Sendable {
  public static let interval: TimeInterval = 5
  static let maxBytes = 1_048_576

  /// Katalog danych silnika (WP-3.0 §1).
  public static func directory(home: String = NSHomeDirectory()) -> URL {
    URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/modularos-engine", isDirectory: true)
  }

  private let dir: URL
  private let interval: TimeInterval
  private let onRead: (Data?) -> Void
  private let queue = DispatchQueue(label: "engine.watch", qos: .utility)
  private var timer: DispatchSourceTimer?
  private var source: DispatchSourceFileSystemObject?
  private var inode: UInt64?

  public init(dir: URL, interval: TimeInterval = EngineWatch.interval, onRead: @escaping (Data?) -> Void) {
    self.dir = dir
    self.interval = interval
    self.onRead = onRead
  }

  public func start() {
    queue.async { [self] in
      guard timer == nil else { return }
      let t = DispatchSource.makeTimerSource(queue: queue)
      t.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(200))
      t.setEventHandler { [weak self] in self?.tick() }
      timer = t
      t.resume()
    }
  }

  public func stop() {
    queue.async { [self] in
      timer?.cancel()
      timer = nil
      disarm()
    }
  }

  private func tick() {
    arm()
    let data = read()
    DispatchQueue.main.async { [weak self] in self?.onRead(data) }
  }

  private func read() -> Data? {
    let file = dir.appendingPathComponent("app.json").path
    guard let a = try? FileManager.default.attributesOfItem(atPath: file), a[.type] as? FileAttributeType == .typeRegular,
          let size = a[.size] as? Int, size <= Self.maxBytes else { return nil }
    return FileManager.default.contents(atPath: file)
  }

  private func arm() {
    let now = (try? FileManager.default.attributesOfItem(atPath: dir.path))?[.systemFileNumber] as? UInt64
    guard now != inode || source == nil else { return }
    disarm()
    guard let now else { return }
    let fd = open(dir.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
    s.setEventHandler { [weak self] in self?.tick() }
    s.setCancelHandler { close(fd) }
    source = s
    inode = now
    s.resume()
  }

  private func disarm() {
    source?.cancel()
    source = nil
    inode = nil
  }
}
