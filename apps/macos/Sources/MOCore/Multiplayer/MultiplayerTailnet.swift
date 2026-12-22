// Twoje Maki w tej samej sieci Tailscale. `MultiplayerNearby.candidates` czyta wynik `tailscale status --json` (ten sam
// jedyny odczyt co `TailscaleProbe`): Maki z macOS tego samego konta, bez tagów, nie wygasłe, pod `*.ts.net`, bez tego
// Maca. `TailscaleWhois` to drugi i ostatni odczyt Tailscale w aplikacji (`tailscale whois --json <ip>`), wyłącznie dla
// adresu z przestrzeni Tailscale; login z niego idzie do usługi jako `tsLogin`, a usługa dowodzi klucza pod adresem.
// Żadna funkcja tu nie uruchamia procesu ani nie pisze na dysk.
import Foundation

/// Mac tej samej sieci Tailscale z `status --json`.
public struct MPNearbyMac: Equatable, Sendable {
  /// Adres wejścia Multiplayera (`https://<DNSName>:8443`).
  public var address: String
  /// Nazwa Maca (`HostName`).
  public var macName: String
  /// Login Tailscale właściciela (mała litera); nil = brak wpisu.
  public var login: String?
  /// Pierwszy adres Tailscale (dla `whois`).
  public var ip: String?
  public var online: Bool

  public init(address: String, macName: String, login: String?, ip: String?, online: Bool = true) {
    self.address = address; self.macName = macName; self.login = login; self.ip = ip
    self.online = online
  }
}

public enum MultiplayerNearby {
  /// Najwięcej Maców w jednym pytaniu do usługi (`NEARBY_MAX`).
  public static let max = 16

  /// Kandydaci z `tailscale status --json`: macOS, to samo konto, bez tagów, nie wygasli, z adresem `*.ts.net`, bez tego
  /// Maca; najpierw te w sieci, potem po nazwie. Zły JSON = pusta lista.
  public static func candidates(fromStatusJSON d: Data) -> [MPNearbyMac] {
    guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
          let me = o["Self"] as? [String: Any] else { return [] }
    let users = o["User"] as? [String: Any] ?? [:]
    let selfUser = (me["UserID"] as? NSNumber)?.stringValue
    let selfAddress = (me["DNSName"] as? String).flatMap { MultiplayerFields.address(dnsName: $0) }
    var out: [MPNearbyMac] = []
    for case let p as [String: Any] in (o["Peer"] as? [String: Any] ?? [:]).values {
      guard (p["OS"] as? String)?.lowercased() == "macos",
            (p["Tags"] as? [Any] ?? []).isEmpty,
            p["Expired"] as? Bool != true,
            let dns = p["DNSName"] as? String,
            let address = MultiplayerFields.address(dnsName: dns), address != selfAddress else { continue }
      guard let uid = (p["UserID"] as? NSNumber)?.stringValue, uid == selfUser else { continue }
      let login = MultiplayerFields.login((users[uid] as? [String: Any])?["LoginName"] as? String)?.lowercased()
      let host = MultiplayerPane.clean((p["HostName"] as? String) ?? String(dns.split(separator: ".").first ?? ""))
      let ip = (p["TailscaleIPs"] as? [String])?.first { TailscaleWhois.isTailnetIP($0) }
      out.append(MPNearbyMac(address: address, macName: host.isEmpty ? "Mac" : host, login: login,
                             ip: ip, online: p["Online"] as? Bool ?? true))
    }
    out.sort { a, b in
      if a.online != b.online { return a.online }
      return a.macName.localizedCaseInsensitiveCompare(b.macName) == .orderedAscending
    }
    return Array(out.prefix(max))
  }

  /// Wiersz listy: Mac z odpowiedzią usługi i ze stanem pary tutaj.
  public struct Row: Equatable, Sendable {
    public enum State: Equatable, Sendable {
      /// modularOS z kluczem dowiedzionym pod adresem: „Pair”.
      case ready
      /// Starsza wersja modularOS (bez trasy klucza): najpierw aktualizacja tamtego Maca.
      case older
    }
    public var mac: MPNearbyMac
    public var state: State
  }

  /// Lista do pokazania: tylko Maki, które odpowiadają jako modularOS i nie mają tu pary (po adresie). Para usunięta
  /// znika z listy kontaktów, więc jej Mac wraca na tę listę i można go zaprosić od nowa.
  public static func rows(_ macs: [MPNearbyMac], answers: [MPNearbyAnswer], paired: Set<String>) -> [Row] {
    let byAddress = Dictionary(answers.map { ($0.address, $0.state) }, uniquingKeysWith: { a, _ in a })
    return macs.compactMap { m in
      if paired.contains(m.address) { return nil }
      switch byAddress[m.address] {
      case .modularos?: return Row(mac: m, state: .ready)
      case .older?: return Row(mac: m, state: .older)
      default: return nil
      }
    }
  }
}

/// `tailscale whois --json <ip>`: jedyne inne argumenty, z jakimi aplikacja woła Tailscale (obok `status --json`).
public enum TailscaleWhois {
  /// Argumenty dla adresu z przestrzeni Tailscale; nil dla każdego innego napisu (nic się nie uruchamia).
  public static func args(_ ip: String) -> [String]? { isTailnetIP(ip) ? ["whois", "--json", ip] : nil }

  /// 100.64.0.0/10 (IPv4 CGNAT Tailscale) albo fd7a:115c:a1e0::/48 (IPv6 Tailscale); tylko cyfry i separatory.
  public static func isTailnetIP(_ s: String) -> Bool {
    if s.isEmpty || s.count > 45 { return false }
    let parts = s.split(separator: ".", omittingEmptySubsequences: false)
    if parts.count == 4 {
      let n = parts.compactMap { p -> Int? in
        guard !p.isEmpty, p.count <= 3, p.allSatisfy(\.isASCII), p.allSatisfy(\.isNumber) else { return nil }
        return Int(p)
      }
      guard n.count == 4, n.allSatisfy({ $0 <= 255 }) else { return false }
      return n[0] == 100 && (64...127).contains(n[1])
    }
    let lower = s.lowercased()
    guard lower.allSatisfy({ $0.isASCII && ($0.isHexDigit || $0 == ":") }) else { return false }
    return lower.hasPrefix("fd7a:115c:a1e0:")
  }

  /// Login z wyniku `whois --json` (`UserProfile.LoginName`, mała litera); nil przy węźle z tagiem albo złym JSON-ie.
  public static func login(fromJSON d: Data) -> String? {
    guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
          let u = o["UserProfile"] as? [String: Any] else { return nil }
    if let node = o["Node"] as? [String: Any], !((node["Tags"] as? [Any]) ?? []).isEmpty { return nil }
    return MultiplayerFields.login(u["LoginName"] as? String)?.lowercased()
  }

  /// Ten sam człowiek: login z `whois` i login pary (bez wielkości liter); brak któregoś = nie.
  public static func same(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b, !a.isEmpty else { return false }
    return a.lowercased() == b.lowercased()
  }
}

extension TailscaleProbe {
  /// Surowy `status --json` (te same argumenty co `detect()`); blokuje do 3 s — poza wątkiem głównym.
  public func statusJSON() -> Data? {
    guard let bin = binary(),
          let r = runner.run(path: bin, args: Self.args, env: Self.environment(base: baseEnv), timeout: Self.timeout),
          r.status == 0 else { return nil }
    return r.out
  }

  /// Login Tailscale pod adresem `ip` (`whois --json`); nil = adres spoza Tailscale, brak programu albo odpowiedzi.
  /// Blokuje do 3 s — poza wątkiem głównym.
  public func whoisLogin(ip: String) -> String? {
    guard let args = TailscaleWhois.args(ip), let bin = binary(),
          let r = runner.run(path: bin, args: args, env: Self.environment(base: baseEnv), timeout: Self.timeout),
          r.status == 0 else { return nil }
    return TailscaleWhois.login(fromJSON: r.out)
  }
}

/// Flagi strony Other Macs (UserDefaults aplikacji).
public enum MultiplayerFlags {
  /// „Trust new key” i „Pair” jednym kliknięciem przez tożsamość Tailscale (`whois` + dowód klucza). Domyślnie wyłączone.
  public static let tailscaleIdentity = "multiplayer.tailscaleIdentity"
  /// Zdanie „Questions between people now go through your superagent.” już pokazane.
  public static let peopleRetiredSeen = "multiplayer.peopleRetiredSeen"

  public static func identityOn(_ s: FlagStorage) -> Bool { s.object(forKey: tailscaleIdentity) as? Bool ?? false }
  public static func setIdentity(_ on: Bool, _ s: FlagStorage) { s.set(on, forKey: tailscaleIdentity) }
}
