import SwiftUI

/// The avatar palette for saved servers — one row of swatches in the connect form, a
/// colored circle with the server's initial everywhere else (switcher rows). Mirrors
/// `SavedServer.paletteCount` in HermesKit; `colorIndex` selects into this (mod-safe).
enum ServerAvatarPalette {
  static let colors: [Color] = [.blue, .green, .orange, .purple, .pink, .teal]

  static func color(for index: Int) -> Color {
    colors[((index % colors.count) + colors.count) % colors.count]
  }
}

/// A saved server's avatar: a palette-colored circle with the name's first letter.
struct ServerAvatarView: View {
  let name: String
  let colorIndex: Int
  var size: CGFloat = 28

  var body: some View {
    ZStack {
      Circle().fill(ServerAvatarPalette.color(for: colorIndex))
      Text(initial)
        .font(.system(size: size * 0.46, weight: .semibold))
        .foregroundStyle(.white)
        .minimumScaleFactor(0.5)
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  private var initial: String {
    String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
  }
}
