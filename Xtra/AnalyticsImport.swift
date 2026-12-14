import Foundation

// ⚠️ Target membership: Xtra (app) ONLY, same as Core.swift.
//
// Imports X's "Account overview" CSV (Premium → Analytics → Account overview → Export / Download CSV).
//
// What the file is: one row per day, newest first, no account name and no follower total:
//   Date, Impressions, Likes, Engagements, Bookmarks, Shares, New follows, Unfollows,
//   Replies, Reposts, Profile visits, Create Post, Video views, Media views
// The date column is quoted ("Tue, Nov 24, 2026") because it contains commas.
//
// What Xtra does with it (same approach as the Twidget Android importer, XAnalyticsCsvImporter.kt):
//   1. Daily numbers are kept per account as `XtraDailyAnalytics` (up to 366 days).
//   2. Follower history is rebuilt by walking backwards from a known count:
//        followers(day before) = followers(day) - (new follows - unfollows)(day)
//      X's export usually ends yesterday, since the local day is still in progress. A file
//      that includes today is walked from the live follower count. A file that ends yesterday
//      is walked from a follower reading Xtra already has. A row dated after today (X can
//      already be on the next calendar day in the evening) is ignored. Days with a real
//      reading are never overwritten.
//   3. Days with Create Post > 0 are added to the posting-streak days.

// MARK: - Model

/// One day of numbers from X's Account overview export.
struct XtraDailyAnalytics: Codable, Equatable, Identifiable {
    var id: Date { day }
    /// Start of the local calendar day.
    let day: Date
    var newFollows: Int
    var unfollows: Int
    var impressions: Int? = nil
    var likes: Int? = nil
    var engagements: Int? = nil
    var bookmarks: Int? = nil
    var shares: Int? = nil
    var replies: Int? = nil
    var reposts: Int? = nil
    var profileVisits: Int? = nil
    var postsCreated: Int? = nil
    var videoViews: Int? = nil
    var mediaViews: Int? = nil
    /// The last day covered by the export this row came from. Recent days keep growing for a while after
    /// they happen, so when two exports disagree the one that covers more time wins.
    var asOf: Date

    var netFollows: Int { newFollows - unfollows }

    /// Fills any missing number from `other`.
    fileprivate func filling(from other: XtraDailyAnalytics) -> XtraDailyAnalytics {
        var copy = self
        copy.impressions = impressions ?? other.impressions
        copy.likes = likes ?? other.likes
        copy.engagements = engagements ?? other.engagements
        copy.bookmarks = bookmarks ?? other.bookmarks
        copy.shares = shares ?? other.shares
        copy.replies = replies ?? other.replies
        copy.reposts = reposts ?? other.reposts
        copy.profileVisits = profileVisits ?? other.profileVisits
        copy.postsCreated = postsCreated ?? other.postsCreated
        copy.videoViews = videoViews ?? other.videoViews
        copy.mediaViews = mediaViews ?? other.mediaViews
        return copy
    }
}

// MARK: - Errors

/// Every message is written for the person importing, so the UI can show `localizedDescription` as is.
enum XtraAnalyticsImportError: LocalizedError {
    case unreadable
    case tooLarge
    case noRows
    case missingColumn(String)
    case badRow(Int, String)
    case tooManyDays
    case duplicateDays
    case gap(Date, Date)
    case doesNotIncludeToday
    case noFollowerCount
    case followerCountNotCurrent
    case impossibleFollowers(Date)
    case unknownAccount

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "That file couldn't be read as text."
        case .tooLarge:
            return "That file is too large to be an X analytics export."
        case .noRows:
            return "The file doesn't contain any analytics rows."
        case .missingColumn(let name):
            return "The \(name) column is missing. Use the CSV from Analytics → Account overview on X."
        case .badRow(let line, let detail):
            return "Line \(line): \(detail)"
        case .tooManyDays:
            return "The export covers more than a year. Export a shorter range and try again."
        case .duplicateDays:
            return "The export contains the same date more than once."
        case .gap(let from, let to):
            return "The export has a gap between \(Self.format(from)) and \(Self.format(to))."
        case .doesNotIncludeToday:
            return "This export ends before yesterday. Download a new one from X and try again."
        case .noFollowerCount:
            return "Xtra doesn't have a follower count for this account yet. Refresh it and try again."
        case .followerCountNotCurrent:
            return "Xtra couldn't get a current follower count. Check your connection and try again."
        case .impossibleFollowers(let day):
            return "The follower changes in this file would make the count negative on \(Self.format(day)). The file may belong to a different account."
        case .unknownAccount:
            return "That account isn't tracked in Xtra."
        }
    }

    private static func format(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

// MARK: - CSV parsing

enum XtraAnalyticsCSV {
    static let maxDays = 366
    static let maxCharacters = 1_000_000

    /// Parses the export into days, oldest first. Throws if the file isn't a complete, current export.
    static func parse(
        _ text: String,
        today: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [XtraDailyAnalytics] {
        guard text.unicodeScalars.count <= maxCharacters else { throw XtraAnalyticsImportError.tooLarge }

        let records = try rows(from: text)
        guard records.count >= 2 else { throw XtraAnalyticsImportError.noRows }

        // Header → column index. Matching is case-insensitive and ignores a leading BOM.
        var header: [String: Int] = [:]
        for (index, name) in records[0].enumerated() {
            let clean = name.replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespaces).lowercased()
            if header[clean] == nil { header[clean] = index }
        }
        guard let dateIndex = header["date"] else { throw XtraAnalyticsImportError.missingColumn("Date") }
        guard let followsIndex = header["new follows"] else { throw XtraAnalyticsImportError.missingColumn("New follows") }
        guard let unfollowsIndex = header["unfollows"] else { throw XtraAnalyticsImportError.missingColumn("Unfollows") }
        let requiredWidth = max(dateIndex, followsIndex, unfollowsIndex) + 1

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE, MMM d, yyyy"
        formatter.isLenient = false

        // Two passes: parse every row, then work out the last day so each row can carry `asOf`.
        struct Raw { var day: Date; var row: [String]; var line: Int }
        var raws: [Raw] = []
        for (offset, row) in records.dropFirst().enumerated() {
            let line = offset + 2
            guard row.count >= requiredWidth else {
                throw XtraAnalyticsImportError.badRow(line, "the row is incomplete.")
            }
            guard let parsed = formatter.date(from: row[dateIndex].trimmingCharacters(in: .whitespaces)) else {
                throw XtraAnalyticsImportError.badRow(line, "\"\(row[dateIndex])\" isn't a valid date.")
            }
            raws.append(Raw(day: calendar.startOfDay(for: parsed), row: row, line: line))
        }
        // X can already be on the next calendar day while the phone is still on today.
        // That row is not a finished day here, so it is left out.
        let todayStart = calendar.startOfDay(for: today)
        raws.removeAll { $0.day > todayStart }
        guard let lastDay = raws.map(\.day).max() else { throw XtraAnalyticsImportError.doesNotIncludeToday }

        func requiredNumber(_ raw: Raw, _ index: Int, _ name: String) throws -> Int {
            guard let value = number(raw.row[index]) else {
                throw XtraAnalyticsImportError.badRow(raw.line, "\(name) isn't a valid number.")
            }
            return value
        }
        func optionalNumber(_ raw: Raw, _ name: String) throws -> Int? {
            guard let index = header[name.lowercased()], index < raw.row.count else { return nil }
            let cell = raw.row[index].trimmingCharacters(in: .whitespaces)
            if cell.isEmpty || cell == "-" { return nil }
            guard let value = number(cell) else {
                throw XtraAnalyticsImportError.badRow(raw.line, "\(name) isn't a valid number.")
            }
            return value
        }

        var days: [XtraDailyAnalytics] = []
        for raw in raws {
            let entry = XtraDailyAnalytics(
                day: raw.day,
                newFollows: try requiredNumber(raw, followsIndex, "New follows"),
                unfollows: try requiredNumber(raw, unfollowsIndex, "Unfollows"),
                impressions: try optionalNumber(raw, "Impressions"),
                likes: try optionalNumber(raw, "Likes"),
                engagements: try optionalNumber(raw, "Engagements"),
                bookmarks: try optionalNumber(raw, "Bookmarks"),
                shares: try optionalNumber(raw, "Shares"),
                replies: try optionalNumber(raw, "Replies"),
                reposts: try optionalNumber(raw, "Reposts"),
                profileVisits: try optionalNumber(raw, "Profile visits"),
                postsCreated: try optionalNumber(raw, "Create Post"),
                videoViews: try optionalNumber(raw, "Video views"),
                mediaViews: try optionalNumber(raw, "Media views"),
                asOf: lastDay
            )
            // Engagements include likes, bookmarks, shares, replies and reposts, so they can't be fewer.
            if let engagements = entry.engagements {
                let visible = [entry.likes, entry.bookmarks, entry.shares, entry.replies, entry.reposts]
                    .reduce(0) { $0 + ($1 ?? 0) }
                if engagements < visible {
                    throw XtraAnalyticsImportError.badRow(
                        raw.line,
                        "\(engagements) engagements is fewer than its \(visible) likes, replies, reposts and so on."
                    )
                }
            }
            days.append(entry)
        }

        days.sort { $0.day < $1.day }
        guard days.count <= maxDays else { throw XtraAnalyticsImportError.tooManyDays }
        guard Set(days.map(\.day)).count == days.count else { throw XtraAnalyticsImportError.duplicateDays }
        // Yesterday is current enough, because X leaves the local day out until it is over.
        guard let newest = days.last else { throw XtraAnalyticsImportError.noRows }
        let includesToday = calendar.isDate(newest.day, inSameDayAs: todayStart)
        let includesYesterday = calendar.date(byAdding: .day, value: -1, to: todayStart)
            .map { calendar.isDate(newest.day, inSameDayAs: $0) } ?? false
        guard includesToday || includesYesterday else {
            throw XtraAnalyticsImportError.doesNotIncludeToday
        }
        for (older, newer) in zip(days, days.dropFirst()) {
            let expected = calendar.date(byAdding: .day, value: 1, to: older.day)
            if expected != newer.day { throw XtraAnalyticsImportError.gap(older.day, newer.day) }
        }
        return days
    }

    /// Splits CSV text into rows of fields. Handles quoted fields, escaped quotes, and CR, LF or CRLF line ends.
    /// Works on unicode scalars because Swift treats "\r\n" as a single Character.
    static func rows(from text: String) throws -> [[String]] {
        let scalars = Array(text.unicodeScalars)
        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var quoted = false

        func endField() {
            row.append(String(field))
            field = String.UnicodeScalarView()
        }
        func endRow() {
            endField()
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row = []
        }

        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < scalars.count, scalars[i + 1] == "\"" {
                        field.append(c)
                        i += 1
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if c == "," {
                endField()
            } else if c == "\n" || c == "\r" {
                endRow()
                if c == "\r", i + 1 < scalars.count, scalars[i + 1] == "\n" { i += 1 }
            } else {
                field.append(c)
            }
            i += 1
        }
        guard !quoted else { throw XtraAnalyticsImportError.unreadable }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    /// A whole, non-negative number. Thousands separators are allowed.
    private static func number(_ text: String) -> Int? {
        let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        guard !clean.isEmpty, clean.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(clean)
    }
}

// MARK: - Planning an import

/// Everything an import would change, worked out without touching the store.
struct XtraAnalyticsImportPlan {
    /// Daily numbers from the file, oldest first.
    var days: [XtraDailyAnalytics]
    /// Rebuilt follower readings for days that had none (timestamps at local noon, like Shared History).
    var followerEntries: [FollowerLogEntry]
    /// Days with at least one post created, for the posting streak.
    var postingDays: [Date]
    /// Days that already had a real follower reading, which are left alone.
    var keptFollowerDays: Int
}

enum XtraAnalyticsImporter {
    /// Same tolerance as the Android importer. A CSV and a profile snapshot aren't taken at the same moment,
    /// so a small, bounded difference is fine: 0.3% of followers (at least 3, growing 2 per month back).
    static func tolerance(daysBack: Int, currentFollowers: Int) -> Int {
        let base = max(
            3,
            Int((Double(currentFollowers) * 0.001).rounded(.up)),
            Int((Double(max(0, daysBack)) / 30).rounded(.up)) * 2
        )
        return max(base, Int((Double(currentFollowers) * 0.003).rounded(.up)))
    }

    static func plan(
        csv: String,
        anchorFollowers: Int,
        existingLogs: [FollowerLogEntry],
        today: Date = Date(),
        calendar: Calendar = .current
    ) throws -> XtraAnalyticsImportPlan {
        guard anchorFollowers >= 0 else { throw XtraAnalyticsImportError.noFollowerCount }
        let days = try XtraAnalyticsCSV.parse(csv, today: today, calendar: calendar)

        // Latest real reading per day.
        var saved: [Date: Int] = [:]
        for entry in existingLogs.sorted(by: { $0.timestamp < $1.timestamp }) {
            saved[calendar.startOfDay(for: entry.timestamp)] = entry.followers
        }

        // A file that includes today is anchored on the live count. One that ends yesterday has no
        // row for today's follows, so it is anchored on the newest day Xtra has already logged.
        let todayStart = calendar.startOfDay(for: today)
        let includesToday = days.last.map { calendar.isDate($0.day, inSameDayAs: todayStart) } ?? false
        let anchorDay: Date?
        let anchorCount: Int
        if includesToday, let newest = days.last {
            anchorDay = newest.day
            anchorCount = anchorFollowers
        } else if let logged = days.reversed().first(where: { saved[$0.day] != nil }) {
            anchorDay = logged.day
            anchorCount = saved[logged.day] ?? anchorFollowers
        } else if let newest = days.last {
            // Nothing in the file has been logged yet. Today's live count is the closest
            // reading, and it is off only by follows that happened today.
            anchorDay = newest.day
            anchorCount = anchorFollowers
        } else {
            anchorDay = nil
            anchorCount = anchorFollowers
        }

        var entries: [FollowerLogEntry] = []
        var kept = 0
        if let anchorDay {
            let older = Array(days.filter { $0.day <= anchorDay }.reversed())
            try walkFollowers(
                older, startingAt: anchorCount, saved: saved, anchorFollowers: anchorFollowers,
                calendar: calendar, into: &entries, kept: &kept
            )
            if let startIndex = days.firstIndex(where: { $0.day == anchorDay }) {
                let newer = days.suffix(from: days.index(after: startIndex))
                try walkFollowersForward(
                    Array(newer), startingAt: anchorCount, saved: saved, anchorFollowers: anchorFollowers,
                    calendar: calendar, into: &entries, kept: &kept
                )
            }
        }

        return XtraAnalyticsImportPlan(
            days: days,
            followerEntries: entries.sorted { $0.timestamp < $1.timestamp },
            postingDays: days.filter { ($0.postsCreated ?? 0) > 0 }.map(\.day),
            keptFollowerDays: kept
        )
    }

    /// Walks from a known end-of-day count toward older days. `days` is newest first.
    private static func walkFollowers(
        _ days: [XtraDailyAnalytics],
        startingAt start: Int,
        saved: [Date: Int],
        anchorFollowers: Int,
        calendar: Calendar,
        into entries: inout [FollowerLogEntry],
        kept: inout Int
    ) throws {
        var followers = start
        for (offset, day) in days.enumerated() {
            let allowance = tolerance(daysBack: offset, currentFollowers: anchorFollowers)
            if followers >= 0 {
                if saved[day.day] != nil {
                    kept += 1
                } else if let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day.day) {
                    entries.append(FollowerLogEntry(timestamp: noon, followers: followers))
                }
            }
            followers -= day.netFollows
            if followers < -allowance {
                throw XtraAnalyticsImportError.impossibleFollowers(
                    calendar.date(byAdding: .day, value: -1, to: day.day) ?? day.day
                )
            }
        }
    }

    /// Fills days newer than the anchor. `days` is oldest first, and does not include the anchor day.
    private static func walkFollowersForward(
        _ days: [XtraDailyAnalytics],
        startingAt start: Int,
        saved: [Date: Int],
        anchorFollowers: Int,
        calendar: Calendar,
        into entries: inout [FollowerLogEntry],
        kept: inout Int
    ) throws {
        var followers = start
        for (offset, day) in days.enumerated() {
            let allowance = tolerance(daysBack: offset + 1, currentFollowers: anchorFollowers)
            followers += day.netFollows
            if followers < -allowance {
                throw XtraAnalyticsImportError.impossibleFollowers(day.day)
            }
            if followers >= 0 {
                if saved[day.day] != nil {
                    kept += 1
                } else if let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day.day) {
                    entries.append(FollowerLogEntry(timestamp: noon, followers: followers))
                }
            }
        }
    }
}

// MARK: - Merging stored days

enum XtraAnalyticsMerge {
    /// Union by day. If both sides have a day, the row from the export that covers more time wins and fills its
    /// gaps from the other. Used for imports, backups and iCloud, so every path agrees.
    static func merge(existing: [XtraDailyAnalytics], incoming: [XtraDailyAnalytics]) -> [XtraDailyAnalytics] {
        var byDay: [Date: XtraDailyAnalytics] = [:]
        for row in existing { byDay[row.day] = row }
        for row in incoming {
            if let mine = byDay[row.day] {
                byDay[row.day] = row.asOf >= mine.asOf ? row.filling(from: mine) : mine.filling(from: row)
            } else {
                byDay[row.day] = row
            }
        }
        let sorted = byDay.values.sorted { $0.day < $1.day }
        return Array(sorted.suffix(XtraAnalyticsCSV.maxDays))
    }
}

// MARK: - Summaries (for dashboard tiles)

enum XtraAnalyticsRange: Int, CaseIterable, Identifiable {
    case week = 7, month = 30, quarter = 90, year = 366
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .week: return "7 Days"
        case .month: return "30 Days"
        case .quarter: return "90 Days"
        case .year: return "1 Year"
        }
    }
}

struct XtraAnalyticsSummary: Equatable {
    var days: Int
    var impressions: Int
    var engagements: Int
    var likes: Int
    var replies: Int
    var reposts: Int
    var bookmarks: Int
    var profileVisits: Int
    var newFollows: Int
    var unfollows: Int
    var postsCreated: Int

    var netFollows: Int { newFollows - unfollows }
    /// Engagements as a share of impressions, or nil when there were no impressions.
    var engagementRate: Double? { impressions > 0 ? Double(engagements) / Double(impressions) : nil }

    /// Totals for the days in `range` ending today. The file has no follower total and no quotes.
    static func make(from rows: [XtraDailyAnalytics], range: XtraAnalyticsRange, now: Date = Date(), calendar: Calendar = .current) -> XtraAnalyticsSummary? {
        let start = calendar.date(byAdding: .day, value: -range.rawValue, to: calendar.startOfDay(for: now)) ?? .distantPast
        let window = rows.filter { $0.day >= start }
        guard !window.isEmpty else { return nil }
        var s = XtraAnalyticsSummary(
            days: window.count, impressions: 0, engagements: 0, likes: 0, replies: 0,
            reposts: 0, bookmarks: 0, profileVisits: 0, newFollows: 0, unfollows: 0, postsCreated: 0
        )
        for r in window {
            s.impressions += r.impressions ?? 0
            s.engagements += r.engagements ?? 0
            s.likes += r.likes ?? 0
            s.replies += r.replies ?? 0
            s.reposts += r.reposts ?? 0
            s.bookmarks += r.bookmarks ?? 0
            s.profileVisits += r.profileVisits ?? 0
            s.newFollows += r.newFollows
            s.unfollows += r.unfollows
            s.postsCreated += r.postsCreated ?? 0
        }
        return s
    }
}
