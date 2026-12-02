import SwiftUI

/// Glass toast overlay bound to `RepositoryStore.toast`.
struct ToastView: View {
    let toast: Toast
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(toast.message).appFont(.control).lineLimit(3)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glassCapsule(tint: toast.kind == .error ? color : nil)
        .frame(maxWidth: Sizing.toastMaxWidth)
    }
    private var icon: String {
        switch toast.kind { case .info: "info.circle.fill"; case .success: "checkmark.circle.fill"; case .error: "exclamationmark.triangle.fill" }
    }
    private var color: Color {
        switch toast.kind { case .info: Palette.info; case .success: Palette.positive; case .error: Palette.critical }
    }
}
