import Foundation

/// A Hermes server saved in the device's server directory (multi-server). Non-secret
/// metadata only — the server's session lives in a per-server Keychain backup account
/// (`keychainAccount`), while the single legacy Keychain slot ("session-token") always
/// holds the ACTIVE server's live session.
public struct SavedServer: Equatable, Sendable, Identifiable, Codable {
  /// Stable device-local identifier (UUID string for new entries). Entries are matched
  /// by URL, never re-created, so the id only ever needs to be stable + unique.
  public var id: String
  /// User-facing label ("Ultra", "Max"). Renamed from the switcher sheet.
  public var name: String
  /// The resolved base URL that answered at sign-in/probe time — including any `:9119`
  /// fallback — stored verbatim so switching never re-probes a bare host.
  public var baseURLString: String
  /// Index into the app target's `ServerAvatarPalette.colors` (mod `paletteCount`).
  public var colorIndex: Int

  public init(
    id: String = UUID().uuidString,
    name: String,
    baseURLString: String,
    colorIndex: Int = 0
  ) {
    self.id = id
    self.name = name
    self.baseURLString = baseURLString
    self.colorIndex = colorIndex
  }

  /// The Keychain account holding this server's backed-up session. The legacy account
  /// ("session-token") is the ACTIVE server's live slot, not a backup.
  public var keychainAccount: String { "session-token-\(id)" }

  /// The parsed base URL, or `nil` when the stored string is unusable.
  public var url: URL? { parseServerURL(baseURLString) }

  /// Avatar palette size (mirrors `ServerAvatarPalette.colors` in the app target).
  public static let paletteCount = 6

  /// Default display name for a freshly discovered server: IP literals keep the full
  /// host; dotted hostnames collapse to the first label (MagicDNS FQDN → machine name,
  /// "m5-max-jj.tail9d3f28.ts.net" → "m5-max-jj"); everything else keeps the host.
  /// The user renames from the switcher sheet — this is only the first-run default.
  public static func defaultName(forHost host: String) -> String {
    let trimmed = host.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return "Agent" }
    let isIPLiteral = trimmed.contains(":")
      || trimmed.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) })
    guard !isIPLiteral, let first = trimmed.split(separator: ".").first else { return trimmed }
    return String(first)
  }
}
