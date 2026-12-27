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

// MARK: - Persistent Models (100% Real Data Only)

/// A real follower count recorded on a specific calendar day.
struct FollowerLogEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    let timestamp: Date
    let followers: Int
}

/// One day of account-level totals from the shared history pool (the Twidget bridge's
/// /history endpoint), besides followers. A nil field means the pool had no real reading
/// for that metric on that day.
struct PooledMetricDay: Codable, Equatable {
    /// Start of the local day this reading belongs to.
    let day: Date
    var following: Int? = nil
    /// The account's total post count that day.
    var posts: Int? = nil
    /// The account's total likes that day (the same number as the profile's likes).
    var likes: Int? = nil
    
    var hasAnyValue: Bool { following != nil || posts != nil || likes != nil }
}

/// Real post fetched from the account's public timeline/search within the last 7 days.
struct RealPostMetric: Identifiable, Codable, Equatable {
    let id: String
    let text: String
    let createdAt: Date
    let url: String?
    let mediaURL: String?
    /// Every photo on the post, up to four. Older saved posts only have `mediaURL`.
    var mediaURLs: [String]? = nil
    let views: Int
    let likes: Int
    let reposts: Int
    let replies: Int
    let quotes: Int
    /// Optional so posts saved before this field existed still decode (nil = unknown).
    var isReply: Bool? = nil
    /// The post this one quotes, if any. Optional so older saved posts still decode.
    var quote: QuotedPost? = nil
    /// Optional so posts saved before this field existed still decode. Nil means the API gave no
    /// bookmark count for the post, which is different from 0.
    var bookmarks: Int? = nil
    
    var totalEngagement: Int {
        likes + (reposts * 2) + replies + quotes
    }
    
    /// A reply. The bridge sometimes marks a real reply as not a reply, so a post that
    /// opens with @ still counts. That is the same fallback FxTwitter uses when the field is missing.
    var countsAsReply: Bool {
        if isReply == true { return true }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@")
    }
    
    /// Photos the review can attach. Falls back to the single URL saved before the list existed.
    var attachmentURLs: [String] {
        let listed = mediaURLs?.filter { !$0.isEmpty } ?? []
        if !listed.isEmpty { return Array(listed.prefix(4)) }
        if let mediaURL, !mediaURL.isEmpty { return [mediaURL] }
        return []
    }
}

/// The post a quote post is quoting, kept just far enough to show it under your own text.
struct QuotedPost: Codable, Equatable {
    let authorName: String
    let handle: String
    let text: String
    let mediaURL: String?
    /// Every photo on the quoted post, up to four. Older saved quotes only have `mediaURL`.
    var mediaURLs: [String]? = nil
    let url: String?
    /// Optional so quotes saved before this field existed still decode.
    var avatarURL: String? = nil
    
    var attachmentURLs: [String] {
        let listed = mediaURLs?.filter { !$0.isEmpty } ?? []
        if !listed.isEmpty { return Array(listed.prefix(4)) }
        if let mediaURL, !mediaURL.isEmpty { return [mediaURL] }
        return []
    }
}

/// Local storage container persisted in UserDefaults so your logs survive app restarts.
struct XtraPersistentStore: Codable {
    var trackedHandles: [String] = []
    var selectedHandle: String? = nil
    var profiles: [String: XtraProfile] = [:]
    var followerLogs: [String: [FollowerLogEntry]] = [:]
    var followerGoals: [String: Int] = [:]
    var bestPosts: [String: RealPostMetric] = [:]
    /// Calendar days (start of day) on which each account is known to have posted.
    var postDays: [String: [Date]]? = nil
    /// Posts from the last 7 days per account, merged across refreshes.
    var recentPosts: [String: [RealPostMetric]]? = nil
    /// Latest Apple Intelligence weekly summary per account.
    var weeklySummaries: [String: StoredWeeklySummary]? = nil
    /// Daily rolling-week snapshots per account, used for week-over-week comparisons.
    var weekSnapshots: [String: [WeekSnapshot]]? = nil
    /// Fill chart gaps from the Twidget community history pool. On unless the user turns it off.
    var sharedHistoryEnabled: Bool? = nil
    /// Developer switch: dashboard tiles use the last 30 days and ask the bridge for full history (`?all=true`). Posting Streak and the Followers chart ignore this.
    var tileMonthView: Bool? = nil
    /// Daily following, posts and likes totals pulled from the shared history pool, per account. Optional so older saved data still decodes.
    var pooledMetrics: [String: [PooledMetricDay]]? = nil
    /// Whether Apple Intelligence writes the Insights card. Treated as on when unset.
    var insightsUseAI: Bool? = nil
    /// Whether Post Reviews are available. Treated as on when unset.
    var postReviewsEnabled: Bool? = nil
    /// Whether the home screen shows the Dashboard Range control. Treated as off when unset.
    var homeDashboardRangeEnabled: Bool? = nil
    /// Daily "you haven't posted yet" reminder for the Main Account.
    var streakReminderEnabled: Bool? = nil
    /// Reminder time as minutes after midnight. Treated as 7:00 PM when unset.
    var streakReminderMinutes: Int? = nil
    /// Opt-in: alerts when the Main Account is close to, or has reached, its follower goal.
    var goalNotificationsEnabled: Bool? = nil
    /// Goal alerts already handled per account (e.g. "almost-10000"), so each goal alerts once.
    var goalNotificationsSent: [String: [String]]? = nil
    /// App theme: "system", "light" or "dark". Treated as system when unset.
    var appearanceTheme: String? = nil
    /// When each account's goal was last changed, so iCloud Sync can keep the newest one.
    var goalUpdatedAt: [String: Date]? = nil
    /// Replies sent in the last 7 days per account, for the Original vs Replies tile only.
    /// Just a number and when it was checked; the replies themselves are never stored.
    var replyCounts: [String: StoredReplyCount]? = nil
    /// Daily numbers imported from X's Account overview CSV (impressions, engagement, follows and so on), up to a year per account.
    var dailyAnalytics: [String: [XtraDailyAnalytics]]? = nil
}

/// How many replies an account sent in the last 7 days, and when that was last checked.
struct StoredReplyCount: Codable, Equatable {
    let count: Int
    let checkedAt: Date
}

struct StoredWeeklySummary: Codable, Equatable {
    let text: String
    let generatedAt: Date
}

/// One day's rolling 7-day totals. The snapshot from about a week ago is what
/// "last week" means, since posts older than 7 days aren't kept.
struct WeekSnapshot: Codable, Equatable {
    let day: Date
    let postCount: Int
    let likes: Int
}

/// Post-level facts used by the insight rules. Everything here is computed in code.
struct PostInsightStats: Equatable {
    var originalCount = 0
    var replyCount = 0
    var topLikes = 0
    var averageLikes = 0
    var daysSinceLastPost: Int? = nil
    var mediaCount = 0
    var textCount = 0
    var mediaAverageLikes = 0
    var textAverageLikes = 0
    /// e.g. "on Tuesday evening". Only set with 3+ original posts.
    var topPostWhen: String? = nil
    var totalViews = 0
}

/// The facts a weekly insight is built from. Rules in code pick the two most useful
/// insights; the on-device model (when available) only puts them into words.
struct WeeklyDigest: Equatable {
    let handle: String
    let followers: Int
    let followerDelta: Int?
    let postCount: Int
    let likes: Int
    let reposts: Int
    let replies: Int
    let streak: Int
    let goal: Int
    let postedToday: Bool
    let dailyGain: Int?
    let daysToGoal: Int?
    let prevPostCount: Int?
    let prevLikes: Int?
    let stats: PostInsightStats
    /// "week", "month", "quarter" or "year". Insight sentences use this so the words match the tile window.
    let periodName: String
    
    var remaining: Int { max(0, goal - followers) }
    
    static let maxWords = 40
    
    static let instructions = """
    You write a very short insight for a creator's personal social media stats app. \
    You are given one or two points. Write one sentence per point, in the order given, \
    at most 2 sentences and under 35 words in total, as plain text, speaking to the reader as "you". \
    Keep what each point says. You may reword it to sound natural and warm, but do not add, \
    drop, or change any facts, and keep suggestions as suggestions. \
    Only use numbers that appear in the points, written exactly as given with digits, and never invent, \
    estimate, or round any number. Do not describe what any post says. \
    Start with a capital letter. Do not use emojis, hashtags, markdown, or lists. \
    Be warm but honest: if things are flat or down, say so gently without spin. \
    Never mention that you are an AI or that you were given points.
    """
    
    var streakAtRisk: Bool { streak >= 2 && !postedToday }
    
    // MARK: Insight candidates
    
    struct Insight: Equatable {
        enum Topic {
            case streak, performance, format, timing, replies
            case comparison, followers, goal, reach, activity
        }
        let topic: Topic
        let priority: Int
        let text: String
    }
    
    private func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n.formatted()) \(n == 1 ? one : (many ?? one + "s"))"
    }
    
    /// This week vs. last week. Likes lead when they moved by 25% or more, otherwise post count.
    private var comparison: (text: String, priority: Int)? {
        guard let prevPostCount, let prevLikes, prevPostCount > 0 || prevLikes > 0 else { return nil }
        
        if prevLikes > 0, postCount > 0 {
            let change = Double(likes - prevLikes) / Double(prevLikes)
            if abs(change) >= 0.25 {
                return ("You got \(likes.formatted()) likes, \(likes > prevLikes ? "up" : "down") from \(prevLikes.formatted()) last \(periodName).", 75)
            }
        }
        if postCount != prevPostCount {
            return ("You posted \(postCount) \(postCount == 1 ? "time" : "times"), \(postCount > prevPostCount ? "up" : "down") from \(prevPostCount) last \(periodName).", 55)
        }
        return nil
    }
    
    /// Every insight that applies right now. Each is a single sentence.
    var insights: [Insight] {
        var list: [Insight] = []
        func add(_ topic: Insight.Topic, _ priority: Int, _ text: String) {
            list.append(Insight(topic: topic, priority: priority, text: text))
        }
        
        // Streaks and posting habits
        if streakAtRisk {
            add(.streak, 100, "Post today to keep your \(streak)-day streak alive.")
        } else if postedToday, [7, 14, 30, 50, 100, 200, 365].contains(streak) {
            add(.streak, 85, "That's \(streak) days in a row of posting.")
        } else if postedToday, streak >= 3 {
            add(.streak, 58, "You're on a \(streak)-day posting streak.")
        } else if streak == 1, !postedToday {
            add(.streak, 50, "Post today to make it two days in a row.")
        }
        
        if streak == 0, !postedToday, let gap = stats.daysSinceLastPost, gap >= 2 {
            add(.streak, 90, "It's been \(count(gap, "day")) since your last post, so posting today would start a fresh streak.")
        } else if stats.daysSinceLastPost == nil, postCount == 0 {
            add(.streak, 40, "Post something this \(periodName) to get fresh numbers to track.")
        }
        
        // Replies vs. originals
        if stats.originalCount == 0, stats.replyCount > 0 {
            let lead = stats.replyCount == 1
                ? "Your only post this \(periodName) was a reply"
                : "All \(stats.replyCount) of your posts this \(periodName) were replies"
            add(.replies, 70, "\(lead), so an original post could reach new people.")
        } else if stats.replyCount >= 3 {
            add(.replies, 42, "You wrote \(count(stats.originalCount, "original post")) and \(count(stats.replyCount, "reply", "replies")) this \(periodName).")
        }
        
        // Post performance
        if stats.originalCount >= 2, stats.averageLikes > 0, stats.topLikes >= stats.averageLikes * 2 {
            add(.performance, 65, "Your best post got \(count(stats.topLikes, "like")), well above your average of \(stats.averageLikes.formatted()).")
        } else if stats.originalCount >= 1, stats.topLikes > 0 {
            add(.performance, 35, "Your best post this \(periodName) earned \(count(stats.topLikes, "like")).")
        }
        
        // Media vs. text-only
        if stats.mediaCount >= 2, stats.textCount >= 2 {
            let m = stats.mediaAverageLikes
            let t = stats.textAverageLikes
            if m >= 2, m * 2 >= t * 3 {
                add(.format, 60, "Posts with media averaged \(m.formatted()) likes, compared with \(t.formatted()) for text-only posts.")
            } else if t >= 2, t * 2 >= m * 3 {
                add(.format, 60, "Text-only posts averaged \(t.formatted()) likes, compared with \(m.formatted()) for posts with media.")
            }
        }
        
        // Timing
        if let when = stats.topPostWhen {
            add(.timing, 45, "Your most-liked post went out \(when), which could be a time worth repeating.")
        }
        
        // Week over week
        if let comparison {
            add(.comparison, comparison.priority, comparison.text)
        }
        
        // Followers
        if let delta = followerDelta {
            if delta > 0 {
                let big = delta * 100 >= followers
                add(.followers, big ? 72 : 52, "You gained \(count(delta, "follower")) this \(periodName).")
            } else if delta < 0 {
                add(.followers, 62, "You're down \(count(abs(delta), "follower")) this \(periodName), but swings like that are normal.")
            } else {
                add(.followers, 20, "Your follower count held steady this \(periodName).")
            }
        }
        
        // Goal
        if remaining == 0 {
            add(.goal, 66, "You've reached your goal of \(goal.formatted()) followers, so it's time to set a new one.")
        } else if remaining * 20 <= goal {
            add(.goal, 68, "You're only \(count(remaining, "follower")) away from your goal of \(goal.formatted()).")
        } else if let dailyGain, let daysToGoal {
            add(.goal, 30, "At about \(dailyGain) followers a day, you'd reach \(goal.formatted()) in about \(daysToGoal) \(daysToGoal == 1 ? "day" : "days").")
        }
        
        // Reach
        if stats.totalViews > 0, stats.originalCount > 0 {
            add(.reach, 30, "Your original posts got \(count(stats.totalViews, "view")) this \(periodName).")
        }
        
        // Plain fallback so there's almost always something to say
        if postCount > 0 {
            add(.activity, 25, "You posted \(count(postCount, "time")) this \(periodName), and your original posts earned \(count(likes, "like")).")
        }
        
        return list
    }
    
    /// The top insight plus the best one on a different topic, so the card never repeats itself.
    var selectedInsights: [Insight] {
        let sorted = insights.sorted { $0.priority > $1.priority }
        guard let first = sorted.first else { return [] }
        var result = [first]
        if let second = sorted.first(where: { $0.topic != first.topic }) {
            result.append(second)
        }
        return result
    }
    
    /// The points handed to the model.
    var promptFacts: String {
        selectedInsights.enumerated()
            .map { "Point \($0.offset + 1): \($0.element.text)" }
            .joined(separator: "\n")
    }
    
    /// Used when Apple Intelligence isn't available.
    var templateText: String {
        let picks = selectedInsights.map(\.text)
        guard !picks.isEmpty else {
            return "Open Xtra each day and your trends will start building up here."
        }
        return picks.joined(separator: " ")
    }
    
    /// Capitalizes the first letter and keeps at most two sentences.
    static func tidy(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        
        var sentences: [String] = []
        trimmed.enumerateSubstrings(in: trimmed.startIndex..., options: .bySentences) { sub, _, _, stop in
            if let s = sub?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                sentences.append(s)
            }
            if sentences.count == 2 { stop = true }
        }
        
        let joined = sentences.joined(separator: " ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }
    
    /// Rejects output that is too long or uses a number that wasn't in the chosen points.
    func accepts(_ text: String) -> Bool {
        guard text.split(whereSeparator: \.isWhitespace).count <= Self.maxWords else { return false }
        
        var allowed: Set<Int> = [7]
        for insight in selectedInsights {
            for match in insight.text.matches(of: /\d[\d,]*/) {
                let digits = match.output.replacingOccurrences(of: ",", with: "")
                if let value = Int(digits) { allowed.insert(value) }
            }
        }
        
        for match in text.matches(of: /\d[\d,]*/) {
            let digits = match.output.replacingOccurrences(of: ",", with: "")
            guard let value = Int(digits), allowed.contains(value) else { return false }
        }
        return true
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - Flexible JSON Parsers for FxTwitter v1 & v2

enum FxFlexibleParser {
    static func parseProfile(from data: Data, fallbackHandle: String) -> XtraProfile? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        
        if let code = root["code"] as? Int, code >= 400 {
            return nil
        }
        
        let userDict = (root["user"] as? [String: Any])
            ?? (root["profile"] as? [String: Any])
            ?? (root["data"] as? [String: Any])
            ?? ((root["tweet"] as? [String: Any])?["author"] as? [String: Any])
            ?? ((root["status"] as? [String: Any])?["author"] as? [String: Any])
            ?? root
        
        let screenName = (userDict["screen_name"] as? String)
            ?? (userDict["handle"] as? String)
            ?? (userDict["username"] as? String)
            ?? fallbackHandle
        
        let name = (userDict["name"] as? String)
            ?? (userDict["display_name"] as? String)
            ?? screenName
        
        guard let followers = extractInt(from: userDict, keys: ["followers", "followers_count", "follower_count", "sub_count"]) else {
            return nil
        }
        
        let following = extractInt(from: userDict, keys: ["following", "following_count", "friends_count"]) ?? 0
        let tweets = extractInt(from: userDict, keys: ["tweets", "statuses_count", "posts", "Statuses"]) ?? 0
        let likes = extractInt(from: userDict, keys: ["likes", "favourites_count", "favorites_count"]) ?? 0
        let bio = (userDict["description"] as? String) ?? (userDict["bio"] as? String) ?? ""
        let rawAvatar = (userDict["avatar_url"] as? String) ?? (userDict["profile_image_url_https"] as? String)
        let avatar = rawAvatar?
            .replacingOccurrences(of: "_normal.", with: "_400x400.")
            .replacingOccurrences(of: "_bigger.", with: "_400x400.")
        let banner = (userDict["banner_url"] as? String) ?? (userDict["profile_banner_url"] as? String)
        
        return XtraProfile(
            handle: screenName,
            displayName: name,
            bio: bio,
            avatarURL: avatar,
            bannerURL: banner,
            followers: followers,
            following: following,
            tweets: tweets,
            likes: likes,
            lastUpdated: Date(),
            verification: parseVerification(from: userDict)
        )
    }
    
    /// v2 sends `verification: { verified, type }` with type organization / government /
    /// individual. Older shapes only carry a plain verified flag, which counts as blue.
    private static func parseVerification(from user: [String: Any]) -> XtraVerificationKind? {
        if let info = user["verification"] as? [String: Any] {
            let type = (info["type"] as? String)?.lowercased()
            let flagged = (info["verified"] as? Bool) ?? (type != nil)
            guard flagged else { return nil }
            switch type {
            case "organization", "business": return .organization
            case "government": return .government
            default: return .individual
            }
        }
        
        switch (user["verified_type"] as? String)?.lowercased() {
        case "business", "organization": return .organization
        case "government": return .government
        default: break
        }
        
        let flags = ["verified", "is_verified", "blue_verified", "is_blue_verified"]
        return flags.contains { (user[$0] as? Bool) == true } ? .individual : nil
    }
    
    /// One page of a profile timeline. Nil from the parser means the response had no post list.
    struct TimelinePage {
        var posts: [RealPostMetric] = []
        /// At least one of this account's posts on the page is inside the requested window.
        var sawInWindow = false
        /// Where the next older page starts, if FxTwitter sent one.
        var cursor: String? = nil
    }
    
    static func parseRecentPosts(from data: Data, targetHandle: String, since: Date? = nil) -> [RealPostMetric] {
        parseTimelinePage(from: data, targetHandle: targetHandle, since: since)?.posts ?? []
    }
    
    /// Same reading as `parseRecentPosts`, plus the cursor and whether the page still overlaps the window.
    /// Returns nil when the response holds no list of posts at all.
    static func parseTimelinePage(from data: Data, targetHandle: String, since: Date? = nil) -> TimelinePage? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        
        var page = TimelinePage()
        var rawList: [[String: Any]] = []
        if let dict = root as? [String: Any] {
            rawList = (dict["results"] as? [[String: Any]])
                ?? (dict["statuses"] as? [[String: Any]])
                ?? (dict["tweets"] as? [[String: Any]])
                ?? (dict["timeline"] as? [[String: Any]])
                ?? (dict["data"] as? [[String: Any]])
                ?? []
            
            if rawList.isEmpty,
               let dataObj = dict["data"] as? [String: Any] {
                rawList = (dataObj["statuses"] as? [[String: Any]])
                    ?? (dataObj["results"] as? [[String: Any]])
                    ?? (dataObj["tweets"] as? [[String: Any]])
                    ?? []
            }
            if let cursorDict = dict["cursor"] as? [String: Any] {
                page.cursor = cursorDict["bottom"] as? String
            } else if let cursorString = dict["cursor"] as? String {
                page.cursor = cursorString
            }
        } else if let array = root as? [[String: Any]] {
            rawList = array
        }
        guard !rawList.isEmpty else { return nil }
        
        let sevenDaysAgo = since ?? Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        var parsedPosts: [RealPostMetric] = []
        
        for item in rawList {
            let statusDict = (item["status"] as? [String: Any]) ?? (item["tweet"] as? [String: Any]) ?? item
            
            guard let text = (statusDict["text"] as? String) ?? (statusDict["full_text"] as? String),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            
            if text.hasPrefix("RT @") { continue }
            
            if let author = statusDict["author"] as? [String: Any],
               let authorHandle = (author["screen_name"] as? String) ?? (author["handle"] as? String),
               authorHandle.caseInsensitiveCompare(targetHandle) != .orderedSame {
                continue
            }
            
            let id = String(describing: statusDict["id"] ?? UUID().uuidString)
            guard let createdDate = parseDate(from: statusDict),
                  createdDate >= sevenDaysAgo else {
                continue
            }
            
            let views = extractInt(from: statusDict, keys: ["views", "view_count", "impressions"]) ?? 0
            let likes = extractInt(from: statusDict, keys: ["likes", "favorite_count", "favourites"]) ?? 0
            let reposts = extractInt(from: statusDict, keys: ["retweets", "reposts", "retweet_count"]) ?? 0
            let replies = extractInt(from: statusDict, keys: ["replies", "reply_count"]) ?? 0
            let quotes = extractInt(from: statusDict, keys: ["quotes", "quote_count"]) ?? 0
            // Kept optional on purpose: a missing field is "unknown", not zero.
            let bookmarks = extractInt(from: statusDict, keys: ["bookmarks", "bookmark_count"])
            let url = (statusDict["url"] as? String) ?? "https://x.com/\(targetHandle)/status/\(id)"
            
            // Replies carry a "replying to" field; fall back to a leading @ if the API sends none.
            let replyKeys = ["replying_to", "replying_to_status", "in_reply_to_status_id", "in_reply_to_status_id_str", "in_reply_to_screen_name"]
            let hasReplyKeys = replyKeys.contains { statusDict[$0] != nil }
            let isReply: Bool
            if hasReplyKeys {
                isReply = replyKeys.contains { key in
                    guard let value = statusDict[key], !(value is NSNull) else { return false }
                    if let str = value as? String { return !str.isEmpty }
                    return true
                }
            } else {
                isReply = text.hasPrefix("@")
            }
            
            let photoURLs = Self.photoURLs(in: statusDict)
            
            // A quote post carries the post it quotes. The field name is a best guess
            // ("quote", or "quoted_status" on older shapes).
            var quote: QuotedPost? = nil
            if let quoted = (statusDict["quote"] as? [String: Any]) ?? (statusDict["quoted_status"] as? [String: Any]) {
                let quotedText = (quoted["text"] as? String) ?? (quoted["full_text"] as? String) ?? ""
                let quotedAuthor = quoted["author"] as? [String: Any]
                let quotedHandle = (quotedAuthor?["screen_name"] as? String) ?? (quotedAuthor?["handle"] as? String) ?? ""
                let quotedName = (quotedAuthor?["name"] as? String) ?? quotedHandle
                let quotedPhotos = Self.photoURLs(in: quoted)
                let quotedMedia = quotedPhotos.first
                let quotedAvatar = (quotedAuthor?["avatar_url"] as? String) ?? (quotedAuthor?["profile_image_url_https"] as? String)
                // Keep the quote if anything about it came through, even without text.
                if !quotedText.isEmpty || quotedMedia != nil || !quotedHandle.isEmpty || quoted["url"] != nil {
                    quote = QuotedPost(
                        authorName: quotedName,
                        handle: quotedHandle,
                        text: quotedText,
                        mediaURL: quotedMedia,
                        mediaURLs: quotedPhotos.isEmpty ? nil : quotedPhotos,
                        url: quoted["url"] as? String,
                        avatarURL: quotedAvatar
                    )
                }
            }
            
            let metric = RealPostMetric(
                id: id,
                text: text,
                createdAt: createdDate,
                url: url,
                mediaURL: photoURLs.first,
                mediaURLs: photoURLs.isEmpty ? nil : photoURLs,
                views: views,
                likes: likes,
                reposts: reposts,
                replies: replies,
                quotes: quotes,
                isReply: isReply,
                quote: quote,
                bookmarks: bookmarks
            )
            parsedPosts.append(metric)
            page.sawInWindow = true
        }
        
        page.posts = parsedPosts
        return page
    }
    
    private static func photoURLs(in dict: [String: Any]) -> [String] {
        guard let media = dict["media"] as? [String: Any] else { return [] }
        if let photos = media["photos"] as? [[String: Any]] {
            let urls = photos.compactMap { $0["url"] as? String }.filter { !$0.isEmpty }
            if !urls.isEmpty { return Array(urls.prefix(4)) }
        }
        if let allMedia = media["all"] as? [[String: Any]] {
            let urls = allMedia.compactMap { ($0["url"] as? String) ?? ($0["thumbnail_url"] as? String) }.filter { !$0.isEmpty }
            if !urls.isEmpty { return Array(urls.prefix(4)) }
        }
        return []
    }
    
    // MARK: Replies (used only by the Original vs Replies tile)
    
    /// What one page of the with-replies timeline tells us.
    struct ReplyPage {
        /// IDs of replies inside the window, not counting replies to the account's own posts.
        var replyIDs: [String] = []
        /// True when at least one post on the page is inside the window. When it is false the
        /// page has reached older posts, so there is no need to ask for more.
        var sawRecent = false
        /// Where the next (older) page starts, if there is one.
        var cursor: String? = nil
    }
    
    /// Reads one page of `statuses?with_replies=1`. Returns nil when the response holds no
    /// list of posts at all, which the caller treats as a failed request (never as "0 replies").
    static func parseReplyPage(from data: Data, targetHandle: String, since cutoff: Date) -> ReplyPage? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        
        var page = ReplyPage()
        var rawList: [[String: Any]] = []
        if let dict = root as? [String: Any] {
            rawList = (dict["results"] as? [[String: Any]])
                ?? (dict["statuses"] as? [[String: Any]])
                ?? (dict["tweets"] as? [[String: Any]])
                ?? (dict["timeline"] as? [[String: Any]])
                ?? (dict["data"] as? [[String: Any]])
                ?? []
            if rawList.isEmpty, let dataObj = dict["data"] as? [String: Any] {
                rawList = (dataObj["statuses"] as? [[String: Any]])
                    ?? (dataObj["results"] as? [[String: Any]])
                    ?? (dataObj["tweets"] as? [[String: Any]])
                    ?? []
            }
            if let cursorDict = dict["cursor"] as? [String: Any] {
                page.cursor = cursorDict["bottom"] as? String
            } else if let cursorString = dict["cursor"] as? String {
                page.cursor = cursorString
            }
        } else if let array = root as? [[String: Any]] {
            rawList = array
        }
        guard !rawList.isEmpty else { return nil }
        
        let replyKeys = ["replying_to", "replying_to_status", "in_reply_to_status_id", "in_reply_to_status_id_str", "in_reply_to_screen_name"]
        
        for item in rawList {
            let statusDict = (item["status"] as? [String: Any]) ?? (item["tweet"] as? [String: Any]) ?? item
            
            // A reply can be only an image, so unlike the posts parser an empty text is fine.
            let text = (statusDict["text"] as? String) ?? (statusDict["full_text"] as? String) ?? ""
            if text.hasPrefix("RT @") { continue }
            
            if let author = statusDict["author"] as? [String: Any],
               let authorHandle = (author["screen_name"] as? String) ?? (author["handle"] as? String),
               authorHandle.caseInsensitiveCompare(targetHandle) != .orderedSame {
                continue
            }
            
            guard let createdDate = parseDate(from: statusDict), createdDate >= cutoff else { continue }
            page.sawRecent = true
            
            // Same reply test as parseRecentPosts.
            let hasReplyKeys = replyKeys.contains { statusDict[$0] != nil }
            let isReply: Bool
            if hasReplyKeys {
                isReply = replyKeys.contains { key in
                    guard let value = statusDict[key], !(value is NSNull) else { return false }
                    if let str = value as? String { return !str.isEmpty }
                    return true
                }
            } else {
                isReply = text.hasPrefix("@")
            }
            guard isReply else { continue }
            
            // Continuing your own thread isn't a reply to anyone. The shape of the "replying
            // to" field is unverified, so this accepts a plain handle or an object holding one.
            // If no handle can be read it counts as a reply.
            if let repliedTo = repliedToHandle(in: statusDict),
               repliedTo.caseInsensitiveCompare(targetHandle) == .orderedSame {
                continue
            }
            
            page.replyIDs.append(statusDict["id"].map { String(describing: $0) } ?? UUID().uuidString)
        }
        return page
    }
    
    private static func repliedToHandle(in dict: [String: Any]) -> String? {
        func handle(from value: Any?) -> String? {
            if let str = value as? String, !str.isEmpty {
                return str.replacingOccurrences(of: "@", with: "")
            }
            if let obj = value as? [String: Any] {
                for key in ["screen_name", "handle", "username"] {
                    if let str = obj[key] as? String, !str.isEmpty {
                        return str.replacingOccurrences(of: "@", with: "")
                    }
                }
            }
            return nil
        }
        return handle(from: dict["replying_to"]) ?? handle(from: dict["in_reply_to_screen_name"])
    }
    
    private static func extractInt(from dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let intVal = dict[key] as? Int { return intVal }
            if let numVal = dict[key] as? NSNumber { return numVal.intValue }
            if let strVal = dict[key] as? String,
               let parsed = Int(strVal.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)) {
                return parsed
            }
        }
        return nil
    }
    
    private static func parseDate(from dict: [String: Any]) -> Date? {
        if let ts = extractInt(from: dict, keys: ["created_timestamp", "timestamp"]) {
            let seconds = ts > 10_000_000_000 ? Double(ts) / 1000.0 : Double(ts)
            return Date(timeIntervalSince1970: seconds)
        }
        
        if let dateStr = (dict["created_at"] as? String) ?? (dict["date"] as? String) {
            let isoFormatter = ISO8601DateFormatter()
            if let d = isoFormatter.date(from: dateStr) { return d }
            
            let twitterFormatter = DateFormatter()
            twitterFormatter.locale = Locale(identifier: "en_US_POSIX")
            twitterFormatter.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
            if let d = twitterFormatter.date(from: dateStr) { return d }
        }
        return nil
    }
}
