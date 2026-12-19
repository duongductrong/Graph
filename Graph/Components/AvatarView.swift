import SwiftUI

/// The author's profile picture, or until there is one, a circle with initials coloured from the name.
struct AvatarView: View {
    let name: String
    var email: String = ""
    var size: CGFloat = 28

    static func initials(for name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        let s = parts.compactMap(\.first).map(String.init).joined()
        return s.isEmpty ? "?" : s.uppercased()
    }

    static func colorIndex(for name: String) -> Int {
        name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
    }

    var initials: String { Self.initials(for: name) }

    var body: some View {
        let color = Palette.lane(Self.colorIndex(for: name))
        Group {
            if let picture = AvatarStore.shared.image(for: email) {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            } else {
                Circle()
                    .fill(LinearGradient(colors: [color.opacity(0.24), color.opacity(0.14)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(color.opacity(0.42), lineWidth: 0.75))
                    .overlay(
                        Text(initials)
                            .font(.appScaled(size * 0.4, .semibold))
                            .foregroundStyle(.primary.opacity(0.9))
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
