import SwiftUI
import WidgetKit
import UserNotifications
import UniformTypeIdentifiers

// MARK: - Single-account export

struct XtraAccountExport: Transferable {
    let handle: String
    let data: Data
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { export in
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("XtraBackup-\(export.handle).json")
            try export.data.write(to: url)
            return SentTransferredFile(url)
        }
    }
}

struct XtraFullExport: Transferable {
    let data: Data
    
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { export in
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("XtraBackup-AllAccounts.json")
            try export.data.write(to: url)
            return SentTransferredFile(url)
        }
    }
}

// MARK: - Main Account Tile (Settings)

struct MainAccountRow: View {
    let profile: XtraProfile?
    let handle: String
    
    var body: some View {
        // Proportions follow the Apple Account card: ~54pt avatar, headline name,
        // small secondary line, and no extra padding beyond the list's own row insets.
        HStack(spacing: 14) {
            HighResAvatarView(profile: profile, size: 54)
            
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(profile?.displayName ?? "@\(handle)")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    VerificationBadge(kind: profile?.verification, size: 15)
                }
                Text("@\(handle)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        // Divider starts under the name instead of under the avatar (54 avatar + 14 gap + 20 row inset).
        .alignmentGuide(.listRowSeparatorLeading) { _ in 88 }
    }
}

// MARK: - Additional Accounts (Settings)

/// Avatars that overlap slightly, like the Family row in Apple's Settings.
struct OverlappingAvatars: View {
    let profiles: [XtraProfile?]
    var size: CGFloat = 30
    var overlap: CGFloat = 10
    var ring: Color = Color(.secondarySystemGroupedBackground)
    var maxVisible: Int = 3
    
    var body: some View {
        let visible = Array(profiles.prefix(maxVisible).enumerated())
        HStack(spacing: -overlap) {
            ForEach(visible, id: \.offset) { index, profile in
                HighResAvatarView(profile: profile, size: size)
                    .overlay(Circle().inset(by: -1).stroke(ring, lineWidth: 2))
                    .zIndex(Double(visible.count - index))
            }
        }
    }
}

/// The small row tucked under the Main Account.
struct AdditionalAccountsSummaryRow: View {
    let profiles: [XtraProfile?]
    let count: Int
    
    var body: some View {
        HStack(spacing: 12) {
            OverlappingAvatars(profiles: profiles, size: 30, overlap: 10)
            
            Text("Additional Accounts")
                .foregroundStyle(.primary)
            
            Spacer(minLength: 0)
            
            Text("\(count)")
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Additional Accounts, \(count)")
    }
}

/// The middle level: everything tracked besides the Main Account.
/// Tapping an account opens its full page (`AccountDetailView`).
struct AdditionalAccountsView: View {
    var viewModel: XtraDashboardViewModel
    let onAdd: () -> Void
    
    var body: some View {
        Group {
            if viewModel.additionalHandles.isEmpty {
                ContentUnavailableView {
                    Label("No Additional Accounts", systemImage: "person.2")
                } description: {
                    Text("Track more accounts and switch between them from the Summary screen.")
                } actions: {
                    Button("Add Another Account", action: onAdd)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    Section {
                        VStack(spacing: 10) {
                            OverlappingAvatars(
                                profiles: viewModel.additionalHandles.map {
                                    viewModel.store.profiles[$0.lowercased()]
                                },
                                size: 56,
                                overlap: 16,
                                ring: Color(.systemGroupedBackground),
                                maxVisible: 5
                            )
                            Text("Additional Accounts")
                                .font(.title2.weight(.bold))
                            Text("\(viewModel.additionalHandles.count) \(viewModel.additionalHandles.count == 1 ? "account" : "accounts")")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .listRowBackground(Color.clear)
                    }
                    
                    Section {
                        ForEach(viewModel.additionalHandles, id: \.self) { handle in
                            let profile = viewModel.store.profiles[handle.lowercased()]
                            NavigationLink {
                                AccountDetailView(viewModel: viewModel, handle: handle) { }
                            } label: {
                                HStack(spacing: 12) {
                                    HighResAvatarView(profile: profile, size: 44)
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 4) {
                                            Text(profile?.displayName ?? "@\(handle)")
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            VerificationBadge(kind: profile?.verification, size: 14)
                                        }
                                        Text("@\(handle)")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 76 }
                        }
                        .onDelete { offsets in
                            let handles = offsets.map { viewModel.additionalHandles[$0] }
                            for handle in handles {
                                viewModel.removeAccount(handle)
                            }
                        }
                    } footer: {
                        Text("Only your Main Account gets Insights and a Follower Goal. Open an account to make it your Main Account.")
                    }
                }
            }
        }
        .navigationTitle("Additional Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onAdd) {
                    Image(systemName: "person.crop.circle.badge.plus")
                }
                .accessibilityLabel("Add Another Account")
            }
        }
    }
}

// MARK: - Account Detail (Settings)

struct AccountDetailView: View {
    @Environment(\.dismiss) private var dismiss
    var viewModel: XtraDashboardViewModel
    let handle: String
    /// Called after the account is removed, so Settings can close itself if nothing is left.
    let onRemoved: () -> Void
    
    @State private var showGoalEditor = false
    @State private var confirmClearHistory = false
    @State private var confirmRemove = false
    @State private var showsAnalyticsImporter = false
    @State private var isImportingAnalytics = false
    @State private var analyticsAlert: (title: String, message: String)? = nil
    
    private var key: String { handle.lowercased() }
    private var isMain: Bool {
        viewModel.mainHandle?.caseInsensitiveCompare(handle) == .orderedSame
    }
    private var profile: XtraProfile? { viewModel.store.profiles[key] }
    private var loggedDays: [FollowerLogEntry] { viewModel.store.followerLogs[key] ?? [] }
    
    var body: some View {
        List {
            // Header
            Section {
                VStack(spacing: 8) {
                    HighResAvatarView(profile: profile, size: 88)
                    HStack(spacing: 6) {
                        Text(profile?.displayName ?? "@\(handle)")
                            .font(.title2.weight(.bold))
                            .lineLimit(1)
                        VerificationBadge(kind: profile?.verification, size: 20)
                    }
                    Text("@\(handle)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let kind = profile?.verification {
                        Text(kind.label)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(kind.color)
                    }
                    if let followers = profile?.followers {
                        Text("\(followers.formatted()) followers")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            
            // Set as Main (additional accounts only), right under the header
            if !isMain {
                Section {
                    Button {
                        withAnimation {
                            viewModel.setMainAccount(handle)
                        }
                        dismiss()
                    } label: {
                        Label("Set as Main Account", systemImage: "star.fill")
                    }
                } footer: {
                    Text("The Main Account gets Insights and a Follower Goal, and it's the account shown in the widget.")
                }
            }
            
            // Goal (Main Account only)
            if isMain {
                Section {
                    Button {
                        showGoalEditor = true
                    } label: {
                        HStack {
                            Label("Follower Goal", systemImage: "flag.checkered")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(viewModel.goal(for: handle), format: .number)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                }
            }
            
            // Info (extra idea: delete this whole section if you don't want it)
            Section("Info") {
                if let profile {
                    LabeledContent("Last Updated") {
                        Text(profile.lastUpdated, format: .relative(presentation: .named))
                    }
                }
                if let first = loggedDays.first {
                    LabeledContent("Tracking Since") {
                        Text(first.timestamp, format: .dateTime.day().month().year())
                    }
                }
                LabeledContent("Days Logged") {
                    Text("\(loggedDays.count)")
                }
                if let analyticsDays = viewModel.store.dailyAnalytics?[key]?.count, analyticsDays > 0 {
                    LabeledContent("Analytics Days") {
                        Text("\(analyticsDays)")
                    }
                }
                if let url = URL(string: "https://x.com/\(handle)") {
                    Link(destination: url) {
                        Label("Open Profile on X", systemImage: "arrow.up.right.square")
                    }
                }
            }
            
            // Data
            Section("Data") {
                if let data = viewModel.exportData(for: handle) {
                    ShareLink(
                        item: XtraAccountExport(handle: handle, data: data),
                        preview: SharePreview("@\(handle) backup")
                    ) {
                        Label("Export Data", systemImage: "square.and.arrow.up")
                    }
                }
                
                Button {
                    showsAnalyticsImporter = true
                } label: {
                    HStack {
                        Label("Import X Analytics (CSV)", systemImage: "chart.bar.doc.horizontal")
                        if isImportingAnalytics {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isImportingAnalytics)
                
                // Extra idea: delete this button (and its dialog) if you don't want it.
                Button(role: .destructive) {
                    confirmClearHistory = true
                } label: {
                    Label("Clear Follower History", systemImage: "clock.arrow.circlepath")
                }
                .confirmationDialog(
                    "Clear follower history?",
                    isPresented: $confirmClearHistory,
                    titleVisibility: .visible
                ) {
                    Button("Clear History", role: .destructive) {
                        viewModel.clearHistory(for: handle)
                    }
                    Button("Cancel", role: .cancel) { }
                } message: {
                    Text("This deletes the logged follower history for @\(handle). It can't be recovered.")
                }
            }
            
            // Remove
            Section {
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("Remove Account", systemImage: "trash")
                }
                .confirmationDialog(
                    "Remove @\(handle)?",
                    isPresented: $confirmRemove,
                    titleVisibility: .visible
                ) {
                    Button("Remove Account", role: .destructive) {
                        viewModel.removeAccount(handle)
                        dismiss()
                        onRemoved()
                    }
                    Button("Cancel", role: .cancel) { }
                } message: {
                    Text(isMain
                         ? "This deletes its follower history and goal. If you have other accounts, the next one becomes your Main Account."
                         : "This deletes its follower history. It can't be undone.")
                }
            }
        }
        .navigationTitle(isMain ? "Main Account" : "Account")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showsAnalyticsImporter,
            allowedContentTypes: [.commaSeparatedText, .plainText]
        ) { result in
            switch result {
            case .success(let url):
                importAnalytics(from: url)
            case .failure(let error):
                analyticsAlert = ("Import Failed", error.localizedDescription)
            }
        }
        .alert(
            analyticsAlert?.title ?? "",
            isPresented: Binding(
                get: { analyticsAlert != nil },
                set: { if !$0 { analyticsAlert = nil } }
            )
        ) {
            Button("OK") { analyticsAlert = nil }
        } message: {
            Text(analyticsAlert?.message ?? "")
        }
        .sheet(isPresented: $showGoalEditor) {
            GoalEditorSheet(
                currentGoal: viewModel.goal(for: handle),
                followers: profile?.followers ?? 0
            ) { newGoal in
                viewModel.updateFollowerGoal(newGoal, for: handle)
            }
            .presentationDetents([.height(270)])
        }
    }
}

extension AccountDetailView {
    /// Reads the CSV the person picked, then imports it into this account.
    fileprivate func importAnalytics(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            analyticsAlert = ("Import Failed", XtraAnalyticsImportError.unreadable.localizedDescription)
            return
        }
        isImportingAnalytics = true
        Task { @MainActor in
            do {
                let summary = try await viewModel.importAnalyticsCSV(text, for: handle)
                analyticsAlert = ("Import Complete", summary.message)
            } catch {
                analyticsAlert = ("Import Failed", error.localizedDescription)
            }
            isImportingAnalytics = false
        }
    }
}

// MARK: - Native iOS Settings Sheet

struct XtraSettingsSheet: View {
#if DEBUG
    @State private var showsDeveloperTools = true
#else
    @State private var showsDeveloperTools = false
#endif
    @Environment(\.dismiss) private var dismiss
    var viewModel: XtraDashboardViewModel
    /// Sheets opened from inside Settings, so Settings stays open underneath them.
    @State private var nestedSheet: XtraSheet?
    @State private var showsAccountLimitAlert = false
    
    /// Opens the add-account flow, or explains the Xtra Pro limit.
    private func requestAddAccount() {
        if viewModel.hasReachedFreeAccountLimit {
            showsAccountLimitAlert = true
        } else {
            nestedSheet = .addAccount
        }
    }
    
    var body: some View {
        NavigationStack {
            List {
                if let main = viewModel.mainHandle {
                    // Apple Account style card: main account on top, a compact
                    // "Additional Accounts" row underneath that opens the list.
                    Section {
                        NavigationLink {
                            AccountDetailView(viewModel: viewModel, handle: main) {
                                if viewModel.store.trackedHandles.isEmpty {
                                    dismiss()
                                }
                            }
                        } label: {
                            MainAccountRow(
                                profile: viewModel.store.profiles[main.lowercased()],
                                handle: main
                            )
                        }
                        
                        if viewModel.additionalHandles.isEmpty {
                            Button {
                                requestAddAccount()
                            } label: {
                                Label("Add Another Account", systemImage: "plus.circle.fill")
                            }
                        } else {
                            NavigationLink {
                                AdditionalAccountsView(viewModel: viewModel) {
                                    requestAddAccount()
                                }
                            } label: {
                                AdditionalAccountsSummaryRow(
                                    profiles: viewModel.additionalHandles.map {
                                        viewModel.store.profiles[$0.lowercased()]
                                    },
                                    count: viewModel.additionalHandles.count
                                )
                            }
                        }
                    }
                }
                
                XtraPro.settings
                
                Section {
                    if viewModel.activeProfile != nil {
                        Button {
                            viewModel.pendingEditDashboard = true
                            dismiss()
                        } label: {
                            SettingsRowLabel(title: "Edit Dashboard", symbol: "pencil", color: Color.indigo)
                        }
                        // Tint (not a plain button style) keeps the title black and the whole row tappable.
                        .tint(.primary)
                    }
                    
                    NavigationLink {
                        AppearanceSettingsView(viewModel: viewModel)
                    } label: {
                        SettingsRowLabel(title: "Appearance", symbol: "circle.lefthalf.filled", color: Color.blue)
                    }
                    
                    NavigationLink {
                        NotificationsSettingsView(viewModel: viewModel)
                    } label: {
                        SettingsRowLabel(title: "Notifications", symbol: "bell.badge.fill", color: Color.red)
                    }
                    
                    NavigationLink {
                        AIFeaturesSettingsView(viewModel: viewModel)
                    } label: {
                        SettingsRowLabel(title: "AI Features", symbol: "sparkles", color: Color.purple)
                    }
                    
                    NavigationLink {
                        DataSettingsView(viewModel: viewModel) {
                            dismiss()
                        }
                    } label: {
                        SettingsRowLabel(title: "Data", symbol: "externaldrive.fill", color: Color(.systemGray))
                    }
                }
                
                Section {
                    Button {
                        nestedSheet = .about
                    } label: {
                        SettingsRowLabel(title: "About Xtra", symbol: "info", color: Color(.systemGray))
                    }
                    // Tint (not a plain button style) keeps the title black and the whole row tappable.
                    .tint(.primary)
                }
                
                if showsDeveloperTools, let screen = XtraBuild.developerScreen {
                    Section {
                        NavigationLink {
                            screen.makeView(viewModel: viewModel)
                        } label: {
                            SettingsRowLabel(title: "Developer", symbol: "hammer.fill", color: Color.orange)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
#if !DEBUG
            .task {
                guard XtraBuild.developerScreen != nil else { return }
                showsDeveloperTools = await XtraPro.isTestFlight()
            }
#endif
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .accountLimitAlert(isPresented: $showsAccountLimitAlert)
            .sheet(item: $nestedSheet) { sheet in
                Group {
                switch sheet {
                case .addAccount:
                    XtraOnboardingFlowView(viewModel: viewModel, isAddingAnother: true)
                case .goal:
                    GoalEditorSheet(
                        currentGoal: viewModel.activeGoal,
                        followers: viewModel.activeProfile?.followers ?? 0
                    ) { newGoal in
                        viewModel.updateFollowerGoal(newGoal)
                    }
                    .presentationDetents([.height(270)])
                case .about:
                    AboutSheet()
                case .settings, .compare:
                    EmptyView()
                }
                }
                .presentationSizing(.form)
                .preferredColorScheme(viewModel.theme.colorScheme)
            }
        }
    }
}

// MARK: - Settings Row Styling

/// The small colored rounded square used for Settings rows, like iOS Settings.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct SettingsRowLabel: View {
    let title: String
    let symbol: String
    let color: Color
    
    var body: some View {
        Label {
            Text(title)
        } icon: {
            SettingsIcon(symbol: symbol, color: color)
        }
    }
}

// MARK: - Widget Look Preview

/// Draws the widget the way the real one looks (same words, weights, sizes and footer), at the
/// size of a small widget. The picker scales it down.
struct WidgetLookPreview: View {
    static let designSize: CGFloat = 158
    
    let dark: Bool
    let handle: String
    let followers: Int
    
    private var writtenCount: AttributedString {
        let bold = Font.system(size: 26, weight: .heavy)
        let light = Font.system(size: 26, weight: .light)
        
        var result = AttributedString()
        for token in NumberWords.tokens(for: followers) {
            var piece = AttributedString(token.text + " ")
            piece.font = token.isNumber ? bold : light
            result += piece
        }
        
        var label = AttributedString(followers == 1 ? "Follower" : "Followers")
        label.font = light
        label.foregroundColor = Color.primary.opacity(0.55)
        result += label
        return result
    }
    
    var body: some View {
        ZStack(alignment: .topLeading) {
            dark ? Color.black : Color.white
            
            VStack(alignment: .leading, spacing: 0) {
                Text(writtenCount)
                    .lineSpacing(-2)
                    .minimumScaleFactor(0.4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                
                HStack(spacing: 6) {
                    XtraPreviewLogoShape()
                        .fill(style: FillStyle(eoFill: true))
                        .frame(width: 12, height: 12)
                    Text("@\(handle)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.primary.opacity(0.85))
            }
            .padding(16)
        }
        .frame(width: Self.designSize, height: Self.designSize)
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

/// Same X logo the widget draws, copied here because the widget file isn't in the app target.
struct XtraPreviewLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var path = Path()
        path.move(to: p(18.901, 1.153))
        path.addLine(to: p(22.581, 1.153))
        path.addLine(to: p(14.541, 10.343))
        path.addLine(to: p(24, 22.846))
        path.addLine(to: p(16.594, 22.846))
        path.addLine(to: p(10.794, 15.262))
        path.addLine(to: p(4.156, 22.846))
        path.addLine(to: p(0.474, 22.846))
        path.addLine(to: p(9.074, 13.016))
        path.addLine(to: p(0, 1.154))
        path.addLine(to: p(7.594, 1.154))
        path.addLine(to: p(12.837, 8.086))
        path.closeSubpath()
        path.move(to: p(17.61, 20.644))
        path.addLine(to: p(19.649, 20.644))
        path.addLine(to: p(6.486, 3.24))
        path.addLine(to: p(4.298, 3.24))
        path.closeSubpath()
        return path
    }
}

// MARK: - Widget Background Picker

/// Picker for the widget background. Each option is a tiny preview of the widget.
/// "Clear" is hidden because iOS ignores it for this widget; its code stays in the widget
/// target, and anyone who had it selected is moved back to Auto.
/// Options are matched by raw value so this compiles whatever the cases are named:
/// anything that isn't "light", "dark" or "clear" is treated as the automatic (split) option.
struct WidgetBackgroundPicker: View {
    @Binding var selection: XtraWidgetBackground
    
    private enum Look { case light, dark, clear, auto }
    
    private func look(of option: XtraWidgetBackground) -> Look {
        switch option.rawValue.lowercased() {
        case "light": .light
        case "dark": .dark
        case "clear": .clear
        default: .auto
        }
    }
    
    private var options: [XtraWidgetBackground] {
        XtraWidgetBackground.allCases.filter { look(of: $0) != .clear }
    }
    
    /// Real data from the shared snapshot, so the preview shows what the widget will show.
    private var sample: (handle: String, followers: Int) {
        let snap = XtraSharedSnapshot.load()
        return (snap?.handle ?? "username", snap?.followers ?? 1981)
    }
    
    /// The widget at the size of a small widget on iPhone, scaled down to fit the card.
    private func miniWidget(dark: Bool) -> some View {
        let sample = sample
        return GeometryReader { geo in
            let scale = geo.size.width / WidgetLookPreview.designSize
            WidgetLookPreview(dark: dark, handle: sample.handle, followers: sample.followers)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .aspectRatio(1, contentMode: .fit)
    }
    
    @ViewBuilder
    private func preview(for option: XtraWidgetBackground) -> some View {
        switch look(of: option) {
        case .light:
            miniWidget(dark: false)
        case .dark:
            miniWidget(dark: true)
        case .clear, .auto:
            // Auto: light on the left half, dark on the right half.
            ZStack {
                miniWidget(dark: false)
                miniWidget(dark: true)
                    .mask {
                        GeometryReader { geo in
                            Rectangle()
                                .frame(width: geo.size.width / 2, height: geo.size.height)
                                .offset(x: geo.size.width / 2)
                        }
                    }
            }
        }
    }
    
    var body: some View {
        HStack(spacing: 12) {
            ForEach(options) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = option }
                } label: {
                    VStack(spacing: 8) {
                        preview(for: option)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.accentColor : Color(.separator),
                                        lineWidth: isSelected ? 3 : 0.5
                                    )
                            }
                        
                        Text(option.title)
                            .font(.footnote.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .onAppear {
            if look(of: selection) == .clear,
               let auto = options.first(where: { look(of: $0) == .auto }) {
                selection = auto
            }
        }
    }
}

// MARK: - Theme & App Icons

/// The app's light/dark preference. `system` follows the iPhone's setting.
enum XtraTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    
    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }
    
    /// nil lets iOS decide.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}


// MARK: - AI Features

struct AIFeaturesSettingsView: View {
    var viewModel: XtraDashboardViewModel
    @State private var reviewsOn = true
    @State private var connection = PostReviewSecrets.connection
    @State private var keySaved = PostReviewSecrets.hasAPIKey
    @State private var chatGPTSignedIn = ChatGPTAuth.isSignedIn
    @State private var chatGPTEmail = ChatGPTAuth.signedInEmail
    @State private var signInURL: URL?
    @State private var signingIn = false
    @State private var signInError: String?
    
    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { viewModel.summaryCanUseAI && viewModel.insightsAIEnabled },
                    set: { viewModel.setInsightsAI($0) }
                )) {
                    SettingsRowLabel(title: "AI Insights", symbol: "sparkles", color: Color.purple)
                }
                .disabled(!viewModel.summaryCanUseAI)
            } footer: {
                Text("Apple Intelligence writes the Insights card. Requires an Apple Intelligence capable device.")
            }
            
            Section {
                Toggle(isOn: Binding(
                    get: { reviewsOn },
                    set: { enabled in
                        reviewsOn = enabled
                        viewModel.setPostReviewsEnabled(enabled)
                    }
                )) {
                    SettingsRowLabel(title: "Post Reviews", symbol: "text.magnifyingglass", color: Color.indigo)
                }
            } footer: {
                Text("When this is on, Xtra can write a review of a published post.")
            }
            
            if reviewsOn {
                Section {
                    Picker("Connection", selection: $connection) {
                        ForEach(PostReviewConnection.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    
                    if connection == .apiKey {
                        NavigationLink {
                            PostReviewAPIKeyView()
                        } label: {
                            HStack {
                                Text("API Key")
                                Spacer()
                                Text(keySaved ? "Saved" : "Not Set")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else if chatGPTSignedIn {
                        HStack {
                            Text("ChatGPT")
                            Spacer()
                            Text(chatGPTEmail ?? "Signed In")
                                .foregroundStyle(.secondary)
                        }
                        Button("Sign Out", role: .destructive) {
                            Task {
                                await ChatGPTAuth.signOut()
                                refreshChatGPT()
                            }
                        }
                    } else {
                        Button {
                            startChatGPTSignIn()
                        } label: {
                            HStack {
                                Text(signingIn ? "Signing In…" : "Sign in with ChatGPT")
                                Spacer()
                                if signingIn { ProgressView() }
                            }
                        }
                        .disabled(signingIn)
                    }
                } header: {
                    Text("OpenAI")
                } footer: {
                    Text(connectionFooter)
                }
            }
        }
        .navigationTitle("AI Features")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            reviewsOn = viewModel.postReviewsEnabled
            connection = PostReviewSecrets.connection
            keySaved = PostReviewSecrets.hasAPIKey
            refreshChatGPT()
        }
        .onChange(of: connection) { _, value in
            PostReviewSecrets.connection = value
        }
        .sheet(isPresented: signInPresented) {
            signInSheet
        }
        .alert("Couldn't Sign In", isPresented: Binding(
            get: { signInError != nil },
            set: { if !$0 { signInError = nil } }
        )) {
            Button("OK", role: .cancel) { signInError = nil }
        } message: {
            Text(signInError ?? "")
        }
    }
    
    private var connectionFooter: String {
        switch connection {
        case .apiKey:
            "Reviews use your OpenAI API key. The key stays in the Keychain on this device."
        case .chatGPT:
            "Reviews use your ChatGPT subscription. Sign-in stays in the Keychain on this device."
        }
    }
    
    private func refreshChatGPT() {
        chatGPTSignedIn = ChatGPTAuth.isSignedIn
        chatGPTEmail = ChatGPTAuth.signedInEmail
    }
    
    private var signInPresented: Binding<Bool> {
        Binding(
            get: { signInURL != nil },
            set: { presented in
                if !presented {
                    ChatGPTAuth.finishBrowser(.failure(ChatGPTAuthError.cancelled))
                    signInURL = nil
                }
            }
        )
    }
    
    @ViewBuilder
    private var signInSheet: some View {
        if let url = signInURL {
            ChatGPTSignInBrowser(url: url) {
                signInURL = nil
            }
        }
    }
    
    private func startChatGPTSignIn() {
        guard !signingIn else { return }
        signingIn = true
        Task {
            do {
                try await ChatGPTAuth.signIn(
                    present: { signInURL = $0 },
                    dismiss: { signInURL = nil }
                )
                refreshChatGPT()
            } catch let error as ChatGPTAuthError {
                if case .cancelled = error {
                    // Closing the browser is not an error worth interrupting for.
                } else {
                    signInError = error.message
                }
            } catch {
                signInError = error.localizedDescription
            }
            signingIn = false
            signInURL = nil
        }
    }
}

// MARK: - Appearance & Notifications

struct AppearanceSettingsView: View {
    var viewModel: XtraDashboardViewModel
    @State private var widgetStyle = XtraWidgetStyle.load()
    
    private func updateWidgetStyle(_ change: (inout XtraWidgetStyle) -> Void) {
        change(&widgetStyle)
        XtraWidgetStyle.save(widgetStyle)
        WidgetCenter.shared.reloadAllTimelines()
    }
    
    
    var body: some View {
        List {
            Section {
                Picker("Theme", selection: Binding(
                    get: { viewModel.theme },
                    set: { viewModel.setTheme($0) }
                )) {
                    ForEach(XtraTheme.allCases) { theme in
                        Label(theme.title, systemImage: theme.symbol).tag(theme)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Theme")
            } footer: {
                Text("System follows your iPhone's appearance setting.")
            }
            
            XtraPro.icons
            
            Section {
                WidgetBackgroundPicker(selection: Binding(
                    get: { widgetStyle.background },
                    set: { newValue in updateWidgetStyle { $0.background = newValue } }
                ))
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Widget")
            } footer: {
                Text("Auto follows your iPhone's appearance. Light and Dark override it for the widget. If your Home Screen is set to Clear or Tinted in iOS, iOS styles the widget itself and this doesn't apply.")
            }
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Build type

/// Implemented by DeveloperSettings.swift. Lets Settings open the Developer screen without
/// referencing it, so the app compiles with or without that file.
protocol XtraDeveloperScreenProvider: NSObjectProtocol {
    @MainActor static func makeView(viewModel: XtraDashboardViewModel) -> AnyView
}

enum XtraBuild {
    /// The Developer screen from DeveloperSettings.swift, found by name at runtime.
    /// nil when that file isn't in the build, so deleting it just hides the row.
    static var developerScreen: XtraDeveloperScreenProvider.Type? {
        NSClassFromString("XtraDeveloperScreen") as? XtraDeveloperScreenProvider.Type
    }
}

struct NotificationsSettingsView: View {
    var viewModel: XtraDashboardViewModel
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var showsDeniedAlert = false
    
    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                let minutes = viewModel.streakReminderMinutes
                return Calendar.current.date(
                    bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                viewModel.setStreakReminderMinutes((parts.hour ?? 19) * 60 + (parts.minute ?? 0))
            }
        )
    }
    
    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
    
    var body: some View {
        List {
            if status == .denied {
                Section {
                    Button("Open iOS Settings", action: openSystemSettings)
                } footer: {
                    Text("Notifications are turned off for Xtra.")
                }
            }
            
            Section {
                Toggle("Streak Reminder", isOn: Binding(
                    get: { viewModel.streakReminderEnabled },
                    set: { on in
                        Task {
                            let ok = await viewModel.setStreakReminder(on)
                            status = await XtraNotifications.authorizationStatus()
                            if on && !ok { showsDeniedAlert = true }
                        }
                    }
                ))
                
                if viewModel.streakReminderEnabled {
                    DatePicker("Remind me at", selection: reminderTime, displayedComponents: .hourAndMinute)
                }
            } footer: {
                Text("Sent only if you haven't posted yet today. Open Xtra now and then so it knows when you've posted.")
            }
            
            Section {
                Toggle("Goal Alerts", isOn: Binding(
                    get: { viewModel.goalNotificationsEnabled },
                    set: { on in
                        Task {
                            let ok = await viewModel.setGoalNotifications(on)
                            status = await XtraNotifications.authorizationStatus()
                            if on && !ok { showsDeniedAlert = true }
                        }
                    }
                ))
            } footer: {
                Text("Get a heads-up when your Main Account is within 5% of its follower goal, and when you reach it. iOS decides when Xtra can check in the background, so alerts can arrive late.")
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { status = await XtraNotifications.authorizationStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { status = await XtraNotifications.authorizationStatus() }
            }
        }
        .alert("Notifications Are Off", isPresented: $showsDeniedAlert) {
            Button("Open iOS Settings", action: openSystemSettings)
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Allow notifications for Xtra in iOS Settings to use reminders.")
        }
    }
}

// MARK: - Dashboard range

/// Native segmented control: labels on a track, with the system white highlight on the selected item.
struct DashboardRangeControl: View {
    let options: [XtraAnalyticsRange]
    let selection: XtraAnalyticsRange
    let title: (XtraAnalyticsRange) -> String
    let onSelect: (XtraAnalyticsRange) -> Void
    
    var body: some View {
        Picker("Dashboard Range", selection: Binding(
            get: { selection },
            set: { onSelect($0) }
        )) {
            ForEach(options) { range in
                Text(title(range)).tag(range)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
    }
}

/// Dashboard Range as the system `Slider` with stepped ticks (iOS 26), the same control Settings → Battery →
/// Charging → Charge Limit uses. The system draws the track, thumb, tick dots and labels. Nothing is applied
/// until the finger lifts, so a blocked stop can show its alert and snap back.
private struct SettingsDashboardRangeControl: View {
    let options: [XtraAnalyticsRange]
    let index: Int
    @Binding var draft: Double?
    let title: (XtraAnalyticsRange) -> String
    let onCommit: () -> Void
    
    /// One slider value per option: 0, 1, 2, 3.
    private var stops: [Double] {
        var values: [Double] = []
        for stop in 0..<options.count { values.append(Double(stop)) }
        return values
    }
    
    private var upperBound: Double {
        Double(max(options.count - 1, 1))
    }
    
    private var sliderValue: Binding<Double> {
        Binding<Double>(
            get: { draft ?? Double(index) },
            // Follows the finger freely. Snapping to a stop happens when it lifts, never mid-drag.
            set: { draft = min(max($0, 0), upperBound) }
        )
    }
    
    /// How far the system thumb's centre sits in from each end of the track. The titles are lined up with
    /// the stops using this, so it is the one number to nudge if they look slightly off.
    private static let thumbInset: CGFloat = 20
    
    private var selectedStop: Int {
        let raw = Int((draft ?? Double(index)).rounded())
        return min(max(raw, 0), max(options.count - 1, 0))
    }
    
    private func titleX(_ stop: Int, width: CGFloat) -> CGFloat {
        guard options.count > 1 else { return width / 2 }
        let span = max(width - Self.thumbInset * 2, 1)
        return Self.thumbInset + span * CGFloat(stop) / CGFloat(options.count - 1)
    }
    
    private var titles: some View {
        GeometryReader { geo in
            ForEach(Array(options.enumerated()), id: \.offset) { stop, range in
                Text(title(range))
                    .font(.caption.weight(stop == selectedStop ? .semibold : .regular))
                    .foregroundStyle(stop == selectedStop ? Color.primary : Color.secondary)
                    .fixedSize()
                    .position(x: titleX(stop, width: geo.size.width), y: geo.size.height / 2)
            }
        }
        .frame(height: 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    
    var body: some View {
        VStack(spacing: 2) {
            Slider(value: sliderValue, in: 0...upperBound) {
                Text("Dashboard Range")
            } ticks: {
                SliderTickContentForEach(stops, id: \.self) { stop in
                    SliderTick(stop)
                }
            } onEditingChanged: { isEditing in
                // Only when the finger lifts: settle on the nearest stop, then apply it.
                guard !isEditing else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    draft = Double(selectedStop)
                    onCommit()
                }
            }
            
            titles
        }
    }
}

/// Home screen range control. Hidden unless it is switched on in Data and the selected account has a month of data.
struct DashboardRangeSliderCard: View {
    var viewModel: XtraDashboardViewModel
    
    private func shortTitle(_ range: XtraAnalyticsRange) -> String {
        switch range {
        case .week: return "7 Days"
        case .month: return "30 Days"
        case .quarter: return "90 Days"
        case .year: return "1 Year"
        }
    }
    
    private func selectRange(_ range: XtraAnalyticsRange) {
        guard range != viewModel.tileRange else { return }
        viewModel.setDashboardRange(range)
    }
    
    var body: some View {
        if viewModel.showsDashboardRangeSlider {
            DashboardRangeControl(
                options: viewModel.selectedAccountAvailableRanges,
                selection: viewModel.tileRange,
                title: shortTitle,
                onSelect: selectRange
            )
        }
    }
}

// MARK: - Data Settings

struct DataSettingsView: View {
    var viewModel: XtraDashboardViewModel
    /// Closes Settings after everything has been reset.
    let onReset: () -> Void
    
    @State private var confirmReset = false
    @State private var showsImporter = false
    @State private var importErrorMessage: String? = nil
    @State private var importResultMessage: String? = nil
    /// A backup that would go over the free account limit, waiting for the user's decision.
    @State private var pendingLimitedImport: PendingImport? = nil
    /// On by default. The actual syncing lives in `XtraCloudSync`.
    @AppStorage(XtraCloud.toggleKey) private var iCloudSyncEnabled = true
    
    struct PendingImport {
        let trimmed: XtraPersistentStore
        let totalNew: Int
        let allowedNew: Int
    }
    
    /// The slider position while it is being dragged. Nothing is applied until the finger lifts.
    @State private var rangeDraft: Double? = nil
    @State private var rangeBlockMessage: String? = nil
    
    private var rangeOptions: [XtraAnalyticsRange] { XtraAnalyticsRange.allCases }
    
    private var rangeIndex: Int {
        rangeOptions.firstIndex(of: viewModel.dashboardRange) ?? 0
    }
    
    private func shortTitle(_ range: XtraAnalyticsRange) -> String {
        switch range {
        case .week: return "7 Days"
        case .month: return "30 Days"
        case .quarter: return "90 Days"
        case .year: return "1 Year"
        }
    }
    
    /// Applies the slider position, or explains why it can't be used and snaps back.
    /// A blocked stop must not commit again while its alert is up. Clearing the drag
    /// redraws the slider, and that redraw was ending the gesture on 1Y over and over.
    private func commitRange() {
        guard rangeBlockMessage == nil, let draft = rangeDraft else { return }
        let range = rangeOptions[min(max(Int(draft.rounded()), 0), rangeOptions.count - 1)]
        rangeDraft = nil
        guard range != viewModel.dashboardRange else { return }
        if let reason = viewModel.rangeBlockReason(for: range) {
            rangeBlockMessage = reason
        } else {
            viewModel.setDashboardRange(range)
        }
    }
    
    var body: some View {
        List {
            Section {
                Toggle("iCloud Sync", isOn: $iCloudSyncEnabled)
                    .onChange(of: iCloudSyncEnabled) { _, isOn in
                        if isOn { XtraCloudSync.shared.syncNow() }
                    }
                
                Toggle("Shared History", isOn: Binding(
                    get: { viewModel.sharedHistoryEnabled },
                    set: { viewModel.setSharedHistory($0) }
                ))
            } footer: {
                Text(syncFooter)
            }
            
            Section {
                SettingsDashboardRangeControl(
                    options: rangeOptions,
                    index: rangeIndex,
                    draft: $rangeDraft,
                    title: shortTitle,
                    onCommit: commitRange
                )
                
                Toggle("Dashboard Range on Home", isOn: Binding(
                    get: { viewModel.homeDashboardRangeEnabled },
                    set: { viewModel.setHomeDashboardRangeEnabled($0) }
                ))
            } header: {
                Text("Dashboard Range")
            }
            
            Section {
                if let data = viewModel.exportAllData() {
                    ShareLink(
                        item: XtraFullExport(data: data),
                        preview: SharePreview("Xtra backup (all accounts)")
                    ) {
                        Label("Export All Accounts", systemImage: "square.and.arrow.up")
                    }
                }
                
                Button {
                    showsImporter = true
                } label: {
                    Label("Import Data", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Importing merges a backup into Xtra. Nothing is overwritten.")
            }
            
            Section {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Text("Reset All Data")
                }
                .confirmationDialog(
                    "Reset all Xtra data?",
                    isPresented: $confirmReset,
                    titleVisibility: .visible
                ) {
                    Button("Reset Everything", role: .destructive) {
                        viewModel.resetAllAppData()
                        onReset()
                    }
                    Button("Cancel", role: .cancel) { }
                } message: {
                    Text("This removes every tracked account, goal, and all logged history. With iCloud Sync on, it's removed from your other devices too. It can't be undone.")
                }
            }
        }
        .navigationTitle("Data")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: [.json]
        ) { result in
            switch result {
            case .success(let url):
                importData(from: url)
            case .failure(let error):
                importErrorMessage = error.localizedDescription
            }
        }
        .alert("Can't Use That Range", isPresented: Binding(
            get: { rangeBlockMessage != nil },
            set: { if !$0 { rangeBlockMessage = nil } }
        )) {
            Button("OK") { rangeBlockMessage = nil }
        } message: {
            Text(rangeBlockMessage ?? "")
        }
        .alert("Import Error", isPresented: Binding(
            get: { importErrorMessage != nil },
            set: { if !$0 { importErrorMessage = nil } }
        )) {
            Button("OK") { importErrorMessage = nil }
        } message: {
            Text(importErrorMessage ?? "Unknown error occurred.")
        }
        .alert("Account Limit Reached", isPresented: limitAlertBinding) {
            limitAlertButtons
        } message: {
            Text(limitAlertMessage)
        }
        .alert("Import Complete", isPresented: Binding(
            get: { importResultMessage != nil },
            set: { if !$0 { importResultMessage = nil } }
        )) {
            Button("OK") { importResultMessage = nil }
        } message: {
            Text(importResultMessage ?? "")
        }
    }
    
    private var syncFooter: String {
        var text = "iCloud Sync keeps your accounts and history on all your devices. Shared History fills chart gaps from Twidget's community pool, and your usernames are sent to its server."
        if iCloudSyncEnabled && !XtraCloud.isAvailable {
            text += " Sign in to iCloud in the iOS Settings app to start syncing."
        }
        return text
    }
    
    // MARK: Import limit alert (kept as small pieces so the compiler can type-check them quickly)
    
    private var limitAlertBinding: Binding<Bool> {
        Binding(
            get: { pendingLimitedImport != nil },
            set: { newValue in
                if !newValue { pendingLimitedImport = nil }
            }
        )
    }
    
    @ViewBuilder
    private var limitAlertButtons: some View {
        if let pending = pendingLimitedImport {
            Button(limitConfirmTitle(for: pending)) {
                finishImport(pending.trimmed)
                pendingLimitedImport = nil
            }
        }
        Button("Cancel", role: .cancel) {
            pendingLimitedImport = nil
        }
    }
    
    private func limitConfirmTitle(for pending: PendingImport) -> String {
        if pending.allowedNew == 0 { return "Merge Existing Accounts Only" }
        let noun = pending.allowedNew == 1 ? "Account" : "Accounts"
        return "Import \(pending.allowedNew) New \(noun)"
    }
    
    private var limitAlertMessage: String {
        guard let pending = pendingLimitedImport else { return "" }
        let limit = XtraPro.freeAccountLimit
        let noun = pending.totalNew == 1 ? "account" : "accounts"
        var text = "This backup has \(pending.totalNew) new \(noun), which goes over the \(limit)-account limit. "
        text += XtraPro.importPrefix
        if pending.allowedNew > 0 {
            text += "only the first \(pending.allowedNew) will be imported."
        } else {
            text += "only data for accounts you already track will be merged."
        }
        return text
    }
    
    private func importData(from url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            importErrorMessage = "Could not access the selected file."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(XtraPersistentStore.self, from: data) else {
            importErrorMessage = "Invalid or corrupted backup file."
            return
        }
        guard !decoded.trackedHandles.isEmpty else {
            importErrorMessage = "That backup doesn't contain any accounts."
            return
        }
        
        // Without Xtra Pro, a backup can't take you past the free account limit.
        if !XtraPro.isEnabled {
            let existing = Set(viewModel.store.trackedHandles.map { $0.lowercased() })
            var seen = Set<String>()
            var newHandles: [String] = []
            for handle in decoded.trackedHandles {
                let key = handle.lowercased()
                if !existing.contains(key), seen.insert(key).inserted { newHandles.append(handle) }
            }
            let slots = max(0, XtraPro.freeAccountLimit - viewModel.store.trackedHandles.count)
            if newHandles.count > slots {
                let keep = Set(newHandles.prefix(slots).map { $0.lowercased() })
                var trimmed = decoded
                trimmed.trackedHandles = decoded.trackedHandles.filter {
                    existing.contains($0.lowercased()) || keep.contains($0.lowercased())
                }
                if let selected = trimmed.selectedHandle,
                   !trimmed.trackedHandles.contains(where: { $0.caseInsensitiveCompare(selected) == .orderedSame }) {
                    trimmed.selectedHandle = nil
                }
                pendingLimitedImport = PendingImport(trimmed: trimmed, totalNew: newHandles.count, allowedNew: slots)
                return
            }
        }
        
        finishImport(decoded)
    }
    
    private func finishImport(_ backup: XtraPersistentStore) {
        let summary = viewModel.importBackup(backup)
        
        var parts: [String] = []
        if summary.added > 0 {
            parts.append("Added \(summary.added) \(summary.added == 1 ? "account" : "accounts")")
        }
        if summary.merged > 0 {
            parts.append("merged data for \(summary.merged) existing \(summary.merged == 1 ? "account" : "accounts")")
        }
        let text = parts.joined(separator: " and ")
        importResultMessage = text.prefix(1).uppercased() + text.dropFirst() + "."
        
        Task {
            await viewModel.refreshActiveAccount()
        }
    }
}

// MARK: - About Sheet

/// Fill in `appID` once the app exists in App Store Connect (the number in its App Store URL,
/// like apps.apple.com/app/id1234567890). Until then Rate and Share show as unavailable.
enum XtraAppStore {
    static let appID: String? = "6834485584"
    
    static var appURL: URL? {
        appID.flatMap { URL(string: "https://apps.apple.com/app/id\($0)") }
    }
    
    static var reviewURL: URL? {
        appID.flatMap { URL(string: "https://apps.apple.com/app/id\($0)?action=write-review") }
    }
}

struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss
    
    /// Read from the app's Info.plist, so it follows the Version field in Xcode's
    /// General tab with nothing to edit here. The build number is deliberately not shown.
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        return "Version \(version)"
    }
    
    /// The home screen icon currently in use, so the About tile matches it.
    private var currentIconImage: UIImage? {
        XtraPro.currentIcon
    }
    
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 16) {
                        if let uiImage = currentIconImage {
                            Image(uiImage: uiImage)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 60, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Xtra: X Stats Tracker")
                                .font(.title2.bold())
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                            Text(versionText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                
                Section {
                    if let url = XtraAppStore.reviewURL {
                        Link("Rate Xtra", destination: url)
                    } else {
                        // Placeholder until XtraAppStore.appID is set: looks live, does nothing.
                        Button("Rate Xtra") {}
                            .foregroundStyle(.tint)
                    }
                    
                    if let url = XtraAppStore.appURL {
                        ShareLink("Share Xtra", item: url)
                    } else {
                        Button("Share Xtra") {}
                            .foregroundStyle(.tint)
                    }
                }
                
                Section("Support") {
                    Link(destination: URL(string: "https://xtra.jcdalgleish.com/privacy")!) {
                        HStack {
                            Text("Privacy Policy")
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Link(destination: URL(string: "mailto:hello@jcdalgleish.com?subject=Xtra%20Feedback")!) {
                        HStack {
                            Text("Send Feedback")
                            Spacer()
                            Image(systemName: "envelope")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                
                Section {
                    HStack {
                        Text("Created By")
                        Spacer()
                        Text("Jason C. Dalgleish")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Data Provider")
                        Spacer()
                        Text("FxTwitter API")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Inspired by")
                        Spacer()
                        Text("Twidget")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Credits")
                } footer: {
                    Text("Xtra is an independent app and isn't affiliated with, endorsed by, or sponsored by X Corp.")
                }
            }
            .navigationTitle("About Xtra")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
