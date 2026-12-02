import SwiftUI

/// Status letter badge (M/A/D/R/U) for file lists.
struct FileStatusBadge: View {
    let status: FileStatusCode
    var body: some View {
        Text(status.letter)
            .appFont(.micro, .bold, design: .rounded)
            .foregroundStyle(Palette.onFill)
            .frame(width: 16, height: 16)
            .background(Palette.color(for: status), in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
            .help(status.label)
    }
}
