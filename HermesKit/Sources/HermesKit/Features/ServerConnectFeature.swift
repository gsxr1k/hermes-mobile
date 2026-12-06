import ComposableArchitecture
import Foundation

/// The "connect to a server" sheet's reducer (multi-server) — ONE form, TWO modes:
///
/// - `.add`: name (optional — defaults to the host's first label), address, avatar color.
///   Connects a NEW server.
/// - `.reconnect(serverID:serverName:)`: an existing saved server whose backup session is
///   missing or dead. Address prefilled (editable — fixing a stale address updates the
///   entry on success); name/color stay as they are.
///
/// The form is the stack root; "Continue" pushes the shared onboarding `ServerStep`
/// (probe, `:9119` fallback included) → `SignInStep` (token/password/OAuth) through a
/// `ConnectionFeature` child — the exact first-run machinery, unchanged. Sign-in persists
/// the session to the single Keychain slot and mirrors the URL pref (existing code), then
/// the validated `ServerConnection` bubbles up as `.delegate(.connected(...))` — `AppFeature`
/// owns the directory upsert, the backup refresh, and the activation from there.
@Reducer
public struct ServerConnectFeature {
  @ObservableState
  public struct State: Equatable {
    public enum Mode: Equatable, Sendable {
      case add
      case reconnect(serverID: String, serverName: String)
    }

    public var mode: Mode
    /// Add mode only: the typed display name (empty = derive from the host).
    public var name: String
    /// The typed address. Reconnect mode seeds it from the saved server's URL.
    public var addressText: String
    /// Add mode only: the selected avatar color index.
    public var colorIndex: Int
    /// The onboarding stack (Server → Sign in) the form pushes onto.
    public var connection: ConnectionFeature.State = .init()

    public init(
      mode: Mode = .add,
      name: String = "",
      addressText: String = "",
      colorIndex: Int = 0,
      connection: ConnectionFeature.State = .init()
    ) {
      self.mode = mode
      self.name = name
      self.addressText = addressText
      self.colorIndex = colorIndex
      self.connection = connection
    }

    /// The trimmed address parses as a server address.
    public var isAddressValid: Bool { ServerAddress(addressText) != nil }

    /// Continue is offered once the address parses (the name is optional in both modes).
    public var canContinue: Bool { isAddressValid }

    /// The nav title, per mode.
    public var heading: String {
      switch mode {
      case .add: "Add server"
      case let .reconnect(_, serverName): "Sign in to \(serverName)"
      }
    }
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case continueButtonTapped
    case connection(ConnectionFeature.Action)
    case delegate(Delegate)

    @CasePathable
    public enum Delegate: Equatable, Sendable {
      /// Sign-in succeeded and the session is in the Keychain slot. `serverID` is
      /// non-nil in reconnect mode; `suggestedName`/`colorIndex` carry the add-mode
      /// form values (both `nil` in reconnect mode).
      case connected(
        connection: ServerConnection,
        serverID: String?,
        suggestedName: String?,
        colorIndex: Int?
      )
    }
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Scope(state: \.connection, action: \.connection) {
      ConnectionFeature()
    }
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case .continueButtonTapped:
        guard state.canContinue else { return .none }
        // The probe starts on appear (autoProbe) — the same entry the credentials-verdict
        // fallback uses; the user never retypes the address they just confirmed.
        state.connection.path.append(
          .server(
            ServerStep.State(
              addressText: state.addressText.trimmingCharacters(in: .whitespaces),
              autoProbe: true
            )
          )
        )
        return .none

      case let .connection(.delegate(.connected(connection))):
        var serverID: String?
        var suggestedName: String?
        var colorIndex: Int?
        if case let .reconnect(id, _) = state.mode {
          serverID = id
        } else {
          let trimmed = state.name.trimmingCharacters(in: .whitespacesAndNewlines)
          suggestedName = trimmed.isEmpty ? nil : trimmed
          colorIndex = state.colorIndex
        }
        return .send(
          .delegate(
            .connected(
              connection: connection, serverID: serverID,
              suggestedName: suggestedName, colorIndex: colorIndex
            )
          )
        )

      case .delegate:
        return .none

      case .connection:
        return .none
      }
    }
  }
}
