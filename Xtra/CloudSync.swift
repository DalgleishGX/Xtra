import Foundation

// ⚠️ Target membership: Xtra (app) ONLY. Not the widget extension.
//
// iCloud Sync uses iCloud Key-Value Storage (NSUbiquitousKeyValueStore). Setup in Xcode:
//   Xtra target → Signing & Capabilities → + Capability → iCloud → tick "Key-value storage".
// (That adds `com.apple.developer.ubiquity-kvstore-identifier` to Xtra.entitlements.)
// There's no container to create and no schema to deploy, so it works in TestFlight straight away.
//
// How it's laid out in iCloud:
//   xtra.sync.acct.v1.<handle>   one zlib-compressed JSON blob per account (an XtraPersistentStore with one account)
//   xtra.sync.meta.v1            account order (first = Main Account) and a list of removed accounts
//
// What syncs: accounts, profiles, follower history, goals, posts, streak days, weekly summaries,
// the Original vs Replies reply count, and imported X analytics (daily impressions, engagement, follows).
// What doesn't: settings (theme, reminders, notification toggles, Shared History), the selected account, and
// the Pro flag. Those stay per-device, and Pro already follows the Apple Account through StoreKit.
//
// Apple's limits: 1 MB total, 1024 keys. Compressed, an account is only a few KB to a few tens of KB,
// so this is comfortable for a long time. If it ever gets tight, the same layout moves over to CloudKit.

/// Non-isolated bits that SwiftUI property wrappers need to read.
enum XtraCloud {
    static let toggleKey = "xtra.iCloudSyncToggle.v1"

    /// On unless the user has switched it off.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: toggleKey) as? Bool ?? true
    }

    /// False when the device isn't signed in to iCloud (or iCloud Drive is off for Xtra).
    static var isAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }
}

@MainActor
final class XtraCloudSync {
    static let shared = XtraCloudSync()

    private static let accountPrefix = "xtra.sync.acct.v1."
    private static let metaKey = "xtra.sync.meta.v1"
    /// The last meta timestamp this device has applied or written, so an old order never overrides a newer one.
    private static let metaSeenKey = "xtra.sync.metaSeen.v1"
    private static let maxValueBytes = 700_000
    private static let tombstoneLifetime: TimeInterval = 90 * 86_400

    private let kv = NSUbiquitousKeyValueStore.default
    private var started = false

    /// True while data from iCloud is being merged in. Merging never pushes straight back, which keeps two
    /// devices from endlessly echoing each other.
    private(set) var isApplyingRemote = false

    private init() {}

    private struct Meta: Codable {
        var order: [String] = []
        /// Lowercased handle → when it was removed.
        var removed: [String: Date] = [:]
        var updatedAt: Date = .distantPast
    }

    // MARK: - Lifecycle

    /// Call once at launch.
    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: kv,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pull() }
        }
        syncNow()
    }

    /// Pulls what other devices wrote, then pushes this device's data.
    func syncNow() {
        guard XtraCloud.isEnabled else { return }
        kv.synchronize()
        pull()
        push(XtraDashboardViewModel.shared.store)
    }

    // MARK: - Push

    /// Writes this device's accounts to iCloud. Called from the view model every time it saves.
    func push(_ store: XtraPersistentStore) {
        guard XtraCloud.isEnabled, !isApplyingRemote else { return }
        // Never publish an empty list: a fresh install hasn't pulled yet, and a reset is handled by `noteReset`.
        guard !store.trackedHandles.isEmpty else { return }

        for handle in store.trackedHandles {
            guard let data = Self.payload(for: handle, in: store),
                  data.count <= Self.maxValueBytes else { continue }
            let key = Self.accountPrefix + handle.lowercased()
            if kv.data(forKey: key) != data { kv.set(data, forKey: key) }
        }

        var meta = loadMeta()
        if meta.order != store.trackedHandles {
            meta.order = store.trackedHandles
            meta.updatedAt = Date()
            saveMeta(meta)
        }
    }

    // MARK: - Pull

    /// Merges whatever is in iCloud into the local data.
    func pull() {
        guard XtraCloud.isEnabled else { return }
        let meta = loadMeta()

        var accounts: [XtraPersistentStore] = []
        for (key, value) in kv.dictionaryRepresentation where key.hasPrefix(Self.accountPrefix) {
            guard let data = value as? Data, let account = Self.decode(data) else { continue }
            accounts.append(account)
        }
        guard !accounts.isEmpty || !meta.removed.isEmpty else { return }

        let seen = UserDefaults.standard.object(forKey: Self.metaSeenKey) as? Date ?? .distantPast
        let orderIsNew = meta.updatedAt > seen

        isApplyingRemote = true
        XtraDashboardViewModel.shared.applyCloud(
            accounts: accounts,
            order: orderIsNew ? meta.order : [],
            removed: Set(meta.removed.keys)
        )
        isApplyingRemote = false

        if orderIsNew {
            UserDefaults.standard.set(meta.updatedAt, forKey: Self.metaSeenKey)
        }
    }

    // MARK: - Account changes made on this device

    /// An account was removed here. Other devices will remove it too.
    func noteRemoved(_ handle: String) {
        guard XtraCloud.isEnabled, !isApplyingRemote else { return }
        let key = handle.lowercased()
        var meta = loadMeta()
        meta.removed[key] = Date()
        meta.order.removeAll { $0.lowercased() == key }
        meta.updatedAt = Date()
        saveMeta(meta)
        kv.removeObject(forKey: Self.accountPrefix + key)
    }

    /// An account was (re-)added here, so it must no longer count as removed.
    func noteAdded(_ handle: String) {
        guard XtraCloud.isEnabled, !isApplyingRemote else { return }
        var meta = loadMeta()
        guard meta.removed.removeValue(forKey: handle.lowercased()) != nil else { return }
        meta.updatedAt = Date()
        saveMeta(meta)
    }

    /// "Reset All Data" was used here: clear iCloud too, and tell other devices to drop these accounts.
    func noteReset(_ handles: [String]) {
        guard XtraCloud.isEnabled else { return }
        var meta = loadMeta()
        for handle in handles {
            let key = handle.lowercased()
            meta.removed[key] = Date()
            kv.removeObject(forKey: Self.accountPrefix + key)
        }
        meta.order = []
        meta.updatedAt = Date()
        saveMeta(meta)
    }

    // MARK: - Meta

    private func loadMeta() -> Meta {
        guard let data = kv.data(forKey: Self.metaKey),
              let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return Meta() }
        return meta
    }

    private func saveMeta(_ meta: Meta) {
        var meta = meta
        let now = Date()
        meta.removed = meta.removed.filter { now.timeIntervalSince($0.value) < Self.tombstoneLifetime }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(meta) else { return }
        kv.set(data, forKey: Self.metaKey)
        UserDefaults.standard.set(meta.updatedAt, forKey: Self.metaSeenKey)
    }

    // MARK: - Encoding

    /// One account's data as compressed JSON.
    private static func payload(for handle: String, in store: XtraPersistentStore) -> Data? {
        let key = handle.lowercased()
        var single = XtraPersistentStore()
        single.trackedHandles = [handle]
        single.profiles = store.profiles.filter { $0.key == key }
        single.followerLogs = store.followerLogs.filter { $0.key == key }
        single.followerGoals = store.followerGoals.filter { $0.key == key }
        single.bestPosts = store.bestPosts.filter { $0.key == key }
        single.postDays = store.postDays?.filter { $0.key == key }
        single.recentPosts = store.recentPosts?.filter { $0.key == key }
        single.weeklySummaries = store.weeklySummaries?.filter { $0.key == key }
        single.weekSnapshots = store.weekSnapshots?.filter { $0.key == key }
        single.goalUpdatedAt = store.goalUpdatedAt?.filter { $0.key == key }
        single.replyCounts = store.replyCounts?.filter { $0.key == key }
        single.dailyAnalytics = store.dailyAnalytics?.filter { $0.key == key }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let json = try? encoder.encode(single) else { return nil }
        return try? (json as NSData).compressed(using: .zlib) as Data
    }

    private static func decode(_ data: Data) -> XtraPersistentStore? {
        guard let json = try? (data as NSData).decompressed(using: .zlib) as Data else { return nil }
        return try? JSONDecoder().decode(XtraPersistentStore.self, from: json)
    }
}
