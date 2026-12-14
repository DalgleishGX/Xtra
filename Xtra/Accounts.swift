import SwiftUI
import Charts
import Observation
import UniformTypeIdentifiers
import UserNotifications
import BackgroundTasks
import WidgetKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// ⚠️ Target membership: Xtra (app) ONLY.

// MARK: - Account models

/// Real profile snapshot fetched from FxTwitter and persisted locally on-device.
struct XtraProfile: Identifiable, Codable, Equatable {
    var id: String { handle.lowercased() }
    var handle: String
    var displayName: String
    var bio: String
    var avatarURL: String?
    var bannerURL: String?
    var followers: Int
    var following: Int
    var tweets: Int
    var likes: Int
    var lastUpdated: Date
    /// Which checkmark the account has. Nil means not verified (or not known yet: profiles saved
    /// before this existed pick it up on their next refresh).
    var verification: XtraVerificationKind? = nil
    
    /// Upgrades Twitter's tiny 48x48 `_normal` avatar URLs to full-resolution `400x400` images.
    var highResAvatarURL: URL? {
        guard let raw = avatarURL, !raw.isEmpty else { return nil }
        let upgraded = raw
            .replacingOccurrences(of: "_normal.", with: "_400x400.")
            .replacingOccurrences(of: "_bigger.", with: "_400x400.")
            .replacingOccurrences(of: "_mini.", with: "_400x400.")
        return URL(string: upgraded)
    }
}

/// The kind of checkmark an account has, as FxTwitter reports it (`verification.type`).
enum XtraVerificationKind: String, Codable, Equatable {
    /// Blue: a person (Premium, or a legacy blue check).
    case individual
    /// Gold: a business or organization.
    case organization
    /// Grey: a government or government official.
    case government
    
    var label: String {
        switch self {
        case .individual: return "Verified"
        case .organization: return "Verified organization"
        case .government: return "Verified government account"
        }
    }
    
    /// Close to X's own badge colors.
    var color: Color {
        switch self {
        case .individual: return Color(red: 0.11, green: 0.61, blue: 0.94)
        case .organization: return Color(red: 0.89, green: 0.69, blue: 0.13)
        case .government: return Color(red: 0.51, green: 0.60, blue: 0.67)
        }
    }
}

// MARK: - Verification Badge

/// The checkmark shown next to a name: blue, gold or grey depending on the account.
/// Draws nothing for an account that isn't verified.
struct VerificationBadge: View {
    let kind: XtraVerificationKind?
    var size: CGFloat = 14
    
    var body: some View {
        if let kind {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: size))
                .foregroundStyle(kind.color)
                .accessibilityLabel(kind.label)
        }
    }
}

/// One account in a menu: "@handle". Only the active account gets the leading checkmark. The others are plain
/// text with no reserved space, so the list doesn't carry an empty icon column.
struct XtraAccountMenuRow: View {
    let handle: String
    /// Kept so older call sites still compile; menus no longer show a verification badge.
    var kind: XtraVerificationKind? = nil
    var isSelected: Bool = false
    
    var body: some View {
        if isSelected {
            Label {
                Text("@\(handle)")
            } icon: {
                Image(systemName: "checkmark")
            }
        } else {
            Text("@\(handle)")
        }
    }
}

// MARK: - Crisp High-Res Avatar Component

struct HighResAvatarView: View {
    let profile: XtraProfile?
    var size: CGFloat = 52
    
    var body: some View {
        AsyncImage(url: profile?.highResAvatarURL, transaction: Transaction(animation: .easeInOut(duration: 0.2))) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFill()
            default:
                ZStack {
                    Circle()
                        .fill(Color(.tertiarySystemFill))
                    Text(String((profile?.displayName ?? profile?.handle ?? "?").prefix(1)).uppercased())
                        .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }
}

// MARK: - Toolbar Account Selector

struct AccountPickerMenu: View {
    let handles: [String]
    let selected: String
    let activeProfile: XtraProfile?
    let isCollapsed: Bool
    let onSelect: (String) -> Void
    let onAdd: () -> Void
    let onCompare: () -> Void
    
    private func isSelected(_ handle: String) -> Bool {
        handle.caseInsensitiveCompare(selected) == .orderedSame
    }
    
    var body: some View {
        Menu {
            // Plain buttons, not an inline Picker: the Picker adds its own checkmark column that
            // pushes Compare and Add out of line. Here the checkmark is just the row's icon.
            Section("Switch Account") {
                ForEach(handles, id: \.self) { handle in
                    Button {
                        onSelect(handle)
                    } label: {
                        XtraAccountMenuRow(
                            handle: handle,
                            isSelected: isSelected(handle)
                        )
                    }
                    .accessibilityAddTraits(isSelected(handle) ? .isSelected : [])
                }
            }
            
            Divider()
            
            // Only useful with two or more accounts.
            if handles.count >= 2 {
                Button(action: onCompare) {
                    Label("Compare Accounts", systemImage: "arrow.left.arrow.right")
                }
            }
            
            Button(action: onAdd) {
                Label("Add Account...", systemImage: "plus")
            }
        } label: {
            AccountPickerLabel(
                profile: activeProfile,
                handle: selected,
                collapse: isCollapsed ? 1 : 0
            )
        }
        .accessibilityLabel("Account: @\(selected)")
    }
}

struct AccountPickerLabel: View, Animatable {
    let profile: XtraProfile?
    let handle: String
    var collapse: CGFloat
    
    var animatableData: CGFloat {
        get { collapse }
        set { collapse = newValue }
    }
    
    @State private var expandedWidth: CGFloat = 0
    
    var body: some View {
        HStack(spacing: 0) {
            HighResAvatarView(profile: profile, size: 28)
            
            HStack(spacing: 6) {
                Text("@\(handle)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                
                VerificationBadge(kind: profile?.verification, size: 12)
                    .padding(.leading, -3)
                
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 7)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                expandedWidth = width
            }
            .opacity(max(0, min(1, 1 - collapse * 2)))
            .frame(
                width: expandedWidth > 0
                    ? max(0, expandedWidth * (1 - min(max(collapse, 0), 1)))
                    : nil,
                alignment: .leading
            )
            .clipped()
        }
    }
}
