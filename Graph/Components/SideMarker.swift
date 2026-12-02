import SwiftUI

/// Small "A" / "B" side marker like the reference diff header.
struct SideMarker: View {
    let label: String
    var active: Bool = true
    var color: Color = Palette.accent
    var body: some View {
        Text(label)
            .appFont(.micro, .bold, design: .rounded)
            .foregroundStyle(active ? .white : .secondary)
            .frame(width: 16, height: 16)
            .background(active ? color : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
    }
}
