import ComposableArchitecture
import Foundation
import Testing

@testable import HermesKit

@MainActor
@Suite struct ServerSwitcherFeatureTests {
  static let ultra = SavedServer(id: "ultra", name: "Ultra", baseURLString: "http://ultra.tailnet:9119")
  static let max = SavedServer(id: "max", name: "Max", baseURLString: "http://max.tailnet:9119", colorIndex: 1)

  static func state(
    sessionless: Set<String> = []
  ) -> ServerSwitcherFeature.State {
    ServerSwitcherFeature.State(
      servers: [Self.ultra, Self.max], activeServerID: "ultra", sessionlessIDs: sessionless
    )
  }

  @Test func rowTappedOnActiveServerIsNoOp() async {
    let store = TestStore(initialState: Self.state()) {
      ServerSwitcherFeature()
    }
    await store.send(.rowTapped(id: "ultra"))
  }

  @Test func rowTappedOnReadyServerRequestsSwitch() async {
    let store = TestStore(initialState: Self.state()) {
      ServerSwitcherFeature()
    }
    await store.send(.rowTapped(id: "max"))
    await store.receive(\.delegate, .switchRequested(id: "max"))
  }

  @Test func rowTappedOnSessionlessServerRequestsSignIn() async {
    let store = TestStore(initialState: Self.state(sessionless: ["max"])) {
      ServerSwitcherFeature()
    }
    await store.send(.rowTapped(id: "max"))
    await store.receive(\.delegate, .signInRequested(id: "max"))
  }

  @Test func addServerTappedForwardsAddRequested() async {
    let store = TestStore(initialState: Self.state()) {
      ServerSwitcherFeature()
    }
    await store.send(.addServerTapped)
    await store.receive(\.delegate, .addRequested)
  }

  @Test func renameSeedsDraftAndConfirmForwardsRenameRequested() async {
    let store = TestStore(initialState: Self.state()) {
      ServerSwitcherFeature()
    }
    await store.send(.renameTapped(id: "max")) {
      $0.renamingServerID = "max"
      $0.renameDraft = "Max"
    }
    await store.send(.binding(.set(\.renameDraft, "Max Studio"))) {
      $0.renameDraft = "Max Studio"
    }
    await store.send(.confirmRenameTapped) {
      $0.renamingServerID = nil
      $0.renameDraft = ""
    }
    await store.receive(\.delegate, .renameRequested(id: "max", newName: "Max Studio"))
  }

  @Test func removeTappedBuildsConfirmationAndConfirmForwardsRemoveRequested() async {
    let store = TestStore(initialState: Self.state()) {
      ServerSwitcherFeature()
    }
    await store.send(.removeTapped(id: "max")) {
      $0.removalConfirmation = ConfirmationDialogState {
        TextState("Remove “Max”?")
      } actions: {
        ButtonState(role: .destructive, action: ServerSwitcherFeature.Action.Dialog.confirmRemoval(id: "max")) {
          TextState("Remove")
        }
        ButtonState(role: .cancel) {
          TextState("Cancel")
        }
      } message: {
        TextState("Its saved sign-in is deleted from this device.")
      }
    }
    await store.send(.removalConfirmation(.presented(.confirmRemoval(id: "max")))) {
      $0.removalConfirmation = nil
    }
    await store.receive(\.delegate, .removeRequested(id: "max"))
  }
}
