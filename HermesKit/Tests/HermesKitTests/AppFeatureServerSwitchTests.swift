import ComposableArchitecture
import Foundation
import Testing

@testable import HermesKit

/// Multi-server: the saved-server directory, the switch flow, and the activation seams.
/// `.serialized` — several cases touch `HTTPCookieStorage.shared` via the switch swap
/// (same reason as `KeychainClientTests`).
@MainActor
@Suite(.serialized)
struct AppFeatureServerSwitchTests {
  static let ultraURL = URL(string: "http://ultra.tailnet:9119")!
  static let maxURL = URL(string: "http://max.tailnet:9119")!

  static func makeServer(id: String, name: String, url: URL, color: Int = 0) -> SavedServer {
    SavedServer(id: id, name: name, baseURLString: url.absoluteString, colorIndex: color)
  }

  // MARK: seedServerRegistryIfNeeded (unit level)

  @Test func seedCreatesEntryFromLegacyPref() {
    let prefs = PreferencesClient.inMemory()
    prefs.saveServerURL("http://m5-max-jj.tail9d3f28.ts.net:9119")
    let seeded = AppFeature.seedServerRegistryIfNeeded(preferences: prefs, id: "fixed-id")
    #expect(seeded?.id == "fixed-id")
    #expect(seeded?.name == "m5-max-jj") // MagicDNS FQDN → first label
    #expect(prefs.loadServers().count == 1)
    #expect(prefs.loadActiveServerID() == "fixed-id")
  }

  @Test func seedIsNoOpWhenDirectoryExists() {
    let prefs = PreferencesClient.inMemory()
    prefs.saveServerURL("http://ultra.tailnet:9119")
    prefs.saveServers([Self.makeServer(id: "existing", name: "Ultra", url: Self.ultraURL)])
    #expect(AppFeature.seedServerRegistryIfNeeded(preferences: prefs) == nil)
    #expect(prefs.loadServers().count == 1) // untouched
  }

  @Test func seedIsNoOpWithoutLegacyURL() {
    let prefs = PreferencesClient.inMemory()
    #expect(AppFeature.seedServerRegistryIfNeeded(preferences: prefs) == nil)
    #expect(prefs.loadServers() == [])
  }
}
