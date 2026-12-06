import ComposableArchitecture
import HermesKit
import SnapshotTesting
import SwiftUI
import XCTest

@testable import HermesMobile

/// Snapshot coverage for the multi-server sheets: the switcher (pristine, one sessionless
/// row) and the connect form (add + reconnect modes). Sheets bring their own
/// `NavigationStack`; dark traits, whole-screen `deviceImage()` renders — the same idiom
/// as `AuthSnapshotTests`' re-auth sheet.
final class ServerSheetsSnapshotTests: SnapshotTestCase {
  private let ultra = SavedServer(
    id: "ultra", name: "Ultra", baseURLString: "http://ultra.tailnet:9119", colorIndex: 0
  )
  private let max = SavedServer(
    id: "max", name: "Max", baseURLString: "http://max.tailnet:9119", colorIndex: 1
  )

  func testServerSwitcher_pristine() {
    let store = Store(initialState: ServerSwitcherFeature.State(
      servers: [ultra, max], activeServerID: ultra.id, sessionlessIDs: []
    )) {
      ServerSwitcherFeature()
    }
    assertSnapshot(of: ServerSwitcherView(store: store), as: deviceImage())
  }

  func testServerSwitcher_sessionlessRow() {
    let store = Store(initialState: ServerSwitcherFeature.State(
      servers: [ultra, max], activeServerID: ultra.id, sessionlessIDs: [max.id]
    )) {
      ServerSwitcherFeature()
    }
    assertSnapshot(of: ServerSwitcherView(store: store), as: deviceImage())
  }

  func testServerConnect_add() {
    let store = Store(initialState: ServerConnectFeature.State(
      mode: .add, name: "Max", addressText: "max.tailnet"
    )) {
      ServerConnectFeature()
    }
    assertSnapshot(of: ServerConnectView(store: store), as: deviceImage())
  }

  func testServerConnect_reconnect() {
    let store = Store(initialState: ServerConnectFeature.State(
      mode: .reconnect(serverID: max.id, serverName: max.name),
      addressText: max.baseURLString
    )) {
      ServerConnectFeature()
    }
    assertSnapshot(of: ServerConnectView(store: store), as: deviceImage())
  }
}
