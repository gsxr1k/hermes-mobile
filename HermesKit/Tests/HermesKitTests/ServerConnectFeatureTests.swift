import ComposableArchitecture
import Foundation
import Testing

@testable import HermesKit

@MainActor
@Suite struct ServerConnectFeatureTests {
  let connection = ServerConnection(baseURL: URL(string: "http://mac:9119")!, token: "t")

  @Test func continuePushesServerStepWithTrimmedAddressAndAutoProbe() async {
    let store = TestStore(initialState: ServerConnectFeature.State(mode: .add, addressText: "  mac  ")) {
      ServerConnectFeature()
    }
    await store.send(.continueButtonTapped) {
      $0.connection.path = StackState([
        .server(ServerStep.State(addressText: "mac", autoProbe: true))
      ])
    }
  }

  @Test func continueIsNoOpWhileAddressInvalid() async {
    let store = TestStore(initialState: ServerConnectFeature.State(mode: .add, addressText: "http://")) {
      ServerConnectFeature()
    }
    await store.send(.continueButtonTapped)
  }

  @Test func connectedForwardsAddModeFormValues() async {
    let store = TestStore(
      initialState: ServerConnectFeature.State(mode: .add, name: " Max ", addressText: "mac", colorIndex: 4)
    ) {
      ServerConnectFeature()
    }
    await store.send(.connection(.delegate(.connected(connection))))
    // A delegate is emitted carrying the connection + the add-mode form values.
    await store.receive(
      \.delegate,
      .connected(connection: connection, serverID: nil, suggestedName: "Max", colorIndex: 4)
    )
  }

  @Test func connectedForwardsReconnectModeServerID() async {
    let state = ServerConnectFeature.State(
      mode: .reconnect(serverID: "max-id", serverName: "Max"),
      addressText: "http://max:9119"
    )
    let store = TestStore(initialState: state) {
      ServerConnectFeature()
    }
    await store.send(.connection(.delegate(.connected(connection))))
    await store.receive(
      \.delegate,
      .connected(connection: connection, serverID: "max-id", suggestedName: nil, colorIndex: nil)
    )
  }
}
