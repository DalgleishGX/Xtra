import SwiftUI
import UniformTypeIdentifiers

// MARK: - Onboarding Flow

struct XtraOnboardingFlowView: View {
    enum Step {
        case welcome
        case account
        case data(XtraProfile)
        case range(XtraProfile)
        case goal(XtraProfile)
    }
    
    var viewModel: XtraDashboardViewModel
    var isAddingAnother: Bool = false
    
    @Environment(\.dismiss) private var dismiss
    @State private var step: Step
    @State private var goingForward = true
    @State private var handleInput = ""
    @State private var fetchedProfile: XtraProfile? = nil
    @State private var isLookingUp = false
    @State private var lookupError: String? = nil
    @State private var goalInput = 1_000
    /// One focus state for the whole flow. `anchor` is an invisible field that holds focus on pages
    /// without a text field, so the keyboard stays up from the username page to the end.
    private enum Field { case handle, goal, anchor }
    @FocusState private var focus: Field?
    @Namespace private var glassNamespace
    @State private var notMeGlass = false
    @State private var notMeSlot = false
    @State private var isAdding = false
    /// Data choices. Shared History and the range are only handed to the view model right before the
    /// account is stored, so nothing is fetched from the bridge while onboarding is still in progress.
    @State private var sharedHistoryOn = true
    @State private var selectedRange: XtraAnalyticsRange = .week
    /// The X Analytics export, held (parsed but not stored) until the account exists. It is planned again
    /// against the real account when onboarding completes, so nothing is written while onboarding is open.
    @State private var importedCSV: String? = nil
    @State private var importPlan: XtraAnalyticsImportPlan? = nil
    @State private var importError: String? = nil
    @State private var showsFileImporter = false
    /// Written straight to its key (like Settings) so a sync at launch or foreground respects it at once.
    @AppStorage(XtraCloud.toggleKey) private var iCloudSyncEnabled = true
    @ScaledMetric(relativeTo: .largeTitle) private var goalFontSize: CGFloat = 48
    
    init(viewModel: XtraDashboardViewModel, isAddingAnother: Bool = false) {
        self.viewModel = viewModel
        self.isAddingAnother = isAddingAnother
        _step = State(initialValue: isAddingAnother ? .account : .welcome)
    }
    
    private var showsBackButton: Bool {
        stepIndex > 0 || isAddingAnother
    }
    
    private var stepIndex: Int {
        switch step {
        case .welcome: return 0
        case .account: return 1
        case .goal: return 2
        case .data: return 3
        case .range: return 4
        }
    }
    
    private var canLookUp: Bool {
        !handleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    var body: some View {
        flow
    }
    
    /// The first page of Add Another Account closes the sheet instead of going back.
    private var closesFlow: Bool {
        isAddingAnother && stepIndex == 1
    }
    
    private var flow: some View {
        // One screen the whole way through, so the keyboard field never leaves the hierarchy.
        // The back button is a toolbar item on this stack. Nothing is pushed, which is what
        // was dismissing the keyboard. This stack is onboarding's own, so the button is not
        // added to a bar the dashboard has hidden.
        NavigationStack {
            ZStack {
                ScrollView {
                    Group {
                        switch step {
                        case .welcome:
                            welcomePage
                        case .account:
                            accountPage
                        case .data:
                            dataPage
                        case .range:
                            rangePage
                        case .goal(let profile):
                            goalPage(profile)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .id(stepIndex)
                    .transition(.push(from: goingForward ? .trailing : .leading))
                }
                .scrollDismissesKeyboard(.never)
                .scrollBounceBehavior(.basedOnSize)
                
                // Holds focus on pages without a text field so the keyboard doesn't drop and come back.
                TextField("", text: .constant(""))
                    .focused($focus, equals: .anchor)
                    .keyboardType(.asciiCapable)
                    .autocorrectionDisabled()
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom) {
                actionBar
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
            .background {
                Color(.systemGroupedBackground).ignoresSafeArea()
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(showsBackButton ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if showsBackButton {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: goBack) {
                            Image(systemName: closesFlow ? "xmark" : "chevron.backward")
                        }
                        .accessibilityLabel(closesFlow ? "Close" : "Back")
                    }
                }
            }
            .fileImporter(
                isPresented: $showsFileImporter,
                allowedContentTypes: [.commaSeparatedText, .plainText]
            ) { result in
                if let profile = stepProfile { handleImport(result, profile: profile) }
            }
            .onChange(of: showsFileImporter) { _, isShowing in
                if !isShowing { focus = .anchor }
            }
            .onChange(of: hasImport) { _, _ in
                clampRange()
            }
        }
    }
    
    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: 36) {
            TiltingIcon()
            
            pageHeader(
                "Welcome to Xtra",
                "A Stats Tracker for X"
            )
            
            VStack(alignment: .leading, spacing: 24) {
                OnboardingFeatureRow(
                    symbol: "chart.line.uptrend.xyaxis",
                    tint: Color.blue,
                    title: "Track Your Growth",
                    detail: "Watch followers, views, engagement and posting streaks change day by day."
                )
                OnboardingFeatureRow(
                    symbol: "arrow.left.arrow.right",
                    tint: Color.purple,
                    title: "Compare Accounts",
                    detail: "Put two accounts side by side to see who is growing faster and engaging better."
                )
                OnboardingFeatureRow(
                    symbol: "sparkles",
                    tint: Color.orange,
                    title: "Analyze Your Posts",
                    detail: "See your best and worst posts, then get an AI review of what worked and what to try next."
                )
                OnboardingFeatureRow(
                    symbol: "square.grid.2x2.fill",
                    tint: Color.green,
                    title: "Make It Yours",
                    detail: "Choose your tiles, rearrange and resize them, and add widgets to your Home Screen."
                )
            }
        }
    }
    
    private var accountPage: some View {
        VStack(alignment: .leading, spacing: 28) {
            pageHeader(
                isAddingAnother ? "Add another account" : "Add your account",
                isAddingAnother
                    ? "Enter the public X username of the account you'd like to track."
                    : "Enter your public X username to find your profile."
            )
            
            VStack(alignment: .leading, spacing: 12) {
                accountSurface
                
                if let lookupError {
                    Label(lookupError, systemImage: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 4)
                }
            }
        }
        .animation(.smooth(duration: 0.4), value: fetchedProfile)
        .task { focus = .handle }
    }
    
    private var accountSurface: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("@")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.secondary)
                
                TextField("username", text: $handleInput)
                    .font(.title2)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.search)
                    .focused($focus, equals: .handle)
                    .onSubmit { lookupHandle() }
                    .onChange(of: handleInput) { _, _ in
                        lookupError = nil
                        fetchedProfile = nil
                    }
                
                if !handleInput.isEmpty {
                    Button {
                        handleInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
            
            if let profile = fetchedProfile {
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                    
                    Text(isAddingAnother ? "Is this the account you want to add?" : "Is this you?")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    
                    HStack(spacing: 14) {
                        HighResAvatarView(profile: profile, size: 56)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.displayName)
                                .font(.title3.weight(.semibold))
                                .lineLimit(1)
                            
                            if !profile.bio.isEmpty {
                                Text(profile.bio)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            } else {
                                Text("@\(profile.handle)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
                .transition(.opacity)
            }
        }
        .glassEffect(
            fetchedProfile == nil ? .regular.interactive() : .regular,
            in: .rect(cornerRadius: 29)
        )
    }
    
    // MARK: Data pages
    
    private var dataPage: some View {
        VStack(alignment: .leading, spacing: 28) {
            pageHeader(
                "Your Data",
                "Choose how Xtra keeps your history. You can change both later in Settings."
            )
            
            VStack(spacing: 14) {
                OnboardingChoiceCard(
                    symbol: "icloud.fill",
                    tint: Color.blue,
                    title: "iCloud Sync",
                    isOn: $iCloudSyncEnabled
                )
                
                OnboardingChoiceCard(
                    symbol: "person.2.fill",
                    tint: Color.teal,
                    title: "Shared History",
                    info: "Shares your public username with Twidget to fill in days the app wasn't open. With it off, Xtra only records the days the app is opened.",
                    isOn: $sharedHistoryOn
                )
                
                OnboardingImportCard(
                    title: "Import X Data",
                    info: importHint,
                    isImported: hasImport,
                    importAction: { showsFileImporter = true },
                    removeAction: { withAnimation(.smooth(duration: 0.4)) { clearImport() } }
                )
            }
            
            // Only alerts live down here now. The explanations are behind the info buttons.
            if importError != nil || (iCloudSyncEnabled && !XtraCloud.isAvailable) {
                VStack(alignment: .leading, spacing: 8) {
                    if let importError {
                        Label(importError, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                    if iCloudSyncEnabled && !XtraCloud.isAvailable {
                        Label("Sign in to iCloud in the iOS Settings app to start syncing.", systemImage: "info.circle.fill")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            }
        }
        .animation(.smooth(duration: 0.4), value: sharedHistoryOn)
        .animation(.smooth(duration: 0.4), value: iCloudSyncEnabled)
        .animation(.smooth(duration: 0.4), value: hasImport)
        .onChange(of: sharedHistoryOn) { _, _ in
            // Longer ranges need Shared History, so turning it off drops the selection back down.
            clampRange()
        }
    }
    
    // MARK: Analytics import
    
    /// How to get the file. Shown in the Import X Data info popover.
    private var importHint: String {
        "Requires X Premium. Download at [analytics.x.com](https://analytics.x.com) → Desired length → Download."
    }
    
    private func handleImport(_ result: Result<URL, Error>, profile: XtraProfile) {
        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            importError = XtraAnalyticsImportError.unreadable.localizedDescription
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   size > XtraAnalyticsCSV.maxCharacters * 4 {
                    throw XtraAnalyticsImportError.tooLarge
                }
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                    throw XtraAnalyticsImportError.unreadable
                }
                // Planned against the account that was just looked up. A file from another account usually
                // fails here, because its follower changes don't fit this account's count.
                let plan = try XtraAnalyticsImporter.plan(
                    csv: text,
                    anchorFollowers: profile.followers,
                    existingLogs: []
                )
                importedCSV = text
                importPlan = plan
                importError = nil
            } catch {
                clearImport()
                importError = error.localizedDescription
            }
        }
    }
    
    private func clearImport() {
        importedCSV = nil
        importPlan = nil
        importError = nil
    }
    
    // MARK: Range page
    
    private var rangePage: some View {
        VStack(alignment: .leading, spacing: 28) {
            pageHeader(
                "Dashboard Range",
                "How far back should dashboard tiles total your posts, views, and engagement?"
            )
            
            // Two by two with roomy, rectangular tiles. Every tile has a caption: what the range covers, or
            // what a locked range is waiting for.
            GlassEffectContainer(spacing: 14) {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                    spacing: 14
                ) {
                    ForEach(XtraAnalyticsRange.allCases) { range in
                        let unlocked = isUnlocked(range)
                        OnboardingRangeCard(
                            title: range.title,
                            caption: caption(for: range),
                            isSelected: unlocked && selectedRange == range,
                            isDisabled: !unlocked,
                            lockedHint: range.needsImport
                                ? "Turn on Shared History and import X Analytics to use this range."
                                : "Turn on Shared History to use this range."
                        ) {
                            withAnimation(.smooth(duration: 0.4)) { selectedRange = range }
                        }
                    }
                }
            }
        }
        .animation(.smooth(duration: 0.4), value: sharedHistoryOn)
        .animation(.smooth(duration: 0.4), value: hasImport)
    }
    
    /// What the range covers, or what it's waiting for while it's locked.
    private func caption(for range: XtraAnalyticsRange) -> String {
        guard !isUnlocked(range) else { return range.blurb }
        if !sharedHistoryOn { return "Needs Shared History" }
        return "Needs an X Analytics import"
    }
    
    private func goalPage(_ profile: XtraProfile) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            pageHeader(
                "Set Follower Goals",
                "You have \(profile.followers.formatted(.number)) followers. Pick a milestone to work toward."
            )
            
            VStack(spacing: 4) {
                TextField("Goal", value: $goalInput, format: .number)
                    .font(.system(size: goalFontSize, weight: .bold))
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .goal)
                
                Text("followers")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
            
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(XtraDashboardViewModel.milestoneSuggestions(for: profile.followers), id: \.self) { preset in
                        let isSelected = goalInput == preset
                        Button {
                            goalInput = preset
                        } label: {
                            Text(preset, format: .number)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(
                            isSelected ? .regular.tint(Color.blue).interactive() : .regular.interactive(),
                            in: .capsule
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .task { focus = .goal }
    }
    
    private var isAccountStep: Bool {
        if case .account = step { return true }
        return false
    }
    
    private var showsNotMe: Bool {
        isAccountStep && fetchedProfile != nil
    }
    
    private var hasImport: Bool { importPlan != nil }
    
    private var stepProfile: XtraProfile? {
        switch step {
        case .goal(let profile), .data(let profile), .range(let profile): return profile
        case .welcome, .account: return nil
        }
    }
    
    /// 7 Days is always open and 30 Days needs Shared History. 90 Days and 1 Year need Shared History
    /// and an imported file, since that's what gives the dashboard data that far back.
    private func isUnlocked(_ range: XtraAnalyticsRange) -> Bool {
        switch range {
        case .week: return true
        case .month: return sharedHistoryOn
        case .quarter, .year: return sharedHistoryOn && hasImport
        }
    }
    
    /// The selection, or the longest open range below it if it has been locked since.
    private var effectiveRange: XtraAnalyticsRange {
        XtraAnalyticsRange.allCases.last { $0.rawValue <= selectedRange.rawValue && isUnlocked($0) } ?? .week
    }
    
    private func clampRange() {
        let clamped = effectiveRange
        if clamped != selectedRange { selectedRange = clamped }
    }
    
    private var primaryTitle: String {
        switch step {
        case .welcome: return "Continue"
        case .account:
            if fetchedProfile != nil { return isAddingAnother ? "Add Account" : "Yes, Continue" }
            return isLookingUp ? "Looking Up" : "Find Account"
        case .goal, .data: return "Continue"
        case .range: return isAddingAnother ? "Add Account" : "Start Tracking"
        }
    }
    
    private var primaryBusy: Bool {
        isAdding || (isAccountStep && fetchedProfile == nil && isLookingUp)
    }
    
    private var primaryDisabled: Bool {
        isAdding || (isAccountStep && fetchedProfile == nil && (!canLookUp || isLookingUp))
    }
    
    private func primaryAction() {
        switch step {
        case .welcome:
            go(.account, forward: true)
        case .account:
            if let profile = fetchedProfile {
                if isAddingAnother {
                    // Additional accounts don't get a goal step. They're added straight away.
                    guard !isAdding else { return }
                    isAdding = true
                    Task {
                        await viewModel.completeOnboarding(
                            with: profile,
                            goal: XtraDashboardViewModel.defaultNextMilestone(for: profile.followers)
                        ) {
                            dismiss()
                        }
                        isAdding = false
                    }
                } else {
                    goalInput = XtraDashboardViewModel.defaultNextMilestone(for: profile.followers)
                    go(.goal(profile), forward: true)
                }
            } else {
                lookupHandle()
            }
        case .goal(let profile):
            go(.data(profile), forward: true)
        case .data(let profile):
            go(.range(profile), forward: true)
        case .range(let profile):
            guard !isAdding else { return }
            isAdding = true
            Task {
                // Stored before the account exists, so these choices never trigger a fetch themselves.
                viewModel.applyOnboardingDataChoices(
                    sharedHistory: sharedHistoryOn,
                    range: effectiveRange
                )
                // The file is applied inside completeOnboarding, once the account exists and before the
                // flow is replaced by the dashboard.
                await viewModel.completeOnboarding(
                    with: profile,
                    goal: max(1, goalInput),
                    analyticsCSV: importedCSV
                ) {
                    if isAddingAnother { dismiss() }
                }
                isAdding = false
            }
        }
    }
    
    private var actionBar: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    if notMeGlass {
                        Button {
                            fetchedProfile = nil
                            handleInput = ""
                            focus = .handle
                        } label: {
                            Text(isAddingAnother ? "Try Again" : "Not Me")
                                .font(.headline)
                                .frame(width: 112, height: 52)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .glassEffectTransition(.materialize)
                    }
                }
                .frame(width: notMeSlot ? 124 : 0, alignment: .leading)
                
                Button(action: primaryAction) {
                    HStack(spacing: 8) {
                        if primaryBusy { ProgressView().tint(Color.white) }
                        Text(primaryTitle)
                    }
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(Color.blue).interactive(), in: .capsule)
                .glassEffectID("primary", in: glassNamespace)
                .disabled(primaryDisabled)
                .opacity(primaryDisabled ? 0.5 : 1)
            }
        }
        .onChange(of: showsNotMe) { _, isShowing in
            if isShowing {
                withAnimation(.smooth(duration: 0.4)) {
                    notMeSlot = true
                    notMeGlass = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.16)) {
                    notMeGlass = false
                }
                withAnimation(.smooth(duration: 0.4).delay(0.08)) {
                    notMeSlot = false
                }
            }
        }
    }
    
    private func pageHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.largeTitle.bold())
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }
    
    private func go(_ newStep: Step, forward: Bool) {
        goingForward = forward
        Task {
            withAnimation(.smooth(duration: 0.4)) {
                step = newStep
            }
            switch newStep {
            case .welcome: focus = nil
            case .account: focus = .handle
            case .goal: focus = .goal
            case .data, .range: focus = .anchor
            }
        }
    }
    
    private func goBack() {
        switch step {
        case .welcome: break
        case .account:
            if isAddingAnother {
                dismiss()
            } else {
                go(.welcome, forward: false)
            }
        case .goal: go(.account, forward: false)
        case .data(let profile): go(.goal(profile), forward: false)
        case .range(let profile): go(.data(profile), forward: false)
        }
    }
    
    private func lookupHandle() {
        let trimmed = handleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isLookingUp else { return }
        
        let clean = XtraDashboardViewModel.cleanHandle(trimmed)
        guard XtraDashboardViewModel.isValidHandle(clean) else {
            lookupError = "That doesn't look like a valid username. Use 1-15 letters, numbers, or underscores."
            return
        }
        
        isLookingUp = true
        lookupError = nil
        
        Task {
            if let profile = await viewModel.lookupPreviewProfile(for: clean) {
                let alreadyTracked = viewModel.store.trackedHandles.contains {
                    $0.caseInsensitiveCompare(profile.handle) == .orderedSame
                }
                if alreadyTracked {
                    lookupError = "You're already tracking @\(profile.handle)."
                } else {
                    fetchedProfile = profile
                }
            } else {
                lookupError = "Couldn't find @\(clean). Make sure the account is public."
            }
            isLookingUp = false
            focus = .handle
        }
    }
}

struct TiltingIcon: View {
    var size: CGFloat = 120
    @State private var drag: CGSize = .zero
    
    var body: some View {
        Group {
            if let uiImage = UIImage(named: "Xtra-icon") {
                Image(uiImage: uiImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                ZStack {
                    Color.red.opacity(0.15)
                    Text("Xtra-icon\nnot found")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.red)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 10)
        .rotation3DEffect(.degrees(Double(drag.width / 6)), axis: (x: 0, y: 1, z: 0))
        .rotation3DEffect(.degrees(Double(-drag.height / 6)), axis: (x: 1, y: 0, z: 0))
        .gesture(
            DragGesture()
                .onChanged { drag = $0.translation }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) {
                        drag = .zero
                    }
                }
        )
        .accessibilityHidden(true)
    }
}

struct OnboardingFeatureRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 36)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The height shared by the three tiles on Your Data. A minimum rather than a fixed height, so larger
/// Dynamic Type sizes can still grow the tile instead of clipping it.
private enum OnboardingTile {
    static let minHeight: CGFloat = 64
}

/// A tile title with its optional info button. Always one line: the text and the icon shrink together
/// until they fit instead of wrapping.
private struct OnboardingTileTitle: View {
    let title: String
    var info: String? = nil
    
    var body: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let info {
                OnboardingInfoButton(title: title, message: info)
            }
        }
    }
}

/// A glass card with an icon, a title, an optional info button, and a switch.
struct OnboardingChoiceCard: View {
    let symbol: String
    let tint: Color
    let title: String
    var info: String? = nil
    @Binding var isOn: Bool
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 36)
            
            OnboardingTileTitle(title: title, info: info)
            
            Spacer(minLength: 8)
            
            Toggle(title, isOn: $isOn)
                .labelsHidden()
        }
        .padding(.horizontal, 20)
        .frame(minHeight: OnboardingTile.minHeight)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .accessibilityElement(children: info == nil ? .combine : .contain)
    }
}

/// A selectable, rectangular tile for the Dashboard Range choice: title and status icon on top, a caption
/// underneath. Greyed out and inert when `isDisabled`.
struct OnboardingRangeCard: View {
    let title: String
    let caption: String
    let isSelected: Bool
    var isDisabled: Bool = false
    var lockedHint: String = "Turn on Shared History to use this range."
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    
                    Image(systemName: isSelected ? "checkmark.circle.fill" : (isDisabled ? "lock.fill" : "circle"))
                        .font(.title2)
                        .foregroundStyle(isSelected ? Color.white : Color.secondary.opacity(0.6))
                }
                
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .glassEffect(
            isSelected
                ? .regular.tint(Color.blue).interactive()
                : (isDisabled ? .regular : .regular.interactive()),
            in: .rect(cornerRadius: 28)
        )
        .opacity(isDisabled ? 0.45 : 1)
        .disabled(isDisabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isDisabled ? lockedHint : "")
    }
}

/// A glass card that acts as a button: icon, title, chevron.
struct OnboardingActionCard: View {
    let symbol: String
    let tint: Color
    let title: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 36)
                
                Text(title)
                    .font(.headline)
                
                Spacer(minLength: 8)
                
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(20)
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
    }
}

private extension XtraAnalyticsRange {
    /// The ranges that only make sense with imported history behind them.
    var needsImport: Bool { self == .quarter || self == .year }
    
    /// A short description for the Dashboard Range tiles.
    var blurb: String {
        switch self {
        case .week: return "Past week"
        case .month: return "Past month"
        case .quarter: return "Past 3 months"
        case .year: return "Past year"
        }
    }
}

/// A glass card like the Your Data toggles, but with a button: a blue Import, or Remove once a file is loaded.
struct OnboardingImportCard: View {
    let title: String
    let info: String
    let isImported: Bool
    let importAction: () -> Void
    let removeAction: () -> Void
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "square.and.arrow.down.fill")
                .font(.title2)
                .foregroundStyle(Color.indigo)
                .frame(width: 36)
            
            OnboardingTileTitle(title: title, info: info)
            
            Spacer(minLength: 8)
            
            // A solid pill rather than glass, so it doesn't sit glass-on-glass inside the card.
            Button(isImported ? "Remove" : "Import", action: isImported ? removeAction : importAction)
                .buttonStyle(OnboardingPillButtonStyle(isProminent: !isImported))
        }
        .padding(.horizontal, 20)
        .frame(minHeight: OnboardingTile.minHeight)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }
}

/// An info icon that opens a small popover. Stays a popover on iPhone instead of becoming a sheet.
/// The message supports Markdown, so it can carry a link.
struct OnboardingInfoButton: View {
    let title: String
    let message: String
    @State private var isShowing = false
    
    var body: some View {
        Button {
            isShowing = true
        } label: {
            // Text(Image) so the icon can scale down with minimumScaleFactor like the title next to it.
            Text(Image(systemName: "info.circle"))
                .font(.body)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(.secondary)
                .frame(minWidth: 28, minHeight: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(title)")
        .popover(isPresented: $isShowing) {
            // A fixed width, so the text wraps before the popover measures its height. A flexible width
            // made it size to a single line and cut the text off.
            Text(LocalizedStringKey(message))
                .font(.subheadline)
                .lineSpacing(2)
                .padding(20)
                .frame(width: 300, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A capsule button the size of a system Toggle (64 × 28 pt), so it lines up with the switches on the other tiles.
private struct OnboardingPillButtonStyle: ButtonStyle {
    let isProminent: Bool
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isProminent ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .frame(minWidth: 64, minHeight: 28)
            .background(isProminent ? Color.blue : Color(.tertiarySystemFill), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
