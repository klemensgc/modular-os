// Proces potomny z wyjściem na żywo (WP-ENABLER §9 E2) na nieszkodliwych skryptach w `/private/tmp/mo-enabler-e2-<pid>/`:
// kawałki przychodzą przed końcem procesu, kod wyjścia, anulowanie (SIGTERM), SIGKILL po czasie łaski, gdy skrypt
// ignoruje SIGTERM, limit czasu, wnuk w tej samej grupie procesów też ginie, limit rozmiaru, brak pliku, katalog
// roboczy i środowisko tylko z podanych zmiennych.
import Darwin
import Foundation
@testable import MOCore
import Testing

/// Zbiera wynik `StreamingProcess` synchronicznie.
private final class Collected: @unchecked Sendable {
  let lock = NSLock()
  var out = Data()
  var err = Data()
  var chunks = 0
  var result: StreamingProcessResult?
  var firstChunkBeforeEnd = false
  let sem = DispatchSemaphore(value: 0)

  func chunk(_ c: StreamingChunk) {
    lock.lock(); defer { lock.unlock() }
    chunks += 1
    if result == nil { firstChunkBeforeEnd = true }
    switch c {
    case let .stdout(d): out.append(d)
    case let .stderr(d): err.append(d)
    }
  }
  func done(_ r: StreamingProcessResult) { lock.lock(); result = r; lock.unlock(); sem.signal() }
  func wait(_ s: Double = 15) -> StreamingProcessResult? {
    guard sem.wait(timeout: .now() + s) == .success else { return nil }
    lock.lock(); defer { lock.unlock() }
    return result
  }
  var stdout: String { lock.lock(); defer { lock.unlock() }; return String(decoding: out, as: UTF8.self) }
  var stderr: String { lock.lock(); defer { lock.unlock() }; return String(decoding: err, as: UTF8.self) }
}

private func script(_ dir: URL, _ name: String, _ body: String) throws -> String {
  let f = dir.appendingPathComponent(name)
  try Data(("#!/bin/bash\n" + body + "\n").utf8).write(to: f)
  chmod(f.path, 0o700)
  return f.path
}

private func spawn(_ exe: String, _ args: [String] = [], cwd: String, env: [String: String] = ["PATH": "/usr/bin:/bin"],
                   timeoutMs: Int = 10_000, maxOut: Int = 1 << 20, graceMs: Int = 3_000)
  -> (Collected, StreamingProcessHandle) {
  let c = Collected()
  let spec = StreamingProcessSpec(executable: exe, arguments: args, environment: env, cwd: cwd, timeoutMs: timeoutMs,
                                  maxStdoutBytes: maxOut, killGraceMs: graceMs)
  let h = StreamingProcess().start(spec, queue: DispatchQueue(label: "test.stream"),
                                   onChunk: { c.chunk($0) }, completion: { c.done($0) })
  return (c, h)
}

private func alive(_ pid: Int32) -> Bool { pid > 1 && Darwin.kill(pid, 0) == 0 }

/// Czeka (do `s` sekund), aż plik istnieje i ma treść.
private func setupTempDir(_ tag: String) -> URL {
  let d = URL(fileURLWithPath: "/private/tmp/mo-streaming-\(getpid())")
    .appendingPathComponent("\(tag)-\(UUID().uuidString.prefix(8))")
  try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
  return d
}

private func removeTempDir(_ d: URL) {
  guard d.path.hasPrefix("/private/tmp/mo-streaming-") else { return }
  try? FileManager.default.removeItem(at: d)
}

private func waitForFile(_ path: String, _ s: Double = 5) -> String? {
  let end = Date().addingTimeInterval(s)
  while Date() < end {
    if let t = try? String(contentsOfFile: path, encoding: .utf8), !t.isEmpty { return t }
    usleep(20_000)
  }
  return nil
}

@Suite(.serialized) struct StreamingProcessTests {
  @Test func wyjscieNaZywoIKod() throws {
    let dir = setupTempDir("sp")
    defer { removeTempDir(dir) }
    let s = try script(dir, "s.sh", """
    echo "one"
    echo "err line" >&2
    sleep 0.3
    printf 'two %s\\n' "$1"
    pwd
    echo "env:${SECRET:-none}:${PATH}"
    exit 7
    """)
    let (c, h) = spawn(s, ["arg with 'quote' $(x)"], cwd: dir.path)
    #expect(h.pid > 0)
    let r = try #require(c.wait())
    #expect(r.termination == .exited(7))
    #expect(!r.killed)
    #expect(c.stdout == "one\ntwo arg with 'quote' $(x)\n\(dir.path)\nenv:none:/usr/bin:/bin\n")
    #expect(c.stderr == "err line\n")
    #expect(c.firstChunkBeforeEnd)
    #expect(r.elapsedMs >= 250)
  }

  @Test func anulowanieSIGTERM() throws {
    let dir = setupTempDir("sp")
    defer { removeTempDir(dir) }
    let s = try script(dir, "s.sh", "echo started\nsleep 30")
    let (c, h) = spawn(s, cwd: dir.path)
    #expect(czekajAz { c.stdout.contains("started") })
    let t0 = Date()
    h.cancel()
    h.cancel()                                                        // powtórzenie nic nie psuje
    let r = try #require(c.wait())
    #expect(r.termination == .failed(.cancelled))
    #expect(Date().timeIntervalSince(t0) < 2.5)                       // SIGTERM wystarczył, bez czekania na SIGKILL
  }

  @Test func sigkillPoCzasieLaski() throws {
    let dir = setupTempDir("sp")
    defer { removeTempDir(dir) }
    let s = try script(dir, "s.sh", "trap '' TERM\necho started\nwhile true; do sleep 0.1; done")
    let (c, h) = spawn(s, cwd: dir.path, graceMs: 400)
    #expect(czekajAz { c.stdout.contains("started") })
    let t0 = Date()
    h.cancel()
    let r = try #require(c.wait())
    #expect(r.termination == .failed(.cancelled))
    #expect(r.killed)
    #expect(Date().timeIntervalSince(t0) >= 0.35)
  }

  @Test func limitCzasuIWnukWGrupie() throws {
    let dir = setupTempDir("sp")
    defer { removeTempDir(dir) }
    let pidFile = dir.appendingPathComponent("wnuk.pid").path
    let s = try script(dir, "s.sh", "sleep 30 &\necho $! > '\(pidFile)'\nwait")
    let (c, _) = spawn(s, cwd: dir.path, timeoutMs: 3_000)  // zapas na start bash przy pełnym obciążeniu testów
    let wnuk = Int32(try #require(waitForFile(pidFile)).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    #expect(alive(wnuk))
    let r = try #require(c.wait())
    #expect(r.termination == .failed(.timedOut))
    #expect(czekajAz { !alive(wnuk) })
  }

  @Test func limitRozmiaru() throws {
    let dir = setupTempDir("sp")
    defer { removeTempDir(dir) }
    let s = try script(dir, "s.sh", "while true; do echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; done")
    let (c, _) = spawn(s, cwd: dir.path, maxOut: 10_000)
    let r = try #require(c.wait())
    #expect(r.termination == .failed(.tooBig))
    #expect(r.killed)
    #expect(c.stdout.utf8.count == 10_000)
  }

  @Test func brakPlikuToBladStartu() throws {
    let (c, h) = spawn("/private/tmp/mo-enabler-e2-nie-ma/modularos-setup", cwd: "/private/tmp")
    let r = c.wait()
    #expect(r?.termination == .failed(.launchFailed(ENOENT)))
    #expect(h.pid == 0)
  }

  @Test func zakonczenieSygnalemSpozaNaszych() throws {
    let dir = setupTempDir("sp")
    defer { removeTempDir(dir) }
    let s = try script(dir, "s.sh", "kill -USR1 $$\nsleep 5")
    let (c, _) = spawn(s, cwd: dir.path)
    let r = try #require(c.wait())
    #expect(r.termination == .failed(.signaled(SIGUSR1)))
  }
}

/// Czeka do 5 s na warunek.
func czekajAz(_ s: Double = 5, _ cond: () -> Bool) -> Bool {
  let end = Date().addingTimeInterval(s)
  while Date() < end {
    if cond() { return true }
    usleep(20_000)
  }
  return cond()
}

// MARK: - klient silnika z atrapą
