import ComposableArchitecture
import Foundation

/// The server switcher sheet (multi-server): one row per saved server — avatar, name,
/// host, checkmark on the active one — plus the Add-server affordance. Tapping a row
/// switches to it (the parent runs backup → teardown → probe → land); a server with no
/// usable backup opens the connect sheet instead. Rename and Remove live in each row's
/// menu. This reducer only PRESENTS — every mutation is a delegate, because `AppFeature`
/// owns the directory (prefs) and the Keychain.
@Reducer
public struct ServerSwitcherFeature {
  @ObservableState
  public struct State: Equatable {
    public var servers: [SavedServer]
    public var activeServerID: String?
    /// Saved servers whose Keychain backup is missing — tapping one signs in instead of
    /// switching. Computed by `AppFeature` at presentation (throwaway cookie jar, so the
    /// check never rehydrates into the shared jar).
    public var sessionlessIDs: Set<String>
    /// The server whose rename alert is open; nil = no alert.
    public var renamingServerID: String?
    /// The editable text bound to the rename alert's `TextField`.
    public var renameDraft: String
    /// The pending remove confirmation (bottom action sheet idiom); nil = none.
    @Presents public var removalConfirmation: ConfirmationDialogState<Action.Dialog>?

    public init(
      servers: [SavedServer] = [],
      activeServerID: String? = nil,
      sessionlessIDs: Set<String> = []
    ) {
      self.servers = servers
      self.activeServerID = activeServerID
      self.sessionlessIDs = sessionlessIDs
      self.renameDraft = ""
    }

    public func server(_ id: String) -> SavedServer? {
      servers.first { $0.id == id }
    }
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case rowTapped(id: String)
    case addServerTapped
    case renameTapped(id: String)
    case confirmRenameTapped
    case cancelRenameTapped
    case removeTapped(id: String)
    case removalConfirmation(PresentationAction<Dialog>)
    case delegate(Delegate)

    @CasePathable
    public enum Dialog: Equatable, Sendable {
      case confirmRemoval(id: String)
    }

    @CasePathable
    public enum Delegate: Equatable, Sendable {
      case switchRequested(id: String)
      case signInRequested(id: String)
      case addRequested
      case renameRequested(id: String, newName: String)
      case removeRequested(id: String)
    }
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .rowTapped(id):
        // The active row is a no-op; a sessionless server signs in; any other switches.
        guard id != state.activeServerID else { return .none }
        if state.sessionlessIDs.contains(id) {
          return .send(.delegate(.signInRequested(id: id)))
        }
        return .send(.delegate(.switchRequested(id: id)))

      case .addServerTapped:
        return .send(.delegate(.addRequested))

      case let .renameTapped(id):
        guard let server = state.server(id) else { return .none }
        state.renamingServerID = id
        state.renameDraft = server.name
        return .none

      case .confirmRenameTapped:
        guard let id = state.renamingServerID else { return .none }
        let name = state.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        state.renamingServerID = nil
        state.renameDraft = ""
        guard !name.isEmpty else { return .none }
        return .send(.delegate(.renameRequested(id: id, newName: name)))

      case .cancelRenameTapped:
        state.renamingServerID = nil
        state.renameDraft = ""
        return .none

      case let .removeTapped(id):
        guard let server = state.server(id) else { return .none }
        let remaining = state.servers.filter { $0.id != id }
        var message = "Its saved sign-in is deleted from this device."
        if id == state.activeServerID {
          message += remaining.first.map { " The app switches to \($0.name)." }
            ?? " No servers remain — the app signs out completely."
        }
        state.removalConfirmation = ConfirmationDialogState {
          TextState("Remove “\(server.name)”?")
        } actions: {
          ButtonState(role: .destructive, action: .confirmRemoval(id: id)) {
            TextState("Remove")
          }
          ButtonState(role: .cancel) {
            TextState("Cancel")
          }
        } message: {
          TextState(message)
        }
        return .none

      case let .removalConfirmation(.presented(.confirmRemoval(id))):
        // Dialog state is ephemeral: clear it (the sheet dismisses) and report.
        state.removalConfirmation = nil
        return .send(.delegate(.removeRequested(id: id)))

      case .removalConfirmation:
        return .none

      case .delegate:
        return .none
      }
    }
  }
}
