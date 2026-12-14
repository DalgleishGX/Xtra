import SwiftUI
import UIKit

// MARK: - Tile sizes

/// How wide a tile is. `.two` and `.full` are the same thing in a 2 column grid.
enum DashboardTileWidth: String, Codable {
    case one, two, full
    
    func columns(in total: Int) -> Int {
        switch self {
        case .one: return 1
        case .two: return min(2, total)
        case .full: return total
        }
    }
}

/// A tile's size in grid units. Height is counted in rows, so a 2-row tile is exactly as
/// tall as two 1-row tiles stacked with the gap between them.
struct DashboardTileSize: Codable, Hashable {
    var width: DashboardTileWidth
    var height: Int
    
    static func size(_ width: DashboardTileWidth, _ height: Int = 1) -> DashboardTileSize {
        DashboardTileSize(width: width, height: height)
    }
}

// MARK: - Tile kinds

/// Every movable tile on the dashboard.
enum DashboardTileKind: String, CaseIterable, Codable {
    case postHighlights
    case followerChart, followerGoal, postingStreak
    case likes, reposts, replies, views, postCount, followerRatio
    case bookmarks, quotes
    
    // Added in the "more tiles" pass. Small stat tiles:
    case followers, following, followerGrowth
    case avgLikes, avgViews, engagementRate, lastPost
    case avgReposts, avgReplies, avgQuotes, avgBookmarks
    case totalPosts
    // Added in the "more tiles" pass. Bigger cards:
    case weekComparison, mediaVsText
    case engagementMix, originalVsReplies, followSplit
    
    /// The small label-and-number tiles. They share sizes and are the ones kept compact in
    /// the 2 column layout.
    var isStatTile: Bool {
        switch self {
        case .likes, .reposts, .replies, .views, .postCount, .followerRatio,
             .bookmarks, .quotes,
             .followers, .following, .followerGrowth,
             .avgLikes, .avgViews, .engagementRate, .lastPost,
             .avgReposts, .avgReplies, .avgQuotes, .avgBookmarks,
             .totalPosts:
            return true
        default:
            return false
        }
    }
    
    /// Text-driven tiles (a paragraph, a post with an image) size themselves instead of
    /// snapping to the row unit. They always take a full row to themselves, and act as a
    /// divider: tiles after one never flow back above it.
    var hasIntrinsicHeight: Bool {
        self == .postHighlights
    }
    
    /// The sizes this tile can be switched between. The first one is the default.
    var allowedSizes: [DashboardTileSize] {
        switch self {
        case .postHighlights:
            return [.size(.full)]
        case .followerChart, .engagementMix:
            return [.size(.two, 2), .size(.two, 3), .size(.full, 2)]
        case .followerGoal:
            return [.size(.two), .size(.full)]
        case .postingStreak:
            return [.size(.full), .size(.two)]
        case .weekComparison, .mediaVsText, .originalVsReplies, .followSplit:
            return [.size(.two), .size(.full)]
        default:
            // Every stat tile.
            return [.size(.one), .size(.two)]
        }
    }
    
    /// True when resizing would actually change something at this column count.
    func canResize(columns: Int) -> Bool {
        Set(allowedSizes.map { "\($0.width.columns(in: columns))x\($0.height)" }).count > 1
    }
    
    // Used for the drag preview.
    var title: String {
        switch self {
        case .postHighlights: return "Posts"
        case .followerChart: return "Followers"
        case .followerGoal: return "Followers Goal"
        case .postingStreak: return "Posting Streak"
        case .likes: return "Likes"
        case .reposts: return "Reposts"
        case .replies: return "Replies"
        case .views: return "Views"
        case .bookmarks: return "Saves"
        case .quotes: return "Quotes"
        case .postCount: return "Posts"
        case .followerRatio: return "Follower Ratio"
        case .followers: return "Followers Count"
        case .following: return "Following"
        case .followerGrowth: return "Weekly Growth"
        case .avgLikes: return "Avg Likes"
        case .avgViews: return "Avg Views"
        case .avgReposts: return "Avg Reposts"
        case .avgReplies: return "Avg Replies"
        case .avgQuotes: return "Avg Quotes"
        case .avgBookmarks: return "Avg Saves"
        case .engagementRate: return "Engagement Rate"
        case .lastPost: return "Last Post"
        case .totalPosts: return "All-Time Posts"
        case .weekComparison: return "Vs Last Period"
        case .mediaVsText: return "Media vs Text"
        case .engagementMix: return "Engagement Mix"
        case .originalVsReplies: return "Original vs Replies"
        case .followSplit: return "Followers vs Following"
        }
    }
    
    /// Name shown in the Add Tile sheet. A few tiles share a short title on the dashboard
    /// ("Posts"), so those are spelled out here.
    var pickerTitle: String {
        switch self {
        case .postHighlights: return "Post Highlights"
        case .postCount: return "Post Count"
        case .followerChart: return "Follower Chart"
        default: return title
        }
    }
    
    /// One line about what the tile shows, for the Add Tile sheet.
    var summaryText: String {
        switch self {
        case .postHighlights: return "Your top and lowest posts of the week"
        case .followerChart: return "Followers over time, day by day"
        case .followerGoal: return "Progress toward your follower goal (the next milestone on other accounts)"
        case .postingStreak: return "How many days in a row you've posted"
        case .likes: return "Likes on your posts, last 7 days"
        case .reposts: return "Reposts of your posts, last 7 days"
        case .replies: return "Replies people left on your posts"
        case .views: return "Views on your posts, last 7 days"
        case .bookmarks: return "Saves on your posts, last 7 days"
        case .quotes: return "Quote posts of your posts, last 7 days"
        case .postCount: return "How many posts you made, last 7 days"
        case .followerRatio: return "Followers compared to following"
        case .followers: return "Your exact follower count and this week's change"
        case .following: return "How many accounts you follow"
        case .followerGrowth: return "Follower change this week, as a percentage"
        case .avgLikes: return "Average likes per post, last 7 days"
        case .avgViews: return "Average views per post, last 7 days"
        case .avgReposts: return "Average reposts per post, last 7 days"
        case .avgReplies: return "Average replies per post, last 7 days"
        case .avgQuotes: return "Average quote posts per post, last 7 days"
        case .avgBookmarks: return "Average saves per post, last 7 days"
        case .engagementRate: return "Interactions as a share of views"
        case .lastPost: return "How long it's been since you posted"
        case .totalPosts: return "Every post on the account"
        case .weekComparison: return "Posts and likes against the period before (week, month, quarter or year)"
        case .mediaVsText: return "Average likes on posts with media vs text only"
        case .engagementMix: return "How your interactions split between likes, reposts, replies, quotes and saves"
        case .originalVsReplies: return "Your original posts against your replies, as a split bar"
        case .followSplit: return "Your followers against the accounts you follow, as a split bar"
        }
    }
    
    var symbol: String {
        switch self {
        case .postHighlights: return "flame.fill"
        case .followerChart: return "chart.bar.fill"
        case .followerGoal: return "flag.checkered"
        case .postingStreak: return "calendar.badge.checkmark"
        case .likes: return "heart.fill"
        case .reposts: return "arrow.2.squarepath"
        case .replies: return "bubble.left.fill"
        case .views: return "eye.fill"
        case .bookmarks: return "bookmark.fill"
        case .quotes: return "quote.bubble.fill"
        case .postCount: return "text.bubble.fill"
        case .followerRatio: return "person.2.fill"
        case .followers: return "person.fill"
        case .following: return "person.fill.checkmark"
        case .followerGrowth: return "chart.line.uptrend.xyaxis"
        case .avgLikes: return "heart.text.square.fill"
        case .avgViews: return "eye.circle.fill"
        case .avgReposts: return "arrow.2.circlepath.circle.fill"
        case .avgReplies: return "bubble.left.circle.fill"
        case .avgQuotes: return "text.quote"
        case .avgBookmarks: return "bookmark.circle.fill"
        case .engagementRate: return "percent"
        case .lastPost: return "clock.fill"
        case .totalPosts: return "tray.full.fill"
        case .weekComparison: return "arrow.left.arrow.right"
        case .mediaVsText: return "photo.on.rectangle.angled"
        case .engagementMix: return "chart.pie.fill"
        case .originalVsReplies: return "bubble.left.and.bubble.right.fill"
        case .followSplit: return "person.2.fill"
        }
    }
    
    var tint: Color {
        switch self {
        case .postHighlights: return .teal
        case .followerChart: return .blue
        case .followerGoal: return .indigo
        case .postingStreak: return .green
        case .likes: return .pink
        case .reposts: return .green
        case .replies: return .blue
        case .views: return .gray
        case .bookmarks: return .orange
        case .quotes: return .purple
        case .postCount: return .indigo
        case .followerRatio: return .indigo
        case .followers: return .blue
        case .following: return .teal
        case .followerGrowth: return .green
        case .avgLikes: return .pink
        case .avgViews: return .gray
        case .avgReposts: return .green
        case .avgReplies: return .blue
        case .avgQuotes: return .purple
        case .avgBookmarks: return .orange
        case .engagementRate: return .orange
        case .lastPost: return .mint
        case .totalPosts: return .brown
        case .weekComparison: return .teal
        case .mediaVsText: return .cyan
        case .engagementMix: return .purple
        case .originalVsReplies: return .indigo
        case .followSplit: return .blue
        }
    }
}

// MARK: - Layout model

struct DashboardItem: Codable, Equatable {
    var kind: DashboardTileKind
    var size: DashboardTileSize
    
    init(_ kind: DashboardTileKind, size: DashboardTileSize? = nil) {
        self.kind = kind
        self.size = size ?? kind.allowedSizes[0]
    }
}

/// A tile with its resolved spot on the grid.
struct DashboardPackedTile: Identifiable, Equatable {
    let kind: DashboardTileKind
    let row: Int
    let col: Int
    let colSpan: Int
    let rowSpan: Int
    
    var id: DashboardTileKind { kind }
}

/// A dashboard is just an ordered list of tiles, each with a size. Where they land is worked
/// out from the column count, so there is never a half-valid arrangement to repair. The store
/// keeps a single one, used at every column count.
struct DashboardLayout: Codable, Equatable {
    var items: [DashboardItem]
    
    enum CodingKeys: String, CodingKey { case items }
    
    /// The default tiles and their order. The rest are hidden until added from the Add Tile
    /// sheet. One arrangement serves both column counts; it is written so that it packs
    /// without holes at 4 columns and reads as a clean stack at 2.
    ///
    /// 4 columns (landscape), top to bottom:
    ///   Followers (2x2)  | Followers Goal
    ///                    | Follower Ratio, Weekly Growth
    ///   Engagement Mix (2x2) | Likes, Reposts / Replies, Quotes
    ///   Saves, Views | Engagement
    ///   Posting Streak | Original vs Replies
    ///   Posts
    ///
    /// 2 columns (portrait): the same order, with every wide tile full width and the 1x1
    /// stat tiles in pairs.
    static func makeDefault() -> DashboardLayout {
        DashboardLayout(items: [
            DashboardItem(.followerChart, size: .size(.two, 2)),
            DashboardItem(.followerGoal, size: .size(.two)),
            DashboardItem(.followerRatio, size: .size(.one)),
            DashboardItem(.followerGrowth, size: .size(.one)),
            DashboardItem(.engagementMix, size: .size(.two, 2)),
            DashboardItem(.likes, size: .size(.one)),
            DashboardItem(.reposts, size: .size(.one)),
            DashboardItem(.replies, size: .size(.one)),
            DashboardItem(.quotes, size: .size(.one)),
            DashboardItem(.bookmarks, size: .size(.one)),
            DashboardItem(.views, size: .size(.one)),
            DashboardItem(.engagementRate, size: .size(.two)),
            DashboardItem(.postingStreak, size: .size(.two)),
            DashboardItem(.originalVsReplies, size: .size(.two)),
            DashboardItem(.postHighlights)
        ])
    }
    
    /// Cleans up a saved layout: drops repeats and resets a size that is no longer allowed.
    /// A tile that isn't in the layout stays out, since the person may have removed it on
    /// purpose; the Add Tile sheet is how it comes back.
    func normalized() -> DashboardLayout {
        var seen = Set<DashboardTileKind>()
        var cleaned: [DashboardItem] = []
        for var item in items {
            guard seen.insert(item.kind).inserted else { continue }
            if !item.kind.allowedSizes.contains(item.size) {
                item.size = item.kind.allowedSizes[0]
            }
            cleaned.append(item)
        }
        return DashboardLayout(items: cleaned)
    }
    
    func contains(_ kind: DashboardTileKind) -> Bool {
        items.contains { $0.kind == kind }
    }
    
    func removing(_ kind: DashboardTileKind) -> DashboardLayout {
        DashboardLayout(items: items.filter { $0.kind != kind })
    }
    
    /// Adds a tile at its default size, at the end. Does nothing if it's already there.
    func adding(_ kind: DashboardTileKind) -> DashboardLayout {
        guard !contains(kind) else { return self }
        return DashboardLayout(items: items + [DashboardItem(kind)])
    }
    
    var isValid: Bool {
        guard items.count == DashboardTileKind.allCases.count,
              Set(items.map(\.kind)).count == items.count else { return false }
        return items.allSatisfy { $0.kind.allowedSizes.contains($0.size) }
    }
    
    // MARK: Packing
    
    /// Places tiles in order. Each tile takes the first spot that fits, scanning left to
    /// right and top to bottom, so a short tile slides in beside (or under) a tall one
    /// instead of leaving a hole. Full-width text tiles (`hasIntrinsicHeight`) start below
    /// everything before them, and nothing after them flows back above.
    func packed(columns: Int, isIncluded: (DashboardTileKind) -> Bool) -> [DashboardPackedTile] {
        var occupied: [[Bool]] = []
        var floor = 0
        var usedRows = 0
        var result: [DashboardPackedTile] = []
        
        for item in items where isIncluded(item.kind) {
            let width = min(columns, item.size.width.columns(in: columns))
            let height = max(1, item.size.height)
            let isDivider = item.kind.hasIntrinsicHeight
            
            var row = isDivider ? max(floor, usedRows) : floor
            var foundCol: Int?
            
            while foundCol == nil {
                while occupied.count < row + height {
                    occupied.append(Array(repeating: false, count: columns))
                }
                for col in 0...(columns - width) {
                    var fits = true
                    for r in row..<(row + height) {
                        for c in col..<(col + width) where occupied[r][c] { fits = false }
                    }
                    if fits { foundCol = col; break }
                }
                if foundCol == nil { row += 1 }
            }
            
            let col = foundCol ?? 0
            for r in row..<(row + height) {
                for c in col..<(col + width) { occupied[r][c] = true }
            }
            result.append(DashboardPackedTile(kind: item.kind, row: row, col: col, colSpan: width, rowSpan: height))
            usedRows = max(usedRows, row + height)
            if isDivider { floor = row + height }
        }
        return result
    }
    
    // MARK: Editing
    
    /// Drops `kind` onto `target`: it takes the target's place in the order, so moving
    /// forward lands it after the target and moving back lands it before.
    func moved(_ kind: DashboardTileKind, onto target: DashboardTileKind) -> DashboardLayout {
        guard kind != target,
              let from = items.firstIndex(where: { $0.kind == kind }),
              let to = items.firstIndex(where: { $0.kind == target }) else { return self }
        var copy = items
        let item = copy.remove(at: from)
        copy.insert(item, at: min(to, copy.count))
        return DashboardLayout(items: copy)
    }
    
    func movedToEnd(_ kind: DashboardTileKind) -> DashboardLayout {
        guard let from = items.firstIndex(where: { $0.kind == kind }) else { return self }
        var copy = items
        copy.append(copy.remove(at: from))
        return DashboardLayout(items: copy)
    }
    
    /// Switches to the next size that looks different at this column count.
    func resized(_ kind: DashboardTileKind, columns: Int) -> DashboardLayout {
        guard let index = items.firstIndex(where: { $0.kind == kind }) else { return self }
        let sizes = kind.allowedSizes
        let current = items[index].size
        guard let at = sizes.firstIndex(of: current), sizes.count > 1 else { return self }
        
        func resolved(_ s: DashboardTileSize) -> String { "\(s.width.columns(in: columns))x\(s.height)" }
        
        for step in 1..<sizes.count {
            let candidate = sizes[(at + step) % sizes.count]
            if resolved(candidate) != resolved(current) {
                var copy = items
                copy[index].size = candidate
                return DashboardLayout(items: copy)
            }
        }
        return self
    }
}

/// Lets a saved layout load even if it mentions a tile that no longer exists: the unknown
/// tile is skipped and everything else is kept.
extension DashboardLayout {
    private struct Skipped: Decodable {}
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var list = try container.nestedUnkeyedContainer(forKey: .items)
        var decoded: [DashboardItem] = []
        while !list.isAtEnd {
            if let item = try? list.decode(DashboardItem.self) {
                decoded.append(item)
            } else {
                // A failed decode doesn't move past the element, so step over it.
                _ = try? list.decode(Skipped.self)
            }
        }
        self.init(items: decoded)
    }
}

// MARK: - Device policy

/// Decides which layout a screen gets, from what the device is rather than from a model list.
///
/// - iPhone: always the 2 column (portrait) layout, even when turned sideways.
/// - iPad: always the 4 column (landscape) layout, even held in portrait, unless the window
///   is too narrow for it (Split View, Slide Over).
/// - iPad mini and an unfolded iPhone Duo: both. Portrait gets 2 columns, landscape gets 4.
///
/// Model identifiers go stale with every new device (and the Simulator reports "arm64"), so
/// this uses the interface idiom plus sizes, which keep working for hardware that doesn't
/// exist yet.
@MainActor
enum DashboardDevice {
    /// Short side of the physical screen in points. iPad mini is 744; every other iPad is 810+.
    private static func screenShortSide(fallback: CGSize) -> CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let bounds = scene?.screen.bounds.size ?? fallback
        return min(bounds.width, bounds.height)
    }
    
    /// iPads below this short side count as "mini".
    private static let miniShortSideLimit: CGFloat = 780
    /// A phone window whose short side is at least this wide is an unfolded foldable, not a
    /// regular iPhone (the biggest of those is about 440).
    private static let foldableShortSideMinimum: CGFloat = 500
    /// Narrowest window that still gets 4 columns on a regular iPad.
    private static let minimumWideWidth: CGFloat = 600
    
    /// `size` is the size of the area the dashboard is drawn in.
    static func columns(for size: CGSize) -> Int {
        guard size.width > 0, size.height > 0 else { return 2 }
        let followsOrientation = size.width > size.height ? 4 : 2
        
        if UIDevice.current.userInterfaceIdiom == .pad {
            if screenShortSide(fallback: size) < miniShortSideLimit { return followsOrientation }
            return size.width >= minimumWideWidth ? 4 : 2
        }
        
        // Phone idiom. Measuring the window rather than the screen means an iPhone Duo
        // switches by itself when it is folded, unfolded or running in split view.
        if min(size.width, size.height) >= foldableShortSideMinimum { return followsOrientation }
        return 2
    }
}

// MARK: - Store

/// Holds the one saved dashboard layout. Portrait and landscape share it: one order and one
/// set of sizes, packed at whatever column count the screen has (see `DashboardDevice`).
///
/// Methods that used to pick a layout by column count still take `columns:` so existing
/// callers keep compiling. Only `resize` uses it (to skip sizes that look identical at that
/// column count); everywhere else it is ignored.
@MainActor
@Observable
final class DashboardLayoutStore {
    static let shared = DashboardLayoutStore()
    
    private(set) var current: DashboardLayout
    
    private static let key = "xtra.dashboardLayout.v4"
    
    private init() {
        // Earlier versions kept a layout per column count, or a different shape entirely.
        // None of them are converted: everyone starts from the default.
        let defaults = UserDefaults.standard
        for old in ["xtra.dashboardLayout.v1.2", "xtra.dashboardLayout.v1.4", "xtra.dashboardLayout.v2",
                    "xtra.dashboardLayout.v3.0", "xtra.dashboardLayout.v3.2", "xtra.dashboardLayout.v3.4",
                    "xtra.dashboardLayout.combined"] {
            defaults.removeObject(forKey: old)
        }
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(DashboardLayout.self, from: data) {
            current = saved.normalized()
        } else {
            current = .makeDefault()
        }
    }
    
    func layout(columns _: Int) -> DashboardLayout {
        current
    }
    
    func move(_ kind: DashboardTileKind, onto target: DashboardTileKind, columns _: Int) {
        set(current.moved(kind, onto: target))
    }
    
    func moveToEnd(_ kind: DashboardTileKind, columns _: Int) {
        set(current.movedToEnd(kind))
    }
    
    func resize(_ kind: DashboardTileKind, columns: Int) {
        set(current.resized(kind, columns: columns))
    }
    
    /// Tiles that aren't on the dashboard right now, in their usual order.
    func hiddenKinds(columns _: Int) -> [DashboardTileKind] {
        DashboardTileKind.allCases.filter { !current.contains($0) }
    }
    
    func add(_ kind: DashboardTileKind) {
        set(current.adding(kind))
    }
    
    func remove(_ kind: DashboardTileKind) {
        set(current.removing(kind))
    }
    
    /// Puts the layout back to the default arrangement and tiles.
    func reset(columns _: Int) {
        set(.makeDefault())
    }
    
    private func set(_ new: DashboardLayout) {
        current = new
        if let data = try? JSONEncoder().encode(new) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

// MARK: - Grid layout

nonisolated struct DashboardCell: Sendable {
    var row: Int = 0
    var col: Int = 0
    var colSpan: Int = 1
    var rowSpan: Int = 1
    var hasIntrinsicHeight: Bool = false
}

nonisolated struct DashboardCellKey: LayoutValueKey {
    static let defaultValue = DashboardCell()
}

/// Places subviews on a column grid with one shared row height (the "unit"). A tile that
/// spans two rows is exactly two units plus the gap, so tall and short tiles always line
/// up with each other and nothing is stretched to match a neighbor.
///
/// The unit is the tallest any 1-row tile wants to be, so nothing is clipped at large text
/// sizes. Rows holding a text-driven tile are the exception and use that tile's own height.
struct DashboardGridLayout: Layout {
    var columns: Int
    var spacing: CGFloat = 12
    /// When true (the 2 column layout) each row is only as tall as the tallest 1-row tile in
    /// it needs, so a stat tile isn't padded out to match a taller card elsewhere. When false
    /// (4 columns) every 1-row tile shares one row height so tall tiles line up beside
    /// stacks of short ones.
    var compactRows: Bool = false
    
    private struct Metrics {
        var rowY: [CGFloat] = []
        var rowHeight: [CGFloat] = []
        var total: CGFloat = 0
    }
    
    private struct Entry {
        var cell: DashboardCell
        var ideal: CGFloat
    }
    
    private func columnWidth(for width: CGFloat) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }
    
    private func tileWidth(span: Int, columnWidth: CGFloat) -> CGFloat {
        columnWidth * CGFloat(span) + spacing * CGFloat(span - 1)
    }
    
    /// One shared row height, so nothing is clipped at large text sizes.
    private func sharedUnitHeights(_ entries: [Entry], rowCount: Int) -> [CGFloat] {
        var unit: CGFloat = 0
        var intrinsic: [Int: CGFloat] = [:]
        
        for entry in entries {
            if entry.cell.hasIntrinsicHeight {
                intrinsic[entry.cell.row] = max(intrinsic[entry.cell.row] ?? 0, entry.ideal)
            } else {
                let rows = CGFloat(entry.cell.rowSpan)
                unit = max(unit, (entry.ideal - spacing * (rows - 1)) / rows)
            }
        }
        unit = max(unit, 72)
        return (0..<rowCount).map { intrinsic[$0] ?? unit }
    }
    
    /// Each row is as tall as its tallest 1-row tile wants. Tiles spanning several rows get
    /// at least their natural height, and at least `rows x reference` (the smallest 1-row
    /// tile), so a 3 row tile is still visibly taller than a 2 row one. Any shortfall is
    /// spread across the rows they cover.
    private func compactHeights(_ entries: [Entry], rowCount: Int) -> [CGFloat] {
        var heights = Array(repeating: CGFloat(0), count: rowCount)
        var singles: [CGFloat] = []
        
        for entry in entries where entry.cell.rowSpan == 1 {
            heights[entry.cell.row] = max(heights[entry.cell.row], entry.ideal)
            if !entry.cell.hasIntrinsicHeight { singles.append(entry.ideal) }
        }
        let reference = max(singles.min() ?? 72, 72)
        
        let tall = entries
            .filter { $0.cell.rowSpan > 1 }
            .sorted { $0.cell.rowSpan < $1.cell.rowSpan }
        for entry in tall {
            let n = CGFloat(entry.cell.rowSpan)
            let range = entry.cell.row..<(entry.cell.row + entry.cell.rowSpan)
            let needed = max(entry.ideal, n * reference + spacing * (n - 1))
            let current = range.reduce(CGFloat(0)) { $0 + heights[$1] } + spacing * (n - 1)
            if current < needed {
                let extra = (needed - current) / n
                for r in range { heights[r] += extra }
            }
        }
        return heights
    }
    
    private func metrics(width: CGFloat, subviews: Subviews) -> Metrics {
        let colWidth = columnWidth(for: width)
        var rowCount = 0
        var entries: [Entry] = []
        
        for subview in subviews {
            let cell = subview[DashboardCellKey.self]
            rowCount = max(rowCount, cell.row + cell.rowSpan)
            let w = tileWidth(span: cell.colSpan, columnWidth: colWidth)
            let ideal = subview.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
            entries.append(Entry(cell: cell, ideal: ideal))
        }
        
        let heights = compactRows
            ? compactHeights(entries, rowCount: rowCount)
            : sharedUnitHeights(entries, rowCount: rowCount)
        
        var metrics = Metrics()
        var y: CGFloat = 0
        for height in heights {
            metrics.rowY.append(y)
            metrics.rowHeight.append(height)
            y += height + spacing
        }
        metrics.total = rowCount == 0 ? 0 : y - spacing
        return metrics
    }
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 390
        return CGSize(width: width, height: metrics(width: width, subviews: subviews).total)
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = metrics(width: bounds.width, subviews: subviews)
        let colWidth = columnWidth(for: bounds.width)
        
        for subview in subviews {
            let cell = subview[DashboardCellKey.self]
            let last = cell.row + cell.rowSpan - 1
            guard cell.row < m.rowY.count, last < m.rowY.count else { continue }
            
            let w = tileWidth(span: cell.colSpan, columnWidth: colWidth)
            let h = m.rowY[last] + m.rowHeight[last] - m.rowY[cell.row]
            subview.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(cell.col) * (colWidth + spacing),
                    y: bounds.minY + m.rowY[cell.row]
                ),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: w, height: h)
            )
        }
    }
}

// MARK: - Compact density

private struct DashboardCompactKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True in the 2 column layout. Tiles use tighter padding and spacing there so they
    /// don't read as tall, mostly empty boxes.
    var dashboardCompact: Bool {
        get { self[DashboardCompactKey.self] }
        set { self[DashboardCompactKey.self] = newValue }
    }
}

/// What the long-press menu can do with a tile's picture.
enum TileExportAction: CaseIterable {
    case copy, saveToPhotos, saveToFiles, viewMore
    
    var title: String {
        switch self {
        case .copy: return "Copy"
        case .saveToPhotos: return "Save to Photos"
        case .saveToFiles: return "Save to Files"
        case .viewMore: return "View More"
        }
    }
    
    var symbol: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .saveToPhotos: return "photo.badge.arrow.down"
        case .saveToFiles: return "folder"
        case .viewMore: return "ellipsis"
        }
    }
}

/// Remembers where each tile is on screen. A plain class (not observable) so updating it
/// while scrolling doesn't redraw the dashboard.
final class TileFrameStore {
    var frames: [DashboardTileKind: CGRect] = [:]
}

private struct ExportingTileKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True only while a tile is drawn for Export Tile. `ImageRenderer` can't draw controls
    /// backed by UIKit (segmented pickers, scroll views, progress bars); they come out as a
    /// yellow "no" sign. Tiles check this and draw a plain stand-in instead.
    var isExportingTile: Bool {
        get { self[ExportingTileKey.self] }
        set { self[ExportingTileKey.self] = newValue }
    }
}

// MARK: - Grid view

/// Lays the tiles out from a `DashboardLayout`. In edit mode every tile can be dragged onto
/// another tile to take its place, resized with the glass corner handle, or dropped on the strip
/// at the bottom to go last.
struct DashboardGrid<Content: View>: View {
    let columns: Int
    let layout: DashboardLayout
    let isEditing: Bool
    let isAvailable: (DashboardTileKind) -> Bool
    let onMove: (DashboardTileKind, DashboardTileKind) -> Void
    let onMoveToEnd: (DashboardTileKind) -> Void
    let onResize: (DashboardTileKind) -> Void
    let onRemove: (DashboardTileKind) -> Void
    /// Long-press menu. Both are optional; a nil one leaves its item out.
    let onEditDashboard: (() -> Void)?
    /// Gets the tile and where it is on screen right now (window coordinates), so the size
    /// is `frame.size` and the share sheet can point at the tile.
    let onExport: ((DashboardTileKind, CGRect, TileExportAction) -> Void)?
    let content: (DashboardTileKind) -> Content
    
    @State private var targetedID: String?
    @State private var tileFrames = TileFrameStore()
    
    private static var endZoneID: String { "end-zone" }
    
    init(
        columns: Int,
        layout: DashboardLayout,
        isEditing: Bool,
        isAvailable: @escaping (DashboardTileKind) -> Bool,
        onMove: @escaping (DashboardTileKind, DashboardTileKind) -> Void,
        onMoveToEnd: @escaping (DashboardTileKind) -> Void,
        onResize: @escaping (DashboardTileKind) -> Void,
        onRemove: @escaping (DashboardTileKind) -> Void,
        onEditDashboard: (() -> Void)? = nil,
        onExport: ((DashboardTileKind, CGRect, TileExportAction) -> Void)? = nil,
        @ViewBuilder content: @escaping (DashboardTileKind) -> Content
    ) {
        self.columns = columns
        self.layout = layout
        self.isEditing = isEditing
        self.isAvailable = isAvailable
        self.onMove = onMove
        self.onMoveToEnd = onMoveToEnd
        self.onResize = onResize
        self.onRemove = onRemove
        self.onEditDashboard = onEditDashboard
        self.onExport = onExport
        self.content = content
    }
    
    var body: some View {
        // Tiles that don't apply right now stay in the layout, shown dimmed while editing
        // and left out (no gap) otherwise.
        let tiles = layout.packed(columns: columns) { isEditing || isAvailable($0) }
        
        VStack(spacing: 12) {
            if tiles.isEmpty {
                emptyState
            } else {
                DashboardGridLayout(columns: columns, compactRows: columns <= 2) {
                    ForEach(tiles) { packed in
                        tile(packed)
                            .layoutValue(
                                key: DashboardCellKey.self,
                                value: DashboardCell(
                                    row: packed.row,
                                    col: packed.col,
                                    colSpan: packed.colSpan,
                                    rowSpan: packed.rowSpan,
                                    hasIntrinsicHeight: packed.kind.hasIntrinsicHeight
                                )
                            )
                    }
                }
                .animation(.snappy(duration: 0.3), value: tiles)
                .environment(\.dashboardCompact, columns <= 2)
                
                if isEditing {
                    endZone
                }
            }
        }
        .animation(.snappy(duration: 0.3), value: isEditing)
    }
    
    // MARK: Pieces
    
    private func tile(_ packed: DashboardPackedTile) -> some View {
        let kind = packed.kind
        let id = "tile-\(kind.rawValue)"
        let isTargeted = targetedID == id
        
        return content(kind)
            // Same view identity in and out of edit mode, so chart ranges etc. survive.
            .allowsHitTesting(!isEditing)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                // Kept in a plain object so scrolling doesn't re-render the grid.
                tileFrames.frames[kind] = frame
            }
            .contextMenu {
                if !isEditing {
                    if let onEditDashboard {
                        Button {
                            onEditDashboard()
                        } label: {
                            Label("Edit Dashboard", systemImage: "square.grid.2x2")
                        }
                    }
                    if let onExport {
                        Button {
                            onExport(kind, tileFrames.frames[kind] ?? .zero, .viewMore)
                        } label: {
                            Label("Export Tile", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .opacity(isEditing && !isAvailable(kind) ? 0.4 : 1)
            .overlay {
                if isEditing {
                    Color.clear
                        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay {
                            // Only shows while another tile is dragged over this one.
                            if isTargeted {
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 3)
                            }
                        }
                        .draggable(kind.rawValue) {
                            dragPreview(kind)
                        }
                        .dropDestination(for: String.self) { items, _ in
                            handleDrop(items, onto: kind)
                        } isTargeted: { hovering in
                            setTarget(id, hovering)
                        }
                        .accessibilityLabel("\(kind.title) tile")
                        .accessibilityHint("Drag to rearrange")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isEditing && kind.canResize(columns: columns) {
                    Button {
                        onResize(kind)
                    } label: {
                        GlassResizeHandle()
                    }
                    .buttonStyle(.plain)
                    // Concentric with the tile's 20pt corner, so the ring wraps around it.
                    .offset(x: 11, y: 11)
                    .transition(.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
                    .accessibilityLabel("Resize \(kind.title)")
                }
            }
            .overlay(alignment: .topLeading) {
                if isEditing {
                    // Sits on the corner, half outside the tile, so it never covers the title.
                    Button {
                        onRemove(kind)
                    } label: {
                        GlassRemoveBadge()
                    }
                    .buttonStyle(.plain)
                    .offset(x: -8, y: -8)
                    .transition(.scale(scale: 0.6, anchor: .topLeading).combined(with: .opacity))
                    .accessibilityLabel("Remove \(kind.title)")
                }
            }
    }
    
    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.dashed")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("No tiles on your dashboard")
                .font(.headline)
            Text(isEditing ? "Tap + to add some." : "Tap Edit below, then + to add tiles.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
    
    private var endZone: some View {
        let isTargeted = targetedID == Self.endZoneID
        
        return RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(isTargeted ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.06))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        isTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                        style: StrokeStyle(lineWidth: isTargeted ? 3 : 1, dash: [4, 4])
                    )
            }
            .frame(height: 52)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .dropDestination(for: String.self) { items, _ in
                targetedID = nil
                guard let raw = items.first, let kind = DashboardTileKind(rawValue: raw) else { return false }
                onMoveToEnd(kind)
                return true
            } isTargeted: { hovering in
                setTarget(Self.endZoneID, hovering)
            }
            .accessibilityHidden(true)
    }
    
    private func dragPreview(_ kind: DashboardTileKind) -> some View {
        Label(kind.title, systemImage: kind.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(kind.tint)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
    }
    
    private func setTarget(_ id: String, _ hovering: Bool) {
        if hovering {
            targetedID = id
        } else if targetedID == id {
            targetedID = nil
        }
    }
    
    private func handleDrop(_ items: [String], onto target: DashboardTileKind) -> Bool {
        targetedID = nil
        guard let raw = items.first, let kind = DashboardTileKind(rawValue: raw) else { return false }
        onMove(kind, target)
        return true
    }
}

// MARK: - Edit mode glass controls

/// The round remove button on a tile's top-left corner (Liquid Glass, iOS 26).
private struct GlassRemoveBadge: View {
    var body: some View {
        Image(systemName: "minus")
            .font(.system(size: 13, weight: .heavy))
            .foregroundStyle(.primary)
            .frame(width: 30, height: 30)
            .glassEffect(.regular.interactive(), in: Circle())
            .contentShape(Circle())
    }
}

/// The resize handle on a tile's bottom-right corner: a plain glass quarter-ring (a quarter
/// of a circle with the middle cut out) that wraps the corner, with no icon.
private struct GlassResizeHandle: View {
    var body: some View {
        Color.clear
            .frame(width: 38, height: 38)
            .glassEffect(.regular.interactive(), in: QuarterRing())
            .contentShape(Rectangle())
    }
}

/// A quarter of a ring in the bottom-right of its frame, centered on the frame's top-left
/// (inset by half the thickness) and with rounded ends. Sits concentric with a tile's corner.
private struct QuarterRing: Shape {
    func path(in rect: CGRect) -> Path {
        let thickness: CGFloat = 14
        let c = thickness / 2                 // end cap radius
        let outer = min(rect.width, rect.height) - c
        let inner = outer - thickness
        let mid = (outer + inner) / 2
        let k: CGFloat = 0.5523               // quarter-circle Bézier constant
        let o = CGPoint(x: rect.minX + c, y: rect.minY + c)  // center of the ring
        
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x, y: o.y + y) }
        
        var path = Path()
        // Outer edge: right end to bottom end.
        path.move(to: p(outer, 0))
        path.addCurve(to: p(0, outer), control1: p(outer, k * outer), control2: p(k * outer, outer))
        // Rounded bottom end.
        path.addCurve(to: p(-c, mid), control1: p(-k * c, outer), control2: p(-c, mid + k * c))
        path.addCurve(to: p(0, inner), control1: p(-c, mid - k * c), control2: p(-k * c, inner))
        // Inner edge: bottom end back to right end.
        path.addCurve(to: p(inner, 0), control1: p(k * inner, inner), control2: p(inner, k * inner))
        // Rounded right end.
        path.addCurve(to: p(mid, -c), control1: p(inner, -k * c), control2: p(mid - k * c, -c))
        path.addCurve(to: p(outer, 0), control1: p(mid + k * c, -c), control2: p(outer, -k * c))
        path.closeSubpath()
        return path
    }
}

// MARK: - Add Tile sheet

/// Lists the tiles that aren't on the dashboard, grouped by topic, and adds the one that's
/// tapped. It stays open so several can be added in a row.
struct AddDashboardTileSheet: View {
    let store: DashboardLayoutStore
    let columns: Int
    let isAvailable: (DashboardTileKind) -> Bool
    
    @Environment(\.dismiss) private var dismiss
    
    /// The sections, in the order they appear, with the tiles in each (also in order).
    private static let groups: [(title: String, kinds: [DashboardTileKind])] = [
        ("Followers", [.followerChart, .followers, .followerGrowth, .followerGoal,
                       .following, .followerRatio, .followSplit]),
        ("Posting", [.postHighlights, .postCount, .totalPosts, .lastPost,
                     .postingStreak, .originalVsReplies, .weekComparison]),
        ("Engagement", [.views, .likes, .reposts, .replies, .quotes, .bookmarks,
                        .engagementRate, .engagementMix]),
        ("Averages per Post", [.avgViews, .avgLikes, .avgReposts, .avgReplies,
                               .avgQuotes, .avgBookmarks, .mediaVsText])
    ]
    
    var body: some View {
        let hidden = store.hiddenKinds(columns: columns)
        
        NavigationStack {
            List {
                if hidden.isEmpty {
                    ContentUnavailableView(
                        "Everything's on your dashboard",
                        systemImage: "checkmark.circle",
                        description: Text("Remove a tile with the minus button to see it here.")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(Self.groups, id: \.title) { group in
                        let kinds = group.kinds.filter(hidden.contains)
                        if !kinds.isEmpty {
                            Section(group.title) {
                                ForEach(kinds, id: \.self) { row($0) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add Tile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
    
    private func row(_ kind: DashboardTileKind) -> some View {
        let available = isAvailable(kind)
        
        return Button {
            withAnimation(.snappy(duration: 0.25)) {
                store.add(kind)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: kind.symbol)
                    .font(.title3)
                    .foregroundStyle(kind.tint)
                    .frame(width: 32)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.pickerTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(available ? kind.summaryText : "Only shows for your main account")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer(minLength: 8)
                
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(available ? Color.accentColor : Color.secondary.opacity(0.4))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityLabel("Add \(kind.pickerTitle)")
    }
}
