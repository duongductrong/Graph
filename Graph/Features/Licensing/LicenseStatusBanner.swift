import SwiftUI

/// Subtle floating glass notice rendered only when the user's trial is nearly
/// over, a license is running inside a grace period, or a paid license became
/// inactive. Hidden during normal Free or Pro operation.
struct LicenseStatusBanner: View {
    let banner: LicenseStore.StatusBanner
    @Environment(LicenseStore.self) private var licensing
    @State private var dismissed = false

    private var tint: Color {
        switch banner.tone {
        case .accent: Palette.accent
        case .warning: Palette.warning
        case .critical: Palette.critical
        }
    }

    var body: some View {
        if !dismissed {
            HStack(spacing: Spacing.l) {
                Image(systemName: banner.symbol)
                    .appFont(.control, .semibold)
                    .foregroundStyle(tint)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(banner.text)
                        .appFont(.control, .semibold)
                    if let detail = banner.detail {
                        Text(detail)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: Spacing.m)

                GlassGroup(spacing: Spacing.s) {
                    HStack(spacing: Spacing.s) {
                        if banner.showsPortalAction, licensing.portalURL != nil {
                            Button("Manage Billing") {
                                licensing.openCustomerPortal()
                            }
                            .glassButtonStyle()
                            .pointingHandCursor()
                        }

                        if banner.showsUpgradeAction {
                            Button(licensing.checkoutURL != nil ? "Buy Pro" : "Activate…") {
                                if licensing.checkoutURL != nil {
                                    licensing.openCheckout()
                                } else {
                                    licensing.openLicenseSettings()
                                }
                            }
                            .glassButtonStyle(prominent: true)
                            .pointingHandCursor()
                        }

                        Button("License…") {
                            licensing.openLicenseSettings()
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    }
                    .controlSize(.small)
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) { dismissed = true }
                } label: {
                    Image(systemName: "xmark")
                        .appFont(.micro, .semibold)
                        .foregroundStyle(.tertiary)
                        .frame(width: Spacing.huge, height: Spacing.huge)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .accessibilityLabel("Dismiss license notice")
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.l)
            .glassCard(cornerRadius: Radius.card, tint: tint)
            .padding(.horizontal, Spacing.xl)
            .padding(.top, Spacing.s)
        }
    }
}
