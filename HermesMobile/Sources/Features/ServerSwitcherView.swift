import ComposableArchitecture
import HermesKit
import SwiftUI

/// The server switcher sheet: one row per saved server — avatar, name, host, a checkmark
/// on the active one — plus the Add-server affordance. Tapping a row switches (or signs
/// in, for a server with no saved session); the trailing menu offers Rename… / Remove….
/// Dismissal is swipe-down or the nav Done button (environment dismiss — the binding nils
/// the presented slot, the same way the reauth sheet dismisses).
struct ServerSwitcherView: View {
  @Bindable var store: StoreOf<ServerSwitcherFeature>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        ForEach(store.servers) { server in
          row(server)
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Hermes servers")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Done") { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            store.send(.addServerTapped)
          } label: {
            Label("Add server", systemImage: "plus")
          }
        }
      }
      .alert(
        "Rename server",
        isPresented: Binding(
          get: { store.renamingServerID != nil },
          set: { presented in if !presented { store.send(.cancelRenameTapped) } }
        )
      ) {
        TextField("Server name", text: $store.renameDraft)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button("Save") { store.send(.confirmRenameTapped) }
        Button("Cancel", role: .cancel) { store.send(.cancelRenameTapped) }
      }
      // `bottomActionSheet`, not `.confirmationDialog`: the iOS 26 popover bug (FB20644893)
      // — the same presenter every destructive confirmation in the app uses.
      .bottomActionSheet($store.scope(state: \.removalConfirmation, action: \.removalConfirmation))
    }
  }

  @ViewBuilder
  private func row(_ server: SavedServer) -> some View {
    let isActive = server.id == store.activeServerID
    HStack(spacing: 12) {
      ServerAvatarView(name: server.name, colorIndex: server.colorIndex, size: 32)
      VStack(alignment: .leading, spacing: 2) {
        Text(server.name)
          .fontWeight(.semibold)
        Text(server.url?.host ?? server.baseURLString)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      Spacer(minLength: 8)
      if isActive {
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(Color.hermesAccent)
          .accessibilityLabel("Active server")
      }
      Menu {
        Button("Rename…") { store.send(.renameTapped(id: server.id)) }
        Button("Remove…", role: .destructive) { store.send(.removeTapped(id: server.id)) }
      } label: {
        Image(systemName: "ellipsis.circle")
          .foregroundStyle(.secondary)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("Options for \(server.name)")
    }
    .contentShape(Rectangle())
    .onTapGesture { store.send(.rowTapped(id: server.id)) }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(server.name + (isActive ? ", active server" : ""))
    .accessibilityAddTraits(.isButton)
  }
}
