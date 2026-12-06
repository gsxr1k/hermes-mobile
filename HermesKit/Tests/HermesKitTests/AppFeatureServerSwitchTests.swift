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

  // MARK: Switch flow (Task 3.4)

  @Test func switchToSavedServerTearsDownProbesAndLands() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        liveChat: ChatFeature.State(connection: ultraConnection, resumeStoredID: "s1"),
        serverSwitcher: ServerSwitcherFeature.State(
          servers: [fixture.ultra, fixture.max], activeServerID: "ultra"
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
      $0.date = .constant(Date(timeIntervalSince1970: 0))
      $0.hermesREST.validateConnection = { @Sendable _ in }  // Max answers fine
    }
    await store.send(.serverSwitcher(.presented(.delegate(.switchRequested(id: "max"))))) {
      $0.serverSwitcher = nil
      $0.autoConnecting = true
      $0.home = nil
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    // The slot's teardown chain (persist → teardown → clear), then the probe outcome.
    await store.receive(\.liveChat.persistNow)
    await store.receive(\.liveChat.teardown)
    await store.receive(\.clearLiveChat) {
      $0.liveChat = nil
    }
    await store.receive(\.switchProbeSucceeded) {
      $0.autoConnecting = false
      $0.home = SessionListFeature.State(connection: maxConnection)
    }
    await store.finish()
    #expect(fixture.prefs.loadActiveServerID() == "max")
    #expect(fixture.prefs.loadServerURL() == Self.maxURL.absoluteString)
    // Ultra's session was backed up before the slot swap; the slot now holds Max's.
    #expect(fixture.keychain.loadSessionForAccount(fixture.ultra.keychainAccount, HTTPCookieStorage()) == .token("ultra-tok"))
    #expect(fixture.keychain.loadSession(HTTPCookieStorage()) == .token("max-tok"))
  }

  @Test func switchProbeRetryableFailureRaisesConnectionFailed() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        liveChat: ChatFeature.State(connection: ultraConnection, resumeStoredID: "s1"),
        serverSwitcher: ServerSwitcherFeature.State(
          servers: [fixture.ultra, fixture.max], activeServerID: "ultra"
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
      $0.date = .constant(Date(timeIntervalSince1970: 0))
      $0.hermesREST.validateConnection = { @Sendable _ in throw RESTError.unreachable }
    }
    await store.send(.serverSwitcher(.presented(.delegate(.switchRequested(id: "max"))))) {
      $0.serverSwitcher = nil
      $0.autoConnecting = true
      $0.home = nil
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.receive(\.liveChat.persistNow)
    await store.receive(\.liveChat.teardown)
    await store.receive(\.clearLiveChat) {
      $0.liveChat = nil
    }
    await store.receive(\.autoConnectFailed) {
      $0.autoConnecting = false
      $0.connectionFailed = ConnectionFailedFeature.State(
        connection: maxConnection,
        reason: .unreachable,
        details: "GET /api/sessions: no HTTP response"
      )
    }
    await store.finish()
    // The mirror pref followed the commitment; the active id has NOT moved (activation
    // happens on success only).
    #expect(fixture.prefs.loadServerURL() == Self.maxURL.absoluteString)
    #expect(fixture.prefs.loadActiveServerID() == "ultra")
  }

  @Test func switchProbeAuthFailureFallsBackToOnboarding() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        liveChat: ChatFeature.State(connection: ultraConnection, resumeStoredID: "s1"),
        serverSwitcher: ServerSwitcherFeature.State(
          servers: [fixture.ultra, fixture.max], activeServerID: "ultra"
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
      $0.date = .constant(Date(timeIntervalSince1970: 0))
      $0.hermesREST.validateConnection = { @Sendable _ in throw RESTError.unauthorized }
    }
    await store.send(.serverSwitcher(.presented(.delegate(.switchRequested(id: "max"))))) {
      $0.serverSwitcher = nil
      $0.autoConnecting = true
      $0.home = nil
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.receive(\.liveChat.persistNow)
    await store.receive(\.liveChat.teardown)
    await store.receive(\.clearLiveChat) {
      $0.liveChat = nil
    }
    await store.receive(\.autoConnectFailed) {
      $0.autoConnecting = false
      // The TestStore's stack-ID generator runs one generation ahead inside a `receive`
      // assertion, so pin the Server step to id 0 (same idiom as AppFeatureTests).
      var onboarding = ConnectionFeature.State()
      onboarding.prefilledToken = "max-tok"
      onboarding.prefilledTokenHost = ServerAddress(Self.maxURL.absoluteString)?.host
      onboarding.path[id: 0] = .server(
        ServerStep.State(addressText: Self.maxURL.absoluteString, autoProbe: true)
      )
      $0.onboarding = onboarding
    }
    await store.finish()
  }

  @Test func switchToSessionlessServerPresentsConnectSheet() async {
    let fixture = makeTwoServerFixture(maxHasBackup: false)
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        liveChat: ChatFeature.State(connection: ultraConnection, resumeStoredID: "s1"),
        serverSwitcher: ServerSwitcherFeature.State(
          servers: [fixture.ultra, fixture.max], activeServerID: "ultra"
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    }
    await store.send(.serverSwitcher(.presented(.delegate(.switchRequested(id: "max"))))) {
      $0.serverSwitcher = nil
      $0.autoConnecting = true
      $0.home = nil
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.receive(\.liveChat.persistNow)
    await store.receive(\.liveChat.teardown)
    await store.receive(\.clearLiveChat) {
      $0.liveChat = nil
    }
    await store.receive(\.switchTargetNeedsSignIn) {
      $0.autoConnecting = false
      $0.serverConnect = ServerConnectFeature.State(
        mode: .reconnect(serverID: "max", serverName: "Max"),
        addressText: Self.maxURL.absoluteString
      )
    }
    await store.finish()
  }

  // MARK: Connect-sheet activation (Task 3.5)

  @Test func connectAddModeCreatesAndActivatesServer() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        serverConnect: ServerConnectFeature.State(mode: .add)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    // Sign-in succeeded: the slot now holds the NEW server's validated session.
    let newURL = URL(string: "http://gamma.tailnet:9119")!
    let newConnection = ServerConnection(baseURL: newURL, token: "gamma-tok")
    try! fixture.keychain.saveSession(.token("gamma-tok"))
    await store.send(
      .serverConnect(.presented(.delegate(.connected(
        connection: newConnection, serverID: nil, suggestedName: "Gamma", colorIndex: 3
      ))))
    ) {
      $0.serverConnect = nil
      $0.serverSwitcher = nil
      $0.home = SessionListFeature.State(connection: newConnection)
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.finish()
    // The created entry carries the form's name/color and is active.
    let created = fixture.prefs.loadServers().first { $0.baseURLString == newURL.absoluteString }
    #expect(created?.name == "Gamma")
    #expect(created?.colorIndex == 3)
    #expect(fixture.prefs.loadActiveServerID() == created?.id)
    #expect(fixture.prefs.loadServerURL() == newURL.absoluteString)
    // The new server's backup is the fresh session; Ultra's backup survived (refreshed at
    // sheet presentation in production — here the fixture pre-stored nothing for Ultra's
    // account beyond the slot copy this test didn't run, so just assert Max is untouched).
    #expect(fixture.keychain.loadSessionForAccount(created!.keychainAccount, HTTPCookieStorage()) == .token("gamma-tok"))
  }

  @Test func connectAddModeMatchingExistingURLUpdatesInPlace() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        serverConnect: ServerConnectFeature.State(mode: .add, addressText: Self.maxURL.absoluteString)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    try! fixture.keychain.saveSession(.token("max-fresh"))
    await store.send(
      .serverConnect(.presented(.delegate(.connected(
        connection: maxConnection, serverID: nil, suggestedName: "Ignored", colorIndex: 5
      ))))
    ) {
      $0.serverConnect = nil
      $0.home = SessionListFeature.State(connection: maxConnection)
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.finish()
    // No duplicate entry; the existing Max keeps its name/color and becomes active.
    #expect(fixture.prefs.loadServers().count == 2)
    #expect(fixture.prefs.loadActiveServerID() == "max")
    #expect(fixture.prefs.loadServers().first { $0.id == "max" }?.name == "Max")
  }

  @Test func connectReconnectModeUpdatesAddressAndActivates() async {
    let fixture = makeTwoServerFixture(maxHasBackup: false)
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        serverConnect: ServerConnectFeature.State(
          mode: .reconnect(serverID: "max", serverName: "Max"),
          addressText: Self.maxURL.absoluteString
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    try! fixture.keychain.saveSession(.token("max-fresh"))
    await store.send(
      .serverConnect(.presented(.delegate(.connected(
        connection: maxConnection, serverID: "max", suggestedName: nil, colorIndex: nil
      ))))
    ) {
      $0.serverConnect = nil
      $0.home = SessionListFeature.State(connection: maxConnection)
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.finish()
    #expect(fixture.prefs.loadActiveServerID() == "max")
    #expect(fixture.keychain.loadSessionForAccount(fixture.max.keychainAccount, HTTPCookieStorage()) == .token("max-fresh"))
  }

  // MARK: Remove / rename (Task 3.6)

  @Test func removeInactiveServerUpdatesDirectoryAndSheet() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        serverSwitcher: ServerSwitcherFeature.State(
          servers: [fixture.ultra, fixture.max], activeServerID: "ultra"
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    await store.send(.serverSwitcher(.presented(.delegate(.removeRequested(id: "max"))))) {
      $0.serverSwitcher?.servers = [fixture.ultra] // the sheet stays open, list updated
    }
    await store.finish()
    #expect(fixture.prefs.loadServers().count == 1)
    #expect(fixture.keychain.loadSessionForAccount(fixture.max.keychainAccount, HTTPCookieStorage()) == nil)
    #expect(fixture.prefs.loadActiveServerID() == "ultra") // active untouched
  }

  @Test func removeActiveServerSwitchesToRemaining() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        serverSwitcher: ServerSwitcherFeature.State(
          servers: [fixture.ultra, fixture.max], activeServerID: "ultra"
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
      $0.hermesREST.validateConnection = { @Sendable _ in }
    }
    await store.send(.serverSwitcher(.presented(.delegate(.removeRequested(id: "ultra"))))) {
      $0.serverSwitcher = nil // the switch owns the screen now
      $0.autoConnecting = true
      $0.home = nil
      $0.path = .init()
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.receive(\.switchProbeSucceeded) {
      $0.autoConnecting = false
      $0.home = SessionListFeature.State(connection: maxConnection)
    }
    await store.finish()
    #expect(fixture.prefs.loadActiveServerID() == "max")
    #expect(fixture.prefs.loadServers().count == 1)
  }

  @Test func removeLastServerSignsOutCompletely() async {
    let ultra = Self.makeServer(id: "ultra", name: "Ultra", url: Self.ultraURL)
    let prefs = PreferencesClient.inMemory()
    prefs.saveServers([ultra])
    prefs.saveActiveServerID("ultra")
    prefs.saveServerURL(ultra.baseURLString)
    let keychain = KeychainClient.inMemory()
    try! keychain.saveSession(.token("ultra-tok"))
    try! keychain.saveSessionForAccount(ultra.keychainAccount, .token("ultra-tok"))
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        serverSwitcher: ServerSwitcherFeature.State(servers: [ultra], activeServerID: "ultra")
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = prefs
      $0.keychain = keychain
    }
    await store.send(.serverSwitcher(.presented(.delegate(.removeRequested(id: "ultra"))))) {
      $0.serverSwitcher = nil
      $0.path = .init()
      $0.liveChat = nil
      $0.home = nil
      $0.onboarding = .init()
      $0.pendingPushTap = nil
      $0.pendingPushTapServerURL = nil
      $0.pendingLaunchIntent = nil
      $0.pendingLaunchIntentServerURL = nil
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.finish()
    #expect(prefs.loadServers() == [])
    #expect(prefs.loadActiveServerID() == nil)
    #expect(prefs.loadServerURL() == nil)
    #expect(keychain.loadSession(HTTPCookieStorage()) == nil)
    #expect(keychain.loadSessionForAccount(ultra.keychainAccount, HTTPCookieStorage()) == nil)
  }

  @Test func renameUpdatesDirectorySheetAndPrefs() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(
        home: SessionListFeature.State(connection: ultraConnection),
        serverSwitcher: ServerSwitcherFeature.State(
          servers: [fixture.ultra, fixture.max], activeServerID: "ultra"
        )
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
    }
    await store.send(.serverSwitcher(.presented(.delegate(.renameRequested(id: "ultra", newName: "Studio"))))) {
      var updated = fixture.ultra
      updated.name = "Studio"
      $0.serverSwitcher?.servers = [updated, fixture.max]
    }
    await store.finish()
    #expect(fixture.prefs.loadServers().first { $0.id == "ultra" }?.name == "Studio")
  }

  // MARK: Logout paths (Task 3.7)

  @Test func logoutConfirmedWithTwoServersRemovesFailedAndSwitchesToOther() async {
    let fixture = makeTwoServerFixture(maxHasBackup: true)
    // Production state: Ultra's backup exists from the switch-away that led to Max's
    // retry screen (the fixture only stores the slot for Ultra).
    try! fixture.keychain.saveSessionForAccount(fixture.ultra.keychainAccount, .token("ultra-tok"))
    let failed = ConnectionFailedFeature.State(connection: maxConnection, reason: .unauthorized)
    let store = TestStore(
      initialState: AppFeature.State(connectionFailed: failed)
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
      $0.hermesREST.validateConnection = { @Sendable _ in }  // Ultra answers fine
    }
    await store.send(.connectionFailed(.delegate(.logoutConfirmed))) {
      $0.connectionFailed = nil
      $0.path = .init()
      $0.liveChat = nil
      $0.home = nil
      $0.onboarding = .init()
      $0.pendingPushTap = nil
      $0.pendingPushTapServerURL = nil
      $0.pendingLaunchIntent = nil
      $0.pendingLaunchIntentServerURL = nil
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
      $0.autoConnecting = true // beginSwitch for Ultra is already running
    }
    await store.receive(\.switchProbeSucceeded) {
      $0.autoConnecting = false
      $0.home = SessionListFeature.State(connection: ultraConnection)
    }
    await store.finish()
    // Max is gone; Ultra is active again.
    #expect(fixture.prefs.loadServers().count == 1)
    #expect(fixture.prefs.loadActiveServerID() == "ultra")
    #expect(fixture.keychain.loadSessionForAccount(fixture.max.keychainAccount, HTTPCookieStorage()) == nil)
  }

  @Test func fullSignOutClearsTheServerDirectory() async {
    let fixture = makeTwoServerFixture()
    let store = TestStore(
      initialState: AppFeature.State(home: SessionListFeature.State(connection: ultraConnection))
    ) {
      AppFeature()
    } withDependencies: {
      $0.preferences = fixture.prefs
      $0.keychain = fixture.keychain
    }
    // Settings "Sign out" — SettingsFeature already cleared the slot + prefs synchronously;
    // this handler owns the state teardown + the directory.
    await store.send(.home(.delegate(.disconnect))) {
      $0.path = .init()
      $0.liveChat = nil
      $0.home = nil
      $0.onboarding = .init()
      $0.pendingPushTap = nil
      $0.pendingPushTapServerURL = nil
      $0.pendingLaunchIntent = nil
      $0.pendingLaunchIntentServerURL = nil
      $0.pendingApprovalSessionIDs = []
      $0.pushFinishedSessionIDs = []
    }
    await store.finish()
    #expect(fixture.prefs.loadServers() == [])
    #expect(fixture.prefs.loadActiveServerID() == nil)
    #expect(fixture.keychain.loadSessionForAccount(fixture.ultra.keychainAccount, HTTPCookieStorage()) == nil)
    #expect(fixture.keychain.loadSessionForAccount(fixture.max.keychainAccount, HTTPCookieStorage()) == nil)
  }

  // MARK: Launch seeding (Task 3.8)

  @Test func launchSeedsDirectoryFromLegacyPrefBeforeProbing() async {
    let prefs = PreferencesClient.inMemory()
    prefs.saveServerURL("http://m5-max-jj.tail9d3f28.ts.net:9119")
    let keychain = KeychainClient.inMemory()
    try! keychain.saveSession(.token("tok"))
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.preferences = prefs
      $0.keychain = keychain
      $0.hermesREST.validateConnection = { @Sendable _ in }
    }
    store.exhaustivity = .off // observer streams; the contract is the seeding + landing
    await store.send(.task)
    await store.receive(\.autoConnectSucceeded)
    await store.finish()
    #expect(prefs.loadServers().count == 1)
    #expect(prefs.loadActiveServerID() == prefs.loadServers().first?.id)
  }
}
