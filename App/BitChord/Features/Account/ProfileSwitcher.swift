// Account and profile switcher overlay matching Android's dark-frosted floating selector panel.

import BitChordCore
import InnerTube
import SwiftUI
import UIKit

/// The account and profile selector opened from the top bar's avatar and from "Listen as" (ports
/// ui/components/AccountProfileSelector.kt and its host in MainActivity.kt).
struct ProfileSwitcher: View {
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var maxHeight: CGFloat? = nil
    var onDismiss: (() -> Void)?

    var body: some View {
        let identity = AccountIdentity(model.accounts)
        let reduceBlur = model.settings.reduceDynamicBlur || reduceTransparency
        let dark = settings.themeMode.colorScheme.map { $0 == .dark } ?? (systemColorScheme == .dark)
        AccountProfileSelector(
            accounts: identity.accounts,
            activeAccountId: identity.activeAccountId,
            activeProfileId: identity.activeProfileId,
            maxHeight: maxHeight,
            reduceDynamicBlur: reduceBlur,
            onSelect: { account, profile in
                Haptics.shared.play(.select)
                Task {
                    await model.accounts.selectProfile(accountId: account.accountId, profileId: profile.profileId)
                }
                close()
            },
            onAddAccount: {
                router.present(.googleSignIn)
            },
            onRemoveAccount: { account in
                Task {
                    await model.accounts.removeAccount(account.accountId)
                }
                close()
            },
            onOpenSettings: { Self.openSettings(router) }
        )
        .background {
            if onDismiss == nil {
                ProfileSelectorCardSurface(
                    shape: RoundedRectangle(cornerRadius: 28, style: .continuous),
                    panelOrigin: .zero,
                    backdrop: nil,
                    dark: dark,
                    reduceBlur: true
                )
            }
        }
    }

    private func close() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }
}

extension ProfileSwitcher {
    /// Closes the selector and opens Settings, unless Settings is already on the navigation stack.
    static func openSettings(_ router: AppRouter) {
        router.dismissSheet()
        if !router.path(for: router.selectedTab).contains(.settings) {
            router.open(.settings)
        }
    }
}

/// Top-floating frosted glass account switcher overlay rendered directly above the active tab.
struct FrostedProfileSwitcherOverlay: View {
    let backdrop: OverlayBackdropRenderer.CapturedBackdrop?
    let isExpanded: Bool
    let onDismiss: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = settings.themeMode.colorScheme.map { $0 == .dark } ?? (systemColorScheme == .dark)
        let reduceBlur = settings.reduceDynamicBlur || reduceTransparency
        let reduceMotion = settings.reduceAnimation || systemReduceMotion
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

        GeometryReader { proxy in
            let isRegularWidth = proxy.size.width >= 680
            let availableWidth = max(240, proxy.size.width - 40)
            let panelWidth = isRegularWidth ? min(440, availableWidth) : availableWidth
            let topPadding: CGFloat = isRegularWidth ? 92 : 58
            let bottomPadding: CGFloat = isRegularWidth ? 28 : 34
            let maxHeight = max(220, proxy.size.height - topPadding - bottomPadding)
            let overlayOrigin = proxy.frame(in: .global).origin
            let panelOrigin = CGPoint(
                x: overlayOrigin.x + (proxy.size.width - panelWidth) / 2,
                y: overlayOrigin.y + topPadding
            )

            ZStack(alignment: .top) {
                Color.black
                    .opacity(isExpanded ? (dark ? 0.48 : 0.30) : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { onDismiss() }
                    // Swallow incidental swipe drags on the dim scrim without stealing tap dismissal.
                    .gesture(DragGesture(minimumDistance: 16))
                    .accessibilityAction(.escape) { onDismiss() }

                ProfileSwitcher(maxHeight: maxHeight, onDismiss: onDismiss)
                    .frame(width: panelWidth)
                    .background {
                        ProfileSelectorCardSurface(
                            shape: shape,
                            panelOrigin: panelOrigin,
                            backdrop: backdrop,
                            dark: dark,
                            reduceBlur: reduceBlur
                        )
                        .allowsHitTesting(false)
                    }
                    .clipShape(shape)
                    .contentShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            dark ? Color.white.opacity(0.10) : Color.black.opacity(0.10),
                            lineWidth: 0.5
                        )
                    )
                    .compositingGroup()
                    .shadow(color: .black.opacity(dark ? 0.42 : 0.18), radius: 24, y: 12)
                    .scaleEffect(isExpanded || reduceMotion ? 1.0 : 0.96, anchor: .top)
                    .opacity(isExpanded ? 1 : 0)
                    .padding(.top, topPadding)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .ignoresSafeArea()
        .inAppLayoutDirection()
        .accessibilityIdentifier("sheet.profileSwitcher")
    }
}

/// The selector's content: header, account headings, profile rows, and aligned menu action rows.
struct AccountProfileSelector: View {
    let accounts: [GoogleAccountSession]
    let activeAccountId: String?
    let activeProfileId: String?
    var maxHeight: CGFloat? = nil
    var reduceDynamicBlur: Bool = false
    let onSelect: (GoogleAccountSession, YouTubeProfile) -> Void
    let onAddAccount: () -> Void
    let onRemoveAccount: (GoogleAccountSession) -> Void
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var managing = false
    @State private var measuredContentHeight: CGFloat = 0

    var body: some View {
        let dark = colorScheme == .dark
        let clampedHeight = maxHeight.map { min(measuredContentHeight, $0) } ?? measuredContentHeight
        ScrollView(.vertical, showsIndicators: false) {
            selectorList(dark: dark)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: measuredContentHeight > 0 ? clampedHeight : nil)
        .fixedSize(horizontal: false, vertical: measuredContentHeight <= 0)
    }

    @ViewBuilder
    private func selectorList(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.switchAccount)
                .font(SonaFont.sized(20, weight: .bold))
                .foregroundStyle(.primary)
                .padding(.init(top: 18, leading: 20, bottom: 8, trailing: 20))
                .accessibilityAddTraits(.isHeader)

            ForEach(accounts) { account in
                Text(ProfileSelectorText.accountHeading(account))
                    .font(SonaFont.sized(14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.init(top: 12, leading: 20, bottom: 4, trailing: 20))

                ForEach(account.profiles, id: \.profileId) { profile in
                    let selected = account.accountId == activeAccountId && profile.profileId == activeProfileId
                    ProfileRow(
                        profile: profile,
                        selected: selected,
                        managing: managing,
                        dark: dark
                    ) {
                        if managing {
                            onRemoveAccount(account)
                        } else {
                            onSelect(account, profile)
                        }
                    }
                }
            }

            SelectorActionRow(symbol: "plus", label: L10n.addAccount, onClick: onAddAccount)
                .accessibilityIdentifier("profiles.addAccount")

            SelectorActionRow(symbol: "xmark", label: L10n.manageAccounts) {
                Haptics.shared.play(.select)
                withAnimation(.easeInOut(duration: 0.18)) {
                    managing.toggle()
                }
            }
            .accessibilityIdentifier("profiles.manage")

            SelectorActionRow(symbol: AppSymbol.settings, label: L10n.settings, onClick: onOpenSettings)
                .accessibilityIdentifier("profiles.settings")
        }
        .padding(.bottom, 14)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
            if abs(measuredContentHeight - newHeight) > 0.5 {
                measuredContentHeight = newHeight
            }
        }
    }
}

/// The selector's wording, apart from the view.
enum ProfileSelectorText {
    /// An account's heading: its email, else its name, else "Accounts".
    static func accountHeading(_ account: GoogleAccountSession) -> String {
        if !account.email.trimmingCharacters(in: .whitespaces).isEmpty { return account.email }
        if !account.name.trimmingCharacters(in: .whitespaces).isEmpty { return account.name }
        return L10n.accounts
    }

    /// A profile's second line: its handle, else whether it is the Personal or a Brand profile.
    static func profileSubtitle(_ profile: YouTubeProfile) -> String {
        if !profile.handle.trimmingCharacters(in: .whitespaces).isEmpty { return profile.handle }
        return profile.isBrandAccount ? L10n.brandAccount : L10n.personal
    }
}

/// Pixel-aligned smoked frosted surface drawn strictly inside the floating panel's rounded bounds.
private struct ProfileSelectorCardSurface: View {
    let shape: RoundedRectangle
    let panelOrigin: CGPoint
    let backdrop: OverlayBackdropRenderer.CapturedBackdrop?
    let dark: Bool
    let reduceBlur: Bool

    var body: some View {
        let solidColor = dark
            ? Color(red: 0.05, green: 0.05, blue: 0.06)
            : Color(red: 0.97, green: 0.97, blue: 0.98)

        if reduceBlur || backdrop == nil {
            shape.fill(solidColor)
        } else if let backdrop {
            Color.clear
                .overlay(alignment: .topLeading) {
                    Image(uiImage: backdrop.image)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: backdrop.canvasSize.width, height: backdrop.canvasSize.height)
                        .offset(x: -panelOrigin.x, y: -panelOrigin.y)
                }
                .overlay {
                    shape.fill(solidColor.opacity(dark ? 0.78 : 0.80))
                }
                .clipShape(shape)
        }
    }
}

/// One profile: 38pt photo, name, handle/type; a crisp checkmark on the active one, or coral-red "Sign out" while managing.
private struct ProfileRow: View {
    let profile: YouTubeProfile
    let selected: Bool
    let managing: Bool
    let dark: Bool
    let action: () -> Void

    var body: some View {
        let signOutColor = dark ? Color(red: 0.95, green: 0.56, blue: 0.53) : Color(.systemRed)
        Button(action: action) {
            HStack(spacing: 12) {
                AccountAvatar(url: profile.avatar, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(SonaFont.sized(16, weight: .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(ProfileSelectorText.profileSubtitle(profile))
                        .font(SonaFont.sized(13, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if selected && !managing {
                    Image(systemName: "checkmark")
                        .font(SonaFont.sized(16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                }
                if managing {
                    Text(L10n.signOut)
                        .font(SonaFont.sized(15, weight: .regular))
                        .foregroundStyle(signOutColor)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(SelectorRowStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(managing ? L10n.signOut : (selected ? L10n.selectedAccount : L10n.switchAccount))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("profiles.row")
    }
}

/// Menu action row whose leading icon matches the 38pt avatar width so labels align with profile names above.
private struct SelectorActionRow: View {
    let symbol: String
    let label: String
    let onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(SonaFont.sized(19, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 24, alignment: .center)
                    .accessibilityHidden(true)

                Text(label)
                    .font(SonaFont.sized(16, weight: .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SelectorRowStyle())
    }
}

private struct SelectorRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color(.systemFill).opacity(configuration.isPressed ? 0.5 : 0))
    }
}
