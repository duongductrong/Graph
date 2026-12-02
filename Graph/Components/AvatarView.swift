import SwiftUI

/// Circle with author initials, colored deterministically from the name.
struct AvatarView: View {
    let name: String
    var size: CGFloat = 28

    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let s = parts.compactMap(\.first).map(String.init).joined()
        return s.isEmpty ? "?" : s.uppercased()
    }

    var body: some View {
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        let color = Palette.lane(hash)
        Circle()
            .fill(LinearGradient(colors: [color.opacity(0.9), color.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            .overlay(Text(initials).font(.appScaled(size * 0.4, .semibold)).foregroundStyle(Palette.onFill))
            .frame(width: size, height: size)
    }
}
