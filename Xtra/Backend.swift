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

// MARK: - Xtra ViewModel

@MainActor
@Observable
final class XtraDashboardViewModel {
    /// One instance per process, so a background refresh and the UI never hold two
    /// diverging copies of the data.
    static let shared = XtraDashboardViewModel()
    
    private let storageKey = "com.xtra.dashboard.persistentStore.v2"
    
    var store = XtraPersistentStore()
    var isLoading: Bool = false
    var errorMessage: String? = nil
    var postFetchNote: String? = nil
    
    /// Accounts whose last replies check failed (Original vs Replies tile only), with a short
    /// reason for each. Not saved.
    var replyFetchFailures: [String: String] = [:]
    @ObservationIgnored private var replyFetchFailedAt: [String: Date] = [:]
    @ObservationIgnored private var replyFetchesInFlight: Set<String> = []
    
    /// Single source of truth for which sheet is showing.
    var activeSheet: XtraSheet? = nil
    
    private let apiSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()
    
    /// The with-replies timeline is slower and flakier than the normal one, so it gets longer.
    private let repliesSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 45
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()
    
    /// The Twidget bridge can be slow (cold start, long histories), so it gets more time than FxTwitter.
    private let bridgeSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 40
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()
    
    init() {
        loadFromDisk()
        loadBridgePostCache()
        pruneReplyOnlyPostDays()
    }
    
    var activeHandle: String? {
        store.selectedHandle
    }
    
    /// The first account set up in the app. Only this account gets Insights and a Follower Goal.
    var mainHandle: String? { store.trackedHandles.first }
    
    var additionalHandles: [String] { Array(store.trackedHandles.dropFirst()) }
    
    /// Without Xtra Pro you can track up to `XtraPro.freeAccountLimit` accounts.
    var hasReachedFreeAccountLimit: Bool {
        !XtraPro.isEnabled && store.trackedHandles.count >= XtraPro.freeAccountLimit
    }
    
    var isMainAccountActive: Bool {
        guard let main = mainHandle, let active = store.selectedHandle else { return false }
        return main.caseInsensitiveCompare(active) == .orderedSame
    }
    
    var activeProfile: XtraProfile? {
        guard let key = store.selectedHandle?.lowercased() else { return nil }
        return store.profiles[key]
    }
    
    var activeLogs: [FollowerLogEntry] {
        guard let key = store.selectedHandle?.lowercased() else { return [] }
        return (store.followerLogs[key] ?? []).sorted { $0.timestamp < $1.timestamp }
    }
    
    /// Builds one bar per day for the given range from real logged entries.
    func bars(for range: ChartTimeRange) -> [DailyFollowerBar] {
        bars(days: range.dayCount)
    }
    
    /// Same as `bars(for:)` for any number of days (the Dashboard Range can be 90 days or a year).
    func bars(days: Int) -> [DailyFollowerBar] {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        
        var latestByDay: [Date: Int] = [:]
        for entry in activeLogs {
            latestByDay[calendar.startOfDay(for: entry.timestamp)] = entry.followers
        }
        
        if let currentFollowers = activeProfile?.followers, latestByDay[todayStart] == nil {
            latestByDay[todayStart] = currentFollowers
        }
        
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            if let count = latestByDay[day] {
                return DailyFollowerBar(dayStart: day, followers: count, isLogged: true)
            }
            return DailyFollowerBar(dayStart: day, followers: nil, isLogged: false)
        }
    }
    
    /// Net follower change across a chart range, and how many days that change spans.
    private func followerChange(over range: ChartTimeRange) -> (delta: Int, days: Int)? {
        followerChange(days: range.dayCount)
    }
    
    private func followerChange(days: Int) -> (delta: Int, days: Int)? {
        let logged = bars(days: days).filter { $0.followers != nil }
        guard logged.count > 1,
              let first = logged.first, let last = logged.last,
              let start = first.followers, let end = last.followers else { return nil }
        let days = max(1, Calendar.current.dateComponents([.day], from: first.dayStart, to: last.dayStart).day ?? 1)
        return (end - start, days)
    }
    
    /// Net follower change across the last 7 days and how many days that change spans.
    private var weekChange: (delta: Int, days: Int)? { followerChange(over: .week) }
    
    /// The window the dashboard tiles use (7, 30, 90 or 366 days).
    private var periodChange: (delta: Int, days: Int)? {
        followerChange(days: tilePeriodDays)
    }
    
    /// Net follower change across the last 7 days, or nil if there isn't enough logged data.
    var weekFollowerDelta: Int? { weekChange?.delta }
    
    /// Follower change across the tile window (7 or 30 days).
    var periodFollowerDelta: Int? { periodChange?.delta }
    
    private static let dashboardRangeKey = "com.xtra.dashboardRangeDays"
    
    /// The Dashboard Range: 7, 30, 90 days or 1 year. Older versions only stored a Bool
    /// (`store.tileMonthView`), so without a saved range, false is 7 Days and true is 30 Days.
    var dashboardRange: XtraAnalyticsRange {
        let days = UserDefaults.standard.integer(forKey: Self.dashboardRangeKey)
        if let saved = XtraAnalyticsRange(rawValue: days) { return saved }
        return (store.tileMonthView ?? false) ? .month : .week
    }
    
    /// True for anything wider than 7 days. These ranges lean on the bridge's full history
    /// and post list instead of Xtra's own 7-day cache.
    var tileMonthView: Bool { tileRange != .week }
    
    /// Days the period tiles add up. Posting Streak and the Followers chart do not use this.
    var tilePeriodDays: Int { tileRange.rawValue }
    
    /// How far Media vs Text, Original vs Replies, and Top/Lowest Post may look.
    /// Never wider than the dashboard range. 90 days and 1 year need the bridge to have
    /// reported posts that far back, with those posts stored. Otherwise they stay on 30 days,
    /// which is as far as a normal fetch goes.
    var postInsightDays: Int {
        let selected = tilePeriodDays
        if selected <= XtraAnalyticsRange.month.rawValue { return selected }
        guard let key = store.selectedHandle?.lowercased() else {
            return XtraAnalyticsRange.month.rawValue
        }
        if tileRange == .year, bridgePostsReach(360, forKey: key) {
            return selected
        }
        if bridgePostsReach(XtraAnalyticsRange.quarter.rawValue, forKey: key) {
            return XtraAnalyticsRange.quarter.rawValue
        }
        return XtraAnalyticsRange.month.rawValue
    }
    
    /// The bridge's coverage date reaches this far, and a stored bridge post is at least that old.
    private func bridgePostsReach(_ days: Int, forKey key: String) -> Bool {
        guard bridgeCoverageDays(forKey: key) >= days else { return false }
        let windowStart = Date().addingTimeInterval(-Double(days) * 86_400)
        return (bridgePosts[key] ?? []).contains { $0.createdAt <= windowStart }
    }
    
    private var postInsightCutoff: Date {
        Date().addingTimeInterval(-Double(postInsightDays) * 86_400)
    }
    
    /// Posts inside the window those three tiles are allowed to use.
    private var insightRecentPosts: [RealPostMetric] {
        guard let key = store.selectedHandle?.lowercased() else { return [] }
        let cutoff = postInsightCutoff
        return tilePosts(forKey: key).filter { $0.createdAt > cutoff }
    }
    
    /// The range the open account's tiles use. The saved setting can be wider than this
    /// when the selected account does not have enough history for it.
    var tileRange: XtraAnalyticsRange {
        let available = selectedAccountAvailableRanges
        if available.contains(dashboardRange) { return dashboardRange }
        return available.last ?? .week
    }
    
    /// Days of history the selected account actually has, from saved readings, an import, or Shared History.
    var selectedAccountHistoryDays: Int {
        guard let key = store.selectedHandle?.lowercased() else { return 0 }
        return availableHistoryDays(forKey: key)
    }
    
    /// Home screen Dashboard Range is off until it is turned on in Data settings.
    var homeDashboardRangeEnabled: Bool { store.homeDashboardRangeEnabled ?? false }
    
    func setHomeDashboardRangeEnabled(_ enabled: Bool) {
        store.homeDashboardRangeEnabled = enabled
        saveToDisk()
    }
    
    /// Show the home range control only when it is switched on and the selected account
    /// has at least a month of data.
    var showsDashboardRangeSlider: Bool {
        homeDashboardRangeEnabled
            && selectedAccountHistoryDays >= XtraAnalyticsRange.month.rawValue
            && selectedAccountAvailableRanges.contains(.month)
    }
    
    /// Stops the selected account can use on the home screen. 7 days is always included.
    var selectedAccountAvailableRanges: [XtraAnalyticsRange] {
        XtraAnalyticsRange.allCases.filter { homeRangeIsAvailable($0) }
    }
    
    private func homeRangeIsAvailable(_ range: XtraAnalyticsRange) -> Bool {
        if range == .week { return true }
        guard sharedHistoryEnabled, accountHasData(for: range) else { return false }
        if range == .month { return true }
        guard let key = store.selectedHandle?.lowercased() else { return false }
        let needed = range == .year ? 360 : range.rawValue
        return importedAnalyticsDayCount(forKey: key) >= needed
            || storedHistoryDayCount(forKey: key) >= needed
            || availableHistoryDays(forKey: key) >= needed
    }
    
    func availableHistoryDays(forKey key: String) -> Int {
        max(
            storedHistoryDayCount(forKey: key),
            importedAnalyticsDayCount(forKey: key),
            historySpanDays(forKey: key)
        )
    }
    
    private func accountHasData(for range: XtraAnalyticsRange) -> Bool {
        if range == .week { return true }
        guard let key = store.selectedHandle?.lowercased() else { return false }
        let needed = range == .year ? 360 : range.rawValue
        return availableHistoryDays(forKey: key) >= needed
    }
    
    var tilePeriodLabel: String {
        switch tileRange {
        case .week: return "Last 7 Days"
        case .month: return "Last 30 Days"
        case .quarter: return "Last 90 Days"
        case .year: return "Past Year"
        }
    }
    
    /// Used by the tile prompts and summaries: "week", "month", "quarter" or "year".
    private var periodName: String {
        switch tileRange {
        case .week: return "week"
        case .month: return "month"
        case .quarter: return "quarter"
        case .year: return "year"
        }
    }
    
    /// Start of the window the tiles display.
    private var tilePeriodCutoff: Date {
        Date().addingTimeInterval(-Double(tilePeriodDays) * 86_400)
    }
    
    /// How far back Xtra keeps the posts it fetched itself. Always 7 days: Dashboard Range only changes
    /// what is asked of the Twidget bridge, never what Xtra fetches or stores locally.
    var postRetentionDays: Int { 7 }
    
    private var postRetentionCutoff: Date {
        Date().addingTimeInterval(-Double(postRetentionDays) * 86_400)
    }
    
    /// Kept for onboarding and older callers.
    func setTileMonthView(_ enabled: Bool) {
        setDashboardRange(enabled ? .month : .week)
    }
    
    /// Saves the range and reloads from the bridge. Callers should check `rangeBlockReason(for:)` first.
    func setDashboardRange(_ range: XtraAnalyticsRange) {
        guard range != dashboardRange else { return }
        UserDefaults.standard.set(range.rawValue, forKey: Self.dashboardRangeKey)
        // Older builds (and the iCloud copy) only know 7 or 30 days.
        store.tileMonthView = range != .week
        saveToDisk()
        Task {
            await refreshActiveAccount(forceSharedHistory: true)
            let active = store.selectedHandle?.lowercased()
            for handle in store.trackedHandles where handle.lowercased() != active {
                await syncSharedHistory(for: handle, force: true)
                if let data = await fetchSharedAnalyticsData(for: handle, force: true) {
                    mergePooledAnalytics(data, forKey: handle.lowercased())
                }
            }
        }
    }
    
    // MARK: Dashboard Range rules
    
    /// Whether the Main Account has an imported X analytics file.
    var hasAnalyticsImportForMain: Bool {
        guard let main = mainHandle else { return false }
        return hasAnalyticsImport(forKey: main)
    }
    
    func hasAnalyticsImport(forKey key: String) -> Bool {
        store.dailyAnalytics?[key.lowercased()]?.isEmpty == false
    }
    
    /// 90 days needs about 90 imported days. 1 year needs about a year. X's export usually
    /// ends yesterday and can start a day late, so the year gate is 360 days, not 366.
    /// The count is distinct days in the file, not the gap between the first and last row.
    func importCoversRange(_ range: XtraAnalyticsRange) -> Bool {
        guard range == .quarter || range == .year, let main = mainHandle else { return false }
        let needed = range == .year ? 360 : range.rawValue
        return importedAnalyticsDayCount(forKey: main) >= needed
    }
    
    /// How many different days the imported X analytics file actually contains.
    func importedAnalyticsDayCount(forKey key: String) -> Int {
        let calendar = Calendar.current
        let days = (store.dailyAnalytics?[key.lowercased()] ?? []).map { calendar.startOfDay(for: $0.day) }
        return Set(days).count
    }
    
    /// True when saved follower history or pooled daily totals already cover this many days.
    /// The bridge's oldest-post date is not enough: one old post is not 90 days of statistics.
    func bridgeReportsRange(_ range: XtraAnalyticsRange) -> Bool {
        guard range == .quarter || range == .year, let main = mainHandle else { return false }
        let needed = range == .year ? 360 : range.rawValue
        return storedHistoryDayCount(forKey: main) >= needed
    }
    
    /// Distinct days that have a follower reading or a pooled daily total.
    private func storedHistoryDayCount(forKey key: String) -> Int {
        let calendar = Calendar.current
        var days = Set<Date>()
        for entry in store.followerLogs[key.lowercased()] ?? [] {
            days.insert(calendar.startOfDay(for: entry.timestamp))
        }
        for entry in store.pooledMetrics?[key.lowercased()] ?? [] {
            days.insert(calendar.startOfDay(for: entry.day))
        }
        return days.count
    }
    
    /// nil means the range can be used. Otherwise the message to show the person.
    /// 30 Days needs Shared History. 90 Days needs 90 days of saved statistics, and 1 Year
    /// needs about a year, from an import or from stored history. An old post date does not count.
    func rangeBlockReason(for range: XtraAnalyticsRange) -> String? {
        if range == .week { return nil }
        let shared = sharedHistoryEnabled
        if range == .month {
            return shared ? nil : "Please turn on Shared History"
        }
        let covered = importCoversRange(range) || bridgeReportsRange(range)
        switch (shared, covered) {
        case (true, true): return nil
        case (true, false):
            return range == .year
                ? "Please import a year of X analytics"
                : "Please import at least 90 days of X analytics"
        case (false, false):
            return range == .year
                ? "Please import a year of X analytics and turn on Shared History"
                : "Please import at least 90 days of X analytics and turn on Shared History"
        case (false, true): return "Please turn on Shared History"
        }
    }
    
    /// If Shared History was turned off or the import was removed, drops to the widest range that still works.
    private func revalidateDashboardRange() {
        guard rangeBlockReason(for: dashboardRange) != nil else { return }
        let fallback = XtraAnalyticsRange.allCases.reversed().first { rangeBlockReason(for: $0) == nil } ?? .week
        setDashboardRange(fallback)
    }
    
    // MARK: Bridge coverage
    
    private static let bridgeCoverageDefaultsPrefix = "com.xtra.bridgeCoverage."
    
    /// Set when an account finishes onboarding, cleared once the bridge has answered a post
    /// read for it. While it is set, 7 Days also asks the bridge for older posts once.
    private static let initialBackfillPrefix = "com.xtra.initialBackfillPending."
    /// How far back that first backfill reaches. Enough for the Vs Last Week fallback (needs 14).
    private static let initialBackfillDays = 14
    
    private func initialBackfillPending(forKey key: String) -> Bool {
        UserDefaults.standard.bool(forKey: Self.initialBackfillPrefix + key.lowercased())
    }
    
    private func setInitialBackfillPending(_ pending: Bool, forKey key: String) {
        let flagKey = Self.initialBackfillPrefix + key.lowercased()
        if pending {
            UserDefaults.standard.set(true, forKey: flagKey)
        } else {
            UserDefaults.standard.removeObject(forKey: flagKey)
        }
    }
    
    /// Remembers how far back the bridge's stored posts reach (`coverage.earliestPostAt`),
    /// and whether the bridge said that timeline is finished.
    private func recordBridgeCoverage(_ data: Data?, forKey key: String) {
        let defaults = UserDefaults.standard
        if let earliest = Self.earliestAnalyticsPost(in: data) {
            defaults.set(earliest, forKey: Self.bridgeCoverageDefaultsPrefix + key)
        }
        let exhausted = (Self.bridgeJSON(data)?["coverage"] as? [String: Any])?["sourceExhausted"] as? Bool
        if exhausted == true {
            defaults.set(true, forKey: Self.bridgeCoverageDefaultsPrefix + "exhausted." + key)
        }
    }
    
    /// Days of history the bridge has said it holds for this account (0 if it never said).
    func bridgeCoverageDays(forKey key: String) -> Int {
        guard let date = bridgeOldestPostDate(forKey: key) else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0)
    }
    
    /// Oldest post the bridge has reported for this account (`coverage.earliestPostAt`).
    func bridgeOldestPostDate(forKey key: String) -> Date? {
        UserDefaults.standard.object(forKey: Self.bridgeCoverageDefaultsPrefix + key.lowercased()) as? Date
    }
    
    func bridgePostsExhausted(forKey key: String) -> Bool {
        UserDefaults.standard.bool(forKey: Self.bridgeCoverageDefaultsPrefix + "exhausted." + key.lowercased())
    }
    
    /// How far back the last `?all=true` history read reached. 0 if that read has not happened.
    func historySpanDays(forKey key: String) -> Int {
        guard let oldest = historyOldestDate(forKey: key) else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: oldest, to: Date()).day ?? 0)
    }
    
    func historyOldestDate(forKey key: String) -> Date? {
        let oldestKey = Self.sharedHistoryDefaultsPrefix + "history.oldest." + key.lowercased()
        return UserDefaults.standard.object(forKey: oldestKey) as? Date
    }
    
    var mainBridgeOldestPostText: String {
        guard let main = mainHandle else { return "No main account" }
        return Self.bridgeAgeText(date: bridgeOldestPostDate(forKey: main), days: bridgeCoverageDays(forKey: main))
    }
    
    var mainBridgeOldestHistoryText: String {
        guard let main = mainHandle else { return "No main account" }
        return Self.bridgeAgeText(date: historyOldestDate(forKey: main), days: historySpanDays(forKey: main))
    }
    
    var mainBridgePostsExhausted: Bool {
        guard let main = mainHandle else { return false }
        return bridgePostsExhausted(forKey: main)
    }
    
    private static func bridgeAgeText(date: Date?, days: Int) -> String {
        guard let date else { return "Not fetched yet" }
        let when = date.formatted(.dateTime.month(.abbreviated).day().year())
        return "\(when) · \(days) \(days == 1 ? "day" : "days")"
    }
    
    /// Walks the bridge further back than a normal refresh, which stops at 30 days.
    /// One tap continues from the bridge's saved cursor, up to 8 pages, then reads everything stored.
    func fetchOlderBridgePosts() async -> String {
        guard sharedHistoryEnabled else { return "Turn on Shared History first." }
        guard let handle = mainHandle else { return "No main account yet." }
        let key = handle.lowercased()
        guard let url = bridgeURL(kind: "analytics", handle: handle, fullHistory: true) else {
            return "Couldn't reach the bridge."
        }
        var data = await fetchBridgeData(url)
        var rounds = 0
        let maxRounds = 8
        while rounds < maxRounds, Self.backfillCanContinue(data) {
            let before = Self.earliestAnalyticsPost(in: data)
            guard let posted = await postAnalyticsBackfill(handle: handle) else { break }
            let after = Self.earliestAnalyticsPost(in: posted)
            data = posted
            rounds += 1
            if let before, let after, after >= before { break }
        }
        if let retained = bridgeURL(kind: "analytics", handle: handle, fullHistory: true),
           let fresh = await fetchBridgeData(retained) {
            data = fresh
        }
        guard data != nil else { return "The bridge didn't answer." }
        recordBridgeCoverage(data, forKey: key)
        mergePooledAnalytics(data!, forKey: key)
        await syncSharedHistory(for: handle, force: true)
        let oldest = mainBridgeOldestPostText
        if bridgePostsExhausted(forKey: key) {
            return rounds == 0
                ? "The bridge has no older posts. Oldest is \(oldest)."
                : "Fetched \(rounds) \(rounds == 1 ? "page" : "pages"). The bridge has no older posts. Oldest is \(oldest)."
        }
        return rounds == 0
            ? "Nothing older came back. Oldest is \(oldest)."
            : "Fetched \(rounds) \(rounds == 1 ? "page" : "pages"). Oldest is \(oldest)."
    }
    
    /// True when another backfill POST could walk older than what this payload already holds.
    private static func backfillCanContinue(_ data: Data?) -> Bool {
        guard let root = bridgeJSON(data) else { return true }
        if let coverage = root["coverage"] as? [String: Any],
           (coverage["sourceExhausted"] as? Bool) == true {
            return false
        }
        return true
    }
    
    var activeGoal: Int {
        guard let key = store.selectedHandle?.lowercased() else { return 1_000 }
        if let saved = store.followerGoals[key], saved > 0 {
            return saved
        }
        let current = activeProfile?.followers ?? 100
        return Self.defaultNextMilestone(for: current)
    }
    
    /// Posts inside the tile window for the active account. Month view is the last 30 days.
    private var activeRecentPosts: [RealPostMetric] {
        guard let key = store.selectedHandle?.lowercased() else { return [] }
        let cutoff = tilePeriodCutoff
        return tilePosts(forKey: key).filter { $0.createdAt > cutoff }
    }
    
    /// What the tiles add up. Week view uses Xtra's 7-day post list, which the bridge can fill
    /// when FxTwitter fails. Month view adds the posts kept from the bridge (see `bridgePosts`);
    /// where both have a post, Xtra's own numbers win.
    private func tilePosts(forKey key: String) -> [RealPostMetric] {
        let local = store.recentPosts?[key] ?? []
        guard tileMonthView, let cached = bridgePosts[key], !cached.isEmpty else { return local }
        var byID: [String: RealPostMetric] = [:]
        for post in cached { byID[post.id] = post }
        for post in local {
            byID[post.id] = byID[post.id].map { Self.fillingPostGaps(post, with: $0) } ?? post
        }
        return Array(byID.values)
    }
    
    /// Posts from the window just before the one the tiles show. Used for month-over-month.
    private func postsInPreviousPeriod() -> [RealPostMetric] {
        guard let key = store.selectedHandle?.lowercased() else { return [] }
        let newer = tilePeriodCutoff
        let older = Date().addingTimeInterval(-Double(tilePeriodDays * 2) * 86_400)
        return tilePosts(forKey: key).filter { $0.createdAt > older && $0.createdAt <= newer }
    }
    
    /// Totals for the tiles. `quotes` is nil when the file filled some days, because that column
    /// already includes quote posts inside Reposts.
    private struct PeriodFigures {
        var posts: Int
        var likes: Int
        var reposts: Int
        var replies: Int
        var views: Int
        var quotes: Int?
        var bookmarks: Int?
        var engagements: Int
        var fileFillsGaps: Bool
        
        static let empty = PeriodFigures(
            posts: 0, likes: 0, reposts: 0, replies: 0, views: 0,
            quotes: 0, bookmarks: nil, engagements: 0, fileFillsGaps: false
        )
    }
    
    var postsCountForPeriod: Int { periodFigures().posts }
    
    var totalLikesForPeriod: Int { periodFigures().likes }
    
    var totalRepostsForPeriod: Int { periodFigures().reposts }
    
    var totalRepliesForPeriod: Int { periodFigures().replies }
    
    var totalViewsForPeriod: Int { periodFigures().views }
    
    var totalQuotesForPeriod: Int { periodFigures().quotes ?? 0 }
    
    /// Bookmarks for the period. Nil when neither the stored posts nor the file recorded any,
    /// so the tile shows a dash instead of a misleading 0.
    var totalBookmarksForPeriod: Int? { periodFigures().bookmarks }
    
    /// What the tiles add up. FxTwitter's own posts win for the 7 days it fetches, then posts
    /// already stored from the bridge. The imported file fills only the older days neither one
    /// has. Nothing here asks FxTwitter or the bridge to fetch further.
    private func periodFigures() -> PeriodFigures {
        guard let key = store.selectedHandle?.lowercased() else { return .empty }
        let now = Date()
        let calendar = Calendar.current
        let windowCutoff = tilePeriodCutoff
        let local = store.recentPosts?[key] ?? []
        let oldestBridge = (bridgePosts[key] ?? []).map(\.createdAt).min()
        let fxCutoff = now.addingTimeInterval(-Double(postRetentionDays) * 86_400)
        let coveredStart: Date? = {
            if !local.isEmpty, let oldestBridge { return min(fxCutoff, oldestBridge) }
            if !local.isEmpty { return fxCutoff }
            return oldestBridge
        }()
        
        let owned = tilePosts(forKey: key).filter { post in
            guard !post.countsAsReply, post.createdAt > windowCutoff else { return false }
            guard let coveredStart else { return false }
            return post.createdAt >= coveredStart
        }
        
        // The file is a gap fill for ranges wider than FxTwitter's 7 days. Week view stays on
        // those posts alone, so one file row on the boundary cannot change it.
        let gapRows: [XtraDailyAnalytics]
        if tilePeriodDays > postRetentionDays, let coveredStart {
            let windowDay = calendar.startOfDay(for: windowCutoff)
            let coveredDay = calendar.startOfDay(for: coveredStart)
            gapRows = (store.dailyAnalytics?[key] ?? []).filter { $0.day >= windowDay && $0.day < coveredDay }
        } else if tilePeriodDays > postRetentionDays, coveredStart == nil {
            let windowDay = calendar.startOfDay(for: windowCutoff)
            gapRows = (store.dailyAnalytics?[key] ?? []).filter { $0.day >= windowDay }
        } else {
            gapRows = []
        }
        
        let fileFillsGaps = !gapRows.isEmpty
        let postQuotes = owned.reduce(0) { $0 + $1.quotes }
        let postBookmarks = owned.compactMap(\.bookmarks)
        let fileBookmarks = gapRows.compactMap(\.bookmarks)
        let bookmarks: Int?
        if postBookmarks.isEmpty && fileBookmarks.isEmpty {
            bookmarks = nil
        } else {
            bookmarks = postBookmarks.reduce(0, +) + fileBookmarks.reduce(0, +)
        }
        
        return PeriodFigures(
            posts: owned.count + gapRows.reduce(0) { $0 + ($1.postsCreated ?? 0) },
            likes: owned.reduce(0) { $0 + $1.likes } + gapRows.reduce(0) { $0 + ($1.likes ?? 0) },
            reposts: owned.reduce(0) { $0 + $1.reposts + (fileFillsGaps ? $1.quotes : 0) }
                + gapRows.reduce(0) { $0 + ($1.reposts ?? 0) },
            replies: owned.reduce(0) { $0 + $1.replies } + gapRows.reduce(0) { $0 + ($1.replies ?? 0) },
            views: owned.reduce(0) { $0 + $1.views } + gapRows.reduce(0) { $0 + ($1.impressions ?? 0) },
            quotes: fileFillsGaps ? nil : postQuotes,
            bookmarks: bookmarks,
            engagements: owned.reduce(0) { $0 + $1.likes + $1.reposts + $1.replies + $1.quotes }
                + gapRows.reduce(0) { $0 + ($1.engagements ?? 0) },
            fileFillsGaps: fileFillsGaps
        )
    }
    
    /// Quotes can be shown on their own when every day in the range came from FxTwitter or the
    /// bridge. A day filled from the file has quotes folded into its Reposts column.
    var quotesAvailableForPeriod: Bool {
        periodFigures().quotes != nil
    }
    
    /// Shown beside Reposts when quote posts could not be split out.
    static let repostsQuoteNote = "Reposts and Quotes are considered as Reposts until exact data from Shared History populates this time period."
    
    /// True when the Reposts number for this range includes quote posts.
    var repostsIncludeQuotes: Bool {
        periodFigures().fileFillsGaps
    }
    
    var followerRatioString: String {
        guard let profile = activeProfile else { return "0.0x" }
        let following = max(1, profile.following)
        let ratio = Double(profile.followers) / Double(following)
        if ratio >= 1 {
            return String(format: "%.1fx", ratio)
        } else {
            let inv = Double(following) / Double(max(1, profile.followers))
            return String(format: "1/%.1fx", inv)
        }
    }
    
    var postsThisWeek: Int {
        activeRecentPosts.count
    }
    
    /// Original (non-reply) posts from the last 7 days, oldest first, for the engagement chart.
    var engagementPosts: [RealPostMetric] {
        activeRecentPosts
            .filter { !$0.countsAsReply }
            .sorted { $0.createdAt < $1.createdAt }
    }
    
    /// Orders posts by engagement, then views.
    private static func isLessEngaging(_ lhs: RealPostMetric, _ rhs: RealPostMetric) -> Bool {
        if lhs.totalEngagement != rhs.totalEngagement {
            return lhs.totalEngagement < rhs.totalEngagement
        }
        return lhs.views < rhs.views
    }
    
    /// Every stored post for the active account. Tweet Review ranks and compares from this set,
    /// including bridge history beyond the range the other tiles are showing.
    func postsForTweetReview() -> [RealPostMetric] {
        guard let key = store.selectedHandle?.lowercased() else { return [] }
        return allStoredPosts(forKey: key)
    }
    
    var activeBestPost: RealPostMetric? {
        if let best = insightRecentPosts.max(by: Self.isLessEngaging) {
            return best
        }
        // Fallback for data saved before recent posts were stored.
        guard let key = store.selectedHandle?.lowercased(),
              let post = store.bestPosts[key],
              post.createdAt > postInsightCutoff else { return nil }
        return post
    }
    
    /// Lowest-engagement post in the window these tiles may use, ignoring replies.
    /// Needs at least two posts to be meaningful.
    var activeLowestPost: RealPostMetric? {
        let posts = insightRecentPosts.filter { !$0.countsAsReply }
        guard posts.count > 1,
              let lowest = posts.min(by: Self.isLessEngaging),
              lowest.id != activeBestPost?.id else { return nil }
        return lowest
    }
    
    // MARK: - Posting Streak
    
    private var activePostDays: Set<Date> {
        guard let key = store.selectedHandle?.lowercased(),
              let days = store.postDays?[key] else { return [] }
        return Set(days)
    }
    
    var postedToday: Bool {
        activePostDays.contains(Calendar.current.startOfDay(for: Date()))
    }
    
    /// Consecutive days with a post, ending today. If you haven't posted yet today,
    /// the streak is still alive and counts back from yesterday.
    var postingStreak: Int {
        let calendar = Calendar.current
        let days = activePostDays
        var cursor = calendar.startOfDay(for: Date())
        
        if !days.contains(cursor) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        
        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }
    
    /// The last 7 days, oldest first, with whether a post was recorded on each.
    var recentPostDays: [(day: Date, posted: Bool)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = activePostDays
        return (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return (day: day, posted: days.contains(day))
        }
    }
    
    // MARK: - Week-over-week
    
    /// The snapshot closest to 7 days ago (accepting 6 to 9 days), or nil if none exists yet.
    private var previousWeekSnapshot: WeekSnapshot? {
        guard let key = store.selectedHandle?.lowercased(),
              let snapshots = store.weekSnapshots?[key] else { return nil }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        
        return snapshots
            .compactMap { snap -> (WeekSnapshot, Int)? in
                guard let age = calendar.dateComponents([.day], from: snap.day, to: today).day,
                      (6...9).contains(age) else { return nil }
                return (snap, abs(age - 7))
            }
            .min { $0.1 < $1.1 }?
            .0
    }
    
    /// Every post stored for the account: the bridge's history plus Xtra's own, where Xtra's own
    /// numbers win. Unlike `tilePosts`, this always includes the bridge, so the comparison
    /// tile can look back further than the range the other tiles show.
    private func allStoredPosts(forKey key: String) -> [RealPostMetric] {
        var byID: [String: RealPostMetric] = [:]
        for post in bridgePosts[key] ?? [] { byID[post.id] = post }
        for post in store.recentPosts?[key] ?? [] {
            byID[post.id] = byID[post.id].map { Self.fillingPostGaps(post, with: $0) } ?? post
        }
        return Array(byID.values)
    }
    
    /// Totals for the period just before the last `days` days, rebuilt from stored posts.
    /// Only trusted when the bridge's history reaches back twice that far, so a gap in the
    /// data isn't mistaken for a quiet period.
    private func previousPeriodFromStoredPosts(days: Int, forKey key: String) -> WeekSnapshot? {
        guard bridgePostsReach(days * 2, forKey: key) else { return nil }
        let now = Date()
        let newer = now.addingTimeInterval(-Double(days) * 86_400)
        let older = now.addingTimeInterval(-Double(days * 2) * 86_400)
        
        let posts = allStoredPosts(forKey: key).filter { $0.createdAt > older && $0.createdAt <= newer }
        let originals = posts.filter { !$0.countsAsReply }
        
        return WeekSnapshot(
            day: Calendar.current.startOfDay(for: newer),
            postCount: posts.count,
            likes: originals.reduce(0) { $0 + $1.likes }
        )
    }
    
    /// Records today's rolling-week totals so a later week can compare against them.
    /// Uses the same definitions as the digest: all posts for the count, original posts for likes.
    private func recordWeekSnapshot(forKey key: String) {
        let calendar = Calendar.current
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let posts = (store.recentPosts?[key] ?? []).filter { $0.createdAt > cutoff }
        let originals = posts.filter { !$0.countsAsReply }
        
        let today = calendar.startOfDay(for: Date())
        let snapshot = WeekSnapshot(
            day: today,
            postCount: posts.count,
            likes: originals.reduce(0) { $0 + $1.likes }
        )
        
        let keepAfter = calendar.date(byAdding: .day, value: -30, to: today) ?? .distantPast
        var list = (store.weekSnapshots?[key] ?? []).filter { $0.day != today && $0.day >= keepAfter }
        list.append(snapshot)
        list.sort { $0.day < $1.day }
        
        var all = store.weekSnapshots ?? [:]
        all[key] = list
        store.weekSnapshots = all
    }
    
    // MARK: - Weekly Insight
    
    /// Set while the on-device model is writing an insight for that account.
    var generatingSummaryKey: String? = nil
    
    var isGeneratingSummary: Bool {
        guard activeInsightOverride == nil,
              let key = store.selectedHandle?.lowercased() else { return false }
        return generatingSummaryKey == key
    }
    
    /// True when this device can run the on-device model.
    var summaryCanUseAI: Bool {
#if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability { return true }
#endif
        return false
    }
    
    private static func averageLikes(of posts: [RealPostMetric]) -> Int {
        guard !posts.isEmpty else { return 0 }
        let total = posts.reduce(0) { $0 + $1.likes }
        return Int((Double(total) / Double(posts.count)).rounded())
    }
    
    private var postInsightStats: PostInsightStats {
        let calendar = Calendar.current
        let all = activeRecentPosts
        let originals = all.filter { !$0.countsAsReply }
        var stats = PostInsightStats()
        
        stats.originalCount = originals.count
        stats.replyCount = all.count - originals.count
        stats.totalViews = originals.reduce(0) { $0 + $1.views }
        stats.averageLikes = Self.averageLikes(of: originals)
        
        if let top = originals.max(by: { $0.likes < $1.likes }) {
            stats.topLikes = top.likes
            
            if originals.count >= 3, top.likes > 0 {
                let period: String
                switch calendar.component(.hour, from: top.createdAt) {
                case 5..<12: period = "morning"
                case 12..<17: period = "afternoon"
                case 17..<22: period = "evening"
                default: period = "night"
                }
                let weekday = top.createdAt.formatted(.dateTime.weekday(.wide))
                stats.topPostWhen = "on \(weekday) \(period)"
            }
        }
        
        let withMedia = originals.filter { $0.mediaURL != nil }
        let withoutMedia = originals.filter { $0.mediaURL == nil }
        stats.mediaCount = withMedia.count
        stats.textCount = withoutMedia.count
        stats.mediaAverageLikes = Self.averageLikes(of: withMedia)
        stats.textAverageLikes = Self.averageLikes(of: withoutMedia)
        
        if let lastDay = activePostDays.max() {
            let today = calendar.startOfDay(for: Date())
            stats.daysSinceLastPost = calendar.dateComponents([.day], from: lastDay, to: today).day
        }
        
        return stats
    }
    
    var weeklyDigest: WeeklyDigest? {
        guard let profile = activeProfile else { return nil }
        let figures = periodFigures()
        let goal = activeGoal
        
        // Pace to goal, only when the trend is solid enough to be worth saying.
        var dailyGain: Int? = nil
        var daysToGoal: Int? = nil
        if let change = periodChange, change.days >= 3, change.delta > 0 {
            let rate = Double(change.delta) / Double(change.days)
            let remaining = max(0, goal - profile.followers)
            if rate >= 1, remaining > 0 {
                let days = Int(ceil(Double(remaining) / rate))
                if days <= 60 {
                    dailyGain = Int(rate.rounded())
                    daysToGoal = days
                }
            }
        }
        
        let priorMonth = tileMonthView && !figures.fileFillsGaps ? postsInPreviousPeriod() : []
        let priorOriginals = priorMonth.filter { !$0.countsAsReply }
        let previous = tileMonthView ? nil : previousWeekSnapshot
        let prevPostCount: Int? = figures.fileFillsGaps
            ? nil
            : (tileMonthView
                ? (priorMonth.isEmpty ? nil : priorMonth.count)
                : previous?.postCount)
        let prevLikeCount: Int? = figures.fileFillsGaps
            ? nil
            : (tileMonthView
                ? (priorMonth.isEmpty ? nil : priorOriginals.reduce(0) { $0 + $1.likes })
                : previous?.likes)
        
        return WeeklyDigest(
            handle: profile.handle,
            followers: profile.followers,
            followerDelta: periodFollowerDelta,
            postCount: figures.posts,
            likes: figures.likes,
            reposts: figures.reposts,
            replies: figures.replies,
            streak: postingStreak,
            goal: goal,
            postedToday: postedToday,
            dailyGain: dailyGain,
            daysToGoal: daysToGoal,
            prevPostCount: prevPostCount,
            prevLikes: prevLikeCount,
            stats: postInsightStats,
            periodName: periodName
        )
    }
    
    private var storedSummary: StoredWeeklySummary? {
        // With AI Insights off, never show a saved Apple Intelligence insight (one can come back from iCloud or a backup).
        guard insightsAIEnabled, let key = store.selectedHandle?.lowercased() else { return nil }
        return store.weeklySummaries?[key]
    }
    
    /// The saved Apple Intelligence insight if there is one, otherwise a plain-language version.
    var weeklySummaryText: String {
        if let custom = activeInsightOverride { return custom }
        return WeeklyDigest.tidy(storedSummary?.text ?? weeklyDigest?.templateText ?? "")
    }
    
    // MARK: Custom Insight text (Developer settings)
    
    private static let insightOverrideKey = "com.xtra.developer.insightOverride.v1"
    
    /// Marketing text typed in Developer settings. When it isn't blank it replaces the Insights
    /// card text and the on-device model is left alone. A stored property so the card updates live.
    var insightOverride: String = UserDefaults.standard.string(forKey: "com.xtra.developer.insightOverride.v1") ?? ""
    
    var activeInsightOverride: String? {
        let trimmed = insightOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    
    func setInsightOverride(_ text: String) {
        insightOverride = text
        if text.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.insightOverrideKey)
        } else {
            UserDefaults.standard.set(text, forKey: Self.insightOverrideKey)
        }
    }
    
    var summaryIsAIWritten: Bool {
        storedSummary != nil
    }
    
    /// Rewrites the insight every time an account loads or refreshes. Does nothing on devices
    /// without Apple Intelligence; the card shows the plain-language version there.
    func refreshWeeklySummary() async {
        guard summaryCanUseAI,
              insightsAIEnabled,
              activeInsightOverride == nil,
              isMainAccountActive,
              let key = store.selectedHandle?.lowercased(),
              let digest = weeklyDigest,
              generatingSummaryKey == nil else { return }
        
        generatingSummaryKey = key
        defer { generatingSummaryKey = nil }
        
        let text = await generateSummary(from: digest)
        var all = store.weeklySummaries ?? [:]
        if let text {
            all[key] = StoredWeeklySummary(text: text, generatedAt: Date())
        } else {
            // Fall back to the fresh rule-based text instead of showing an outdated insight.
            all.removeValue(forKey: key)
        }
        store.weeklySummaries = all
        saveToDisk()
    }
    
    private func generateSummary(from digest: WeeklyDigest) async -> String? {
#if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let session = LanguageModelSession(instructions: WeeklyDigest.instructions)
        do {
            let response = try await session.respond(
                to: digest.promptFacts,
                options: GenerationOptions(maximumResponseTokens: 80)
            )
            let text = WeeklyDigest.tidy(response.content)
            guard !text.isEmpty, digest.accepts(text) else { return nil }
            return text
        } catch {
            return nil
        }
#else
        return nil
#endif
    }
    
    // MARK: - Bridge post cache (month view)
    
    /// Posts the bridge sent for the tile window and the one before it (60 days at 30 Days, more for 90 Days and 1 Year). Kept in the Caches
    /// folder, apart from `store`, so Xtra's own data (and its iCloud copy, backups and widget) stays on
    /// the 7-day cache whatever the Dashboard Range is. If iOS clears it, the next refresh refills it.
    private var bridgePosts: [String: [RealPostMetric]] = [:]
    
    /// The tile window plus the one before it (for comparisons), and never less than 60 days.
    private var bridgeCacheDays: Int { max(400, tilePeriodDays * 2) }
    
    private static var bridgeCacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("xtra-bridge-posts.v1.json")
    }
    
    private func loadBridgePostCache() {
        guard let url = Self.bridgeCacheURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [RealPostMetric]].self, from: data) else { return }
        bridgePosts = decoded
    }
    
    private func saveBridgePostCache() {
        guard let url = Self.bridgeCacheURL else { return }
        if bridgePosts.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? JSONEncoder().encode(bridgePosts) {
            try? data.write(to: url, options: .atomic)
        }
    }
    
    /// Month view only. Posts Xtra fetched itself are also kept in the bridge cache, so if the bridge
    /// missed them (it was down, or the account was new) they stay in the 30-day window after Xtra's
    /// own 7-day cache lets them go. Any answer from the bridge replaces them later.
    private func keepForMonthView(_ posts: [RealPostMetric], forKey key: String) {
        guard tileMonthView else { return }
        let cutoff = Date().addingTimeInterval(-Double(bridgeCacheDays) * 86_400)
        var kept = (bridgePosts[key] ?? []).filter { $0.createdAt > cutoff }
        let known = Set(kept.map(\.id))
        var added = false
        for post in posts where post.createdAt > cutoff && !known.contains(post.id) {
            kept.append(post)
            added = true
        }
        guard added else { return }
        bridgePosts[key] = kept.sorted { $0.createdAt > $1.createdAt }
        saveBridgePostCache()
    }
    
    private func clearBridgePosts(forKey key: String) {
        guard bridgePosts.removeValue(forKey: key) != nil else { return }
        saveBridgePostCache()
    }
    
    // MARK: - Persistence
    
    private func loadFromDisk() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(XtraPersistentStore.self, from: data) else {
            return
        }
        self.store = decoded
        revalidateDashboardRange()
    }
    
    private func saveToDisk() {
        if let encoded = try? JSONEncoder().encode(store) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
        XtraCloudSync.shared.push(store)
        // The widget always follows the Main Account, whichever account is selected in the app.
        if let handle = mainHandle,
           let profile = store.profiles[handle.lowercased()] {
            XtraSharedSnapshot.publish(
                handle: profile.handle,
                displayName: profile.displayName,
                followers: profile.followers
            )
            
            XtraPro.publishWidgets(store: store, handle: handle)
        }
    }
    
    /// Pulls follower counts the widget logged while the app was closed into the real history.
    func mergeWidgetLogs() {
        let entries = XtraWidgetLog.all()
        guard !entries.isEmpty else { return }

        let calendar = Calendar.current
        var changed = false

        for entry in entries {
            let key = entry.handle.lowercased()
            guard store.trackedHandles.contains(where: { $0.lowercased() == key }) else { continue }

            var logs = store.followerLogs[key] ?? []

            if let idx = logs.firstIndex(where: { calendar.isDate($0.timestamp, inSameDayAs: entry.timestamp) }) {
                // Same day already logged: keep whichever is newer.
                guard entry.timestamp > logs[idx].timestamp else { continue }
                logs[idx] = FollowerLogEntry(id: logs[idx].id, timestamp: entry.timestamp, followers: entry.followers)
            } else {
                logs.append(FollowerLogEntry(timestamp: entry.timestamp, followers: entry.followers))
                logs.sort { $0.timestamp < $1.timestamp }
            }

            store.followerLogs[key] = logs
            changed = true
        }

        if changed { saveToDisk() }
    }
    
    // MARK: - Onboarding & Account Management
    
    func lookupPreviewProfile(for rawHandle: String) async -> XtraProfile? {
        let clean = Self.cleanHandle(rawHandle)
        guard Self.isValidHandle(clean) else { return nil }
        return await fetchLiveProfile(for: clean)
    }
    
    /// Adds the account. If `analyticsCSV` is given (the X Analytics export picked during onboarding), it is
    /// planned against this account's live follower count and stored with the account, before `onStored` runs.
    /// A file that no longer fits doesn't stop the account from being added.
    func completeOnboarding(
        with profile: XtraProfile,
        goal: Int,
        analyticsCSV: String? = nil,
        onStored: (() -> Void)? = nil
    ) async {
        let key = profile.handle.lowercased()
        if !store.trackedHandles.contains(where: { $0.lowercased() == key }) {
            store.trackedHandles.append(profile.handle)
        }
        store.selectedHandle = profile.handle
        store.profiles[key] = profile
        store.followerGoals[key] = max(1, goal)
        stampGoal(key)
        XtraCloudSync.shared.noteAdded(profile.handle)
        appendRealFollowerLog(forKey: key, count: profile.followers)
        
        if let analyticsCSV {
            // The profile was fetched moments ago during onboarding, so its count is the anchor.
            if let plan = try? XtraAnalyticsImporter.plan(
                csv: analyticsCSV,
                anchorFollowers: profile.followers,
                existingLogs: store.followerLogs[key] ?? []
            ) {
                applyAnalyticsPlan(plan, forKey: key)
            }
        }
        saveToDisk()
        // A 90 Days / 1 Year choice only stands if the import actually went through.
        if analyticsCSV != nil { revalidateDashboardRange() }
        onStored?()
        
        // Whatever range was picked, the first analytics read after setup also backfills a couple
        // of weeks of posts (7 Days normally never would).
        setInitialBackfillPending(true, forKey: key)
        
        await refreshRecentPosts(for: profile.handle)
    }
    
    /// Onboarding only. Stores the data choices without fetching anything, so nothing reaches the
    /// bridge before the account exists. Any range wider than 7 Days needs Shared History.
    func applyOnboardingDataChoices(sharedHistory: Bool, range: XtraAnalyticsRange) {
        let chosen: XtraAnalyticsRange = sharedHistory ? range : .week
        store.sharedHistoryEnabled = sharedHistory
        store.tileMonthView = chosen != .week
        UserDefaults.standard.set(chosen.rawValue, forKey: Self.dashboardRangeKey)
        saveToDisk()
    }
    
    func addOrSwitchAccount(_ rawHandle: String) async {
        let clean = Self.cleanHandle(rawHandle)
        guard !clean.isEmpty else { return }
        
        if !store.trackedHandles.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            store.trackedHandles.append(clean)
            XtraCloudSync.shared.noteAdded(clean)
        }
        store.selectedHandle = clean
        saveToDisk()
        
        await refreshActiveAccount()
    }
    
    func removeAccount(_ handle: String) {
        let key = handle.lowercased()
        XtraCloudSync.shared.noteRemoved(handle)
        store.goalUpdatedAt?.removeValue(forKey: key)
        let wasSelected = store.selectedHandle?.lowercased() == key
        store.trackedHandles.removeAll { $0.lowercased() == key }
        store.profiles.removeValue(forKey: key)
        store.followerLogs.removeValue(forKey: key)
        store.followerGoals.removeValue(forKey: key)
        store.bestPosts.removeValue(forKey: key)
        store.postDays?.removeValue(forKey: key)
        store.recentPosts?.removeValue(forKey: key)
        store.weeklySummaries?.removeValue(forKey: key)
        store.weekSnapshots?.removeValue(forKey: key)
        store.replyCounts?.removeValue(forKey: key)
        store.dailyAnalytics?.removeValue(forKey: key)
        store.pooledMetrics?.removeValue(forKey: key)
        store.goalNotificationsSent?.removeValue(forKey: key)
        clearBridgePosts(forKey: key)
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.bridgeCoverageDefaultsPrefix + key)
        defaults.removeObject(forKey: Self.bridgeCoverageDefaultsPrefix + "exhausted." + key)
        defaults.removeObject(forKey: Self.sharedHistoryDefaultsPrefix + "history.oldest." + key)
        defaults.removeObject(forKey: Self.sharedHistoryDefaultsPrefix + "history.full." + key)
        defaults.removeObject(forKey: Self.sharedHistoryDefaultsPrefix + "analytics.settled." + key)
        if wasSelected {
            store.selectedHandle = store.trackedHandles.first
        }
        saveToDisk()
        revalidateDashboardRange()
        Task { await syncStreakReminders(fetchMain: false) }
    }
    
    /// Moves an account to the top of the list, which makes it the Main Account.
    func setMainAccount(_ handle: String) {
        let key = handle.lowercased()
        guard let idx = store.trackedHandles.firstIndex(where: { $0.lowercased() == key }), idx != 0 else { return }
        let moved = store.trackedHandles.remove(at: idx)
        store.trackedHandles.insert(moved, at: 0)
        saveToDisk()
        Task { await syncStreakReminders() }
    }
    
    /// A backup file containing only one account's data.
    func exportData(for handle: String) -> Data? {
        let key = handle.lowercased()
        guard let tracked = store.trackedHandles.first(where: { $0.lowercased() == key }) else { return nil }
        
        var single = XtraPersistentStore()
        single.trackedHandles = [tracked]
        single.selectedHandle = tracked
        single.profiles = store.profiles.filter { $0.key == key }
        single.followerLogs = store.followerLogs.filter { $0.key == key }
        single.followerGoals = store.followerGoals.filter { $0.key == key }
        single.bestPosts = store.bestPosts.filter { $0.key == key }
        single.postDays = store.postDays?.filter { $0.key == key }
        single.recentPosts = store.recentPosts?.filter { $0.key == key }
        single.weeklySummaries = store.weeklySummaries?.filter { $0.key == key }
        single.weekSnapshots = store.weekSnapshots?.filter { $0.key == key }
        single.replyCounts = store.replyCounts?.filter { $0.key == key }
        single.dailyAnalytics = store.dailyAnalytics?.filter { $0.key == key }
        single.pooledMetrics = store.pooledMetrics?.filter { $0.key == key }
        
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        return try? encoder.encode(single)
    }
    
    /// Follower goal for a specific account (not necessarily the selected one).
    func goal(for handle: String) -> Int {
        let key = handle.lowercased()
        if let saved = store.followerGoals[key], saved > 0 {
            return saved
        }
        return Self.defaultNextMilestone(for: store.profiles[key]?.followers ?? 100)
    }
    
    func updateFollowerGoal(_ newGoal: Int, for handle: String) {
        store.followerGoals[handle.lowercased()] = max(1, newGoal)
        stampGoal(handle.lowercased())
        saveToDisk()
        markGoalAlertsAsHandled()
    }
    
    /// Clears the logged follower history for a specific account, keeping today's count.
    func clearHistory(for handle: String) {
        let key = handle.lowercased()
        store.followerLogs[key] = []
        store.pooledMetrics?.removeValue(forKey: key)
        if let current = store.profiles[key]?.followers {
            appendRealFollowerLog(forKey: key, count: current)
        }
        saveToDisk()
    }
    
    func clearCurrentAccountHistory() {
        guard let key = store.selectedHandle?.lowercased() else { return }
        store.followerLogs[key] = []
        store.pooledMetrics?.removeValue(forKey: key)
        if let current = store.profiles[key]?.followers {
            appendRealFollowerLog(forKey: key, count: current)
        }
        saveToDisk()
    }
    
    func resetAllAppData() {
        XtraCloudSync.shared.noteReset(store.trackedHandles)
        store = XtraPersistentStore()
        UserDefaults.standard.removeObject(forKey: storageKey)
        UserDefaults.standard.removeObject(forKey: Self.dashboardRangeKey)
        bridgePosts = [:]
        saveBridgePostCache()
        PostReviewSecrets.clear()
        XtraBackgroundRefresh.cancel()
        Task { await XtraNotifications.cancelStreakReminders() }
    }
    
    func updateFollowerGoal(_ newGoal: Int) {
        guard let key = store.selectedHandle?.lowercased() else { return }
        store.followerGoals[key] = max(1, newGoal)
        stampGoal(key)
        saveToDisk()
        markGoalAlertsAsHandled()
    }
    
    /// Remembers when a goal was set so iCloud Sync can tell which device's goal is newest.
    private func stampGoal(_ key: String) {
        var stamps = store.goalUpdatedAt ?? [:]
        stamps[key] = Date()
        store.goalUpdatedAt = stamps
    }
    
    // MARK: - Streak Reminder
    
    var streakReminderEnabled: Bool { store.streakReminderEnabled ?? false }
    var streakReminderMinutes: Int { store.streakReminderMinutes ?? 19 * 60 }
    
    /// Turns the reminder on or off. Returns false if iOS notifications are denied.
    func setStreakReminder(_ enabled: Bool) async -> Bool {
        guard enabled else {
            store.streakReminderEnabled = false
            saveToDisk()
            await XtraNotifications.cancelStreakReminders()
            return true
        }
        
        let status = await XtraNotifications.authorizationStatus()
        var allowed = XtraNotifications.isAllowed(status)
        if status == .notDetermined {
            allowed = await XtraNotifications.requestAuthorization()
        }
        guard allowed else { return false }
        
        store.streakReminderEnabled = true
        saveToDisk()
        await syncStreakReminders()
        return true
    }
    
    func setStreakReminderMinutes(_ minutes: Int) {
        store.streakReminderMinutes = minutes
        saveToDisk()
        Task { await syncStreakReminders(fetchMain: false) }
    }
    
    /// Streak and "posted today" for any account, not just the selected one.
    private func streakState(forKey key: String) -> (streak: Int, postedToday: Bool) {
        let calendar = Calendar.current
        let days = Set(store.postDays?[key] ?? [])
        var cursor = calendar.startOfDay(for: Date())
        let postedToday = days.contains(cursor)
        
        if !postedToday {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return (0, false) }
            cursor = yesterday
        }
        
        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return (count, postedToday)
    }
    
    /// Rebuilds the next week of reminders from what Xtra currently knows about the Main
    /// Account. When another account is selected, the Main Account's posts are refreshed first
    /// so a post made today isn't missed.
    func syncStreakReminders(fetchMain: Bool = true) async {
        guard streakReminderEnabled, let main = mainHandle else {
            await XtraNotifications.cancelStreakReminders()
            updateBackgroundRefresh()
            return
        }
        if fetchMain, !isMainAccountActive {
            await refreshRecentPosts(for: main)
        }
        let state = streakState(forKey: main.lowercased())
        await XtraNotifications.scheduleStreakReminders(
            atMinutes: streakReminderMinutes,
            streak: state.streak,
            postedToday: state.postedToday
        )
        updateBackgroundRefresh()
    }
    
    /// One background refresh serves both features: timed before the streak reminder when it's
    /// on, otherwise a plain periodic check for goal alerts.
    func updateBackgroundRefresh() {
        guard mainHandle != nil else {
            XtraBackgroundRefresh.cancel()
            return
        }
        if streakReminderEnabled {
            XtraBackgroundRefresh.schedule(reminderMinutes: streakReminderMinutes)
        } else if goalNotificationsEnabled {
            XtraBackgroundRefresh.schedule(reminderMinutes: nil)
        } else {
            XtraBackgroundRefresh.cancel()
        }
    }
    
    /// Runs when iOS grants a background refresh: checks the Main Account for today's post
    /// and rebuilds the reminders (which also queues the next refresh).
    func refreshForBackgroundTask() async {
        guard streakReminderEnabled || goalNotificationsEnabled, let main = mainHandle else {
            XtraBackgroundRefresh.cancel()
            return
        }
        if streakReminderEnabled {
            await refreshRecentPosts(for: main)
        }
        if goalNotificationsEnabled {
            await refreshMainProfileForGoal(main)
            await checkGoalNotifications()
        }
        await syncStreakReminders(fetchMain: false)
    }
    
    // MARK: - Goal Notifications
    
    var goalNotificationsEnabled: Bool { store.goalNotificationsEnabled ?? false }
    
    /// Turns goal alerts on or off. Returns false if iOS notifications are denied.
    func setGoalNotifications(_ enabled: Bool) async -> Bool {
        guard enabled else {
            store.goalNotificationsEnabled = false
            saveToDisk()
            updateBackgroundRefresh()
            return true
        }
        
        let status = await XtraNotifications.authorizationStatus()
        var allowed = XtraNotifications.isAllowed(status)
        if status == .notDetermined {
            allowed = await XtraNotifications.requestAuthorization()
        }
        guard allowed else { return false }
        
        store.goalNotificationsEnabled = true
        saveToDisk()
        // Don't announce a state you were already in when you switched this on.
        markGoalAlertsAsHandled()
        updateBackgroundRefresh()
        return true
    }
    
    private func goalAlertIDs(goal: Int) -> (almost: String, reached: String) {
        ("almost-\(goal)", "reached-\(goal)")
    }
    
    /// Records whichever alerts already apply to the Main Account's current followers and goal,
    /// so changing the goal or enabling alerts never produces a stale notification.
    func markGoalAlertsAsHandled() {
        guard let main = mainHandle else { return }
        let key = main.lowercased()
        guard let followers = store.profiles[key]?.followers else {
            saveToDisk()
            return
        }
        let goal = self.goal(for: key)
        let ids = goalAlertIDs(goal: goal)
        var all = store.goalNotificationsSent ?? [:]
        var sent = Set(all[key] ?? [])
        if followers >= goal {
            sent.insert(ids.almost)
            sent.insert(ids.reached)
        } else if (goal - followers) * 20 <= goal {
            sent.insert(ids.almost)
        }
        all[key] = Array(sent)
        store.goalNotificationsSent = all
        saveToDisk()
    }
    
    /// Sends "almost there" (within 5% of the goal) and "goal reached" once each per goal.
    /// Uses whatever follower count was fetched last; callers refresh first.
    func checkGoalNotifications() async {
        guard goalNotificationsEnabled, let main = mainHandle else { return }
        let key = main.lowercased()
        guard let followers = store.profiles[key]?.followers else { return }
        
        let goal = self.goal(for: key)
        let ids = goalAlertIDs(goal: goal)
        var all = store.goalNotificationsSent ?? [:]
        var sent = Set(all[key] ?? [])
        
        if followers >= goal {
            guard !sent.contains(ids.reached) else { return }
            let body = "You hit your goal of \(goal.formatted()) followers. Open Xtra to set a new one."
            if await XtraNotifications.sendNow(id: "xtra.goal." + ids.reached, title: "Goal reached", body: body) {
                sent.insert(ids.reached)
                sent.insert(ids.almost)
            }
        } else if (goal - followers) * 20 <= goal, !sent.contains(ids.almost) {
            let remaining = goal - followers
            let noun = remaining == 1 ? "follower" : "followers"
            let body = "You're only \(remaining.formatted()) \(noun) away from your goal of \(goal.formatted())."
            if await XtraNotifications.sendNow(id: "xtra.goal." + ids.almost, title: "Almost there", body: body) {
                sent.insert(ids.almost)
            }
        } else {
            return
        }
        
        all[key] = Array(sent)
        store.goalNotificationsSent = all
        saveToDisk()
    }
    
    /// Background-only: refreshes just the Main Account's follower count.
    private func refreshMainProfileForGoal(_ handle: String) async {
        let clean = Self.cleanHandle(handle)
        let key = clean.lowercased()
        guard let fetched = await fetchLiveProfile(for: clean) else { return }
        store.profiles[key] = fetched
        appendRealFollowerLog(forKey: key, count: fetched.followers)
        saveToDisk()
    }
    
    // MARK: - Theme
    
    var theme: XtraTheme { XtraTheme(rawValue: store.appearanceTheme ?? "") ?? .system }
    
    func setTheme(_ theme: XtraTheme) {
        store.appearanceTheme = theme.rawValue
        saveToDisk()
    }
    
    // MARK: - Insight Writing Preference
    
    var insightsAIEnabled: Bool { store.insightsUseAI ?? true }
    
    func setInsightsAI(_ enabled: Bool) {
        store.insightsUseAI = enabled
        if !enabled {
            // Drop saved AI text so the card falls back to the plain-language insight.
            store.weeklySummaries = nil
        }
        saveToDisk()
        if enabled {
            Task { await refreshWeeklySummary() }
        }
    }
    
    var postReviewsEnabled: Bool { store.postReviewsEnabled ?? true }
    
    func setPostReviewsEnabled(_ enabled: Bool) {
        store.postReviewsEnabled = enabled
        saveToDisk()
    }
    
    // MARK: - Import (merge)
    
    struct ImportSummary {
        var added = 0
        var merged = 0
    }
    
    /// Merges a backup into the current data. Nothing already in Xtra is overwritten:
    /// new accounts are added after your existing ones (so your Main Account never changes),
    /// and for accounts you already track only the missing days, posts and settings are filled in.
    func importBackup(_ incoming: XtraPersistentStore) -> ImportSummary {
        var summary = ImportSummary()
        let calendar = Calendar.current
        let postCutoff = postRetentionCutoff
        let replyCutoff = Date().addingTimeInterval(-7 * 86_400)
        
        for handle in incoming.trackedHandles {
            let key = handle.lowercased()
            if store.trackedHandles.contains(where: { $0.lowercased() == key }) {
                summary.merged += 1
            } else {
                store.trackedHandles.append(handle)
                XtraCloudSync.shared.noteAdded(handle)
                summary.added += 1
            }
            
            // Profile: keep whichever snapshot is newer.
            if let theirs = incoming.profiles[key] {
                if let mine = store.profiles[key] {
                    if theirs.lastUpdated > mine.lastUpdated { store.profiles[key] = theirs }
                } else {
                    store.profiles[key] = theirs
                }
            }
            
            // Follower history: add days you don't have a reading for.
            var logs = store.followerLogs[key] ?? []
            var days = Set(logs.map { calendar.startOfDay(for: $0.timestamp) })
            for entry in incoming.followerLogs[key] ?? [] {
                if days.insert(calendar.startOfDay(for: entry.timestamp)).inserted {
                    logs.append(entry)
                }
            }
            logs.sort { $0.timestamp < $1.timestamp }
            store.followerLogs[key] = logs
            
            // Goal, best post and summary: keep yours, fill in only if missing.
            if store.followerGoals[key] == nil, let goal = incoming.followerGoals[key] {
                store.followerGoals[key] = goal
            }
            if store.bestPosts[key] == nil, let best = incoming.bestPosts[key] {
                store.bestPosts[key] = best
            }
            if insightsAIEnabled, store.weeklySummaries?[key] == nil, let text = incoming.weeklySummaries?[key] {
                var all = store.weeklySummaries ?? [:]
                all[key] = text
                store.weeklySummaries = all
            }
            
            // Posting days: union.
            var postDays = Set(store.postDays?[key] ?? [])
            postDays.formUnion(incoming.postDays?[key] ?? [])
            if !postDays.isEmpty {
                var all = store.postDays ?? [:]
                all[key] = postDays.sorted()
                store.postDays = all
            }
            
            // Recent posts: union by id, your copy wins, nothing older than 7 days.
            var posts: [String: RealPostMetric] = [:]
            for post in incoming.recentPosts?[key] ?? [] where post.createdAt > postCutoff {
                posts[post.id] = post
            }
            for post in store.recentPosts?[key] ?? [] where post.createdAt > postCutoff {
                var mine = post
                // Your copy wins, but not if it lacks a quote the other device has.
                if mine.quote == nil, let theirs = posts[post.id]?.quote { mine.quote = theirs }
                posts[post.id] = mine
            }
            if !posts.isEmpty {
                var all = store.recentPosts ?? [:]
                all[key] = posts.values.sorted { $0.createdAt > $1.createdAt }
                store.recentPosts = all
            }
            
            // Reply count (Original vs Replies tile): the most recent check wins.
            if let theirs = incoming.replyCounts?[key], theirs.checkedAt > replyCutoff,
               theirs.checkedAt > (store.replyCounts?[key]?.checkedAt ?? .distantPast) {
                var all = store.replyCounts ?? [:]
                all[key] = theirs
                store.replyCounts = all
            }
            
            // X analytics: union by day, and the export that covers more time wins.
            if let theirs = incoming.dailyAnalytics?[key], !theirs.isEmpty {
                var all = store.dailyAnalytics ?? [:]
                all[key] = XtraAnalyticsMerge.merge(existing: all[key] ?? [], incoming: theirs)
                store.dailyAnalytics = all
            }
            
            // Week snapshots: union by day, your copy wins.
            var snapshots: [Date: WeekSnapshot] = [:]
            for snap in incoming.weekSnapshots?[key] ?? [] { snapshots[snap.day] = snap }
            for snap in store.weekSnapshots?[key] ?? [] { snapshots[snap.day] = snap }
            if !snapshots.isEmpty {
                var all = store.weekSnapshots ?? [:]
                all[key] = snapshots.values.sorted { $0.day < $1.day }
                store.weekSnapshots = all
            }
        }
        
        if store.selectedHandle == nil {
            store.selectedHandle = incoming.selectedHandle ?? store.trackedHandles.first
        }
        saveToDisk()
        return summary
    }
    
    // MARK: - iCloud Sync
    
    /// Merges data that arrived from iCloud. Same rules as importing a backup (nothing local is thrown away),
    /// plus: accounts removed on another device are removed here, the newest goal wins, and the account
    /// order follows the device that changed it last. The free account limit still applies.
    func applyCloud(accounts: [XtraPersistentStore], order: [String], removed: Set<String>) {
        // 1. Accounts removed on another device.
        for handle in store.trackedHandles where removed.contains(handle.lowercased()) {
            removeAccount(handle)
        }
        
        // 2. Merge each account, following the Main Account order first.
        let rank = Dictionary(
            order.enumerated().map { ($0.element.lowercased(), $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let sorted = accounts
            .filter { !$0.trackedHandles.isEmpty }
            .sorted {
                (rank[$0.trackedHandles[0].lowercased()] ?? .max) < (rank[$1.trackedHandles[0].lowercased()] ?? .max)
            }
        
        var slots = XtraPro.isEnabled ? Int.max : max(0, XtraPro.freeAccountLimit - store.trackedHandles.count)
        var goalChanged = false
        
        for incoming in sorted {
            let handle = incoming.trackedHandles[0]
            let key = handle.lowercased()
            if removed.contains(key) { continue }
            
            let isKnown = store.trackedHandles.contains { $0.lowercased() == key }
            if !isKnown {
                guard slots > 0 else { continue }
                slots -= 1
            }
            _ = importBackup(incoming)
            
            // Goal: the most recently changed one wins.
            if let theirs = incoming.followerGoals[key], let theirsAt = incoming.goalUpdatedAt?[key],
               theirsAt > (store.goalUpdatedAt?[key] ?? .distantPast) {
                store.followerGoals[key] = theirs
                var stamps = store.goalUpdatedAt ?? [:]
                stamps[key] = theirsAt
                store.goalUpdatedAt = stamps
                goalChanged = true
            }
        }
        
        // 3. Account order (the first one is the Main Account).
        var orderChanged = false
        if !order.isEmpty {
            var reordered: [String] = []
            for wanted in order {
                if let mine = store.trackedHandles.first(where: { $0.caseInsensitiveCompare(wanted) == .orderedSame }),
                   !reordered.contains(mine) {
                    reordered.append(mine)
                }
            }
            for mine in store.trackedHandles where !reordered.contains(mine) { reordered.append(mine) }
            if reordered != store.trackedHandles {
                store.trackedHandles = reordered
                orderChanged = true
            }
        }
        
        saveToDisk()
        if goalChanged { markGoalAlertsAsHandled() }
        if orderChanged { Task { await syncStreakReminders(fetchMain: false) } }
    }
    
    // MARK: - Export All
    
    /// A backup of every tracked account.
    func exportAllData() -> Data? {
        guard !store.trackedHandles.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        return try? encoder.encode(store)
    }
    
    // MARK: - Shared History (Twidget bridge)
    
    /// The Twidget bridge records public follower counts daily for opted-in accounts, even
    /// while this app is closed. Xtra only reads from it. The bridge doesn't accept
    /// uploaded follower rows from apps, so nothing from this device is written back.
    private static let sharedHistoryBaseURL = "https://twidget-bridge-production.up.railway.app"
    private static let sharedHistoryDefaultsPrefix = "com.xtra.sharedHistory."
    
    var sharedHistoryEnabled: Bool { store.sharedHistoryEnabled ?? true }
    
    func setSharedHistory(_ enabled: Bool) {
        store.sharedHistoryEnabled = enabled
        // 30 Days and wider lean on the bridge, so switching Shared History off drops back to 7 Days.
        let leavingMonthView = !enabled && tileMonthView
        if leavingMonthView {
            UserDefaults.standard.set(XtraAnalyticsRange.week.rawValue, forKey: Self.dashboardRangeKey)
            store.tileMonthView = false
        }
        saveToDisk()
        if leavingMonthView { Task { await refreshActiveAccount() } }
        guard enabled else { return }
        Task {
            for handle in store.trackedHandles {
                await syncSharedHistory(for: handle, force: true)
            }
        }
    }
    
    /// Asks the bridge for an account's pooled history (which also registers the account
    /// there the first time) and fills any days Xtra has no reading for. Your own
    /// readings always win.
    ///
    /// The bridge is only asked when a day in the chart or tile window has no follower
    /// reading, and a previous answer has not already shown the bridge stops before that
    /// day. A fillable gap is tried once a day after a success, or again after a couple of
    /// minutes when the request failed. Pull-to-refresh retries a fillable gap immediately.
    private func syncSharedHistory(for handle: String, force: Bool = false) async {
        guard sharedHistoryEnabled else { return }
        let key = handle.lowercased()
        let defaults = UserDefaults.standard
        let syncedKey = Self.sharedHistoryDefaultsPrefix + "synced." + key
        let attemptedKey = Self.sharedHistoryDefaultsPrefix + "attempted." + key
        let oldestKey = Self.sharedHistoryDefaultsPrefix + "history.oldest." + key
        let fullKey = Self.sharedHistoryDefaultsPrefix + "history.full." + key
        
        let missing = missingFollowerDays(forKey: key)
        guard !missing.isEmpty else { return }
        
        let oldest = defaults.object(forKey: oldestKey) as? Date
        let fetchedFull = defaults.bool(forKey: fullKey)
        let olderThanBridge = oldest.map { floor in missing.contains { $0 < floor } } ?? false
        // The short history can start later than `?all=true`. One full read when the gap is
        // older than that, or whenever a wide range is on and a full read hasn't happened.
        let needsFull = !fetchedFull && (tileMonthView || olderThanBridge)
        let bridgeCouldFill = needsFull || oldest == nil || missing.contains { day in
            guard let oldest else { return true }
            return day >= oldest
        }
        guard bridgeCouldFill else { return }
        
        if !force {
            let syncedToday = (defaults.object(forKey: syncedKey) as? Date)
                .map { Calendar.current.isDateInToday($0) } ?? false
            let triedRecently = (defaults.object(forKey: attemptedKey) as? Date)
                .map { Date().timeIntervalSince($0) < 120 } ?? false
            if syncedToday || triedRecently { return }
        }
        defaults.set(Date(), forKey: attemptedKey)
        
        // Any gap read uses the full history. The short payload can start later than the chart goes.
        guard let url = bridgeURL(kind: "history", handle: handle, fullHistory: true) else { return }
        
        // The first request after the bridge has been idle can time out, so retry a couple of times.
        for attempt in 0..<3 {
            if let data = await performGET(url: url, session: bridgeSession),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let history = root["history"] as? [[String: Any]] {
                // An empty answer isn't a finished sync: a newly registered account may still be filling in.
                if history.isEmpty { return }
                defaults.set(Date(), forKey: syncedKey)
                defaults.set(true, forKey: fullKey)
                if let payloadOldest = history.compactMap(Self.historyDay(from:)).min() {
                    let floor = oldest.map { min($0, payloadOldest) } ?? payloadOldest
                    defaults.set(floor, forKey: oldestKey)
                }
                mergePooledHistory(history, forKey: key)
                return
            }
            if attempt < 2 {
                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 2_000_000_000)
            }
        }
    }
    
    /// How far back a missing follower day counts as a gap. The chart can show 90 days on its
    /// own, and the tiles can show up to a year, so the wider of the two is the window.
    private func historyWindowDays() -> Int {
        max(tilePeriodDays, ChartTimeRange.quarter.dayCount)
    }
    
    /// Past days in the history window with no follower reading. Today is logged from the live
    /// profile, so it is not a gap.
    private func missingFollowerDays(forKey key: String) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let known = Set((store.followerLogs[key] ?? []).map { calendar.startOfDay(for: $0.timestamp) })
        return (1..<historyWindowDays()).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return known.contains(day) ? nil : day
        }
    }
    
    /// The local day a history sample belongs to. Estimates and rows without a time are ignored.
    private static func historyDay(from sample: [String: Any]) -> Date? {
        if (sample["est"] as? Bool) == true { return nil }
        guard let ms = ((sample["ts"] ?? sample["timestamp"]) as? NSNumber)?.doubleValue, ms > 0 else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        var comps = utc.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: ms / 1000))
        comps.hour = 12
        guard let date = Calendar.current.date(from: comps) else { return nil }
        return Calendar.current.startOfDay(for: date)
    }
    
    /// The pooled daily totals for an account (following, posts, likes), oldest first.
    func pooledMetrics(for handle: String) -> [PooledMetricDay] {
        (store.pooledMetrics?[handle.lowercased()] ?? []).sorted { $0.day < $1.day }
    }
    
    /// A whole-number reading from one bridge sample, or nil when the bridge has no real value.
    /// Follows the same convention as followers: an optional `<name>Known` flag, otherwise
    /// the value simply being present.
    private static func pooledInt(_ sample: [String: Any], _ name: String) -> Int? {
        let known = (sample[name + "Known"] as? Bool) ?? (sample[name] != nil)
        guard known, let value = (sample[name] as? NSNumber)?.intValue, value >= 0 else { return nil }
        return value
    }
    
    private func mergePooledHistory(_ samples: [[String: Any]], forKey key: String) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        
        var logs = store.followerLogs[key] ?? []
        var knownDays = Set(logs.map { calendar.startOfDay(for: $0.timestamp) })
        var addedFollowers = false
        
        var metricDays: [Date: PooledMetricDay] = [:]
        for entry in store.pooledMetrics?[key] ?? [] { metricDays[entry.day] = entry }
        var addedMetrics = false
        
        for sample in samples {
            // Real, observed counts only: skip estimates and unknown values.
            if (sample["est"] as? Bool) == true { continue }
            guard let ms = ((sample["ts"] ?? sample["timestamp"]) as? NSNumber)?.doubleValue, ms > 0 else { continue }
            
            // The bridge labels days in UTC. Re-anchor that calendar day to local noon so it
            // lands on the same day in the chart in any time zone.
            var comps = utc.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: ms / 1000))
            comps.hour = 12
            guard let date = calendar.date(from: comps) else { continue }
            let day = calendar.startOfDay(for: date)
            guard day <= today else { continue }
            
            // Followers: your own readings always win.
            let followersKnown = (sample["followersKnown"] as? Bool) ?? (sample["followers"] != nil)
            if followersKnown,
               let followers = (sample["followers"] as? NSNumber)?.intValue, followers > 0,
               !knownDays.contains(day) {
                logs.append(FollowerLogEntry(timestamp: date, followers: followers))
                knownDays.insert(day)
                addedFollowers = true
            }
            
            // Following, posts and likes totals. Xtra keeps no readings of its own for these
            // per day, so the pool fills each field that is still empty.
            var incoming = PooledMetricDay(day: day)
            incoming.following = Self.pooledInt(sample, "following")
            incoming.posts = Self.pooledInt(sample, "posts")
            incoming.likes = Self.pooledInt(sample, "likes")
            guard incoming.hasAnyValue else { continue }
            
            var merged = metricDays[day] ?? PooledMetricDay(day: day)
            let before = merged
            merged.following = merged.following ?? incoming.following
            merged.posts = merged.posts ?? incoming.posts
            merged.likes = merged.likes ?? incoming.likes
            if merged != before {
                metricDays[day] = merged
                addedMetrics = true
            }
        }
        
        guard addedFollowers || addedMetrics else { return }
        if addedFollowers {
            logs.sort { $0.timestamp < $1.timestamp }
            store.followerLogs[key] = logs
        }
        if addedMetrics {
            var all = store.pooledMetrics ?? [:]
            all[key] = metricDays.values.sorted { $0.day < $1.day }
            store.pooledMetrics = all
        }
        saveToDisk()
    }
    
    // MARK: - Shared Analytics (Twidget bridge)
    
    /// Asks the bridge for post analytics. Wider ranges add `?all=true`, which returns every stored
    /// post instead of the recent week. When that store holds less than a month of posts, Xtra
    /// asks the bridge to backfill, then reads `?all=true` again.
    ///
    /// Returns nil when sharing is off, nothing is missing, it was asked very recently, or the
    /// bridge didn't answer. A call happens only when FxTwitter failed, a saved post still has a
    /// count FxTwitter left blank, or a range wider than 7 days has no bridge cache and no imported
    /// days covering the older part of the window. A failed FxTwitter timeline skips the short
    /// wait so the 7-day view can take the bridge's posts on this refresh. Merging happens
    /// afterwards, once this refresh's own posts have been saved.
    private func fetchSharedAnalyticsData(
        for handle: String,
        force: Bool = false,
        timelineFailed: Bool = false
    ) async -> Data? {
        guard sharedHistoryEnabled else { return nil }
        let key = handle.lowercased()
        guard analyticsHasGap(forKey: key, timelineFailed: timelineFailed) else { return nil }
        let defaults = UserDefaults.standard
        let attemptedKey = Self.sharedHistoryDefaultsPrefix + "analytics.attempted." + key
        
        if !force, !timelineFailed,
           let last = defaults.object(forKey: attemptedKey) as? Date,
           Date().timeIntervalSince(last) < 120 { return nil }
        defaults.set(Date(), forKey: attemptedKey)
        
        guard let url = bridgeURL(kind: "analytics", handle: handle) else { return nil }
        var data = await fetchBridgeData(url)
        
        // 7 Days normally reads the short week payload. If FxTwitter failed, that payload is
        // also the fallback post list, so a miss gets one full read of whatever the bridge stored.
        if !tileMonthView, timelineFailed, !Self.weekAnalyticsHasPosts(data),
           let retained = bridgeURL(kind: "analytics", handle: handle, fullHistory: true),
           let fresh = await fetchBridgeData(retained) {
            data = fresh
        }
        
        // Week view is fine with the 7-day payload. Wider ranges backfill only when the bridge
        // has less than 30 days stored for this account (the most it is ever asked for), then read
        // whatever was retained.
        let backfillDays: Int = tileMonthView
            ? min(tilePeriodDays, 30)
            : (initialBackfillPending(forKey: key) ? Self.initialBackfillDays : 0)
        if backfillDays > 0 {
            var rounds = 0
            // Same cap for every range. Each POST costs the bridge money, so 90 Days and 1 Year must not
            // send more of them than 30 Days does. Whatever the bridge can't reach comes from the
            // imported X analytics file instead (that's why 90D / 1Y require one).
            let maxRounds = 8
            while rounds < maxRounds, analyticsNeedsBackfill(data, reaching: backfillDays) {
                let before = Self.earliestAnalyticsPost(in: data)
                guard let posted = await postAnalyticsBackfill(handle: handle) else { break }
                let after = Self.earliestAnalyticsPost(in: posted)
                data = posted
                rounds += 1
                // A call that found nothing older will not find it on the next one either.
                if let before, let after, after >= before { break }
            }
            // 7 Days reads only the recent week, so it always needs the full read to bring the older
            // posts in, even when the bridge already had them and no backfill round was needed.
            if rounds > 0 || !tileMonthView,
               let retained = bridgeURL(kind: "analytics", handle: handle, fullHistory: true),
               let fresh = await fetchBridgeData(retained) {
                data = fresh
            }
        }
        recordBridgeCoverage(data, forKey: key)
        if data != nil, !tileMonthView {
            defaults.set(Date(), forKey: Self.sharedHistoryDefaultsPrefix + "analytics.settled." + key)
        }
        // The bridge answered, so the one-time backfill is done. If it didn't, it is tried again
        // on the next refresh.
        if data != nil { setInitialBackfillPending(false, forKey: key) }
        return data
    }
    
    /// True when this refresh still needs the bridge's post list.
    /// Week view: FxTwitter failed, or a saved post has a count FxTwitter left blank and the bridge
    /// has not been asked since that post was saved. A failed timeline asks even when older posts
    /// are still saved, so the bridge can fill the 7-day list.
    /// Wider ranges: the days FxTwitter does not fetch are not in the bridge cache, and an imported
    /// X analytics file does not already cover them. That includes the first time 30 Days is opened
    /// with nothing stored.
    private func analyticsHasGap(forKey key: String, timelineFailed: Bool) -> Bool {
        if timelineFailed { return true }
        if tileMonthView {
            if importCoversOlderWindow(forKey: key) { return false }
            return !bridgeAnalyticsCached(forKey: key)
        }
        if initialBackfillPending(forKey: key) { return true }
        return postsNeedCountFill(forKey: key)
    }
    
    /// The imported file covers every day of the tile window that is older than Xtra's own 7-day posts.
    private func importCoversOlderWindow(forKey key: String) -> Bool {
        guard tilePeriodDays > postRetentionDays,
              let rows = store.dailyAnalytics?[key.lowercased()], !rows.isEmpty else { return false }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = Set(rows.map { calendar.startOfDay(for: $0.day) })
        for offset in postRetentionDays..<tilePeriodDays {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  days.contains(day) else { return false }
        }
        return true
    }
    
    /// The last analytics read already reached as far as this range asks the bridge to go,
    /// and the cache still has a post from that far back. A cache that only holds the
    /// recent week is a gap again. An exhausted timeline has nothing further to ask for.
    private func bridgeAnalyticsCached(forKey key: String) -> Bool {
        let key = key.lowercased()
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.bridgeCoverageDefaultsPrefix + "exhausted." + key) {
            return true
        }
        guard let earliest = defaults.object(forKey: Self.bridgeCoverageDefaultsPrefix + key) as? Date else {
            return false
        }
        let needed = min(tilePeriodDays, 30)
        let windowStart = Date().addingTimeInterval(-Double(needed) * 86_400)
        guard earliest <= windowStart else { return false }
        return (bridgePosts[key] ?? []).contains { $0.createdAt <= windowStart }
    }
    
    /// A saved post still has a blank bookmark count or a 0 FxTwitter may have omitted,
    /// and the bridge has not already been asked about the posts currently saved.
    private func postsNeedCountFill(forKey key: String) -> Bool {
        let posts = (store.recentPosts?[key] ?? []).filter { $0.createdAt > postRetentionCutoff }
        guard !posts.isEmpty else { return false }
        let settledKey = Self.sharedHistoryDefaultsPrefix + "analytics.settled." + key
        let hasHole: (RealPostMetric) -> Bool = { $0.bookmarks == nil || $0.likes == 0 || $0.views == 0 }
        guard let settled = UserDefaults.standard.object(forKey: settledKey) as? Date else {
            return posts.contains(where: hasHole)
        }
        // A post saved after the last ask is a new hole only when FxTwitter left a count blank.
        return posts.contains { $0.createdAt > settled && hasHole($0) }
    }
    
    /// True when the bridge has nothing to read yet, or the oldest stored post is from the last
    /// 30 days, and it has not said the timeline is exhausted.
    private func analyticsNeedsBackfill(_ data: Data?, reaching days: Int) -> Bool {
        guard let root = Self.bridgeJSON(data) else { return true }
        if let coverage = root["coverage"] as? [String: Any],
           (coverage["sourceExhausted"] as? Bool) == true {
            return false
        }
        guard let earliest = Self.earliestAnalyticsPost(in: data) else { return true }
        // `days` is never more than 30. 90 Days and 1 Year get everything older from the
        // imported X analytics file, so the POSTs stop at the 30 Days mark.
        let windowStart = Date().addingTimeInterval(-Double(days) * 86_400)
        return earliest > windowStart
    }
    
    /// `coverage.earliestPostAt` from an analytics payload, when the bridge sent one.
    private static func earliestAnalyticsPost(in data: Data?) -> Date? {
        guard let coverage = bridgeJSON(data)?["coverage"] as? [String: Any],
              let ms = (coverage["earliestPostAt"] as? NSNumber)?.doubleValue, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms > 10_000_000_000 ? ms / 1000 : ms)
    }
    
    private static func bridgeJSON(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
    
    /// True when a bridge analytics payload has posts the 7-day view can adopt.
    private static func weekAnalyticsHasPosts(_ data: Data?) -> Bool {
        guard let root = bridgeJSON(data) else { return false }
        for key in ["recentPosts", "recentReplies", "posts"] {
            if let samples = root[key] as? [[String: Any]], !samples.isEmpty { return true }
        }
        return false
    }
    
    /// One step of `POST /analytics/<handle>/backfill`. The bridge keeps the cursor and walks
    /// further back on the next call.
    private func postAnalyticsBackfill(handle: String) async -> Data? {
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard let url = URL(string: "\(Self.sharedHistoryBaseURL)/analytics/\(encoded)/backfill") else { return nil }
        return await performRequest(url: url, method: "POST", session: bridgeSession)
    }
    
    /// GET with the same retries as the other bridge reads. The first request after the bridge
    /// has been idle can time out.
    private func fetchBridgeData(_ url: URL) async -> Data? {
        for attempt in 0..<3 {
            if let data = await performGET(url: url, session: bridgeSession) { return data }
            if attempt < 2 {
                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 2_000_000_000)
            }
        }
        return nil
    }
    
    /// `/history/<handle>` or `/analytics/<handle>`. Month view appends `?all=true` so the bridge
    /// sends its full stored history instead of the short window.
    private func bridgeURL(kind: String, handle: String, fullHistory: Bool? = nil) -> URL? {
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        var string = "\(Self.sharedHistoryBaseURL)/\(kind)/\(encoded)"
        if fullHistory ?? tileMonthView { string += "?all=true" }
        return URL(string: string)
    }
    
    /// Fills gaps in the posts Xtra already has with the bridge's numbers (views, likes, reposts,
    /// replies, quotes and bookmarks), matched by post ID. Xtra's own numbers win: a count of 0
    /// from FxTwitter can mean "not given", so only those 0s are filled, and bookmarks only when
    /// Xtra has none.
    ///
    /// `?all=true` answers with a `posts` list that includes text, media and whether each one is
    /// a reply. Those go into the bridge cache (not Xtra's own 7-day posts), so the month window has
    /// something to add up. They are not written into posting days; the streak keeps its own record.
    private func mergePooledAnalytics(_ data: Data, forKey key: String, adoptWeekPosts: Bool = false) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        
        var changed = false
        if let samples = root["posts"] as? [[String: Any]], !samples.isEmpty {
            changed = mergeBridgePosts(samples, forKey: key) || changed
        }
        if adoptWeekPosts {
            changed = adoptBridgeWeekPosts(from: root, forKey: key) || changed
        }
        if let samples = root["recentPosts"] as? [[String: Any]], !samples.isEmpty {
            changed = fillAnalyticsGaps(samples, forKey: key) || changed
        }
        if changed { saveToDisk() }
    }
    
    /// Puts the bridge's last 7 days into Xtra's own post list. Used when FxTwitter's timeline
    /// failed, so the week tiles, post highlights, and streak still have posts to show.
    private func adoptBridgeWeekPosts(from root: [String: Any], forKey key: String) -> Bool {
        var samples: [[String: Any]] = []
        if let recent = root["recentPosts"] as? [[String: Any]] { samples.append(contentsOf: recent) }
        if let replies = root["recentReplies"] as? [[String: Any]] { samples.append(contentsOf: replies) }
        if samples.isEmpty, let posts = root["posts"] as? [[String: Any]] { samples = posts }
        
        let cutoff = postRetentionCutoff
        let incoming = Self.bridgePosts(from: samples).filter { $0.createdAt > cutoff }
        guard !incoming.isEmpty else { return false }
        
        let before = store.recentPosts?[key] ?? []
        mergeRecentPosts(incoming, forKey: key)
        recordPostDays(incoming, forKey: key)
        return (store.recentPosts?[key] ?? []) != before
    }
    
    /// Keeps the full posts from `?all=true` in the bridge cache for the month tiles.
    private func mergeBridgePosts(_ samples: [[String: Any]], forKey key: String) -> Bool {
        let incoming = Self.bridgePosts(from: samples)
        guard !incoming.isEmpty else { return false }
        
        // These go to the bridge cache, not `store.recentPosts`: Xtra's own cache stays at 7 days.
        // The bridge is the source for this window, so its latest numbers replace what was cached.
        let cutoff = Date().addingTimeInterval(-Double(bridgeCacheDays) * 86_400)
        var byID: [String: RealPostMetric] = [:]
        for post in bridgePosts[key] ?? [] where post.createdAt > cutoff {
            byID[post.id] = post
        }
        var changed = byID.count != (bridgePosts[key] ?? []).count
        for post in incoming where post.createdAt > cutoff {
            if byID[post.id] != post {
                byID[post.id] = post
                changed = true
            }
        }
        guard changed else { return false }
        bridgePosts[key] = byID.values.sorted { $0.createdAt > $1.createdAt }
        saveBridgePostCache()
        // Nothing in `store` changed, so the caller has nothing to save.
        return false
    }
    
    /// A bridge post (`?all=true`) turned into the same shape the rest of the app stores.
    private static func bridgePosts(from samples: [[String: Any]]) -> [RealPostMetric] {
        samples.compactMap { sample in
            let text = ((sample["fullText"] as? String) ?? (sample["text"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !text.hasPrefix("RT @") else { return nil }
            let id = (sample["id"] as? String) ?? (sample["id"] as? NSNumber)?.stringValue
            guard let id, !id.isEmpty, let createdAt = bridgeDate(from: sample) else { return nil }
            
            let photoURLs = Self.bridgePhotoURLs(sample["media"])
            
            return RealPostMetric(
                id: id,
                text: text,
                createdAt: createdAt,
                url: sample["url"] as? String,
                mediaURL: photoURLs.first,
                mediaURLs: photoURLs.isEmpty ? nil : photoURLs,
                views: pooledInt(sample, "views") ?? 0,
                likes: pooledInt(sample, "likes") ?? 0,
                reposts: pooledInt(sample, "reposts") ?? 0,
                replies: pooledInt(sample, "replies") ?? 0,
                quotes: pooledInt(sample, "quotes") ?? 0,
                isReply: sample["isReply"] as? Bool,
                quote: bridgeQuote(from: sample["quotedPost"]),
                bookmarks: pooledInt(sample, "bookmarks")
            )
        }
    }
    
    private static func bridgeDate(from sample: [String: Any]) -> Date? {
        if let ms = (sample["ts"] as? NSNumber)?.doubleValue, ms > 0 {
            return Date(timeIntervalSince1970: ms > 10_000_000_000 ? ms / 1000 : ms)
        }
        guard let dateStr = (sample["createdAt"] as? String) ?? (sample["created_at"] as? String) else { return nil }
        if let date = ISO8601DateFormatter().date(from: dateStr) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        return formatter.date(from: dateStr)
    }
    
    private static func bridgePhotoURLs(_ value: Any?) -> [String] {
        guard let media = value as? [[String: Any]] else { return [] }
        let urls = media.compactMap { ($0["url"] as? String) ?? ($0["thumbnail_url"] as? String) }.filter { !$0.isEmpty }
        return Array(urls.prefix(4))
    }
    
    private static func bridgeQuote(from value: Any?) -> QuotedPost? {
        guard let quoted = value as? [String: Any] else { return nil }
        let text = ((quoted["fullText"] as? String) ?? (quoted["text"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = (quoted["authorUserName"] as? String) ?? ""
        let name = (quoted["authorName"] as? String) ?? handle
        let photoURLs = bridgePhotoURLs(quoted["media"])
        guard !text.isEmpty || photoURLs.first != nil || !handle.isEmpty || quoted["url"] != nil else { return nil }
        return QuotedPost(
            authorName: name,
            handle: handle,
            text: text,
            mediaURL: photoURLs.first,
            mediaURLs: photoURLs.isEmpty ? nil : photoURLs,
            url: quoted["url"] as? String,
            avatarURL: quoted["authorAvatar"] as? String
        )
    }
    
    /// Keeps Xtra's counts when they are real, and takes the bridge's when Xtra has a 0 or nothing.
    private static func fillingPostGaps(_ current: RealPostMetric, with bridge: RealPostMetric) -> RealPostMetric {
        func pick(_ current: Int, _ incoming: Int) -> Int { current == 0 ? incoming : current }
        return RealPostMetric(
            id: current.id,
            text: current.text,
            createdAt: current.createdAt,
            url: current.url ?? bridge.url,
            mediaURL: current.mediaURL ?? bridge.mediaURL,
            mediaURLs: current.mediaURLs ?? bridge.mediaURLs,
            views: pick(current.views, bridge.views),
            likes: pick(current.likes, bridge.likes),
            reposts: pick(current.reposts, bridge.reposts),
            replies: pick(current.replies, bridge.replies),
            quotes: pick(current.quotes, bridge.quotes),
            isReply: current.isReply ?? bridge.isReply,
            quote: current.quote ?? bridge.quote,
            bookmarks: current.bookmarks ?? bridge.bookmarks
        )
    }
    
    /// Gap-fill for the short analytics payload, which only updates posts Xtra already has.
    private func fillAnalyticsGaps(_ samples: [[String: Any]], forKey key: String) -> Bool {
        guard var stored = store.recentPosts?[key], !stored.isEmpty else { return false }
        
        var byID: [String: [String: Any]] = [:]
        for sample in samples {
            if let id = (sample["id"] as? String) ?? (sample["id"] as? NSNumber)?.stringValue {
                byID[id] = sample
            }
        }
        
        var changed = false
        for index in stored.indices {
            guard let sample = byID[stored[index].id] else { continue }
            let post = stored[index]
            
            func filled(_ current: Int, _ name: String) -> Int {
                current == 0 ? (Self.pooledInt(sample, name) ?? 0) : current
            }
            let updated = RealPostMetric(
                id: post.id,
                text: post.text,
                createdAt: post.createdAt,
                url: post.url,
                mediaURL: post.mediaURL,
                views: filled(post.views, "views"),
                likes: filled(post.likes, "likes"),
                reposts: filled(post.reposts, "reposts"),
                replies: filled(post.replies, "replies"),
                quotes: filled(post.quotes, "quotes"),
                isReply: post.isReply ?? (sample["isReply"] as? Bool),
                quote: post.quote,
                bookmarks: post.bookmarks ?? Self.pooledInt(sample, "bookmarks")
            )
            if updated != post {
                stored[index] = updated
                changed = true
            }
        }
        
        guard changed else { return false }
        var all = store.recentPosts ?? [:]
        all[key] = stored
        store.recentPosts = all
        return true
    }
    
    // MARK: - Network Fetching
    
    private var refreshTask: Task<Void, Never>?
    private var refreshIsForced = false
    
    /// Runs the refresh in its own unstructured task. `.refreshable` and `.task` cancel their task when the
    /// view re-renders mid-refresh (isLoading, errorMessage and the scroll state all change it), and that
    /// cancelled the in-flight network requests. Cancelling the caller no longer cancels the work.
    /// Overlapping calls share one run; a forced one waits for it, then runs again.
    func refreshActiveAccount(forceSharedHistory: Bool = false) async {
        if let running = refreshTask {
            await running.value
            if !forceSharedHistory || refreshIsForced { return }
        }
        let task = Task { await self.performRefresh(forceSharedHistory: forceSharedHistory) }
        refreshTask = task
        refreshIsForced = forceSharedHistory
        await task.value
        if refreshTask == task { refreshTask = nil }
    }
    
    private func performRefresh(forceSharedHistory: Bool) async {
        guard let handle = store.selectedHandle else { return }
        let clean = Self.cleanHandle(handle)
        guard !clean.isEmpty else { return }
        
        isLoading = true
        errorMessage = nil
        postFetchNote = nil
        defer { isLoading = false }
        
        let key = clean.lowercased()
        
        // Posts only need the handle, so start loading them now while the profile loads.
        // Always the 7-day timeline, whatever the Dashboard Range is.
        async let timelineTask = loadTimeline(for: clean)
        
        if let fetchedProfile = await fetchLiveProfile(for: clean) {
            store.profiles[key] = fetchedProfile
            
            // Fix the stored casing, but never steal the selection if the user
            // switched accounts while this request was in flight.
            if let idx = store.trackedHandles.firstIndex(where: { $0.lowercased() == key }) {
                store.trackedHandles[idx] = fetchedProfile.handle
            }
            if store.selectedHandle?.lowercased() == key {
                store.selectedHandle = fetchedProfile.handle
            }
            
            if store.followerGoals[key] == nil {
                store.followerGoals[key] = Self.defaultNextMilestone(for: fetchedProfile.followers)
            }
            
            appendRealFollowerLog(forKey: key, count: fetchedProfile.followers)
            saveToDisk()
        } else if store.profiles[key] == nil {
            if store.selectedHandle?.lowercased() == key {
                errorMessage = "Could not load @\(clean) right now. Pull down to retry."
            }
            return
        }
        
        // Follower gaps are known before posts come back, so that read can overlap the post fetch.
        // Analytics waits until the posts are saved: the bridge is only asked when FxTwitter failed
        // or the saved posts still leave a hole the import and the bridge cache do not cover.
        async let sharedHistory: Void = syncSharedHistory(for: clean, force: forceSharedHistory)
        
        // Only does anything while the Original vs Replies tile is on the dashboard.
        // A pull-to-refresh skips the usual waiting time.
        async let repliesCheck: Void = refreshRepliesIfNeeded(for: clean, force: forceSharedHistory)
        
        // Use the handle this refresh started with, not whatever is selected now.
        let timeline = await timelineTask
        await refreshRecentPosts(for: clean, prefetched: timeline.posts, fetchFailed: timeline.failed)
        if let analyticsData = await fetchSharedAnalyticsData(
            for: clean,
            force: forceSharedHistory,
            timelineFailed: timeline.failed
        ) {
            mergePooledAnalytics(analyticsData, forKey: key, adoptWeekPosts: timeline.failed && !tileMonthView)
            if timeline.failed { recordWeekSnapshot(forKey: key) }
            if store.selectedHandle?.lowercased() == key,
               !(store.recentPosts?[key] ?? []).isEmpty {
                postFetchNote = nil
            }
        }
        await sharedHistory
        await repliesCheck
        
        // Facts are final once posts have loaded, so the insight is written last.
        await refreshWeeklySummary()
        
        // Posts are fresh now, so today's streak reminder can be kept or skipped accordingly.
        await syncStreakReminders()
        
        // The follower count is fresh too, so check whether a goal alert is due.
        await checkGoalNotifications()
    }
    
    // MARK: - Compare
    
    /// Handles currently being refreshed for the Compare sheet.
    var comparisonRefreshing: Set<String> = []
    
    /// Set by Settings > Edit Dashboard. The dashboard starts editing once Settings has closed.
    var pendingEditDashboard = false
    
    /// Refreshes one account's profile and posts without touching which account is selected.
    /// Other accounts are otherwise only updated while they are the selected one.
    func refreshForComparison(_ handle: String) async {
        let clean = Self.cleanHandle(handle)
        guard !clean.isEmpty else { return }
        let key = clean.lowercased()
        guard !comparisonRefreshing.contains(key) else { return }
        comparisonRefreshing.insert(key)
        defer { comparisonRefreshing.remove(key) }
        
        async let timelineTask = loadTimeline(for: clean)
        if let profile = await fetchLiveProfile(for: clean) {
            store.profiles[key] = profile
            appendRealFollowerLog(forKey: key, count: profile.followers)
            saveToDisk()
        }
        let timeline = await timelineTask
        await refreshRecentPosts(for: clean, prefetched: timeline.posts, fetchFailed: timeline.failed)
        if timeline.failed,
           let analyticsData = await fetchSharedAnalyticsData(for: clean, force: true, timelineFailed: true) {
            mergePooledAnalytics(analyticsData, forKey: key, adoptWeekPosts: !tileMonthView)
            recordWeekSnapshot(forKey: key)
            saveToDisk()
        }
    }
    
    /// Compare's Monthly needs Shared History, not a 30 Days Dashboard Range.
    var compareMonthlyAvailable: Bool { sharedHistoryEnabled }
    
    /// Reads the bridge's stored posts for a compared account so Monthly has 30 days to add up,
    /// whatever the Dashboard Range is. A plain GET (no backfill POSTs), at most every 15 minutes
    /// per account.
    func refreshBridgePostsForComparison(_ handle: String) async {
        guard sharedHistoryEnabled else { return }
        let clean = Self.cleanHandle(handle)
        guard !clean.isEmpty else { return }
        let key = clean.lowercased()
        let defaults = UserDefaults.standard
        let attemptedKey = Self.sharedHistoryDefaultsPrefix + "compare.attempted." + key
        if let last = defaults.object(forKey: attemptedKey) as? Date,
           Date().timeIntervalSince(last) < 15 * 60 { return }
        defaults.set(Date(), forKey: attemptedKey)
        
        guard let url = bridgeURL(kind: "analytics", handle: clean, fullHistory: true),
              let data = await fetchBridgeData(url) else { return }
        recordBridgeCoverage(data, forKey: key)
        mergePooledAnalytics(data, forKey: key)
    }
    
    /// The numbers the Compare sheet shows for one account, built from what is saved.
    /// Same definitions as the dashboard tiles: original posts only, over the last `days` days
    /// (7 for weekly, 30 for monthly).
    func comparisonStats(for handle: String, days periodDays: Int = 7) -> ComparisonStats? {
        let key = handle.lowercased()
        guard let profile = store.profiles[key] else { return nil }
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        
        // Follower change over the period, from the daily log (same method as the chart).
        var latestByDay: [Date: Int] = [:]
        for entry in (store.followerLogs[key] ?? []).sorted(by: { $0.timestamp < $1.timestamp }) {
            latestByDay[calendar.startOfDay(for: entry.timestamp)] = entry.followers
        }
        if latestByDay[todayStart] == nil { latestByDay[todayStart] = profile.followers }
        let logged: [(day: Date, followers: Int)] = (0..<periodDays).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart),
                  let count = latestByDay[day] else { return nil }
            return (day, count)
        }
        var weekDelta: Int? = nil
        var growth: Double? = nil
        if logged.count > 1, let first = logged.first, let last = logged.last {
            let delta = last.followers - first.followers
            weekDelta = delta
            if first.followers > 0 { growth = Double(delta) / Double(first.followers) * 100 }
        }
        
        let cutoff = Date().addingTimeInterval(-Double(periodDays) * 86_400)
        // Weekly keeps the tile rule. Monthly reads every stored post, the bridge's included, so it
        // doesn't depend on the Dashboard Range. Shared History keeps those 30 days.
        let sourcePosts = periodDays > postRetentionDays ? allStoredPosts(forKey: key) : tilePosts(forKey: key)
        let originals = sourcePosts
            .filter { $0.createdAt > cutoff && !$0.countsAsReply }
        let views = originals.reduce(0) { $0 + $1.views }
        let likes = originals.reduce(0) { $0 + $1.likes }
        let reposts = originals.reduce(0) { $0 + $1.reposts }
        let replies = originals.reduce(0) { $0 + $1.replies }
        let quotes = originals.reduce(0) { $0 + $1.quotes }
        // Nil when none of the posts came with a bookmark count, so Saves isn't shown as a false 0.
        let bookmarkCounts = originals.compactMap(\.bookmarks)
        let saves: Int? = bookmarkCounts.isEmpty ? nil : bookmarkCounts.reduce(0, +)
        let engagement = originals.reduce(0) { $0 + $1.likes + $1.reposts + $1.replies + $1.quotes }
        
        // Posting streak, same rule as the dashboard tile.
        let days = Set(store.postDays?[key] ?? [])
        var cursor = todayStart
        if !days.contains(cursor) {
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
        }
        var streak = 0
        while days.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        
        let count = originals.count
        return ComparisonStats(
            handle: profile.handle,
            profile: profile,
            followers: profile.followers,
            following: profile.following,
            weekDelta: weekDelta,
            growthPercent: growth,
            posts: count,
            likes: likes,
            reposts: reposts,
            replies: replies,
            quotes: quotes,
            saves: saves,
            views: views,
            avgLikes: count > 0 ? Int((Double(likes) / Double(count)).rounded()) : nil,
            engagementPercent: views > 0 ? Double(engagement) / Double(views) * 100 : nil,
            streak: streak,
            periodDays: periodDays
        )
    }
    
    private func refreshRecentPosts(for handle: String, prefetched: [RealPostMetric]? = nil, fetchFailed: Bool = false) async {
        let clean = Self.cleanHandle(handle)
        let key = clean.lowercased()
        
        let fetched: [RealPostMetric]
        let failed: Bool
        if let prefetched {
            fetched = prefetched
            failed = fetchFailed
        } else {
            let timeline = await loadTimeline(for: clean)
            fetched = timeline.posts
            failed = timeline.failed
        }
        let isStillActive = store.selectedHandle?.lowercased() == key
        
        if failed {
            // A page never loaded, so nothing is saved. Posts already stored stay put.
            if (store.recentPosts?[key] ?? []).isEmpty, store.bestPosts[key] == nil, isStillActive {
                postFetchNote = "Couldn't load posts for the last 7 days. Pull down to retry."
            }
        } else if !fetched.isEmpty {
            mergeRecentPosts(fetched, forKey: key)
            keepForMonthView(fetched, forKey: key)
            recordPostDays(fetched, forKey: key)
            if isStillActive { postFetchNote = nil }
        } else if (store.recentPosts?[key] ?? []).isEmpty, store.bestPosts[key] == nil, isStillActive {
            postFetchNote = "No public posts found from the past 7 days."
        }
        
        // Saved after every refresh so "last week" has something to compare against.
        recordWeekSnapshot(forKey: key)
        saveToDisk()
    }
    
    /// Keeps posts seen on earlier refreshes (so heavy posters aren't capped by one page
    /// of results), updates metrics for posts seen again, and drops anything outside the
    /// retention window (7 days).
    private func mergeRecentPosts(_ fetched: [RealPostMetric], forKey key: String) {
        let cutoff = postRetentionCutoff
        var byID: [String: RealPostMetric] = [:]
        for post in store.recentPosts?[key] ?? [] where post.createdAt > cutoff {
            byID[post.id] = post
        }
        for post in fetched {
            var updated = post
            // A refresh that comes back without the quote shouldn't erase one already saved.
            if updated.quote == nil, let kept = byID[post.id]?.quote { updated.quote = kept }
            byID[post.id] = updated
        }
        var all = store.recentPosts ?? [:]
        all[key] = byID.values.sorted { $0.createdAt > $1.createdAt }
        store.recentPosts = all
    }
    
    private func recordPostDays(_ posts: [RealPostMetric], forKey key: String) {
        let originals = posts.filter { !$0.countsAsReply }
        let calendar = Calendar.current
        var days = Set(store.postDays?[key] ?? [])
        for post in originals {
            days.insert(calendar.startOfDay(for: post.createdAt))
        }
        days = pruneReplyOnlyPostDays(days, forKey: key, calendar: calendar)
        let cutoff = calendar.date(byAdding: .day, value: -400, to: Date()) ?? .distantPast
        var all = store.postDays ?? [:]
        all[key] = days.filter { $0 >= cutoff }.sorted()
        store.postDays = all
    }
    
    /// Drops streak days that only have replies in the posts Xtra still has stored.
    private func pruneReplyOnlyPostDays() {
        var changed = false
        for handle in store.trackedHandles {
            let key = handle.lowercased()
            let before = Set(store.postDays?[key] ?? [])
            let after = pruneReplyOnlyPostDays(before, forKey: key, calendar: .current)
            if after != before {
                var all = store.postDays ?? [:]
                all[key] = after.sorted()
                store.postDays = all
                changed = true
            }
        }
        if changed { saveToDisk() }
    }
    
    private func pruneReplyOnlyPostDays(_ days: Set<Date>, forKey key: String, calendar: Calendar) -> Set<Date> {
        let posts = (store.recentPosts?[key] ?? []) + (bridgePosts[key] ?? [])
        var kept = days
        let grouped = Dictionary(grouping: posts) { calendar.startOfDay(for: $0.createdAt) }
        for (day, dayPosts) in grouped where dayPosts.allSatisfy(\.countsAsReply) {
            kept.remove(day)
        }
        let originalDays = Set(posts.filter { !$0.countsAsReply }.map { calendar.startOfDay(for: $0.createdAt) })
        for row in store.dailyAnalytics?[key] ?? [] {
            let day = calendar.startOfDay(for: row.day)
            if (row.postsCreated ?? 0) > 0 {
                kept.insert(day)
            } else if !originalDays.contains(day) {
                kept.remove(day)
            }
        }
        return kept
    }
    
    private func appendRealFollowerLog(forKey key: String, count: Int) {
        var logs = store.followerLogs[key] ?? []
        let calendar = Calendar.current
        let now = Date()
        
        if let lastIndex = logs.indices.last,
           calendar.isDate(logs[lastIndex].timestamp, inSameDayAs: now) {
            logs[lastIndex] = FollowerLogEntry(timestamp: now, followers: count)
        } else {
            logs.append(FollowerLogEntry(timestamp: now, followers: count))
        }
        store.followerLogs[key] = logs
    }
    
    private func fetchLiveProfile(for handle: String) async -> XtraProfile? {
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        let candidateURLs = [
            "https://api.fxtwitter.com/\(encoded)",
            "https://api.fxtwitter.com/2/profile/\(encoded)"
        ]
        
        for attempt in 0..<2 {
            for urlString in candidateURLs {
                guard let url = URL(string: urlString) else { continue }
                if let data = await performGET(url: url),
                   let profile = FxFlexibleParser.parseProfile(from: data, fallbackHandle: handle) {
                    return profile
                }
            }
            if attempt == 0 {
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
        return nil
    }
    
    /// The timeline used by a refresh: the last 7 days.
    /// The 7-day view keeps the first successful page. `failed` is true only when every
    /// request missed, so a quiet week is not treated as an outage.
    private func loadTimeline(for handle: String) async -> (posts: [RealPostMetric], failed: Bool) {
        // Always the last 7 days. Month view gets its older posts from the bridge instead.
        return await fetchRecentPostsLast7Days(for: handle)
    }
    
    private func fetchRecentPostsLast7Days(for handle: String) async -> (posts: [RealPostMetric], failed: Bool) {
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date().addingTimeInterval(-7 * 86_400)
        // Each request starts after its delay (seconds). The largest page goes out first, and
        // smaller ones follow if nothing has come back yet, because big requests sometimes fail
        // on FxTwitter. The plain request (no count, FxTwitter's default of 20) is the safe
        // fallback, then the two search endpoints.
        let attempts: [(url: String, delay: Double)] = [
            ("https://api.fxtwitter.com/2/profile/\(encoded)/statuses?count=100", 0),
            ("https://api.fxtwitter.com/2/profile/\(encoded)/statuses?count=50", 2),
            ("https://api.fxtwitter.com/2/profile/\(encoded)/statuses", 4),
            ("https://api.fxtwitter.com/2/search?q=from%3A\(encoded)&feed=latest", 6),
            ("https://api.fxtwitter.com/2/search?q=from%3A\(encoded)", 8)
        ]
        let requests: [(url: URL, delay: Double)] = attempts.compactMap { attempt in
            guard let url = URL(string: attempt.url) else { return nil }
            return (url, attempt.delay)
        }
        
        // The first request goes out straight away. If it hasn't produced posts after a couple of
        // seconds, the next one starts alongside it, and so on. The first one to return posts wins
        // and the rest are cancelled, so the extra attempts cost nothing when the first works.
        return await withTaskGroup(of: Data?.self) { group in
            for request in requests {
                group.addTask {
                    if request.delay > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(request.delay * 1_000_000_000))
                        if Task.isCancelled { return nil }
                    }
                    return await self.performGET(url: request.url)
                }
            }
            var sawValidPage = false
            for await data in group {
                guard let data else { continue }
                guard let page = FxFlexibleParser.parseTimelinePage(
                    from: data, targetHandle: handle, since: cutoff
                ) else { continue }
                sawValidPage = true
                if !page.posts.isEmpty {
                    group.cancelAll()
                    return (page.posts, false)
                }
            }
            return ([], !sawValidPage)
        }
    }
    
    // MARK: - Replies (Original vs Replies tile only)
    
    /// The one place the app asks FxTwitter for replies (`with_replies=1`). It runs only while
    /// the Original vs Replies tile is on the dashboard, at most every 15 minutes per account,
    /// and keeps nothing but a count. Replies are never merged into `recentPosts`, so no other
    /// tile can see them.
    func refreshRepliesIfNeeded(for handle: String? = nil, force: Bool = false) async {
        // Month view counts replies from the bridge's full post list instead.
        if tileMonthView { return }
        let layouts = DashboardLayoutStore.shared
        guard layouts.current.contains(.originalVsReplies) else { return }
        guard let raw = handle ?? store.selectedHandle else { return }
        let clean = Self.cleanHandle(raw)
        guard Self.isValidHandle(clean) else { return }
        let key = clean.lowercased()
        
        guard !replyFetchesInFlight.contains(key) else { return }
        if !force {
            if let saved = store.replyCounts?[key],
               Date().timeIntervalSince(saved.checkedAt) < 15 * 60 { return }
            // After a failure, wait a couple of minutes before trying again.
            if let failedAt = replyFetchFailedAt[key],
               Date().timeIntervalSince(failedAt) < 2 * 60 { return }
        }
        
        replyFetchesInFlight.insert(key)
        defer { replyFetchesInFlight.remove(key) }
        
        let result = await fetchRepliesLast7Days(for: clean)
        if let count = result.count {
            var all = store.replyCounts ?? [:]
            all[key] = StoredReplyCount(count: count, checkedAt: Date())
            store.replyCounts = all
            replyFetchFailedAt[key] = nil
            replyFetchFailures[key] = nil
            saveToDisk()
        } else {
            // A number from an earlier check stays on the tile; with none, it shows a message.
            replyFetchFailedAt[key] = Date()
            replyFetchFailures[key] = result.failure ?? "Unknown error"
        }
    }
    
    /// Counts replies from the last 7 days. Asks for 100 posts at a time and follows the
    /// cursor until it reaches posts older than 7 days. Each page is tried up to 3 times,
    /// asking for fewer posts on the retries, because the with-replies timeline often fails
    /// on big requests. Returns no count if a page never loads, because a partial count would
    /// be wrong.
    private func fetchRepliesLast7Days(for handle: String) async -> (count: Int?, failure: String?) {
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let cursorAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let retrySizes = [50, 20]
        
        var pageSize = 100
        var cursor: String? = nil
        var replyIDs = Set<String>()
        
        for _ in 0..<8 {
            var loaded: FxFlexibleParser.ReplyPage? = nil
            var failure = "Unknown error"
            
            for attempt in 0..<3 {
                let size = attempt == 0 ? pageSize : retrySizes[attempt - 1]
                if attempt > 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
                
                var urlString = "https://api.fxtwitter.com/2/profile/\(encoded)/statuses?with_replies=1&count=\(size)"
                if let cursor, let escaped = cursor.addingPercentEncoding(withAllowedCharacters: cursorAllowed) {
                    urlString += "&cursor=\(escaped)"
                }
                guard let url = URL(string: urlString) else { failure = "Bad URL"; break }
                
                let response = await performReplyGET(url: url)
                if let data = response.data {
                    if let page = FxFlexibleParser.parseReplyPage(from: data, targetHandle: handle, since: cutoff) {
                        loaded = page
                        pageSize = size
                        break
                    }
                    failure = "Empty or unreadable response"
                } else {
                    failure = response.failure ?? "Request failed"
                }
            }
            
            guard let page = loaded else { return (nil, failure) }
            replyIDs.formUnion(page.replyIDs)
            
            guard page.sawRecent, let next = page.cursor, next != cursor else { break }
            cursor = next
        }
        return (replyIDs.count, nil)
    }
    
    /// Same request as `performGET`, but on the longer session and saying why it failed.
    private func performReplyGET(url: URL) async -> (data: Data?, failure: String?) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Xtra/1.0 (iOS; SwiftUI; +https://github.com/thatjoshguy67/xtra)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        
        do {
            let (data, response) = try await repliesSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { return (nil, "No response") }
            guard (200...299).contains(http.statusCode) else { return (nil, "HTTP \(http.statusCode)") }
            return (data, nil)
        } catch let error as URLError {
            return (nil, error.code == .timedOut ? "Timed out" : "Network error")
        } catch {
            return (nil, "Network error")
        }
    }
    
    private func performGET(url: URL, session: URLSession? = nil) async -> Data? {
        await performRequest(url: url, method: "GET", session: session)
    }
    
    private func performRequest(url: URL, method: String, session: URLSession? = nil) async -> Data? {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if method != "GET" { request.httpBody = Data() }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Xtra/1.0 (iOS; SwiftUI; +https://github.com/thatjoshguy67/xtra)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        
        do {
            let (data, response) = try await (session ?? apiSession).data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }
    
    // MARK: - Handle Helpers
    
    nonisolated static func cleanHandle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if s.contains("/") || s.contains("?") {
            let withScheme = s.contains("://") ? s : "https://" + s
            if let comps = URLComponents(string: withScheme),
               let host = comps.host?.lowercased(),
               ["x.com", "www.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"].contains(host) {
                s = comps.path.split(separator: "/").first.map(String.init) ?? ""
            }
        }
        
        return s.replacingOccurrences(of: "@", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    nonisolated static func isValidHandle(_ handle: String) -> Bool {
        handle.range(of: "^[A-Za-z0-9_]{1,15}$", options: .regularExpression) != nil
    }
    
    // MARK: - Milestone Helpers
    
    nonisolated static func milestoneStep(for followers: Int) -> Int {
        guard followers >= 100 else { return 50 }
        var power = 1
        while power * 10 <= followers { power *= 10 }
        return max(50, power / 2)
    }
    
    nonisolated static func milestoneLadder(after followers: Int, count: Int) -> [Int] {
        let mantissas = [10, 15, 20, 25, 30, 40, 50, 60, 70, 80, 90]
        var power = 10
        while power * 10 <= max(followers, 10) { power *= 10 }
        
        var result: [Int] = []
        while result.count < count {
            for mantissa in mantissas {
                let value = mantissa * power / 10
                if value > followers {
                    result.append(value)
                    if result.count == count { break }
                }
            }
            power *= 10
        }
        return result
    }
    
    nonisolated static func defaultNextMilestone(for followers: Int) -> Int {
        milestoneLadder(after: followers, count: 1)[0]
    }
    
    nonisolated static func milestoneSuggestions(for followers: Int) -> [Int] {
        let ladder = milestoneLadder(after: followers, count: 4)
        return [ladder[0], ladder[1], ladder[3]]
    }
}

// MARK: - Extra dashboard stats

/// Numbers for the extra dashboard tiles. Everything comes from data the app already stores.
/// (Kept in this file so it can reach the view model's private helpers.)
extension XtraDashboardViewModel {
    var averageLikesPerPost: Int {
        let figures = periodFigures()
        guard figures.posts > 0 else { return 0 }
        return Int((Double(figures.likes) / Double(figures.posts)).rounded())
    }
    
    var averageViewsPerPost: Int {
        let figures = periodFigures()
        guard figures.posts > 0 else { return 0 }
        return Int((Double(figures.views) / Double(figures.posts)).rounded())
    }
    
    // MARK: Per-post averages (Avg Reposts / Replies / Quotes / Saves tiles)
    
    /// Total divided by the posts in the tile window. Nil when the total itself isn't known.
    private func perPost(_ pick: (PeriodFigures) -> Int?) -> Double? {
        let figures = periodFigures()
        guard let total = pick(figures) else { return nil }
        guard figures.posts > 0 else { return 0 }
        return Double(total) / Double(figures.posts)
    }
    
    /// On days filled from the imported file, quotes are already inside Reposts, so this
    /// average includes them there (see `repostsIncludeQuotes`).
    var averageRepostsPerPost: Double { perPost { $0.reposts } ?? 0 }
    
    var averageRepliesPerPost: Double { perPost { $0.replies } ?? 0 }
    
    /// Nil when this range can't split quotes out of reposts yet.
    var averageQuotesPerPost: Double? { perPost { $0.quotes } }
    
    /// Nil when neither the stored posts nor the file recorded any saves (the tile shows a dash).
    var averageSavesPerPost: Double? { perPost { $0.bookmarks } }
    
    /// Shown behind the info icon on the Quotes and Avg Quotes tiles while they're greyed out.
    static let quotesUnavailableNote = "X Analytics bundles together Quotes and Reposts as just Reposts. Once Shared History completes the range, this tile will function again."
    
    /// Non-nil exactly when the Quotes tiles should be greyed out for this range.
    var quotesUnavailableInfo: String? {
        quotesAvailableForPeriod ? nil : Self.quotesUnavailableNote
    }
    
    /// Likes, reposts, replies and quotes as a share of views. Days filled from the file use
    /// that file's engagements and impressions.
    var engagementRateString: String {
        let figures = periodFigures()
        guard figures.views > 0 else { return "\u{2013}" }
        return String(format: "%.1f%%", Double(figures.engagements) / Double(figures.views) * 100)
    }
    
    /// Follower change over the tile window as a percentage of where it started.
    var followerGrowthString: String {
        guard let profile = activeProfile, let delta = periodFollowerDelta else { return "\u{2013}" }
        let start = profile.followers - delta
        guard start > 0 else { return "\u{2013}" }
        return String(format: "%+.1f%%", Double(delta) / Double(start) * 100)
    }
    
    var lastPostText: String {
        guard let latest = activeRecentPosts.map(\.createdAt).max() else { return "\u{2013}" }
        return latest.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }
    
    var engagementMix: EngagementMix {
        let figures = periodFigures()
        return EngagementMix(
            likes: figures.likes,
            reposts: figures.reposts,
            replies: figures.replies,
            quotes: figures.quotes,
            bookmarks: figures.bookmarks
        )
    }
    
    /// Originals against replies. The reply count comes from its own check (see
    /// `refreshRepliesIfNeeded`), because the normal posts feed leaves replies out. Nil until
    /// a check has worked, and again if the last good one is more than 7 days old.
    var postSplit: PostSplit? {
        // Month view counts replies from the full bridge history. The separate replies
        // check only covers 7 days, so it would not match a 30-day original count.
        if tileMonthView {
            let posts = insightRecentPosts
            return PostSplit(
                original: posts.filter { !$0.countsAsReply }.count,
                replies: posts.filter { $0.countsAsReply }.count
            )
        }
        guard let key = store.selectedHandle?.lowercased(),
              let saved = store.replyCounts?[key],
              saved.checkedAt > Date().addingTimeInterval(-7 * 86_400) else { return nil }
        return PostSplit(original: postsCountForPeriod, replies: saved.count)
    }
    
    /// Why the last replies check failed for the active account, or nil if it didn't.
    var repliesFailureReason: String? {
        guard let key = store.selectedHandle?.lowercased() else { return nil }
        return replyFetchFailures[key]
    }
    
    /// The dashboard range against the period just before it. When stored posts don't reach back
    /// far enough for the selected range it steps down (1 Year, 90 Days, 30 Days, 7 Days) to the
    /// widest one they do cover, and the tile's title names the range it used. At 7 Days a saved
    /// snapshot from about a week ago wins, since it was taken at the time; otherwise the
    /// previous period is rebuilt from stored posts.
    var weekComparison: WeekComparison? {
        guard let key = store.selectedHandle?.lowercased() else { return nil }
        let ranges = XtraAnalyticsRange.allCases
            .map(\.rawValue)
            .filter { $0 <= tilePeriodDays }
            .sorted(by: >)
        for days in ranges {
            if let result = periodComparison(days: days, key: key) { return result }
        }
        return nil
    }
    
    private func periodComparison(days: Int, key: String) -> WeekComparison? {
        let previous: WeekSnapshot?
        let current: [RealPostMetric]
        if days <= 7 {
            previous = previousWeekSnapshot ?? previousPeriodFromStoredPosts(days: days, forKey: key)
            current = store.recentPosts?[key] ?? []
        } else {
            previous = previousPeriodFromStoredPosts(days: days, forKey: key)
            current = allStoredPosts(forKey: key)
        }
        guard let previous, previous.postCount > 0 || previous.likes > 0 else { return nil }
        
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let posts = current.filter { $0.createdAt > cutoff }
        let likes = posts.filter { !$0.countsAsReply }.reduce(0) { $0 + $1.likes }
        return WeekComparison(
            posts: posts.count,
            prevPosts: previous.postCount,
            likes: likes,
            prevLikes: previous.likes,
            periodDays: days
        )
    }
    
    var mediaComparison: MediaComparison {
        let originals = insightRecentPosts.filter { !$0.countsAsReply }
        let withMedia = originals.filter { $0.mediaURL != nil }
        let withoutMedia = originals.filter { $0.mediaURL == nil }
        return MediaComparison(
            mediaCount: withMedia.count,
            textCount: withoutMedia.count,
            mediaAverage: Self.averageLikes(of: withMedia),
            textAverage: Self.averageLikes(of: withoutMedia)
        )
    }
    
}

// MARK: - X Analytics CSV import

struct XtraAnalyticsImportSummary {
    let days: Int
    let firstDay: Date
    let lastDay: Date
    let followerDaysAdded: Int
    let postingDaysAdded: Int

    var message: String {
        let range = "\(firstDay.formatted(.dateTime.month(.abbreviated).day())) to \(lastDay.formatted(.dateTime.month(.abbreviated).day().year()))"
        var text = "Imported \(days) \(days == 1 ? "day" : "days") of analytics (\(range))."
        if followerDaysAdded > 0 {
            text += " Added \(followerDaysAdded) \(followerDaysAdded == 1 ? "day" : "days") of follower history."
        }
        if postingDaysAdded > 0 {
            text += " Added \(postingDaysAdded) posting \(postingDaysAdded == 1 ? "day" : "days") to your streak."
        }
        return text
    }
}

extension XtraDashboardViewModel {
    /// Imports X's Account overview CSV into one account. The file doesn't say whose it is, so the caller picks
    /// the account. Days that already have a real follower reading are never overwritten. The rebuilt counts
    /// are not checked against those readings, and nothing from this import is sent to the bridge.
    func importAnalyticsCSV(_ text: String, for handle: String) async throws -> XtraAnalyticsImportSummary {
        let key = handle.lowercased()
        guard store.trackedHandles.contains(where: { $0.lowercased() == key }) else {
            throw XtraAnalyticsImportError.unknownAccount
        }
        // Reject a bad file before spending a network request.
        _ = try XtraAnalyticsCSV.parse(text)

        // Today's live follower count is what the history is rebuilt from, so it has to be current.
        await refreshForComparison(handle)
        guard let profile = store.profiles[key] else { throw XtraAnalyticsImportError.noFollowerCount }
        guard Calendar.current.isDateInToday(profile.lastUpdated) else {
            throw XtraAnalyticsImportError.followerCountNotCurrent
        }

        let plan = try XtraAnalyticsImporter.plan(
            csv: text,
            anchorFollowers: profile.followers,
            existingLogs: store.followerLogs[key] ?? []
        )

        let postingDaysAdded = applyAnalyticsPlan(plan, forKey: key)

        saveToDisk()
        revalidateDashboardRange()
        return XtraAnalyticsImportSummary(
            days: plan.days.count,
            firstDay: plan.days.first?.day ?? Date(),
            lastDay: plan.days.last?.day ?? Date(),
            followerDaysAdded: plan.followerEntries.count,
            postingDaysAdded: postingDaysAdded
        )
    }
    
    /// Writes a planned import into the store: follower readings, daily analytics and posting days.
    /// Doesn't save to disk, so the caller decides when.
    @discardableResult
    fileprivate func applyAnalyticsPlan(_ plan: XtraAnalyticsImportPlan, forKey key: String) -> Int {
        var logs = store.followerLogs[key] ?? []
        logs.append(contentsOf: plan.followerEntries)
        logs.sort { $0.timestamp < $1.timestamp }
        store.followerLogs[key] = logs

        var analytics = store.dailyAnalytics ?? [:]
        analytics[key] = XtraAnalyticsMerge.merge(existing: analytics[key] ?? [], incoming: plan.days)
        store.dailyAnalytics = analytics

        let knownPostDays = Set(store.postDays?[key] ?? [])
        let allPostDays = knownPostDays.union(plan.postingDays)
        if allPostDays != knownPostDays {
            var all = store.postDays ?? [:]
            all[key] = allPostDays.sorted()
            store.postDays = all
        }
        return allPostDays.count - knownPostDays.count
    }
}
