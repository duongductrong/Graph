import SwiftUI

/// Circle with author initials, colored deterministically from the name.
struct AvatarView: View {
    let name: String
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
        Circle()
            .fill(LinearGradient(colors: [color.opacity(0.9), color.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            .overlay(Text(initials).font(.appScaled(size * 0.4, .semibold)).foregroundStyle(Palette.onFill))
            .frame(width: size, height: size)
    }
}
