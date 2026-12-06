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

  // MARK: Integration fixtures

  /// A two-server directory with Ultra active, both URLs resolved, Max's backup stored.
  /// Returns the injected clients so tests can assert their side effects afterwards.
  func makeTwoServerFixture(
    maxHasBackup: Bool = true,
    validate: @escaping @Sendable (ServerConnection) async throws -> Void = { _ in }
  ) -> (prefs: PreferencesClient, keychain: KeychainClient, ultra: SavedServer, max: SavedServer) {
    let ultra = Self.makeServer(id: "ultra", name: "Ultra", url: Self.ultraURL)
    let max = Self.makeServer(id: "max", name: "Max", url: Self.maxURL, color: 1)
    let prefs = PreferencesClient.inMemory()
    prefs.saveServers([ultra, max])
    prefs.saveActiveServerID(ultra.id)
    prefs.saveServerURL(ultra.baseURLString)
    let keychain = KeychainClient.inMemory()
    try! keychain.saveSession(.token("ultra-tok")) // the slot = Ultra's live session
    if maxHasBackup {
      try! keychain.saveSessionForAccount(max.keychainAccount, .token("max-tok"))
    }
    return (prefs, keychain, ultra, max)
  }

  var ultraConnection: ServerConnection {
    ServerConnection(baseURL: Self.ultraURL, token: "ultra-tok")
  }

  var maxConnection: ServerConnection {
    ServerConnection(baseURL: Self.maxURL, token: "max-tok")
  }

  // MARK: Presentation (Task 3.2)

  @Test func switcherPresentationSeedsBacksUpAndMarksSessionless() async {
    let fixture = makeTwoServerFixture(maxHasBackup: false)
    let store = TestStore(
      initialState: AppFeature.State(home: SessionListFeature.State(connection: ultraConnection))
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    await store.send(.home(.delegate(.serverSwitcherTapped))) {
      $0.serverSwitcher = ServerSwitcherFeature.State(
        servers: [fixture.ultra, fixture.max],
        activeServerID: "ultra",
        sessionlessIDs: ["max"]
      )
    }
    // The presentation refreshed Ultra's backup from the slot (idempotent here) and
    // never touched Max's (still absent).
    #expect(fixture.keychain.loadSessionForAccount(fixture.ultra.keychainAccount, HTTPCookieStorage()) == .token("ultra-tok"))
    #expect(fixture.keychain.loadSessionForAccount(fixture.max.keychainAccount, HTTPCookieStorage()) == nil)
    await store.finish()
  }

  @Test func switcherPresentationSeedsLegacyDirectory() async {
    let prefs = PreferencesClient.inMemory()
    prefs.saveServerURL("http://m5-max-jj.tail9d3f28.ts.net:9119")
    let keychain = KeychainClient.inMemory()
    let store = TestStore(
      initialState: AppFeature.State(home: SessionListFeature.State(connection: ultraConnection))
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = prefs
      $0.keychain = keychain
    }
    // The seeded entry's id is a fresh UUID, so the exact presented state can't be
    // asserted; the contract is the post-finish directory + presented list.
    store.exhaustivity = .off
    await store.send(.home(.delegate(.serverSwitcherTapped)))
    await store.finish()
    #expect(prefs.loadServers().count == 1)
    #expect(prefs.loadServers().first?.name == "m5-max-jj")
    #expect(prefs.loadActiveServerID() == prefs.loadServers().first?.id)
    #expect(store.state.serverSwitcher?.servers.count == 1)
  }

  // MARK: Landing-handler activation (Task 3.3)

  @Test func onboardingConnectedActivatesMatchedServer() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    // Sign-in into MAX succeeded; the slot now holds Max's fresh session.
    try! fixture.keychain.saveSession(.token("max-fresh"))
    await store.send(.onboarding(.delegate(.connected(maxConnection)))) {
      $0.home = SessionListFeature.State(connection: maxConnection)
    }
    await store.finish()
    #expect(fixture.prefs.loadActiveServerID() == "max")
    #expect(fixture.prefs.loadServerURL() == Self.maxURL.absoluteString)
    // Max's backup was refreshed from the slot (the fresh session, not the old backup).
    #expect(fixture.keychain.loadSessionForAccount(fixture.max.keychainAccount, HTTPCookieStorage()) == .token("max-fresh"))
    // Ultra's backup is untouched.
    #expect(fixture.keychain.loadSessionForAccount(fixture.ultra.keychainAccount, HTTPCookieStorage()) == nil)
  }

  @Test func autoConnectSucceededActivatesServer() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(autoConnecting: true)
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    await store.send(.autoConnectSucceeded(ultraConnection)) {
      $0.autoConnecting = false
      $0.home = SessionListFeature.State(connection: ultraConnection)
    }
    await store.finish()
    #expect(fixture.prefs.loadActiveServerID() == "ultra")
    #expect(fixture.keychain.loadSessionForAccount(fixture.ultra.keychainAccount, HTTPCookieStorage()) == .token("ultra-tok"))
  }
}
