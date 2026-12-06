import ComposableArchitecture
import HermesKit
import SwiftUI

/// The "connect to a server" sheet: the add form (name / address / icon color) or the
/// prefilled reconnect form, over the SAME onboarding stack first-run uses — "Continue"
/// pushes the shared `ServerStep` (probe, `:9119` fallback) → `SignInStep` (sign in).
/// The form is the stack root; backing out of a pushed step lands here, and Cancel /
/// swipe-down dismiss the sheet WITHOUT touching the running app (sign-in only overwrites
/// the Keychain slot on success).
struct ServerConnectView: View {
  @Bindable var store: StoreOf<ServerConnectFeature>
  @Environment(\.dismiss) private var dismiss
  /// The "Where do I find the address?" guide — view-local state, the same pattern as
  /// `ConnectionView` (never reducer state).
  @State private var showsSetupGuide = false

  var body: some View {
    NavigationStack(path: $store.scope(state: \.connection.path, action: \.connection.path)) {
      form
    } destination: { pathStore in
      switch pathStore.case {
      case let .server(serverStore):
        ServerStepView(store: serverStore, setupGuideButtonTapped: { showsSetupGuide = true })
      case let .signIn(signInStore):
        SignInStepView(store: signInStore)
      }
    }
    .tint(.hermesAccentInk) // the amber ink, not the accent itself — same as ConnectionView
    .sheet(isPresented: $showsSetupGuide) {
      AgentSetupGuideView()
    }
  }

  @ViewBuilder
  private var form: some View {
    Form {
      if case let .reconnect(_, serverName) = store.mode {
        Section {
          LabeledContent("Server", value: serverName)
          addressField
        }
      } else {
        Section("Server") {
          TextField("Name (optional)", text: $store.name)
            .textInputAutocapitalization(.words)
          addressField
        }
        Section("Icon color") {
          colorSwatches
        }
      }
      Section {
        Button("Continue") { store.send(.continueButtonTapped) }
          .disabled(!store.canContinue)
      }
    }
    .navigationTitle(store.heading)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button("Cancel") { dismiss() }
      }
    }
  }

  @ViewBuilder
  private var addressField: some View {
    TextField("Address", text: $store.addressText, prompt: Text("hostname or host:port"))
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
    if !store.isAddressValid,
      !store.addressText.trimmingCharacters(in: .whitespaces).isEmpty {
      Text("That doesn't look like a server address — try host or host:port.")
        .font(.caption)
        .foregroundStyle(.red)
    }
  }

  @ViewBuilder
  private var colorSwatches: some View {
    HStack(spacing: 16) {
      ForEach(0..<SavedServer.paletteCount, id: \.self) { index in
        Button {
          store.send(.binding(.set(\.colorIndex, index)))
        } label: {
          Circle()
            .fill(ServerAvatarPalette.color(for: index))
            .frame(width: 30, height: 30)
            .overlay {
              if store.colorIndex == index {
                Circle().strokeBorder(.primary, lineWidth: 2)
              }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Icon color \(index + 1)")
        .accessibilityAddTraits(store.colorIndex == index ? [.isSelected] : [])
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
  }
}
