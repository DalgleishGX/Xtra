import SwiftUI

// ⚠️ Target membership: Xtra (app) ONLY.
//
// Post Review, recoded from Twidget's published-post review.
// The app owns every figure on screen. A cloud model writes the analysis,
// suggestions, and optional question, using Twidget's review instructions.

// MARK: - Evidence

/// Recorded performance for one post, computed from posts Xtra already stored.
struct TweetReviewEvidence: Equatable {
    let post: RealPostMetric
    /// Posts of the same kind used for the rank. At most ten, from the past 30 days.
    let rankingPool: [RealPostMetric]
    let peers: [RealPostMetric]
    let observedAt: Date
    
    var interactions: Int {
        post.likes + post.replies + post.reposts + post.quotes
    }
    
    var isRanked: Bool { rankingPool.contains { $0.id == post.id } }
    
    /// 1 is the most views. Ties share a rank.
    var rank: Int? {
        guard isRanked else { return nil }
        return 1 + rankingPool.filter { $0.views > post.views }.count
    }
    
    var rankTotal: Int { isRanked ? rankingPool.count : 0 }
    
    /// Median views of similar posts. Needs at least three peers so one outlier isn't the baseline.
    var medianPeerViews: Int? {
        let views = peers.map(\.views).sorted()
        guard views.count >= 3 else { return nil }
        if views.count % 2 == 1 { return views[views.count / 2] }
        let lower = views[views.count / 2 - 1]
        let upper = views[views.count / 2]
        return lower + (upper - lower) / 2
    }
    
    /// A reply whose views clear 1.5× the median of similar replies.
    var isStandoutReply: Bool {
        guard post.countsAsReply, let median = medianPeerViews, median > 0 else { return false }
        return Double(post.views) >= Double(median) * 1.5
    }
    
    var snapshot: TweetReviewSnapshot {
        TweetReviewSnapshot(
            views: post.views,
            likes: post.likes,
            reposts: post.reposts,
            replies: post.replies,
            quotes: post.quotes,
            bookmarks: post.bookmarks,
            interactions: interactions,
            rank: rank,
            rankTotal: rankTotal,
            medianPeerViews: medianPeerViews,
            peerCount: peers.count,
            observedAt: observedAt
        )
    }
    
    /// Changes when the measurements a review was written against change.
    var fingerprint: String {
        [
            post.id,
            Self.textStamp(post.text),
            String(post.views),
            String(post.likes),
            String(post.reposts),
            String(post.replies),
            String(post.quotes),
            post.bookmarks.map(String.init) ?? "-",
            rank.map(String.init) ?? "-",
            String(rankTotal),
            medianPeerViews.map(String.init) ?? "-",
            String(peers.count)
        ].joined(separator: "|")
    }
    
    /// Posts from the past 30 days, newest first.
    static func libraryPosts(from posts: [RealPostMetric], now: Date = .now) -> [RealPostMetric] {
        let cutoff = now.addingTimeInterval(-Self.rankingWindow)
        var seen = Set<String>()
        return posts
            .filter { !$0.countsAsReply && $0.createdAt > cutoff && $0.createdAt <= now }
            .sorted { $0.createdAt > $1.createdAt }
            .filter { seen.insert($0.id).inserted }
    }
    
    static func build(subject: RealPostMetric, posts: [RealPostMetric], now: Date = .now) -> TweetReviewEvidence {
        TweetReviewEvidence(
            post: subject,
            rankingPool: rankingPool(subject: subject, posts: posts, now: now),
            peers: comparisonPeers(subject: subject, posts: posts, now: now),
            observedAt: now
        )
    }
    
    /// The ten newest original posts from the past 30 days. Older posts, and posts outside
    /// that ten, are not ranked. 1 is the most recorded views.
    private static func rankingPool(subject: RealPostMetric, posts: [RealPostMetric], now: Date) -> [RealPostMetric] {
        let cutoff = now.addingTimeInterval(-rankingWindow)
        var seen = Set<String>()
        let ordered = ([subject] + posts)
            .filter { post in
                !post.countsAsReply && post.createdAt > cutoff && post.createdAt <= now && post.views >= 0
            }
            .sorted { $0.createdAt > $1.createdAt }
        var pool: [RealPostMetric] = []
        for post in ordered where seen.insert(post.id).inserted {
            pool.append(post)
            if pool.count == 10 { break }
        }
        return pool
    }
    
    /// Same kind, same media, same quoting, and a similar age. The subject has to be at least a day old.
    private static func comparisonPeers(subject: RealPostMetric, posts: [RealPostMetric], now: Date) -> [RealPostMetric] {
        let subjectAge = now.timeIntervalSince(subject.createdAt)
        guard subjectAge >= day, subjectAge <= rankingWindow else { return [] }
        let hasMedia = subject.mediaURL != nil
        let hasQuote = subject.quote != nil
        var seen = Set<String>()
        return posts.filter { peer in
            guard peer.id != subject.id, seen.insert(peer.id).inserted else { return false }
            guard peer.countsAsReply == subject.countsAsReply else { return false }
            guard (peer.mediaURL != nil) == hasMedia, (peer.quote != nil) == hasQuote else { return false }
            let age = now.timeIntervalSince(peer.createdAt)
            guard age > 0, age <= rankingWindow else { return false }
            let ratio = subjectAge / age
            return ratio >= (1 / 1.5) && ratio <= 1.5
        }
    }
    
    static func textStamp(_ text: String) -> String {
        var hash: UInt64 = 5381
        for byte in text.utf8 {
            hash = hash &* 33 &+ UInt64(byte)
        }
        return String(hash)
    }
    
    static let rankingWindow: TimeInterval = 30 * 86_400
    static let day: TimeInterval = 86_400
}

/// The figures shown under a review. A saved review keeps the figures it was written against.
struct TweetReviewSnapshot: Equatable {
    var views: Int
    var likes: Int
    var reposts: Int
    var replies: Int
    var quotes: Int
    var bookmarks: Int?
    var interactions: Int
    var rank: Int?
    var rankTotal: Int
    var medianPeerViews: Int?
    var peerCount: Int
    var observedAt: Date
}

// MARK: - Saved reviews

struct TweetReviewSuggestion: Codable, Equatable {
    var action: String
    var reason: String
    var quote: String
}

struct StoredTweetReview: Codable, Equatable {
    var postID: String
    var handle: String
    var explanation: String
    var suggestions: [TweetReviewSuggestion]
    var cannotTell: String
    var question: String? = nil
    var panelIds: [String]? = nil
    var mediaInspected: Bool? = nil
    var providerName: String? = nil
    var reviewedAt: Date
    /// Last time the saved review was checked against current stats. Unchanged stats renew this
    /// without asking the model to write again.
    var checkedAt: Date
    var fingerprint: String
    var views: Int
    var likes: Int
    var reposts: Int
    var replies: Int
    var quotes: Int
    var bookmarks: Int?
    var interactions: Int
    var rank: Int?
    var rankTotal: Int
    var medianPeerViews: Int?
    var peerCount: Int
    
    var snapshot: TweetReviewSnapshot {
        TweetReviewSnapshot(
            views: views,
            likes: likes,
            reposts: reposts,
            replies: replies,
            quotes: quotes,
            bookmarks: bookmarks,
            interactions: interactions,
            rank: rank,
            rankTotal: rankTotal,
            medianPeerViews: medianPeerViews,
            peerCount: peerCount,
            observedAt: reviewedAt
        )
    }
}

private struct TweetReviewFile: Codable {
    var reviews: [String: StoredTweetReview] = [:]
    var failedAt: [String: Date] = [:]
    var failureMessages: [String: String]? = nil
}

@MainActor
enum TweetReviewStore {
    static func key(handle: String, postID: String) -> String {
        "\(handle.lowercased())|\(postID)"
    }
    
    static func review(handle: String, postID: String) -> StoredTweetReview? {
        load().reviews[key(handle: handle, postID: postID)]
    }
    
    static func failedAt(handle: String, postID: String) -> Date? {
        load().failedAt[key(handle: handle, postID: postID)]
    }
    
    static func failureMessage(handle: String, postID: String) -> String? {
        load().failureMessages?[key(handle: handle, postID: postID)]
    }
    
    static func save(_ review: StoredTweetReview) {
        var file = load()
        let id = key(handle: review.handle, postID: review.postID)
        file.reviews[id] = review
        file.failedAt[id] = nil
        file.failureMessages?[id] = nil
        prune(&file)
        write(file)
    }
    
    static func markChecked(handle: String, postID: String, at date: Date = .now) {
        var file = load()
        let id = key(handle: handle, postID: postID)
        guard var review = file.reviews[id] else { return }
        review.checkedAt = date
        file.reviews[id] = review
        write(file)
    }
    
    static func markFailed(handle: String, postID: String, message: String, at date: Date = .now) {
        var file = load()
        let id = key(handle: handle, postID: postID)
        file.failedAt[id] = date
        var messages = file.failureMessages ?? [:]
        messages[id] = message
        file.failureMessages = messages
        write(file)
    }
    
    private static func prune(_ file: inout TweetReviewFile) {
        let grouped = Dictionary(grouping: file.reviews, by: { $0.value.handle.lowercased() })
        for (_, entries) in grouped where entries.count > 48 {
            let extras = entries.sorted { $0.value.reviewedAt < $1.value.reviewedAt }.dropLast(48)
            for entry in extras {
                file.reviews[entry.key] = nil
            }
        }
    }
    
    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = base.appendingPathComponent("Xtra", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("tweet-reviews.json")
    }
    
    private static func load() -> TweetReviewFile {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return TweetReviewFile() }
        return (try? JSONDecoder().decode(TweetReviewFile.self, from: data)) ?? TweetReviewFile()
    }
    
    private static func write(_ file: TweetReviewFile) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

enum TweetReviewFreshness {
    /// A review from the post's first day is checked again after 4 hours, the first week after
    /// 12 hours, and later reviews after 48 hours.
    static func isDue(_ review: StoredTweetReview, post: RealPostMetric, now: Date = .now) -> Bool {
        let ageWhenReviewed = review.reviewedAt.timeIntervalSince(post.createdAt)
        let wait: TimeInterval
        if ageWhenReviewed < 86_400 {
            wait = 4 * 3_600
        } else if ageWhenReviewed < 7 * 86_400 {
            wait = 12 * 3_600
        } else {
            wait = 48 * 3_600
        }
        return now.timeIntervalSince(review.checkedAt) >= wait
    }
}

// MARK: - Review errors

enum TweetReviewError: Error, Equatable {
    case missingKey
    case authentication
    case quota
    case network
    case timeout
    case unusable
    case failed(String)
    
    var message: String {
        switch self {
        case .missingKey:
            "Add an OpenAI API key or sign in with ChatGPT in Settings, under AI Features."
        case .authentication:
            "OpenAI rejected the saved sign-in. Check AI Features in Settings, then try again."
        case .quota:
            "The provider's usage or rate limit was reached. Try again later."
        case .network:
            "Couldn't connect to the provider. Check your internet connection and try again."
        case .timeout:
            "The review took too long to generate. Please try again."
        case .unusable:
            "The review came back in a form that couldn't be used. Please try again."
        case .failed(let detail):
            detail
        }
    }
}

// MARK: - Review screen

/// Photos already downloaded for a review, so an export can draw them without fetching again.
enum ReviewExportImages {
    private static var cache: [String: UIImage] = [:]
    
    static func image(for url: URL) -> UIImage? { cache[url.absoluteString] }
    
    static func store(_ image: UIImage, for url: URL) { cache[url.absoluteString] = image }
}

/// A filled photo that prefers the export cache, then the normal async load.
struct ReviewExportPhotoFill: View {
    let url: URL
    
    var body: some View {
        if let image = ReviewExportImages.image(for: url) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                }
            }
        }
    }
}

struct ReviewExportPhoto: View {
    let url: URL
    var height: CGFloat
    var cornerRadius: CGFloat
    
    var body: some View {
        Color.clear
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemFill))
            .overlay {
                ReviewExportPhotoFill(url: url)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Long-press one review card and export just that card, the same way a dashboard tile does.
private struct ExportableTile<Content: View>: View {
    let name: String
    @ViewBuilder var content: () -> Content
    
    @State private var frame: CGRect = .zero
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    
    var body: some View {
        content()
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame = $0 }
            .contextMenu {
                Button {
                    export()
                } label: {
                    Label("Export Tile", systemImage: "square.and.arrow.up")
                }
            }
    }
    
    private func export() {
        let size = frame.size
        guard size.width > 0, size.height > 0 else { return }
        let card = content()
            .environment(\.isExportingTile, true)
            .environment(\.dashboardCompact, true)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: card)
        renderer.scale = displayScale
        guard let image = renderer.uiImage else { return }
        TileExporter.presentShareSheet(image, name: "Xtra \(name)", pointingAt: frame)
    }
}

private extension View {
    func exportableTile(_ name: String) -> some View {
        ExportableTile(name: name) { self }
    }
}

struct TweetReviewView: View {
    let post: RealPostMetric
    let profile: XtraProfile
    var viewModel: XtraDashboardViewModel
    
    @State private var copy: StoredTweetReview?
    @State private var snapshot: TweetReviewSnapshot?
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var error: TweetReviewError?
    @State private var keptPrevious = false
    @State private var showsMeasurements = false
    @State private var showsLimits = false
    
    @Environment(\.isExportingTile) private var isExportingTile
    
    private var livePost: RealPostMetric {
        viewModel.postsForTweetReview().first { $0.id == post.id } ?? post
    }
    
    private var providerReady: Bool { viewModel.postReviewsEnabled && PostReviewSecrets.isConfigured }
    
    private var statsAreNewer: Bool {
        guard let copy else { return false }
        return copy.fingerprint != TweetReviewEvidence.build(subject: livePost, posts: viewModel.postsForTweetReview()).fingerprint
    }
    
    var body: some View {
        ScrollView {
            reviewColumn
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Post review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refresh(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isGenerating)
                .accessibilityLabel("Refresh review")
            }
        }
        .alert("About these measurements", isPresented: $showsMeasurements) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Views are the recorded view count, not unique people. Public interactions add likes, replies, reposts and quotes. They exclude unreported clicks, saves and private actions. Totals are the latest saved counts, not a forecast. A similar-post comparison uses your own posts of the same kind and format at a similar age. None of this can explain how the post was ranked or prove what caused the result.")
        }
        .alert("What we cannot tell", isPresented: $showsLimits) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(limitMessage)
        }
        .task { await refresh(force: false) }
        .task(id: livePost.id) { await preloadExportImages() }
    }
    
    @ViewBuilder
    private var reviewColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            postCard
                .exportableTile("Post")
            
            if isGenerating {
                generatingCard
            } else if let errorMessage {
                errorCard(errorMessage)
            } else if error == .missingKey {
                providerCard
            } else if let copy, let snapshot {
                analysisCard(copy)
                    .exportableTile("Analysis")
                rankingCard(snapshot)
                statGrid(snapshot)
                if copy.panelIds?.contains("history_comparison") == true, snapshot.medianPeerViews != nil {
                    comparisonCard(snapshot)
                        .exportableTile("Similar posts")
                }
                if !copy.suggestions.isEmpty {
                    suggestionsCard(copy.suggestions)
                        .exportableTile("Next time")
                }
                if let question = copy.question, !question.isEmpty {
                    contextCard(question)
                        .exportableTile("Context")
                }
                footer(copy)
            }
        }
    }
    
    private func preloadExportImages() async {
        var urls: [String] = []
        if let media = livePost.mediaURL { urls.append(media) }
        if let media = livePost.quote?.mediaURL { urls.append(media) }
        if let avatar = livePost.quote?.avatarURL { urls.append(avatar) }
        if let avatar = profile.highResAvatarURL?.absoluteString { urls.append(avatar) }
        for raw in urls {
            guard let url = URL(string: raw), ReviewExportImages.image(for: url) == nil else { continue }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data) else { continue }
            ReviewExportImages.store(image, for: url)
        }
    }
    
    private var postCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                reviewAvatar
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("@\(profile.handle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if !isExportingTile, let urlString = livePost.url, let url = URL(string: urlString) {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.right.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                    }
                    .accessibilityLabel("Open post on X")
                }
            }
            
            Text(livePost.text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            
            if let quote = livePost.quote {
                QuotedPostView(quote: quote)
            }
            
            if let mediaURLString = livePost.mediaURL, let mediaURL = URL(string: mediaURLString) {
                ReviewExportPhoto(url: mediaURL, height: 190, cornerRadius: 14)
            }
            
            Text(livePost.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .nativeiOSTile()
    }
    
    @ViewBuilder
    private var reviewAvatar: some View {
        if isExportingTile,
           let url = profile.highResAvatarURL,
           let image = ReviewExportImages.image(for: url) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 40, height: 40)
                .clipShape(Circle())
        } else {
            HighResAvatarView(profile: profile, size: 40)
        }
    }
    
    private var generatingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Generating your review")
                .font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
    
    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message)
                .font(.subheadline)
            if keptPrevious {
                Text("Your previous review is still available below.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if error == .missingKey {
                NavigationLink {
                    AIFeaturesSettingsView(viewModel: viewModel)
                } label: {
                    Text("Open AI Features")
                }
            } else {
                Button("Try again") {
                    Task { await refresh(force: true) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeiOSTile()
    }
    
    private var providerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(error?.message ?? "Add an OpenAI API key or sign in with ChatGPT in Settings, under AI Features. The recorded stats are still shown below.")
                .font(.subheadline)
            NavigationLink {
                AIFeaturesSettingsView(viewModel: viewModel)
            } label: {
                Text("Open AI Features")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeiOSTile()
    }
    
    private func analysisCard(_ review: StoredTweetReview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                StatTileTitle(title: "Analysis", symbol: "sparkles", tint: .purple)
                Spacer()
                if !isExportingTile {
                    Button {
                        showsMeasurements = true
                    } label: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("About these measurements")
                }
            }
            Text(review.explanation)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            if statsAreNewer {
                Text("Newer stats are in. Pull to refresh for an updated review.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeiOSTile()
    }
    
    private func statGrid(_ snapshot: TweetReviewSnapshot) -> some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 12
        ) {
            StatTile(title: "Views", symbol: "eye.fill", tint: Color.gray, value: snapshot.views)
                .exportableTile("Views")
            StatTile(title: "Likes", symbol: "heart.fill", tint: Color.pink, value: snapshot.likes)
                .exportableTile("Likes")
            StatTile(title: "Replies", symbol: "bubble.left.fill", tint: Color.blue, value: snapshot.replies)
                .exportableTile("Replies")
            StatTile(title: "Reposts", symbol: "arrow.2.squarepath", tint: Color.green, value: snapshot.reposts)
                .exportableTile("Reposts")
            StatTile(title: "Quotes", symbol: "quote.bubble.fill", tint: Color.purple, value: snapshot.quotes)
                .exportableTile("Quotes")
            if let saves = snapshot.bookmarks {
                StatTile(title: "Saves", symbol: "bookmark.fill", tint: Color.orange, value: saves)
                    .exportableTile("Saves")
            } else {
                RatioStatTile(title: "Saves", symbol: "bookmark.fill", tint: Color.orange, ratioText: "\u{2013}")
                    .exportableTile("Saves")
            }
        }
        .environment(\.dashboardCompact, true)
    }
    
    private static func place(_ rank: Int) -> String {
        let suffix: String
        switch rank % 100 {
        case 11, 12, 13: suffix = "th"
        default:
            switch rank % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(rank)\(suffix)"
    }
    
    @ViewBuilder
    private func rankingCard(_ snapshot: TweetReviewSnapshot) -> some View {
        if let rank = snapshot.rank, snapshot.rankTotal > 0 {
            VStack(alignment: .leading, spacing: 8) {
                StatTileTitle(title: "Performance ranking", symbol: "list.number", tint: .indigo)
                Text("\(Self.place(rank)) of \(snapshot.rankTotal)")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .accessibilityLabel("\(Self.place(rank)) of \(snapshot.rankTotal) by recorded views. 1st has the most views.")
                Text(snapshot.rankTotal == 1
                     ? "This is the only eligible post from the past 30 days currently available."
                     : "Ranked by recorded views against \(snapshot.rankTotal - 1) other recent posts from the past 30 days. 1st has the most views. Ties share a rank.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nativeiOSTile()
            .exportableTile("Performance ranking")
        }
    }
    
    private func comparisonCard(_ snapshot: TweetReviewSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compared with your own similar posts")
                .font(.subheadline.weight(.semibold))
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.views, format: .number)
                        .font(.title3.weight(.semibold))
                        .fontDesign(.rounded)
                    Text("This post's views")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(snapshot.medianPeerViews ?? 0, format: .number)
                        .font(.title3.weight(.semibold))
                        .fontDesign(.rounded)
                    Text("Similar posts' median views")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text("Median of \(snapshot.peerCount) of your posts of the same kind and format, at a similar age.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeiOSTile()
    }
    
    private func suggestionsCard(_ suggestions: [TweetReviewSuggestion]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Here's what you should do next time")
            } icon: {
                Image(systemName: "lightbulb.fill")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.orange)
            .labelStyle(.titleAndIcon)
            ForEach(Array(suggestions.enumerated()), id: \.offset) { _, suggestion in
                VStack(alignment: .leading, spacing: 6) {
                    Text(suggestion.action)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if !suggestion.quote.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.secondary.opacity(0.45))
                                .frame(width: 3)
                            Text(suggestion.quote)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .italic()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !suggestion.reason.isEmpty {
                        Text(suggestion.reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeiOSTile()
    }
    
    private func contextCard(_ question: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Context that would help")
                .font(.subheadline.weight(.semibold))
            Text(question)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeiOSTile()
    }
    
    private func footer(_ review: StoredTweetReview) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Reviewed \(review.reviewedAt.formatted(date: .abbreviated, time: .shortened)).")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            if !isExportingTile {
                Button {
                    showsLimits = true
                } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("What we cannot tell")
            }
        }
        .padding(.horizontal, 4)
    }
    
    private var limitMessage: String {
        let evidence = TweetReviewEvidence.build(subject: livePost, posts: viewModel.postsForTweetReview())
        return evidence.limitNotes(
            mediaInspected: copy?.mediaInspected == true,
            providerName: copy?.providerName
        ).joined(separator: "\n\n")
    }
    
    private func refresh(force: Bool) async {
        let posts = viewModel.postsForTweetReview()
        let subject = posts.first { $0.id == post.id } ?? post
        let evidence = TweetReviewEvidence.build(subject: subject, posts: posts)
        let saved = TweetReviewStore.review(handle: profile.handle, postID: subject.id)
        let failed = TweetReviewStore.failedAt(handle: profile.handle, postID: subject.id)
        let backingOff = !force && failed.map { Date().timeIntervalSince($0) < 15 * 60 } == true
        let changed = saved?.fingerprint != evidence.fingerprint
        let due = saved.map { TweetReviewFreshness.isDue($0, post: subject) } ?? true
        let shouldGenerate = providerReady && (force || saved == nil || (changed && due)) && !backingOff
        
        if let saved, saved.fingerprint == evidence.fingerprint, !force {
            TweetReviewStore.markChecked(handle: profile.handle, postID: subject.id)
        }
        
        if !shouldGenerate {
            if let saved {
                copy = TweetReviewStore.review(handle: profile.handle, postID: subject.id) ?? saved
                snapshot = copy?.snapshot ?? saved.snapshot
            } else {
                copy = nil
                snapshot = evidence.snapshot
            }
            keptPrevious = backingOff && saved != nil && (changed && due)
            if !providerReady, saved == nil {
                error = .missingKey
                errorMessage = nil
            } else if backingOff, saved == nil || (changed && due) {
                let message = TweetReviewStore.failureMessage(handle: profile.handle, postID: subject.id)
                    ?? "The review couldn't be completed. Please try again."
                error = .failed(message)
                errorMessage = message
            } else {
                error = nil
                errorMessage = nil
            }
            return
        }
        
        if let saved {
            copy = saved
            snapshot = saved.snapshot
        } else {
            snapshot = evidence.snapshot
        }
        error = nil
        errorMessage = nil
        keptPrevious = false
        isGenerating = true
        defer { isGenerating = false }
        
        do {
            let written = try await PostReviewCloud.generate(evidence: evidence, handle: profile.handle)
            let stored = StoredTweetReview(
                postID: subject.id,
                handle: profile.handle,
                explanation: written.explanation,
                suggestions: written.suggestions,
                cannotTell: "",
                question: written.question,
                panelIds: written.panelIds,
                mediaInspected: written.mediaInspected,
                providerName: written.providerName,
                reviewedAt: evidence.observedAt,
                checkedAt: evidence.observedAt,
                fingerprint: evidence.fingerprint,
                views: evidence.post.views,
                likes: evidence.post.likes,
                reposts: evidence.post.reposts,
                replies: evidence.post.replies,
                quotes: evidence.post.quotes,
                bookmarks: evidence.post.bookmarks,
                interactions: evidence.interactions,
                rank: evidence.rank,
                rankTotal: evidence.rankTotal,
                medianPeerViews: evidence.medianPeerViews,
                peerCount: evidence.peers.count
            )
            TweetReviewStore.save(stored)
            guard !Task.isCancelled else { return }
            copy = stored
            snapshot = stored.snapshot
            keptPrevious = false
            error = nil
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch let reviewError as TweetReviewError {
            TweetReviewStore.markFailed(handle: profile.handle, postID: subject.id, message: reviewError.message)
            guard !Task.isCancelled else { return }
            keptPrevious = saved != nil
            error = reviewError
            errorMessage = reviewError == .missingKey ? nil : reviewError.message
            if copy == nil { snapshot = evidence.snapshot }
        } catch {
            let message = "The review couldn't be completed. Please try again."
            TweetReviewStore.markFailed(handle: profile.handle, postID: subject.id, message: message)
            guard !Task.isCancelled else { return }
            keptPrevious = saved != nil
            self.error = .failed(message)
            errorMessage = message
            if copy == nil { snapshot = evidence.snapshot }
        }
    }
}

// MARK: - Library

struct TweetReviewLibraryView: View {
    let profile: XtraProfile
    var viewModel: XtraDashboardViewModel
    
    private var pool: [RealPostMetric] {
        viewModel.postsForTweetReview()
    }
    
    private var posts: [RealPostMetric] {
        TweetReviewEvidence.libraryPosts(from: pool)
    }
    
    var body: some View {
        Group {
            if posts.isEmpty {
                ContentUnavailableView {
                    Label("No Posts to Review", systemImage: "text.bubble")
                } description: {
                    Text("Posts from the past 30 days show up here after the account refreshes.")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(posts) { post in
                            NavigationLink {
                                TweetReviewView(post: post, profile: profile, viewModel: viewModel)
                            } label: {
                                libraryCard(post)
                            }
                            .buttonStyle(.plain)
                        }
                        
                        Text("Take a look at your recent posts, and see how they performed.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(.systemGroupedBackground))
            }
        }
        .navigationTitle("Post reviews")
        .navigationBarTitleDisplayMode(.large)
    }
    
    private func libraryCard(_ post: RealPostMetric) -> some View {
        let evidence = TweetReviewEvidence.build(subject: post, posts: pool)
        return TweetReviewLibraryCard(
            profile: profile,
            post: post,
            rank: evidence.rankTotal > 1 ? evidence.rank : nil,
            rankTotal: evidence.rankTotal
        )
    }
}

/// One post in the library, laid out like the Posts tile: who posted it, the text, and the quoted
/// post and image if there are any. The numbers are left out since the review shows them.
/// The whole card opens the review.
private struct TweetReviewLibraryCard: View {
    let profile: XtraProfile
    let post: RealPostMetric
    let rank: Int?
    let rankTotal: Int
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                HighResAvatarView(profile: profile, size: 36)
                
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("@\(profile.handle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                
                Spacer(minLength: 8)
                
                Text(post.createdAt.formatted(.relative(presentation: .named)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Text(post.text)
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(8)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            
            if let quote = post.quote {
                // Taps go to the review, not to the quoted post's link.
                QuotedPostView(quote: quote)
                    .allowsHitTesting(false)
            }
            
            if let mediaURLString = post.mediaURL, let mediaURL = URL(string: mediaURLString) {
                Color.clear
                    .frame(height: 190)
                    .frame(maxWidth: .infinity)
                    .background(Color(.secondarySystemFill))
                    .overlay {
                        AsyncImage(url: mediaURL) { phase in
                            if case .success(let image) = phase {
                                image
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            
            Divider()
            
            HStack {
                if let rank {
                    Label("Ranked \(rank)/\(rankTotal) by views", systemImage: "list.number")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    Text("View review")
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .nativeiOSTile()
        .contentShape(Rectangle())
    }
}
