import SwiftUI
import Charts
import Observation
import UniformTypeIdentifiers
import UserNotifications
import Photos
import BackgroundTasks
import WidgetKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// ⚠️ Target membership: Xtra (app) ONLY.

// MARK: - App

@main
struct XtraApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .task { XtraPro.start() }
        }
        .backgroundTask(.appRefresh(XtraBackgroundRefresh.identifier)) {
            await XtraBackgroundRefresh.handle()
        }
    }
}

// MARK: - Main ContentView

struct ContentView: View {
    @State private var viewModel = XtraDashboardViewModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var isCollapsed: Bool = false
    @State private var showsAccountLimitAlert = false
    /// Width of the scroll area. Drives the layout so it adapts to iPad, split view and the
    /// iPhone Duo's folded poses without checking which device it is.
    @State private var contentSize: CGSize = .zero
    
    /// Grid columns, chosen by device: phones always get the 2 column layout, iPads the 4 column
    /// one, and iPad mini / an unfolded iPhone Duo follow their orientation. See `DashboardDevice`.
    private var columns: Int { DashboardDevice.columns(for: contentSize) }
    
    @State private var isEditingLayout = false
    private let layoutStore = DashboardLayoutStore.shared
    @State private var showsAddTileSheet = false
    @State private var exportToast: String?
    @State private var fileExportDocument: PNGDocument?
    @State private var fileExportName = "Xtra Tile"
    @State private var showsFileExporter = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var systemColorScheme
    /// Tiles that don't apply right now stay in the layout but are hidden outside edit mode.
    /// Every tile applies to every account today. Insights isn't a tile any more: it is pinned above the grid.
    private func isTileAvailable(_ kind: DashboardTileKind) -> Bool {
        true
    }
    
    /// Insights is only for the main account, and only while it's switched on in Settings.
    private var showsInsights: Bool {
        viewModel.isMainAccountActive && viewModel.insightsAIEnabled
    }
    
    @ViewBuilder
    private func tileContent(_ kind: DashboardTileKind, profile: XtraProfile) -> some View {
        let periodLabel = viewModel.tilePeriodLabel
        let periodDays = viewModel.tilePeriodDays
        let words = TilePeriodWords(days: periodDays)
        let periodPhrase = words.sincePhrase
        let deltaCaption = "this \(words.noun)"
        switch kind {
        case .postHighlights:
            PostsCarouselCard(
                viewModel: viewModel,
                profile: profile,
                topPost: viewModel.activeBestPost,
                lowestPost: viewModel.activeLowestPost,
                note: viewModel.postFetchNote,
                isLoading: viewModel.isLoading,
                sideBySide: columns >= 4,
                periodDays: viewModel.postInsightDays
            )
        case .followerChart:
            DailyFollowersBarChartCard(viewModel: viewModel, fillsHeight: true)
        case .followerGoal:
            // Other accounts get a fixed "Next Milestone": always the next rung up from where
            // they are now, with no editing.
            FollowerGoalCard(
                currentFollowers: profile.followers,
                goalFollowers: viewModel.isMainAccountActive
                    ? viewModel.activeGoal
                    : XtraDashboardViewModel.defaultNextMilestone(for: profile.followers),
                onEditGoal: { viewModel.activeSheet = .goal },
                isMilestone: !viewModel.isMainAccountActive,
                fillsHeight: true
            )
        case .postingStreak:
            PostingStreakCard(
                streak: viewModel.postingStreak,
                postedToday: viewModel.postedToday,
                days: viewModel.recentPostDays,
                fillsHeight: true
            )
        case .likes:
            StatTile(title: "Likes", symbol: "heart.fill", tint: Color.pink,
                     value: viewModel.totalLikesForPeriod, footnote: periodLabel)
        case .reposts:
            StatTile(title: "Reposts", symbol: "arrow.2.squarepath", tint: Color.green,
                     value: viewModel.totalRepostsForPeriod, footnote: periodLabel)
        case .replies:
            StatTile(title: "Replies", symbol: "bubble.left.fill", tint: Color.blue,
                     value: viewModel.totalRepliesForPeriod, footnote: periodLabel)
        case .views:
            StatTile(title: "Views", symbol: "eye.fill", tint: Color.gray,
                     value: viewModel.totalViewsForPeriod, footnote: periodLabel)
        case .bookmarks:
            if let bookmarks = viewModel.totalBookmarksForPeriod {
                StatTile(title: "Saves", symbol: "bookmark.fill", tint: Color.orange,
                         value: bookmarks, footnote: periodLabel)
            } else {
                RatioStatTile(title: "Saves", symbol: "bookmark.fill", tint: Color.orange,
                              ratioText: "\u{2013}", footnote: periodLabel)
            }
        case .quotes:
            if viewModel.quotesAvailableForPeriod {
                StatTile(title: "Quotes", symbol: "quote.bubble.fill", tint: Color.purple,
                         value: viewModel.totalQuotesForPeriod, footnote: periodLabel)
            } else {
                StatTile(title: "Quotes", symbol: "quote.bubble.fill", tint: Color(.systemGray),
                         footnote: periodLabel,
                         unavailableInfo: XtraDashboardViewModel.quotesUnavailableNote)
            }
        case .postCount:
            StatTile(title: "Posts", symbol: "text.bubble.fill", tint: Color.indigo,
                     value: viewModel.postsCountForPeriod, footnote: periodLabel)
        case .followerRatio:
            RatioStatTile(title: "Follower Ratio", symbol: "person.2.fill", tint: Color.indigo,
                          ratioText: viewModel.followerRatioString, footnote: "Followers / Following")
            
        // MARK: Extra tiles
        case .followers:
            StatTile(title: "Followers", symbol: "person.fill", tint: Color.blue,
                     value: profile.followers, delta: viewModel.periodFollowerDelta,
                     deltaCaption: deltaCaption, compactNumbers: false)
        case .following:
            StatTile(title: "Following", symbol: "person.fill.checkmark", tint: Color.teal,
                     value: profile.following, footnote: "Accounts you follow")
        case .followerGrowth:
            RatioStatTile(title: "\(words.growth) Growth",
                          symbol: "chart.line.uptrend.xyaxis", tint: Color.green,
                          ratioText: viewModel.followerGrowthString, footnote: "Followers, \(periodPhrase)")
        case .avgLikes:
            StatTile(title: "Avg Likes", symbol: "heart.text.square.fill", tint: Color.pink,
                     value: viewModel.averageLikesPerPost, footnote: "Per post, \(periodPhrase)")
        case .avgViews:
            StatTile(title: "Avg Views", symbol: "eye.circle.fill", tint: Color.gray,
                     value: viewModel.averageViewsPerPost, footnote: "Per post, \(periodPhrase)")
        case .avgReposts:
            StatTile(title: "Avg Reposts", symbol: "arrow.2.circlepath.circle.fill", tint: Color.green,
                     footnote: viewModel.repostsIncludeQuotes
                        ? "Incl. quotes, per post"
                        : "Per post, \(periodPhrase)",
                     valueText: AverageFormat.text(viewModel.averageRepostsPerPost))
        case .avgReplies:
            StatTile(title: "Avg Replies", symbol: "bubble.left.circle.fill", tint: Color.blue,
                     footnote: "Per post, \(periodPhrase)",
                     valueText: AverageFormat.text(viewModel.averageRepliesPerPost))
        case .avgQuotes:
            if let average = viewModel.averageQuotesPerPost {
                StatTile(title: "Avg Quotes", symbol: "text.quote", tint: Color.purple,
                         footnote: "Per post, \(periodPhrase)",
                         valueText: AverageFormat.text(average))
            } else {
                StatTile(title: "Avg Quotes", symbol: "text.quote", tint: Color(.systemGray),
                         footnote: "Per post, \(periodPhrase)",
                         unavailableInfo: XtraDashboardViewModel.quotesUnavailableNote)
            }
        case .avgBookmarks:
            StatTile(title: "Avg Saves", symbol: "bookmark.circle.fill", tint: Color.orange,
                     footnote: "Per post, \(periodPhrase)",
                     valueText: viewModel.averageSavesPerPost.map(AverageFormat.text) ?? "\u{2013}")
        case .engagementRate:
            RatioStatTile(title: "Engagement", symbol: "percent", tint: Color.orange,
                          ratioText: viewModel.engagementRateString, footnote: "Of views, \(periodPhrase)")
        case .lastPost:
            RatioStatTile(title: "Last Post", symbol: "clock.fill", tint: Color.mint,
                          ratioText: viewModel.lastPostText, footnote: "Most recent post")
        case .totalPosts:
            StatTile(title: "All-Time Posts", symbol: "tray.full.fill", tint: Color.brown,
                     value: profile.tweets, footnote: "On the account")
        case .weekComparison:
            WeekComparisonCard(comparison: viewModel.weekComparison)
        case .mediaVsText:
            MediaVsTextCard(comparison: viewModel.mediaComparison, periodDays: viewModel.postInsightDays)
        case .engagementMix:
            EngagementMixCard(mix: viewModel.engagementMix, periodDays: periodDays)
        case .originalVsReplies:
            PostSplitCard(split: viewModel.postSplit, failureReason: viewModel.repliesFailureReason, periodDays: viewModel.postInsightDays)
        case .followSplit:
            FollowSplitCard(
                split: FollowSplit(followers: profile.followers, following: profile.following),
                ratioText: viewModel.followerRatioString
            )
        }
    }
    
    /// Small glass button at the very bottom of the dashboard that starts editing.
    @ViewBuilder
    private var editButton: some View {
        let action = {
            withAnimation(.snappy(duration: 0.25)) {
                isEditingLayout = true
            }
        }
        Group {
            if #available(iOS 26.0, *) {
                Button(action: action) {
                    Label("Edit", systemImage: "pencil")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glass)
            } else {
                Button(action: action) {
                    Label("Edit", systemImage: "pencil")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .accessibilityLabel("Edit dashboard")
    }
    
    private func showExportToast(_ text: String) {
        withAnimation(.snappy) { exportToast = text }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.snappy) {
                if exportToast == text { exportToast = nil }
            }
        }
    }
    
    /// Draws just the tile, at the size it has on the dashboard (corners stay transparent),
    /// then does what the long-press menu asked with the picture.
    private func exportTile(_ kind: DashboardTileKind, frame: CGRect, profile: XtraProfile, action: TileExportAction) {
        let size = frame.size
        guard size.width > 0, size.height > 0 else { return }
        let card = tileContent(kind, profile: profile)
            .environment(\.dashboardCompact, columns <= 2)
            .environment(\.isExportingTile, true)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, viewModel.theme.colorScheme ?? systemColorScheme)
        let renderer = ImageRenderer(content: card)
        renderer.scale = displayScale
        guard let image = renderer.uiImage else { return }
        
        switch action {
        case .viewMore:
            TileExporter.presentShareSheet(image, name: "Xtra \(kind.title)", pointingAt: frame)
        case .copy:
            TileExporter.copy(image)
            showExportToast("Copied")
        case .saveToPhotos:
            Task {
                let saved = await TileExporter.save(image)
                showExportToast(saved ? "Saved to Photos" : "Allow photo access in Settings")
            }
        case .saveToFiles:
            guard let data = image.pngData() else { return }
            fileExportDocument = PNGDocument(data: data)
            fileExportName = "Xtra \(kind.title)"
            showsFileExporter = true
        }
    }
    
    @ViewBuilder
    private func dashboard(for profile: XtraProfile) -> some View {
        if showsInsights {
            WeeklySummaryCard(
                text: viewModel.weeklySummaryText,
                isAIWritten: viewModel.summaryIsAIWritten,
                isGenerating: viewModel.isGeneratingSummary
            )
            .fixedSize(horizontal: false, vertical: true)
        }
        
        if !isEditingLayout {
            DashboardRangeSliderCard(viewModel: viewModel)
        }
        
        DashboardGrid(
            columns: columns,
            layout: layoutStore.layout(columns: columns),
            isEditing: isEditingLayout,
            isAvailable: { isTileAvailable($0) },
            onMove: { kind, target in
                layoutStore.move(kind, onto: target, columns: columns)
            },
            onMoveToEnd: { kind in
                layoutStore.moveToEnd(kind, columns: columns)
            },
            onResize: { kind in
                layoutStore.resize(kind, columns: columns)
            },
            onRemove: { kind in
                layoutStore.remove(kind)
            },
            onEditDashboard: {
                withAnimation(.snappy(duration: 0.25)) {
                    isEditingLayout = true
                }
            },
            onExport: { kind, frame, action in
                exportTile(kind, frame: frame, profile: profile, action: action)
            },
            content: { kind in tileContent(kind, profile: profile) }
        )
        
        if !isEditingLayout {
            editButton
        }
        
        if isEditingLayout {
            Button(role: .destructive) {
                layoutStore.reset(columns: columns)
            } label: {
                Label("Reset This Layout", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }
    
    var body: some View {
        Group {
            if viewModel.store.trackedHandles.isEmpty {
                // Its own navigation bar. Putting it inside the dashboard stack attaches the
                // back button to the bar that is hidden until an account exists, so it never appears.
                XtraOnboardingFlowView(viewModel: viewModel)
            } else {
                dashboardStack
            }
        }
        .preferredColorScheme(viewModel.theme.colorScheme)
        .accountLimitAlert(isPresented: $showsAccountLimitAlert)
        .xtraWhatsNew(viewModel: viewModel)
        .onChange(of: layoutStore.current.contains(.originalVsReplies)) { _, isShown in
            if isShown { Task { await viewModel.refreshRepliesIfNeeded() } }
        }
        .sheet(isPresented: $showsAddTileSheet) {
            AddDashboardTileSheet(
                store: layoutStore,
                columns: columns,
                isAvailable: { isTileAvailable($0) }
            )
            .presentationSizing(.form)
            .preferredColorScheme(viewModel.theme.colorScheme)
        }
        .sheet(item: $viewModel.activeSheet) { sheet in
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
            case .settings:
                XtraSettingsSheet(viewModel: viewModel)
            case .about:
                AboutSheet()
            case .compare:
                XtraCompareSheet(viewModel: viewModel)
            }
            }
            .presentationSizing(.form)
            .preferredColorScheme(viewModel.theme.colorScheme)
        }
        .task {
            XtraCloudSync.shared.start()
            viewModel.mergeWidgetLogs()
            if viewModel.activeHandle != nil {
                await viewModel.refreshActiveAccount()
            }
        }
        .onChange(of: viewModel.activeSheet) { _, sheet in
            guard sheet == nil, viewModel.pendingEditDashboard else { return }
            viewModel.pendingEditDashboard = false
            withAnimation(.snappy(duration: 0.25)) {
                isEditingLayout = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                XtraCloudSync.shared.syncNow()
                viewModel.mergeWidgetLogs()
                Task { await viewModel.syncStreakReminders(fetchMain: false) }
            } else if phase == .background {
                Task { await viewModel.syncStreakReminders(fetchMain: false) }
            }
        }
    }
    
    private var dashboardStack: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()
                
                ScrollView {
                        VStack(spacing: 16) {
                            if let error = viewModel.errorMessage {
                                ErrorBannerCard(message: error) {
                                    viewModel.errorMessage = nil
                                }
                            }
                            
                            if let profile = viewModel.activeProfile {
                                dashboard(for: profile)
                            } else if viewModel.isLoading {
                                VStack(spacing: 12) {
                                    ProgressView()
                                    Text("Updating @\(viewModel.activeHandle ?? "")...")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 90)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 36)
                        // Keep the content a comfortable width on big screens, centered.
                        .frame(maxWidth: 1100)
                        .frame(maxWidth: .infinity)
                    }
                    .onGeometryChange(for: CGSize.self) { proxy in
                        proxy.size
                    } action: { size in
                        contentSize = size
                    }
                    .onScrollGeometryChange(for: Int.self) { geometry in
                        let distance = geometry.contentOffset.y + geometry.contentInsets.top
                        if distance > 4 { return 2 }
                        if distance < 1 { return 0 }
                        return 1
                    } action: { _, zone in
                        guard zone != 1 else { return }
                        let shouldCollapse = (zone == 2)
                        guard shouldCollapse != isCollapsed else { return }
                        withAnimation(.snappy(duration: 0.22)) {
                            isCollapsed = shouldCollapse
                        }
                    }
                    .refreshable {
                        await viewModel.refreshActiveAccount(forceSharedHistory: true)
                    }
                }
            .navigationTitle(viewModel.store.trackedHandles.isEmpty ? "" : "Summary")
            .navigationBarTitleDisplayMode(.large)
            .toolbarVisibility(viewModel.store.trackedHandles.isEmpty ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if !viewModel.store.trackedHandles.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        AccountPickerMenu(
                            handles: viewModel.store.trackedHandles,
                            selected: viewModel.activeHandle ?? "",
                            activeProfile: viewModel.activeProfile,
                            isCollapsed: isCollapsed,
                            onSelect: { handle in
                                Task {
                                    await viewModel.addOrSwitchAccount(handle)
                                }
                            },
                            onAdd: {
                                if viewModel.hasReachedFreeAccountLimit {
                                    showsAccountLimitAlert = true
                                } else {
                                    viewModel.activeSheet = .addAccount
                                }
                            },
                            onCompare: {
                                viewModel.activeSheet = .compare
                            }
                        )
                    }
                    
                    // While editing: Add Tile on the left, Done on the right. Browsing is just Settings.
                    if viewModel.activeProfile != nil, isEditingLayout {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showsAddTileSheet = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            .accessibilityLabel("Add tile")
                        }
                        
                        // A gap (iOS 26 and later) keeps + and Done as separate buttons.
                        if #available(iOS 26.0, *) {
                            ToolbarSpacer(.fixed, placement: .topBarTrailing)
                        }
                    }
                    
                    // Review Recent Posts sits left of Settings. It is hidden while editing and
                    // until there are posts to review.
                    if let profile = viewModel.activeProfile,
                       !isEditingLayout,
                       ReviewRecentPostsButton.isAvailable(viewModel: viewModel) {
                        ToolbarItem(placement: .topBarTrailing) {
                            ReviewRecentPostsButton(viewModel: viewModel, profile: profile)
                        }
                        
                        if #available(iOS 26.0, *) {
                            ToolbarSpacer(.fixed, placement: .topBarTrailing)
                        }
                    }
                    
                    // Right of the pair: Settings while browsing, Done while editing.
                    ToolbarItem(placement: .topBarTrailing) {
                        if isEditingLayout {
                            Button {
                                withAnimation(.snappy(duration: 0.25)) {
                                    isEditingLayout = false
                                }
                            } label: {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel("Done editing dashboard")
                        } else {
                            Button {
                                viewModel.activeSheet = .settings
                            } label: {
                                // Outline gear at the same weight as the pencil so the two match.
                                Image(systemName: "gearshape")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            .accessibilityLabel("Settings")
                        }
                    }
                }
            }
            .preferredColorScheme(viewModel.theme.colorScheme)
            .accountLimitAlert(isPresented: $showsAccountLimitAlert)
            // Adding the tile later starts its first check right away.
            .onChange(of: layoutStore.current.contains(.originalVsReplies)) { _, isShown in
                if isShown { Task { await viewModel.refreshRepliesIfNeeded() } }
            }
            .sheet(isPresented: $showsAddTileSheet) {
                AddDashboardTileSheet(
                    store: layoutStore,
                    columns: columns,
                    isAvailable: { isTileAvailable($0) }
                )
                .presentationSizing(.form)
                .preferredColorScheme(viewModel.theme.colorScheme)
            }
            .overlay(alignment: .bottom) {
                if let exportToast {
                    ExportToast(text: exportToast)
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .sensoryFeedback(.success, trigger: exportToast) { _, new in new != nil }
            .fileExporter(
                isPresented: $showsFileExporter,
                document: fileExportDocument,
                contentType: .png,
                defaultFilename: fileExportName
            ) { result in
                if case .success = result { showExportToast("Saved to Files") }
            }
            .sheet(item: $viewModel.activeSheet) { sheet in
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
                case .settings:
                    XtraSettingsSheet(viewModel: viewModel)
                case .about:
                    AboutSheet()
                case .compare:
                    XtraCompareSheet(viewModel: viewModel)
                }
                }
                // Compact form-style sheets on iPad and the Duo instead of near-full-screen ones.
                .presentationSizing(.form)
                .preferredColorScheme(viewModel.theme.colorScheme)
            }
            .task {
                // Pull from iCloud first so a fresh install with synced accounts skips onboarding.
                XtraCloudSync.shared.start()
                viewModel.mergeWidgetLogs()
                if viewModel.activeHandle != nil {
                    await viewModel.refreshActiveAccount()
                }
            }
            .onChange(of: viewModel.activeSheet) { _, sheet in
                // Edit Dashboard in Settings closes Settings first, then turns on edit mode here.
                guard sheet == nil, viewModel.pendingEditDashboard else { return }
                viewModel.pendingEditDashboard = false
                withAnimation(.snappy(duration: 0.25)) {
                    isEditingLayout = true
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    XtraCloudSync.shared.syncNow()
                    viewModel.mergeWidgetLogs()
                    Task { await viewModel.syncStreakReminders(fetchMain: false) }
                } else if phase == .background {
                    // Re-plan with the latest data and queue the next background refresh.
                    Task { await viewModel.syncStreakReminders(fetchMain: false) }
                }
            }
        }
        }
    }

// MARK: - Local Notifications

/// Streak reminders are plain local notifications, scheduled one day at a time for the next
/// week. Individual days can be cancelled (when you've already posted), which a repeating
/// daily trigger can't do, and if Xtra isn't opened for a week the reminders stop on their own.
enum XtraNotifications {
    private static let streakPrefix = "xtra.streak.reminder."
    private static let horizonDays = 7
    
    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
    
    static func isAllowed(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }
    
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
    
    /// Delivers a notification right away (used from a background refresh). Returns false if
    /// iOS notifications aren't allowed, so the caller can try again later.
    @discardableResult
    static func sendNow(id: String, title: String, body: String) async -> Bool {
        guard isAllowed(await authorizationStatus()) else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        return (try? await UNUserNotificationCenter.current().add(request)) != nil
    }
    
    static func cancelStreakReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map(\.identifier).filter { $0.hasPrefix(streakPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
    
    /// Replaces all pending streak reminders with a fresh set. Today's is skipped if you've
    /// already posted, or if its time has passed.
    static func scheduleStreakReminders(atMinutes minutes: Int, streak: Int, postedToday: Bool) async {
        await cancelStreakReminders()
        guard isAllowed(await authorizationStatus()) else { return }
        
        let center = UNUserNotificationCenter.current()
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        
        for offset in 0..<horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday),
                  let fire = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day),
                  fire > now else { continue }
            if offset == 0 && postedToday { continue }
            
            let content = UNMutableNotificationContent()
            content.title = "Posting Streak"
            content.body = body(streak: streak, isToday: offset == 0)
            content.sound = .default
            
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let id = streakPrefix + String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }
    
    /// Only today's reminder can use the exact streak. Later days can't know what you'll do
    /// in between, so they stay generic.
    private static func body(streak: Int, isToday: Bool) -> String {
        if isToday {
            if streak >= 2 { return "Post today to keep your \(streak)-day streak alive." }
            if streak == 1 { return "Post today to make it two days in a row." }
            return "Post today to start a new streak."
        }
        return streak >= 1 ? "Post today to keep your streak going." : "Post today to start a new streak."
    }
}

// MARK: - Background Refresh

/// Lets iOS wake Xtra shortly before a streak reminder so it can check for today's post.
/// iOS decides when (or whether) it actually runs, so this is best-effort.
enum XtraBackgroundRefresh {
    /// Must match the entry in "Permitted background task scheduler identifiers".
    static let identifier = "com.xtra.refresh"
    
    /// Asks iOS to run about 45 minutes before the next reminder time.
    /// With no reminder time (goal alerts only), asks for a refresh a few hours from now.
    static func schedule(reminderMinutes: Int?) {
        let calendar = Calendar.current
        let now = Date()
        guard let reminderMinutes else {
            let request = BGAppRefreshTaskRequest(identifier: identifier)
            request.earliestBeginDate = now.addingTimeInterval(3 * 60 * 60)
            submit(request)
            return
        }
        guard var next = calendar.date(
            bySettingHour: reminderMinutes / 60, minute: reminderMinutes % 60, second: 0, of: now
        ) else { return }
        if next <= now {
            next = calendar.date(byAdding: .day, value: 1, to: next) ?? next
        }
        
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = max(now.addingTimeInterval(15 * 60), next.addingTimeInterval(-45 * 60))
        submit(request)
    }
    
    /// `submit(_:)` is deprecated in iOS 27 in favor of an async version.
    private static func submit(_ request: BGAppRefreshTaskRequest) {
        Task {
            if #available(iOS 27.0, *) {
                try? await BGTaskScheduler.shared.submitTaskRequest(request)
            } else {
                try? BGTaskScheduler.shared.submit(request)
            }
        }
    }
    
    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    
    /// Called from the App's `.backgroundTask(.appRefresh(...))`.
    @MainActor
    static func handle() async {
        await XtraDashboardViewModel.shared.refreshForBackgroundTask()
    }
}

/// Which sheet is currently showing. One enum instead of three booleans, so sheets can be
/// swapped directly without `asyncAfter` delays.
/// What the long-press menu does with a tile's picture.
/// Saving needs `NSPhotoLibraryAddUsageDescription` in the app's Info.plist.
enum TileExporter {
    /// The full system share sheet (AirDrop, Messages, Save to Files, Save Image, and so on).
    /// Shares a PNG file so Files and Photos both show up.
    @MainActor
    static func presentShareSheet(_ image: UIImage, name: String, pointingAt tileFrame: CGRect) {
        guard let data = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")
        do { try data.write(to: url, options: .atomic) } catch { return }
        
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first,
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // iPhone shows this as a bottom sheet by itself. On iPad it is a popover, and iOS has
        // no way to attach a popover to the screen edge. The closest it gets: aim at the very
        // bottom of the window (home indicator area included) and shrink the keep-clear
        // margin, so the only gap left is the arrow.
        if let popover = controller.popoverPresentationController {
            popover.sourceView = window
            popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.maxY, width: 0, height: 0)
            popover.permittedArrowDirections = .down
            popover.popoverLayoutMargins = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        }
        top.present(controller, animated: true)
    }
    
    static func copy(_ image: UIImage) {
        if let png = image.pngData() {
            // PNG keeps the transparent corners.
            UIPasteboard.general.setData(png, forPasteboardType: UTType.png.identifier)
        } else {
            UIPasteboard.general.image = image
        }
    }
    
    static func save(_ image: UIImage) async -> Bool {
        guard let data = image.pngData() else { return false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = UTType.png.identifier
                request.addResource(with: .photo, data: data, options: options)
            }
            return true
        } catch {
            return false
        }
    }
}

/// A PNG for the Files save panel.
struct PNGDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    var data: Data
    
    init(data: Data) {
        self.data = data
    }
    
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Small pill shown after Copy or Save to Photos.
struct ExportToast: View {
    let text: String
    
    var body: some View {
        let label = Text(text)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        if #available(iOS 26.0, *) {
            label.glassEffect(.regular, in: Capsule())
        } else {
            label.background(.regularMaterial, in: Capsule())
        }
    }
}

enum XtraSheet: String, Identifiable {
    case addAccount
    case goal
    case settings
    case about
    case compare
    
    var id: String { rawValue }
}

// MARK: - Error Banner & Supporting Sheets

struct ErrorBannerCard: View {
    let message: String
    let onDismiss: () -> Void
    
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(14)
        .nativeiOSTile()
    }
}

struct GoalEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var goalValue: Int
    let stepSize: Int
    let onSave: (Int) -> Void
    
    init(currentGoal: Int, followers: Int, onSave: @escaping (Int) -> Void) {
        _goalValue = State(initialValue: currentGoal)
        self.stepSize = XtraDashboardViewModel.milestoneStep(for: max(followers, 100))
        self.onSave = onSave
    }
    
    var body: some View {
        NavigationStack {
            Form {
                Section("Follower Milestone Target") {
                    TextField("Goal", value: $goalValue, format: .number)
                        .keyboardType(.numberPad)
                        .font(.headline)
                    Stepper("Adjust by \(stepSize.formatted())", value: $goalValue, in: 10...2_000_000_000, step: stepSize)
                }
            }
            .navigationTitle("Set Follower Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(goalValue)
                        dismiss()
                    }
                }
            }
        }
    }
}

#Preview("Xtra Dashboard") {
    ContentView()
}
