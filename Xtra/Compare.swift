import SwiftUI

// MARK: - Comparison data

/// The numbers the Compare sheet shows for one account. Built by
/// `XtraDashboardViewModel.comparisonStats(for:)` from saved data.
struct ComparisonStats {
    let handle: String
    let profile: XtraProfile
    let followers: Int
    let following: Int
    let weekDelta: Int?
    let growthPercent: Double?
    let posts: Int
    let likes: Int
    let reposts: Int
    let replies: Int
    let quotes: Int
    /// Nil when the API gave no bookmark counts, so it isn't shown as 0.
    let saves: Int?
    let views: Int
    let avgLikes: Int?
    let engagementPercent: Double?
    let streak: Int
    /// 7 for weekly, 30 for monthly.
    let periodDays: Int
}

// MARK: - Range

enum CompareRange: String, CaseIterable, Identifiable {
    case week = "Weekly"
    case month = "Monthly"
    
    var id: String { rawValue }
    var days: Int { self == .week ? 7 : 30 }
    var word: String { self == .week ? "week" : "month" }
}

// MARK: - Compare sheet

/// Two tracked accounts side by side. Opens as a sheet from the toolbar, like Settings.
struct XtraCompareSheet: View {
    var viewModel: XtraDashboardViewModel
    
    @State private var leftPick: String?
    @State private var rightPick: String?
    @State private var nestedSheet: XtraSheet?
    @State private var showsAccountLimitAlert = false
    @State private var range: CompareRange = .week
    
    private var handles: [String] { viewModel.store.trackedHandles }
    
    private func isTracked(_ handle: String) -> Bool {
        handles.contains { $0.caseInsensitiveCompare(handle) == .orderedSame }
    }
    
    /// Left side: the pick if it is still tracked, otherwise the account open on the dashboard.
    private var left: String? {
        if let pick = leftPick, isTracked(pick) { return pick }
        return viewModel.activeHandle ?? handles.first
    }
    
    /// Right side: the pick unless it matches the left, otherwise the first other account.
    private var right: String? {
        let leftKey = left?.lowercased()
        if let pick = rightPick, isTracked(pick), pick.lowercased() != leftKey { return pick }
        return handles.first { $0.lowercased() != leftKey }
    }
    
    private var refreshKey: String { "\(left ?? "")|\(right ?? "")" }
    
    /// Monthly leans on the 30 days Shared History keeps, so it only needs Shared History on in Data
    /// Settings, whatever the Dashboard Range is. Without it the sheet stays on Weekly.
    private var monthlyAvailable: Bool { viewModel.compareMonthlyAvailable }
    private var activeRange: CompareRange { monthlyAvailable ? range : .week }
    
    private var isRefreshing: Bool { !viewModel.comparisonRefreshing.isEmpty }
    
    private func requestAddAccount() {
        if viewModel.hasReachedFreeAccountLimit {
            showsAccountLimitAlert = true
        } else {
            nestedSheet = .addAccount
        }
    }
    
    /// Refreshes both accounts, skipping any that were updated in the last couple of minutes.
    private func refresh() async {
        guard let l = left, let r = right else { return }
        let stale = [l, r].filter { handle in
            guard let updated = viewModel.store.profiles[handle.lowercased()]?.lastUpdated else { return true }
            return Date().timeIntervalSince(updated) > 120
        }
        let model = viewModel
        await withTaskGroup(of: Void.self) { group in
            for handle in stale {
                group.addTask { await model.refreshForComparison(handle) }
            }
        }
        // Monthly's 30 days of posts come from Shared History, so read those for both accounts.
        if model.compareMonthlyAvailable {
            await withTaskGroup(of: Void.self) { group in
                for handle in [l, r] {
                    group.addTask { await model.refreshBridgePostsForComparison(handle) }
                }
            }
        }
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let l = left, let r = right {
                        comparison(left: l, right: r)
                    } else {
                        needsSecondAccount
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 36)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    rangeMenu
                }
            }
            .task(id: refreshKey) { await refresh() }
            .accountLimitAlert(isPresented: $showsAccountLimitAlert)
            .sheet(item: $nestedSheet) { _ in
                XtraOnboardingFlowView(viewModel: viewModel, isAddingAnother: true)
                    .presentationSizing(.form)
                    .preferredColorScheme(viewModel.theme.colorScheme)
            }
        }
        .presentationDragIndicator(.visible)
    }
    
    // MARK: Empty state
    
    private var needsSecondAccount: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.2")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Add a second account")
                .font(.headline)
            Text("Compare followers, engagement and posting side by side.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                requestAddAccount()
            } label: {
                Label("Add Account", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
    
    // MARK: Comparison
    
    @ViewBuilder
    private func comparison(left l: String, right r: String) -> some View {
        let a = viewModel.comparisonStats(for: l, days: activeRange.days)
        let b = viewModel.comparisonStats(for: r, days: activeRange.days)
        
        // Free floating: no box behind the account info.
        HStack(alignment: .top, spacing: 8) {
            accountHeader(selected: l, stats: a, isLeft: true)
            Text("vs")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 28)
            accountHeader(selected: r, stats: b, isLeft: false)
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
        
        if let a, let b {
            CompareFollowersTile(left: a, right: b)
            
            CompareGrowthTile(left: a, right: b, periodWord: activeRange.word)
            
            CompareEngagementTile(main: engagementRow(a, b), breakdown: breakdownRows(a, b))
            
            ForEach(statRows(a, b)) { row in
                CompareStatTile(row: row)
            }
            
            HStack(spacing: 6) {
                if isRefreshing {
                    ProgressView().controlSize(.small)
                    Text("Updating...")
                } else {
                    Text("Last \(activeRange.days) days. Posts, engagement and views count original posts only.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
        } else {
            VStack(spacing: 10) {
                if isRefreshing {
                    ProgressView()
                    Text("Loading accounts...")
                } else {
                    Text("Couldn't load both accounts yet. Check your connection and reopen Compare.")
                        .multilineTextAlignment(.center)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 50)
        }
    }
    
    private var rangeMenu: some View {
        Menu {
            Picker("Range", selection: Binding(
                get: { activeRange },
                set: { range = $0 }
            )) {
                Text("Weekly").tag(CompareRange.week)
                Text("Monthly")
                    .tag(CompareRange.month)
                    .disabled(!monthlyAvailable)
            }
            .pickerStyle(.inline)
            if !monthlyAvailable {
                Text("Monthly needs Shared History turned on in Data Settings.")
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .accessibilityLabel("Range, \(activeRange.rawValue)")
    }
    
    /// Avatar, name and handle for one side. Tapping it picks a different account.
    private func accountHeader(selected: String, stats: ComparisonStats?, isLeft: Bool) -> some View {
        let otherKey = (isLeft ? right : left)?.lowercased()
        let profile = stats?.profile ?? viewModel.store.profiles[selected.lowercased()]
        let selection = Binding<String>(
            get: { handles.first { $0.lowercased() == selected.lowercased() } ?? selected },
            set: { if isLeft { leftPick = $0 } else { rightPick = $0 } }
        )
        return Menu {
            Section(isLeft ? "Left Account" : "Right Account") {
                // Inline Picker: system checkmark for the selection, colored badge per row.
                Picker(isLeft ? "Left Account" : "Right Account", selection: selection) {
                    ForEach(handles, id: \.self) { handle in
                        XtraAccountMenuRow(
                            handle: handle,
                            kind: viewModel.store.profiles[handle.lowercased()]?.verification
                        )
                        .tag(handle)
                        .disabled(handle.lowercased() == otherKey && handles.count > 2)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        } label: {
            VStack(spacing: 10) {
                HighResAvatarView(profile: profile, size: 84)
                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        Text(stats?.profile.displayName ?? selected)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        VerificationBadge(kind: profile?.verification, size: 14)
                    }
                    HStack(spacing: 5) {
                        Text("@\(stats?.handle ?? selected)")
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    // MARK: Rows
    
    private enum Format {
        nonisolated static func compact(_ value: Int) -> String {
            value.formatted(.number.notation(.compactName))
        }
        static func optional(_ value: Int?) -> String {
            guard let value else { return "\u{2013}" }
            return compact(value)
        }
        static func percent(_ value: Double?) -> String {
            guard let value else { return "\u{2013}" }
            return String(format: "%.1f%%", value)
        }
        static func days(_ value: Int) -> String {
            value == 1 ? "1 day" : "\(value) days"
        }
    }
    
    /// The headline of the engagement group: engagement rate.
    private func engagementRow(_ a: ComparisonStats, _ b: ComparisonStats) -> CompareRow {
        CompareRow(id: "engagement", title: "Engagement", symbol: "percent", tint: .orange,
                   left: Format.percent(a.engagementPercent), right: Format.percent(b.engagementPercent),
                   leftValue: a.engagementPercent, rightValue: b.engagementPercent)
    }
    
    /// What the engagement rate is made of. Colors match the Engagement Mix donut.
    private func breakdownRows(_ a: ComparisonStats, _ b: ComparisonStats) -> [CompareRow] {
        [
            CompareRow(id: "likes", title: "Likes", symbol: "heart.fill", tint: .pink,
                       left: Format.compact(a.likes), right: Format.compact(b.likes),
                       leftValue: Double(a.likes), rightValue: Double(b.likes)),
            CompareRow(id: "replies", title: "Replies", symbol: "bubble.left.fill", tint: .blue,
                       left: Format.compact(a.replies), right: Format.compact(b.replies),
                       leftValue: Double(a.replies), rightValue: Double(b.replies)),
            CompareRow(id: "reposts", title: "Reposts", symbol: "arrow.2.squarepath", tint: .green,
                       left: Format.compact(a.reposts), right: Format.compact(b.reposts),
                       leftValue: Double(a.reposts), rightValue: Double(b.reposts)),
            CompareRow(id: "quotes", title: "Quotes", symbol: "quote.bubble.fill", tint: .purple,
                       left: Format.compact(a.quotes), right: Format.compact(b.quotes),
                       leftValue: Double(a.quotes), rightValue: Double(b.quotes)),
            // Saves is left blank (no bar) unless both accounts have bookmark counts.
            CompareRow(id: "saves", title: "Saves", symbol: "bookmark.fill", tint: .orange,
                       left: Format.optional(a.saves), right: Format.optional(b.saves),
                       leftValue: (a.saves != nil && b.saves != nil) ? Double(a.saves ?? 0) : nil,
                       rightValue: (a.saves != nil && b.saves != nil) ? Double(b.saves ?? 0) : nil)
        ]
    }
    
    /// The tiles that stand on their own after the engagement group.
    private func statRows(_ a: ComparisonStats, _ b: ComparisonStats) -> [CompareRow] {
        [
            CompareRow(id: "views", title: "Views", symbol: "eye.fill", tint: .purple,
                       left: Format.compact(a.views), right: Format.compact(b.views),
                       leftValue: Double(a.views), rightValue: Double(b.views)),
            CompareRow(id: "posts", title: "Posts", symbol: "text.bubble.fill", tint: .orange,
                       left: "\(a.posts)", right: "\(b.posts)",
                       leftValue: Double(a.posts), rightValue: Double(b.posts)),
            CompareRow(id: "streak", title: "Posting Streak", symbol: "flame.fill", tint: .green,
                       left: Format.days(a.streak), right: Format.days(b.streak),
                       leftValue: Double(a.streak), rightValue: Double(b.streak))
        ]
    }
}

// MARK: - Row model

/// One stat in the comparison. The side with the higher value is shown at full strength and
/// the other one dimmed. A tie, or a missing value, dims neither.
struct CompareRow: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let tint: Color
    let left: String
    let right: String
    var leftValue: Double? = nil
    var rightValue: Double? = nil
    
    var leftDimmed: Bool {
        guard let l = leftValue, let r = rightValue else { return false }
        return r > l
    }
    
    var rightDimmed: Bool {
        guard let l = leftValue, let r = rightValue else { return false }
        return l > r
    }
}

// MARK: - Followers tile

/// The first tile: both follower counts. How fast each one is growing is in the Growth tile.
struct CompareFollowersTile: View {
    let left: ComparisonStats
    let right: ComparisonStats
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Followers", systemImage: "person.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.blue)
            
            HStack(alignment: .top, spacing: 12) {
                side(left, dimmed: right.followers > left.followers, alignment: .leading)
                side(right, dimmed: left.followers > right.followers, alignment: .trailing)
            }
            
            CompareSplitBar(left: Double(left.followers), right: Double(right.followers), tint: .blue)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
    
    private func side(_ stats: ComparisonStats, dimmed: Bool, alignment: HorizontalAlignment) -> some View {
        Text(stats.followers.formatted())
            .font(.system(.largeTitle, design: .rounded).weight(.bold))
            .foregroundStyle(dimmed ? Color.secondary : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
    }
}

// MARK: - Growth tile

/// Percent growth for both accounts, with the follower change under each and a split bar.
/// Percent, not raw counts, so a small account and a big one can be compared fairly.
struct CompareGrowthTile: View {
    let left: ComparisonStats
    let right: ComparisonStats
    var periodWord: String = "week"
    
    private let tint = Color.teal
    
    private var leftValue: Double? { left.growthPercent }
    private var rightValue: Double? { right.growthPercent }
    
    private var leftDimmed: Bool {
        guard let l = leftValue, let r = rightValue else { return false }
        return r > l
    }
    
    private var rightDimmed: Bool {
        guard let l = leftValue, let r = rightValue else { return false }
        return l > r
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Growth", systemImage: "chart.line.uptrend.xyaxis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            
            HStack(alignment: .top, spacing: 12) {
                side(left, percent: leftValue, dimmed: leftDimmed, alignment: .leading)
                side(right, percent: rightValue, dimmed: rightDimmed, alignment: .trailing)
            }
            
            // An account that lost followers counts as 0 here, so the bar only splits growth.
            if let l = leftValue, let r = rightValue {
                CompareSplitBar(left: l, right: r, tint: tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
    
    private func side(_ stats: ComparisonStats, percent: Double?, dimmed: Bool, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(Self.percentText(percent))
                .font(.system(.title, design: .rounded).weight(.bold))
                .foregroundStyle(dimmed ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            
            if let delta = stats.weekDelta, delta != 0 {
                let isPositive = delta > 0
                HStack(spacing: 3) {
                    Image(systemName: isPositive ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption2.weight(.bold))
                    Text("\(isPositive ? "+" : "")\(delta.formatted()) this \(periodWord)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(isPositive ? Color.green : Color.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
    }
    
    /// "+1.2%", "-0.4%", or two decimals under 1% so a big account's growth doesn't read as 0.
    static func percentText(_ value: Double?) -> String {
        guard let value else { return "\u{2013}" }
        if abs(value) < 0.005 { return "0%" }
        let format = abs(value) < 1 ? "%+.2f%%" : "%+.1f%%"
        return String(format: format, value)
    }
}

// MARK: - Value pair

/// One stat's two numbers: the left account's on the left, the right account's on the right.
/// The lower one is dimmed.
struct CompareValuePair: View {
    let row: CompareRow
    var font: Font = .system(.title, design: .rounded).weight(.bold)
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            value(row.left, dimmed: row.leftDimmed)
                .frame(maxWidth: .infinity, alignment: .leading)
            value(row.right, dimmed: row.rightDimmed)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    
    private func value(_ text: String, dimmed: Bool) -> some View {
        Text(text)
            .font(font)
            .foregroundStyle(dimmed ? Color.secondary : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
    }
}

// MARK: - Stat tile

/// A full-width dashboard-style tile for one stat, with a split bar under the numbers.
struct CompareStatTile: View {
    let row: CompareRow
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(row.title, systemImage: row.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(row.tint)
                .lineLimit(1)
            
            CompareValuePair(row: row)
            
            if let l = row.leftValue, let r = row.rightValue {
                CompareSplitBar(left: l, right: r, tint: row.tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Engagement group

/// Engagement rate on top, then what it is made of (likes, replies, reposts, quotes, saves)
/// in the same card.
struct CompareEngagementTile: View {
    let main: CompareRow
    let breakdown: [CompareRow]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(main.title, systemImage: main.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(main.tint)
                .lineLimit(1)
            
            CompareValuePair(row: main)
            
            if let l = main.leftValue, let r = main.rightValue {
                CompareSplitBar(left: l, right: r, tint: main.tint)
            }
            
            ForEach(breakdown) { row in
                Divider()
                CompareBreakdownRow(row: row)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
}

/// A smaller row inside the engagement card.
private struct CompareBreakdownRow: View {
    let row: CompareRow
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(row.title, systemImage: row.symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(row.tint)
                .lineLimit(1)
            
            CompareValuePair(row: row, font: .system(.title3, design: .rounded).weight(.bold))
            
            if let l = row.leftValue, let r = row.rightValue {
                CompareSplitBar(left: l, right: r, tint: row.tint, thickness: 8, showsPercent: false)
            }
        }
    }
}

// MARK: - Split bar

/// The same split bar the dashboard uses for Followers vs Following, here for one stat across the
/// two accounts. The left account is the solid side and sits on the left, so the bar lines up with
/// the numbers above it. Nothing is drawn when both sides are zero.
struct CompareSplitBar: View {
    let left: Double
    let right: Double
    /// The stat's own color: solid for the left account, lighter for the right.
    let tint: Color
    var thickness: CGFloat = 14
    var showsPercent: Bool = true
    
    private var total: Double { max(left, 0) + max(right, 0) }
    private var leftShare: Double { total > 0 ? max(left, 0) / total : 0.5 }
    private var leftPercent: Int { Int((leftShare * 100).rounded()) }
    
    var body: some View {
        if total > 0 {
            VStack(spacing: 6) {
                SplitBar(leadingShare: leftShare, leadingColor: tint, trailingColor: tint.opacity(0.4))
                    .frame(height: thickness)
                if showsPercent {
                    HStack {
                        Text("\(leftPercent)%")
                        Spacer()
                        Text("\(100 - leftPercent)%")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
        }
    }
}
