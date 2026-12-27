import SwiftUI
import Charts

// MARK: - Tile style

struct NativeiOSTileModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }
}

extension View {
    /// Clean, native Apple Health / iOS Settings grouped card appearance.
    func nativeiOSTile() -> some View {
        modifier(NativeiOSTileModifier())
    }
}

// MARK: - Chart data

/// Time range options for the Followers chart.
enum ChartTimeRange: String, CaseIterable, Identifiable {
    case week = "7D"
    case month = "30D"
    case quarter = "90D"
    
    var id: String { rawValue }
    
    var dayCount: Int {
        switch self {
        case .week: return 7
        case .month: return 30
        case .quarter: return 90
        }
    }
    
    var subtitle: String {
        switch self {
        case .week: return "Last 7 Days"
        case .month: return "Last 30 Days"
        case .quarter: return "Last 90 Days"
        }
    }
}

/// Words for the dashboard tile window (7, 30, 90 or 366 days), so tiles can say "week",
/// "month", "quarter" or "year" without caring which range is selected.
struct TilePeriodWords {
    let days: Int
    
    /// "week", "month", "quarter" or "year".
    var noun: String {
        switch days {
        case ..<30: return "week"
        case 30..<90: return "month"
        case 90..<366: return "quarter"
        default: return "year"
        }
    }
    
    /// Fits "the past ...": "7 days", "30 days", "90 days" or "year".
    var past: String { noun == "year" ? "year" : "\(days) days" }
    
    /// "last 7 days", "last 30 days", "last 90 days" or "past year".
    var sincePhrase: String { noun == "year" ? "past year" : "last \(days) days" }
    
    /// "Last 7 Days", "Last 30 Days", "Last 90 Days" or "Past Year".
    var lastTitle: String { noun == "year" ? "Past Year" : "Last \(days) Days" }
    
    /// "Weekly", "Monthly", "Quarterly" or "Yearly".
    var growth: String {
        switch noun {
        case "week": return "Weekly"
        case "month": return "Monthly"
        case "quarter": return "Quarterly"
        default: return "Yearly"
        }
    }
}

/// Aggregated bar point for the daily followers chart.
struct DailyFollowerBar: Identifiable, Equatable {
    var id: Date { dayStart }
    let dayStart: Date
    let followers: Int?
    let isLogged: Bool
}

// MARK: - Stat Tile

/// The tile's title row. The row has the same height whichever SF Symbol it uses, because
/// symbols like person.fill.checkmark have different metrics than person.fill, which nudged
/// the whole tile's content down next to its neighbour.
struct StatTileTitle: View {
    let title: String
    let symbol: String
    let tint: Color
    
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 20
    
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(tint)
        .frame(height: rowHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// How the Avg tiles write a per-post average: one decimal below 10 ("0.4", "2.5"), whole
/// numbers above that, compact past 1,000.
enum AverageFormat {
    nonisolated static func text(_ value: Double) -> String {
        if value < 10 {
            return value.formatted(.number.precision(.fractionLength(0...1)))
        }
        return Int(value.rounded()).formatted(.number.notation(.compactName))
    }
}

struct StatTile: View {
    let title: String
    let symbol: String
    let tint: Color
    /// Ignored when `valueText` is set.
    var value: Int = 0
    var delta: Int? = nil
    var footnote: String? = nil
    /// Words after the change, for example "this week" or "this month".
    var deltaCaption: String = "this week"
    /// Shortens big numbers (1.2K). Turn off to always show the exact number.
    var compactNumbers: Bool = true
    /// Shown instead of `value`, for numbers that aren't whole (averages).
    var valueText: String? = nil
    /// When set, the tile is greyed out, shows a dash, and gets an info icon that explains
    /// this text. Pass nil when the number is available.
    var unavailableInfo: String? = nil
    
    @Environment(\.dashboardCompact) private var compact
    @State private var showingInfo = false
    
    private var isUnavailable: Bool { unavailableInfo != nil }
    private var dim: Double { isUnavailable ? 0.4 : 1 }
    
    private var numberStyle: IntegerFormatStyle<Int> {
        compactNumbers
            ? IntegerFormatStyle<Int>.number.notation(.compactName)
            : IntegerFormatStyle<Int>.number
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                StatTileTitle(title: title, symbol: symbol, tint: tint)
                    .opacity(dim)
                if let info = unavailableInfo {
                    Spacer(minLength: 0)
                    infoButton(info)
                }
            }
            
            // Pushes the number to the bottom when a tile is stretched (4 columns). At
            // 2 columns rows fit their content, so the title and number stay together.
            if !compact { Spacer(minLength: 4) }
            
            Group {
                if isUnavailable {
                    Text("\u{2013}")
                } else if let valueText {
                    Text(valueText)
                } else {
                    Text(value, format: numberStyle)
                }
            }
            .font(.system(.title2, design: .rounded).weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .opacity(dim)
            
            // One fixed line under the number: the weekly change if there is one, otherwise the
            // footnote. When a tile has neither, an invisible line holds the space (stretched
            // tiles only), so the number sits at the same height as the tile next to it.
            Group {
            if isUnavailable {
                // Same footnote as the live tile, dimmed with the rest of it.
                Text(footnote ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .opacity(dim)
            } else if let delta, delta != 0 {
                let isPositive = delta > 0
                HStack(spacing: 3) {
                    Image(systemName: isPositive ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption2.weight(.bold))
                    Text("\(isPositive ? "+" : "")\(delta.formatted(.number)) \(deltaCaption)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(isPositive ? .green : .red)
            } else if let footnote {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else if !compact {
                Text(" ")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .nativeiOSTile()
        // A tile with an info button keeps its children separate so the button stays tappable
        // for VoiceOver.
        .accessibilityElement(children: isUnavailable ? .contain : .combine)
    }
    
    private func infoButton(_ text: String) -> some View {
        Button {
            showingInfo = true
        } label: {
            Image(systemName: "info.circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showingInfo) {
            Text(text)
                .font(.footnote)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding()
                .frame(width: 280)
                .presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel("Why \(title) is unavailable")
        .accessibilityHint(text)
    }
}

struct RatioStatTile: View {
    let title: String
    let symbol: String
    let tint: Color
    let ratioText: String
    var footnote: String? = nil
    
    @Environment(\.dashboardCompact) private var compact
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StatTileTitle(title: title, symbol: symbol, tint: tint)
            
            // Pushes the number to the bottom when a tile is stretched (4 columns). At
            // 2 columns rows fit their content, so the title and number stay together.
            if !compact { Spacer(minLength: 4) }
            
            Text(ratioText)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            
            if let footnote {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Followers Bar Chart Tile

struct DailyFollowersBarChartCard: View {
    var viewModel: XtraDashboardViewModel
    /// Fills the height the grid gives it (2 or 3 rows), and the chart grows with it.
    var fillsHeight: Bool = false
    
    @State private var selectedRange: ChartTimeRange = .week
    @Environment(\.isExportingTile) private var isExporting
    @State private var selectedDate: Date?
    @State private var showsGapInfo = false
    
    private static func yDomain(for bars: [DailyFollowerBar]) -> ClosedRange<Int> {
        let values = bars.compactMap(\.followers)
        guard let minVal = values.min(), let maxVal = values.max() else {
            return 0...100
        }
        if minVal == maxVal {
            let span = max(10, minVal / 20)
            return max(0, minVal - span)...(maxVal + (span / 2))
        }
        let span = max(4, maxVal - minVal)
        return max(0, minVal - span)...(maxVal + (span / 2))
    }
    
    private func selectedBar(in bars: [DailyFollowerBar]) -> DailyFollowerBar? {
        guard let selectedDate else { return nil }
        let calendar = Calendar.current
        return bars.first(where: { calendar.isDate($0.dayStart, inSameDayAs: selectedDate) })
    }
    
    private var barWidthRatio: Double {
        switch selectedRange {
        case .week: return 0.55
        case .month: return 0.68
        case .quarter: return 0.78
        }
    }
    
    private var barCornerRadius: CGFloat {
        switch selectedRange {
        case .week: return 6
        case .month: return 3
        case .quarter: return 1.5
        }
    }
    
    var body: some View {
        let bars = viewModel.bars(for: selectedRange)
        let domain = Self.yDomain(for: bars)
        let selected = selectedBar(in: bars)
        let loggedCount = bars.filter(\.isLogged).count
        let loggedValues = bars.compactMap(\.followers)
        let rangeDelta: Int? = loggedValues.count > 1
            ? (loggedValues.last ?? 0) - (loggedValues.first ?? 0)
            : nil
        
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 6) {
                    Label("Followers", systemImage: "chart.bar.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.blue)
                        .lineLimit(1)
                        .fixedSize()
                    
                    if loggedCount < bars.count {
                        Button {
                            showsGapInfo = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("About gaps in the chart")
                        .popover(isPresented: $showsGapInfo) {
                            Text("Gaps fill in on days you open the app.")
                                .font(.footnote)
                                .multilineTextAlignment(.leading)
                                .frame(width: 210, alignment: .leading)
                                .padding(14)
                                .presentationCompactAdaptation(.popover)
                        }
                    }
                }
                
                Spacer(minLength: 0)
                
                if isExporting {
                    Text(selectedRange.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Time Range", selection: $selectedRange) {
                        ForEach(ChartTimeRange.allCases) { range in
                            Text(range.rawValue).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 170)
                    .onChange(of: selectedRange) { _, _ in
                        selectedDate = nil
                    }
                }
            }
            
            VStack(alignment: .leading, spacing: 2) {
                if let selected, let count = selected.followers {
                    Text(count, format: .number)
                        .font(.system(.title, design: .rounded).weight(.bold))
                    Text(selected.dayStart.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let latest = viewModel.activeProfile?.followers {
                    Text(latest, format: .number)
                        .font(.system(.title, design: .rounded).weight(.bold))
                    HStack(spacing: 6) {
                        Text(selectedRange.subtitle)
                            .foregroundStyle(.secondary)
                        if let rangeDelta, rangeDelta != 0 {
                            Text("\(rangeDelta > 0 ? "+" : "")\(rangeDelta.formatted(.number))")
                                .fontWeight(.semibold)
                                .foregroundStyle(rangeDelta > 0 ? .green : .red)
                        }
                    }
                    .font(.caption)
                }
            }
            
            Chart {
                ForEach(bars) { bar in
                    if let count = bar.followers {
                        BarMark(
                            x: .value("Day", bar.dayStart, unit: .day),
                            yStart: .value("Base", domain.lowerBound),
                            yEnd: .value("Followers", count),
                            width: .ratio(barWidthRatio)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: barCornerRadius, style: .continuous))
                        .foregroundStyle(Color.blue.gradient)
                    } else {
                        BarMark(
                            x: .value("Day", bar.dayStart, unit: .day),
                            yStart: .value("Base", domain.lowerBound),
                            yEnd: .value("Empty", domain.lowerBound + max(1, (domain.upperBound - domain.lowerBound) / 22)),
                            width: .ratio(barWidthRatio)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: max(1, barCornerRadius - 1), style: .continuous))
                        .foregroundStyle(Color(.tertiarySystemFill))
                    }
                }
                
                if let selected, selected.followers != nil {
                    RuleMark(x: .value("Selected", selected.dayStart, unit: .day))
                        .foregroundStyle(Color.secondary.opacity(0.4))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartYScale(domain: domain)
            .chartXSelection(value: $selectedDate)
            .chartXAxis {
                switch selectedRange {
                case .week:
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                    }
                case .month:
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                    }
                case .quarter:
                    AxisMarks(values: .stride(by: .day, count: 15)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let intVal = val.as(Int.self) {
                            Text(intVal, format: .number)
                                .font(.caption2)
                        }
                    }
                }
            }
            .frame(minHeight: fillsHeight ? 110 : 175, idealHeight: fillsHeight ? 110 : 175, maxHeight: fillsHeight ? CGFloat.infinity : 175)
            .accessibilityLabel("Followers over the \(selectedRange.subtitle.lowercased())")
            .accessibilityValue("\(loggedCount) of \(bars.count) days recorded")
        }
        .padding(18)
        .frame(maxHeight: fillsHeight ? CGFloat.infinity : nil, alignment: .top)
        .nativeiOSTile()
    }
}

// MARK: - Weekly Insights Card

struct WeeklySummaryCard: View {
    let text: String
    let isAIWritten: Bool
    let isGenerating: Bool
    
    @State private var rotation: Double = 0
    @State private var showsInfo = false
    
    private var rangeText: String {
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -6, to: end) ?? end
        let style = Date.FormatStyle().month(.abbreviated).day()
        return "\(start.formatted(style)) \u{2013} \(end.formatted(style))"
    }
    
    private func updateGlow() {
        if isGenerating {
            rotation = 0
            withAnimation(.linear(duration: 2.5).repeatForever(autoreverses: false)) {
                rotation = 360
            }
        } else {
            withAnimation(.default) {
                rotation = 0
            }
        }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 6) {
                Label("Insights", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.blue, .purple, .pink],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .lineLimit(1)
                    .fixedSize()
                
                Button {
                    showsInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("About these insights")
                .popover(isPresented: $showsInfo) {
                    Text(isAIWritten
                         ? "Written on your device with Apple Intelligence from your stats, and refreshed each time you open the app. Nothing leaves your phone."
                         : "Built from your stats. On devices with Apple Intelligence, this is written by the on-device model.")
                        .font(.footnote)
                        .multilineTextAlignment(.leading)
                        .frame(width: 230, alignment: .leading)
                        .padding(14)
                        .presentationCompactAdaptation(.popover)
                }
                
                Spacer(minLength: 0)
                
                if isGenerating {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            
            Text(rangeText)
                .font(.caption)
                .foregroundStyle(.secondary)
            
            Text(text)
                .font(.system(.title3, design: .rounded).weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(isGenerating ? 0.45 : 1)
                .contentTransition(.opacity)
                .animation(.smooth(duration: 0.4), value: text)
                .animation(.smooth(duration: 0.4), value: isGenerating)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nativeiOSTile()
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.blue.opacity(0.14),
                            Color.purple.opacity(0.12),
                            Color.pink.opacity(0.10)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .allowsHitTesting(false)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    AngularGradient(
                        colors: [.blue, .purple, .pink, .orange, .blue],
                        center: .center,
                        angle: .degrees(rotation)
                    ),
                    lineWidth: 2.5
                )
                .opacity(isGenerating ? 1 : 0)
                .animation(.easeInOut(duration: 0.4), value: isGenerating)
                .allowsHitTesting(false)
        }
        .onAppear { updateGlow() }
        .onChange(of: isGenerating) { _, _ in updateGlow() }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Followers Goal Tile

struct FollowerGoalCard: View {
    @Environment(\.isExportingTile) private var isExporting
    let currentFollowers: Int
    let goalFollowers: Int
    let onEditGoal: () -> Void
    /// Other accounts show a "Next Milestone" that can't be edited.
    var isMilestone: Bool = false
    /// Stretches to match a neighbor's height on wide layouts.
    var fillsHeight: Bool = false
    
    
    private var progress: Double {
        guard goalFollowers > 0 else { return 0 }
        return min(1.0, max(0.0, Double(currentFollowers) / Double(goalFollowers)))
    }
    
    private var remaining: Int {
        max(0, goalFollowers - currentFollowers)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(isMilestone ? "Next Milestone" : "Followers Goal", systemImage: "flag.checkered")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.indigo)
                
                Spacer()
                
                if !isMilestone {
                    Button(action: onEditGoal) {
                        Text("Edit")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.blue)
                    }
                }
            }
            
            HStack(alignment: .firstTextBaseline) {
                Text("\(currentFollowers.formatted(.number)) / \(goalFollowers.formatted(.number))")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                
                Spacer()
                
                Text("\(Int(progress * 100))%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            
            if isExporting {
                // ImageRenderer can't draw ProgressView.
                Capsule()
                    .fill(Color.indigo.opacity(0.2))
                    .frame(height: 6)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule()
                                .fill(Color.indigo)
                                .frame(width: proxy.size.width * min(max(progress, 0), 1))
                        }
                    }
            } else {
                ProgressView(value: progress)
                    .tint(Color.indigo)
            }
            
            Text(remaining == 0 ? "Milestone reached! Tap Edit to set your next target." : "\(remaining.formatted(.number)) followers remaining")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? CGFloat.infinity : nil, alignment: fillsHeight ? .leading : .topLeading)
        .nativeiOSTile()
    }
}

// MARK: - Posting Streak Tile (Refined, Not Too Big)

struct PostingStreakCard: View {
    let streak: Int
    let postedToday: Bool
    let days: [(day: Date, posted: Bool)]
    /// Stretches to match a neighbor's height on wide layouts.
    var fillsHeight: Bool = false
    
    
    private var caption: String {
        if postedToday { return "Posted today" }
        return streak > 0 ? "Post today to keep it going" : "Post today to start one"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Posting Streak", systemImage: "calendar.badge.checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.green)
                    .lineLimit(1)
                
                Spacer()
                
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(streak, format: .number)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .contentTransition(.numericText())
                Text(streak == 1 ? "day streak" : "day streak")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 4) {
                        Circle()
                            .fill(item.posted ? Color.green : Color(.tertiarySystemFill))
                            .frame(width: 18, height: 18)
                        Text(item.day.formatted(.dateTime.weekday(.narrow)))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? CGFloat.infinity : nil, alignment: fillsHeight ? .leading : .topLeading)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Posting streak: \(streak) \(streak == 1 ? "day" : "days"). \(caption)")
    }
}

// MARK: - Follower Count (in words) Tile

/// The Follower Count widget as a dashboard tile: "One Thousand, Nine Hundred and Eighty
/// Six Followers" in mixed weights, with the X logo and @handle underneath.
struct FollowerWordsCard: View {
    let handle: String
    let followers: Int
    /// Stretches to match a neighbor's height on wide layouts.
    var fillsHeight: Bool = false
    
    var body: some View {
        GeometryReader { proxy in
            let countSize = Self.countSize(forWidth: proxy.size.width)
            let footerSize: CGFloat = countSize > 30 ? 15 : 12
            
            VStack(alignment: .leading, spacing: 0) {
                Text(writtenCount(size: countSize))
                    .lineSpacing(countSize > 30 ? -4 : -2)
                    .minimumScaleFactor(0.4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                
                HStack(spacing: 6) {
                    XLogoMark()
                        .fill(style: FillStyle(eoFill: true))
                        .frame(width: footerSize, height: footerSize)
                    Text("@\(handle)")
                        .font(.system(size: footerSize, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.primary.opacity(0.85))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? CGFloat.infinity : nil, alignment: .topLeading)
        .nativeiOSTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(followers.formatted(.number)) \(followers == 1 ? "follower" : "followers"), @\(handle)")
    }
    
    /// Narrow tiles get the widget's small size, wide ones its medium size.
    private static func countSize(forWidth width: CGFloat) -> CGFloat {
        width < 200 ? 24 : (width < 380 ? 30 : 38)
    }
    
    private func writtenCount(size: CGFloat) -> AttributedString {
        let bold = Font.system(size: size, weight: .heavy)
        let light = Font.system(size: size, weight: .light)
        
        var result = AttributedString()
        for token in WrittenNumber.tokens(for: followers) {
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
}

/// Number to words, split into tokens so number words can be heavy and "and" light.
enum WrittenNumber {
    struct Token {
        let text: String
        let isNumber: Bool
    }
    
    private static let ones = [
        "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten",
        "Eleven", "Twelve", "Thirteen", "Fourteen", "Fifteen", "Sixteen", "Seventeen", "Eighteen", "Nineteen"
    ]
    private static let tens = ["", "", "Twenty", "Thirty", "Forty", "Fifty", "Sixty", "Seventy", "Eighty", "Ninety"]
    private static let scales = ["", "Thousand", "Million", "Billion", "Trillion"]
    
    static func tokens(for value: Int) -> [Token] {
        if value == 0 { return [Token(text: "Zero", isNumber: true)] }
        
        var groups: [Int] = []
        var remaining = abs(value)
        while remaining > 0 {
            groups.append(remaining % 1000)
            remaining /= 1000
        }
        
        var result: [Token] = []
        for index in groups.indices.reversed() {
            let group = groups[index]
            guard group > 0 else { continue }
            
            // "One Thousand and Five": the last group joins on with "and" when it has no hundreds.
            if index == 0, !result.isEmpty, group < 100 {
                result.append(Token(text: "and", isNumber: false))
            }
            result += threeDigits(group)
            
            if index > 0 {
                let hasMore = groups[..<index].contains { $0 > 0 }
                let scale = index < scales.count ? scales[index] : ""
                result.append(Token(text: scale + (hasMore ? "," : ""), isNumber: true))
            }
        }
        return result
    }
    
    private static func threeDigits(_ n: Int) -> [Token] {
        var out: [Token] = []
        let hundreds = n / 100
        let rest = n % 100
        
        if hundreds > 0 {
            out.append(Token(text: ones[hundreds], isNumber: true))
            out.append(Token(text: "Hundred", isNumber: true))
            if rest > 0 { out.append(Token(text: "and", isNumber: false)) }
        }
        if rest > 0 {
            if rest < 20 {
                out.append(Token(text: ones[rest], isNumber: true))
            } else {
                out.append(Token(text: tens[rest / 10], isNumber: true))
                if rest % 10 > 0 { out.append(Token(text: ones[rest % 10], isNumber: true)) }
            }
        }
        return out
    }
}

/// The X logo on a 24 x 24 grid. Fill with the even-odd rule.
struct XLogoMark: Shape {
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

// MARK: - Review Recent Posts (top bar)

/// Top bar button that opens the Review Recent Posts library. It used to sit under the Top
/// Post tile. The toolbar only adds it when `isAvailable` is true, so there is never an
/// empty button.
struct ReviewRecentPostsButton: View {
    var viewModel: XtraDashboardViewModel
    let profile: XtraProfile
    
    @State private var showsLibrary = false
    
    /// True once there are posts to review.
    static func isAvailable(viewModel: XtraDashboardViewModel) -> Bool {
        viewModel.postReviewsEnabled
            && !TweetReviewEvidence.libraryPosts(from: viewModel.postsForTweetReview()).isEmpty
    }
    
    var body: some View {
        Button {
            showsLibrary = true
        } label: {
            Image(systemName: "text.magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
        }
        .accessibilityLabel("Review recent posts")
        .sheet(isPresented: $showsLibrary) {
            NavigationStack {
                TweetReviewLibraryView(profile: profile, viewModel: viewModel)
            }
            .presentationDragIndicator(.visible)
            .preferredColorScheme(viewModel.theme.colorScheme)
        }
    }
}

// MARK: - Posts Carousel

struct PostsCarouselCard: View {
    @Environment(\.isExportingTile) private var isExporting
    var viewModel: XtraDashboardViewModel
    let profile: XtraProfile
    let topPost: RealPostMetric?
    let lowestPost: RealPostMetric?
    let note: String?
    let isLoading: Bool
    /// Show both cards next to each other (tablet width) instead of a swipeable pager.
    var sideBySide: Bool = false
    /// Days the tiles cover (7, 30, 90 or 366). Posting Streak and the Followers chart stay on their own.
    var periodDays: Int = 7
    private var words: TilePeriodWords { TilePeriodWords(days: periodDays) }
    
    @State private var page: Int? = 0
    @State private var reviewPost: RealPostMetric?
    
    private var topCard: PostHighlightCard {
        PostHighlightCard(
            profile: profile,
            title: "Top Post This \(words.noun.capitalized)",
            symbol: "flame.fill",
            tint: Color.orange,
            post: topPost,
            emptyMessage: note ?? "No public posts found from the past \(words.past).",
            isLoading: isLoading,
            onReview: reviewAction(for: topPost)
        )
    }
    
    private var lowestCard: PostHighlightCard {
        PostHighlightCard(
            profile: profile,
            title: "Lowest Post This \(words.noun.capitalized)",
            symbol: "arrow.down.right.circle.fill",
            tint: Color.purple,
            post: lowestPost,
            emptyMessage: note ?? "Post at least twice this \(words.noun) (replies don't count) to see your lowest performer.",
            isLoading: isLoading,
            onReview: reviewAction(for: lowestPost)
        )
    }
    
    /// Hidden while a tile is being drawn for export, so the saved image stays the post itself.
    private func reviewAction(for post: RealPostMetric?) -> (() -> Void)? {
        guard viewModel.postReviewsEnabled, !isExporting, let post, !post.countsAsReply else { return nil }
        return { reviewPost = post }
    }
    
    var body: some View {
        VStack(spacing: 12) {
            if sideBySide {
                HStack(alignment: .top, spacing: 16) {
                    topCard
                    lowestCard
                }
                .fixedSize(horizontal: false, vertical: true)
            } else if isExporting {
                // ImageRenderer can't draw the scrolling pager, so export the page that's showing.
                if (page ?? 0) == 1 {
                    lowestCard
                } else {
                    topCard
                }
            } else {
                pager
            }
        }
        .sheet(item: $reviewPost) { post in
            NavigationStack {
                TweetReviewView(post: post, profile: profile, viewModel: viewModel)
            }
            .presentationDragIndicator(.visible)
            .preferredColorScheme(viewModel.theme.colorScheme)
        }
    }
    
    private var pager: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    topCard
                        .containerRelativeFrame(.horizontal)
                        .id(0)
                    
                    lowestCard
                        .containerRelativeFrame(.horizontal)
                        .id(1)
                }
                .scrollTargetLayout()
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $page)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            
            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { index in
                    Circle()
                        .fill((page ?? 0) == index ? Color.primary : Color.primary.opacity(0.2))
                        .frame(width: 7, height: 7)
                }
            }
            .animation(.snappy(duration: 0.2), value: page)
            .accessibilityHidden(true)
        }
    }
}

/// The post a quote post is quoting: a soft filled card under your own text, with the image
/// (if any) running edge to edge along the top, like a link preview.
struct QuotedPostView: View {
    let quote: QuotedPost
    
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    
    private var avatar: some View {
        Color(.quaternarySystemFill)
            .frame(width: 18, height: 18)
            .overlay {
                if let urlString = quote.avatarURL, let url = URL(string: urlString) {
                    ReviewExportPhotoFill(url: url)
                }
            }
            .clipShape(Circle())
    }
    
    private var box: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let mediaString = quote.mediaURL, let mediaURL = URL(string: mediaString) {
                Color(.quaternarySystemFill)
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .overlay {
                        ReviewExportPhotoFill(url: mediaURL)
                    }
                    .clipped()
            }
            
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    avatar
                    Text(quote.authorName.isEmpty ? "Quoted post" : quote.authorName)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    if !quote.handle.isEmpty {
                        Text("@\(quote.handle)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                
                if !quote.text.isEmpty {
                    Text(quote.text)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.tertiarySystemFill))
        .clipShape(shape)
        .contentShape(shape)
    }
    
    var body: some View {
        if let urlString = quote.url, let url = URL(string: urlString) {
            Link(destination: url) { box }
                .buttonStyle(.plain)
                .accessibilityLabel("Quoted post by \(quote.authorName)")
        } else {
            box
        }
    }
}

struct PostHighlightCard: View {
    let profile: XtraProfile
    let title: String
    let symbol: String
    let tint: Color
    let post: RealPostMetric?
    let emptyMessage: String
    let isLoading: Bool
    /// Opens Post Review for this post. Omitted for replies and while the tile is being exported.
    var onReview: (() -> Void)? = nil
    
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                
                Spacer()
                
                if let post {
                    Text(post.createdAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            
            if let post {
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
                    
                    Spacer()
                    
                    if let urlString = post.url, let url = URL(string: urlString) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.tertiary)
                        }
                        .accessibilityLabel("Open post on X")
                    }
                }
                
                Text(post.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                
                if let quote = post.quote {
                    QuotedPostView(quote: quote)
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
                
                Spacer(minLength: 0)
                
                Divider()
                
                HStack(spacing: 0) {
                    NativePostStatItem(icon: "heart.fill", label: "Likes", value: post.likes, tint: Color.pink)
                    Spacer()
                    NativePostStatItem(icon: "arrow.2.squarepath", label: "Reposts", value: post.reposts, tint: Color.green)
                    Spacer()
                    NativePostStatItem(icon: "bubble.left.fill", label: "Replies", value: post.replies, tint: Color.blue)
                    if post.views > 0 {
                        Spacer()
                        NativePostStatItem(icon: "eye.fill", label: "Views", value: post.views, tint: .secondary)
                    }
                }
                
                if let onReview {
                    Button(action: onReview) {
                        Label("View review", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("View review")
                }
            } else if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Checking recent posts...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else {
                Text(emptyMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nativeiOSTile()
    }
}

struct NativePostStatItem: View {
    let icon: String
    let label: String
    let value: Int
    let tint: Color
    
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint)
            
            VStack(alignment: .leading, spacing: 0) {
                Text(value, format: .number.notation(.compactName))
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Extra tile data

/// This period next to the one before it, for the "Vs Last Week" tile (week, month, quarter or year).
struct WeekComparison: Equatable {
    let posts: Int
    let prevPosts: Int
    let likes: Int
    let prevLikes: Int
    /// Length of each period being compared (7, 30, 90 or 366). Can be shorter than the
    /// dashboard range when history doesn't reach back far enough.
    var periodDays: Int = 7
}

/// Average likes on posts with and without media, for the "Media vs Text" tile.
struct MediaComparison: Equatable {
    let mediaCount: Int
    let textCount: Int
    let mediaAverage: Int
    let textAverage: Int
}

    /// This week's interactions on original posts, split by type, for the "Engagement Mix" tile.
    /// `quotes` is nil when the source already folded quote posts into `reposts`.
    struct EngagementMix: Equatable {
        let likes: Int
        let reposts: Int
        let replies: Int
        var quotes: Int? = nil
        /// Nil when the API gave no bookmark counts, so the slice is left out rather than shown as 0.
        var bookmarks: Int? = nil
        
        var total: Int { likes + reposts + replies + (quotes ?? 0) + (bookmarks ?? 0) }
    }

/// Original posts against replies over the last 7 days, for the "Original vs Replies" tile.
struct PostSplit: Equatable {
    let original: Int
    let replies: Int
    
    var total: Int { original + replies }
}

/// Followers against following, for the "Followers vs Following" tile.
struct FollowSplit: Equatable {
    let followers: Int
    let following: Int
    
    var total: Int { followers + following }
}

// MARK: - Vs Last Week Tile

struct WeekComparisonCard: View {
    let comparison: WeekComparison?
    
    private var noun: String { TilePeriodWords(days: comparison?.periodDays ?? 7).noun }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Vs Last \(TilePeriodWords(days: comparison?.periodDays ?? 7).noun.capitalized)", systemImage: "arrow.left.arrow.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.teal)
                .lineLimit(1)
            
            if let comparison {
                HStack(alignment: .top, spacing: 16) {
                    metric("Posts", now: comparison.posts, before: comparison.prevPosts, noun: noun)
                    metric("Likes", now: comparison.likes, before: comparison.prevLikes, noun: noun)
                }
            } else {
                Spacer(minLength: 0)
                Text("Shows up once there's a week of history to compare.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
    
    private func metric(_ title: String, now: Int, before: Int, noun: String) -> some View {
        let diff = now - before
        let tint: Color = diff > 0 ? .green : (diff < 0 ? .red : .secondary)
        
        return VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(now, format: .number.notation(.compactName))
                .font(.system(.title2, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            HStack(spacing: 3) {
                if diff != 0 {
                    Image(systemName: diff > 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption2.weight(.bold))
                }
                Text(diff == 0
                     ? "Same as last \(noun)"
                     : "\(diff > 0 ? "+" : "")\(diff.formatted()) from \(before.formatted())")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Media vs Text Tile

struct MediaVsTextCard: View {
    let comparison: MediaComparison
    var periodDays: Int = 7
    private var words: TilePeriodWords { TilePeriodWords(days: periodDays) }
    
    
    var body: some View {
        let hasPosts = comparison.mediaCount + comparison.textCount > 0
        let maxValue = max(comparison.mediaAverage, comparison.textAverage, 1)
        
        VStack(alignment: .leading, spacing: 10) {
            Label("Media vs Text", systemImage: "photo.on.rectangle.angled")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.cyan)
                .lineLimit(1)
            
            if hasPosts {
                VStack(spacing: 8) {
                    row("Media", average: comparison.mediaAverage, count: comparison.mediaCount,
                        tint: .cyan, maxValue: maxValue)
                    row("Text", average: comparison.textAverage, count: comparison.textCount,
                        tint: .indigo, maxValue: maxValue)
                }
                
                Text("Avg likes per post \u{00B7} \(comparison.mediaCount) with media, \(comparison.textCount) text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Spacer(minLength: 0)
                Text("Post this \(words.noun) to compare photos and videos against text.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nativeiOSTile()
        .accessibilityElement(children: .combine)
    }
    
    private func row(_ title: String, average: Int, count: Int, tint: Color, maxValue: Int) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(width: 42, alignment: .leading)
            
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    if count > 0 {
                        Capsule()
                            .fill(tint.gradient)
                            .frame(width: max(8, proxy.size.width * CGFloat(average) / CGFloat(maxValue)))
                    }
                }
            }
            .frame(height: 10)
            
            Text(count > 0 ? average.formatted() : "–")
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .monospacedDigit()
                .frame(minWidth: 36, alignment: .trailing)
        }
    }
}

// MARK: - Engagement Mix Tile

/// A donut of likes, reposts, replies, quotes and bookmarks on this week's original posts.
struct EngagementMixCard: View {
    let mix: EngagementMix
    var periodDays: Int = 7
    private var words: TilePeriodWords { TilePeriodWords(days: periodDays) }
    @State private var showsRepostNote = false
    
    private struct Slice: Identifiable {
        let id: String
        let label: String
        let value: Int
        let color: Color
    }
    
    private var slices: [Slice] {
        var result = [
            Slice(id: "likes", label: "Likes", value: mix.likes, color: .pink),
            Slice(id: "reposts", label: "Reposts", value: mix.reposts, color: .green),
            Slice(id: "replies", label: "Replies", value: mix.replies, color: .blue)
        ]
        if let quotes = mix.quotes {
            result.append(Slice(id: "quotes", label: "Quotes", value: quotes, color: .purple))
        }
        // Left out when the API gave no bookmark counts, rather than showing a false 0.
        if let bookmarks = mix.bookmarks {
            result.append(Slice(id: "bookmarks", label: "Saves", value: bookmarks, color: .orange))
        }
        return result
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Engagement Mix", systemImage: "chart.pie.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.purple)
                .lineLimit(1)
            
            if mix.total == 0 {
                Spacer(minLength: 0)
                Text(mix.quotes == nil
                     ? "No likes, reposts, replies or saves on this \(words.noun)'s posts yet."
                     : "No likes, reposts, replies, quotes or saves on this \(words.noun)'s posts yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                HStack(spacing: 18) {
                    donut
                    legend
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(18)
        .overlay(alignment: .topTrailing) {
            if mix.quotes == nil {
                Button {
                    showsRepostNote = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(12)
                .accessibilityLabel("About reposts")
                .popover(isPresented: $showsRepostNote, arrowEdge: .top) {
                    Text(XtraDashboardViewModel.repostsQuoteNote)
                        .font(.footnote)
                        .padding()
                        .frame(maxWidth: 280)
                        .presentationCompactAdaptation(.popover)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .nativeiOSTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Engagement mix, \(words.sincePhrase)")
        .accessibilityValue(slices.map { "\($0.label) \($0.value)" }.joined(separator: ", "))
    }
    
    private var donut: some View {
        Chart(slices.filter { $0.value > 0 }) { slice in
            SectorMark(
                angle: .value("Count", slice.value),
                innerRadius: .ratio(0.64),
                angularInset: 1.5
            )
            .cornerRadius(4)
            .foregroundStyle(slice.color)
        }
        .chartLegend(.hidden)
        .chartBackground { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let rect = geo[anchor]
                    VStack(spacing: 0) {
                        Text(mix.total, format: .number.notation(.compactName))
                            .font(.system(.title3, design: .rounded).weight(.bold))
                        Text("total")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .frame(minHeight: 110, idealHeight: 130, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
    }
    
    /// One line per slice (count, then percent) so five rows take no more height than four
    /// stacked ones did, and the tile doesn't grow.
    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(slices) { slice in
                HStack(spacing: 8) {
                    Circle()
                        .fill(slice.color)
                        .frame(width: 9, height: 9)
                    Text(slice.label)
                        .font(.subheadline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 6)
                    Text(slice.value, format: .number.notation(.compactName))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                    Text(percentText(slice.value))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 30, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
    
    private func percentText(_ value: Int) -> String {
        guard mix.total > 0 else { return "0%" }
        let percent = Double(value) / Double(mix.total) * 100
        if value > 0 && percent < 1 { return "<1%" }
        return String(format: "%.0f%%", percent)
    }
}

// MARK: - Original vs Replies Tile

/// Two counts on one bar. The divider sits where the ratio puts it, like a results bar:
/// more original posts pushes it right, more replies pushes it left. The faint tick marks
/// an even split.
struct PostSplitCard: View {
    /// Nil until a replies check has worked.
    let split: PostSplit?
    /// Why the last replies check failed, or nil if it didn't.
    var failureReason: String? = nil
    var periodDays: Int = 7
    private var words: TilePeriodWords { TilePeriodWords(days: periodDays) }
    
    private var originalShare: Double {
        guard let split, split.total > 0 else { return 0.5 }
        return Double(split.original) / Double(split.total)
    }
    
    private var accessibilityValueText: String {
        if let split { return "\(split.original) original, \(split.replies) replies" }
        return failureReason != nil ? "Couldn't load replies" : "Loading replies"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Original vs Replies", systemImage: "bubble.left.and.bubble.right.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.indigo)
                .lineLimit(1)
            
            if let split {
                if split.total == 0 {
                    Spacer(minLength: 0)
                    Text("No posts in the \(words.sincePhrase).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    HStack(alignment: .lastTextBaseline) {
                        side("Original", count: split.original, share: originalShare, alignment: .leading)
                        Spacer(minLength: 8)
                        side("Replies", count: split.replies, share: 1 - originalShare, alignment: .trailing)
                    }
                    
                    VStack(alignment: .leading, spacing: 6) {
                        SplitBar(leadingShare: originalShare, leadingColor: .indigo, trailingColor: .blue)
                            .frame(height: 14)
                        Text(words.lastTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else if let failureReason {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Couldn't load replies.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("\(failureReason). Pull down to retry.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading replies\u{2026}")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nativeiOSTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Original posts versus replies, \(words.sincePhrase)")
        .accessibilityValue(accessibilityValueText)
    }
    
    private func side(_ label: String, count: Int, share: Double, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(count, format: .number)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .lineLimit(1)
            Text("\(label) \u{00B7} \(Int((share * 100).rounded()))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// Same look as the Original vs Replies tile, but for followers against following. Followers
/// sit on the left, so a bar pushed to the right means more people follow you than you follow.
struct FollowSplitCard: View {
    let split: FollowSplit
    /// The ratio as the Follower Ratio tile writes it (for example "2.4x"), shown under the bar.
    var ratioText: String? = nil
    
    private var followersShare: Double {
        guard split.total > 0 else { return 0.5 }
        return Double(split.followers) / Double(split.total)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Followers vs Following", systemImage: "person.2.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.blue)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            
            if split.total == 0 {
                Spacer(minLength: 0)
                Text("No follower data yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .lastTextBaseline) {
                    side("Followers", count: split.followers, share: followersShare, alignment: .leading)
                    Spacer(minLength: 8)
                    side("Following", count: split.following, share: 1 - followersShare, alignment: .trailing)
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    SplitBar(leadingShare: followersShare, leadingColor: .blue, trailingColor: .teal)
                        .frame(height: 14)
                    Text(ratioText.map { "Ratio \u{00B7} \($0)" } ?? "Followers / Following")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nativeiOSTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Followers versus following")
        .accessibilityValue("\(split.followers) followers, \(split.following) following")
    }
    
    private func side(_ label: String, count: Int, share: Double, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(count, format: .number)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("\(label) \u{00B7} \(Int((share * 100).rounded()))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

struct SplitBar: View {
    let leadingShare: Double
    let leadingColor: Color
    let trailingColor: Color
    
    private let gap: CGFloat = 3
    private let minimumSegment: CGFloat = 8
    
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let hasBoth = leadingShare > 0 && leadingShare < 1
            let usable = max(0, width - gap)
            // A small share still gets a visible sliver.
            let leadingWidth: CGFloat = hasBoth
                ? min(max(usable * leadingShare, minimumSegment), max(minimumSegment, usable - minimumSegment))
                : width
            
            HStack(spacing: hasBoth ? gap : 0) {
                if leadingShare > 0 {
                    Rectangle()
                        .fill(leadingColor.gradient)
                        .frame(width: leadingWidth)
                }
                if leadingShare < 1 {
                    Rectangle()
                        .fill(trailingColor.gradient)
                }
            }
            .frame(width: width, height: proxy.size.height)
            .clipShape(Capsule())
            .overlay {
                // Even-split marker.
                Rectangle()
                    .fill(Color.primary.opacity(0.35))
                    .frame(width: 1.5, height: proxy.size.height + 8)
                    .position(x: width / 2, y: proxy.size.height / 2)
            }
            .animation(.snappy(duration: 0.4), value: leadingShare)
        }
    }
}
