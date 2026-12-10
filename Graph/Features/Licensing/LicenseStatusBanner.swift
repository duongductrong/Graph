import SwiftUI

/// The license notice when there is one to show, otherwise nothing. Reads `LicenseStore` itself so the
/// window around it isn't invalidated by license changes.
struct LicenseNotice: View {
    /// Under the content (sidebar hidden) rather than at the bottom of the sidebar.
    var isCentered = false
    /// Optional: the window's content can be hosted without the store, as the tests do.
    @Environment(LicenseStore.self) private var licensing: LicenseStore?

    var body: some View {
        if let banner = licensing?.visibleBanner {
            LicenseStatusBanner(banner: banner)
                .frame(maxWidth: isCentered ? Sizing.licenseNoticeCenteredWidth : .infinity)
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.m)
        }
    }
}

/// Compact glass card rendered only when the user's trial is nearly over, a license
/// is running inside a grace period, or a paid license became inactive. Hidden
/// during normal Free or Pro operation.
struct LicenseStatusBanner: View {
    let banner: LicenseStore.StatusBanner
    @Environment(LicenseStore.self) private var licensing

    private var tint: Color {
        switch banner.tone {
        case .accent: Palette.accent
        case .warning: Palette.warning
        case .critical: Palette.critical
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Image(systemName: banner.symbol)
                        .appFont(.control, .semibold)
                        .foregroundStyle(tint)

                    // A line limit, not `fixedSize`: AppKit sizes the window by measuring this column at near-zero
                    // width, where fixed-size text wraps a word per line and stretches the window to screen height.
                    Text(banner.text)
                        .appFont(.control, .semibold)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { licensing.dismissedBannerText = banner.text }
                    } label: {
                        Image(systemName: "xmark")
                            .appFont(.micro, .semibold)
                            .foregroundStyle(.tertiary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                    .accessibilityLabel("Dismiss license notice")
                }

                if let detail = banner.detail {
                    Text(detail)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }

            GlassGroup(spacing: Spacing.s) {
                // Side by side when they fit, stacked in a narrow sidebar.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.s) { actions }
                    VStack(spacing: Spacing.s) { actions }
                }
            }
            .controlSize(.small)
        }
        .padding(Spacing.l)
        .glassCard(cornerRadius: Radius.card)
    }

    @ViewBuilder
    private var actions: some View {
        if banner.showsUpgradeAction {
            actionButton(licensing.checkoutURL != nil ? "Buy Pro" : "Activate…", prominent: true) {
                if licensing.checkoutURL != nil {
                    licensing.openCheckout()
                } else {
                    licensing.openLicenseSettings()
                }
            }
        }

        if banner.showsPortalAction, licensing.portalURL != nil {
            actionButton("Manage Billing") { licensing.openCustomerPortal() }
        }

        actionButton("License…") { licensing.openLicenseSettings() }
    }

    private func actionButton(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .glassButtonStyle(prominent: prominent)
        .pointingHandCursor()
    }
}
