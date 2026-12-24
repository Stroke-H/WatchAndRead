import SwiftUI

// MARK: - 统一玻璃顶栏 (GlassHeaderBar)
public struct GlassHeaderBar: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    public let title: String
    public let accentColor: Color
    public var weeklyValues: [Double]?
    public var weeklyTotalText: String?
    public var onImportTapped: (() -> Void)?
    public var trailingView: AnyView?
    
    public init(
        title: String,
        accentColor: Color = DSTheme.Colors.accent,
        weeklyValues: [Double]? = nil,
        weeklyTotalText: String? = nil,
        onImportTapped: (() -> Void)? = nil,
        trailingView: AnyView? = nil
    ) {
        self.title = title
        self.accentColor = accentColor
        self.weeklyValues = weeklyValues
        self.weeklyTotalText = weeklyTotalText
        self.onImportTapped = onImportTapped
        self.trailingView = trailingView
    }
    
    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // 模块大标题
            Text(title)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .foregroundStyle(DSTheme.Colors.primaryText)
                .lineLimit(1)
            
            // 紧随标题的近7天微型折线图 (上下垂直居中对齐)
            if let weekly = weeklyValues, !weekly.isEmpty {
                WeeklyStatsMiniSparkline(
                    values: weekly,
                    accentColor: accentColor,
                    totalText: weeklyTotalText ?? "\(String(format: "%.1f", weekly.reduce(0, +)))h",
                    moduleTitle: title
                )
            }
            
            Spacer()
            
            // 自定义尾部控件 (如原生 Menu 气泡) 或标准导入操作按钮
            if let trailingView = trailingView {
                trailingView
                    .fixedSize()
            } else if let onImportTapped = onImportTapped {
                Button(action: {
                    #if canImport(UIKit)
                    if ContextMenuStateTracker.shared.isMenuInteracting {
                        ContextMenuStateTracker.shared.dismissActiveMenu()
                        return
                    }
                    #endif
                    onImportTapped()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                        Text("导入")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .nativeHeaderControlGlass(in: Capsule())
                }
                .buttonStyle(HeaderGlassPressButtonStyle())
                .fixedSize()
            }
        }
        .padding(.horizontal, phoneLayout.contentInset)
        .padding(.vertical, DSTheme.Spacing.sm)
        .liquidGlassBar()
    }
}

// MARK: - 微型近一周时长统计折线图 (WeeklyStatsMiniSparkline)
public struct WeeklyStatsMiniSparkline: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    public let values: [Double] // 周一至周日 7 天数值
    public let accentColor: Color
    public let totalText: String
    public let moduleTitle: String
    
    @State private var isDetailPresented: Bool = false
    
    public init(
        values: [Double],
        accentColor: Color,
        totalText: String,
        moduleTitle: String = "本模块"
    ) {
        self.values = values
        self.accentColor = accentColor
        self.totalText = totalText
        self.moduleTitle = moduleTitle
    }
    
    public var body: some View {
        Button(action: { isDetailPresented = true }) {
            HStack(spacing: 6) {
                // 迷你 7 节点折线走势画布
                SparklineCanvas(values: values, accentColor: accentColor)
                    .frame(width: phoneLayout.sparklineWidth, height: 22)
                
                VStack(alignment: .trailing, spacing: 1) {
                    Text("近7天")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                    Text(totalText)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            // WEEKLY-STATS-WIDTH-V1: Grow the glass capsule to fit the complete duration label.
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            // HOME-EMPTY-STATS-GLASS-V1: Preserve colored chart/text on a native glass surface.
            .nativeHeaderControlGlass(in: Capsule())
        }
        .buttonStyle(HeaderGlassPressButtonStyle())
        .sheet(isPresented: $isDetailPresented) {
            WeeklyStatsDetailSheet(
                moduleTitle: moduleTitle,
                values: values,
                totalText: totalText,
                accentColor: accentColor
            )
            .presentationDetents([.height(388), .large])
            .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Sparkline 微型平滑曲线绘制器
struct SparklineCanvas: View {
    let values: [Double]
    let accentColor: Color
    
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let count = max(values.count, 2)
            
            // 计算有效走势：如果有真实数据按比例展现起伏；若全部为0则展现平稳基准线
            let total = values.reduce(0, +)
            let plotValues: [Double] = {
                if total > 0.0001 {
                    let maxV = max(values.max() ?? 1.0, 0.1)
                    return values.map { $0 / maxV }
                } else {
                    return Array(repeating: 0.25, count: count)
                }
            }()
            
            let maxVal = max(plotValues.max() ?? 1.0, 0.25)
            let minVal = min(plotValues.min() ?? 0.0, 0.0)
            let range = max(maxVal - minVal, 0.1)
            
            let points: [CGPoint] = plotValues.enumerated().map { idx, val in
                let x = CGFloat(idx) / CGFloat(count - 1) * w
                let normalized = CGFloat((val - minVal) / range)
                let y = total > 0.0001 ? (h - (normalized * (h - 6)) - 3) : (h * 0.68)
                return CGPoint(x: x, y: y)
            }
            
            ZStack {
                // 下方渐变填充区
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: CGPoint(x: first.x, y: h))
                    path.addLine(to: first)
                    for pt in points.dropFirst() {
                        path.addLine(to: pt)
                    }
                    if let last = points.last {
                        path.addLine(to: CGPoint(x: last.x, y: h))
                    }
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(0.35), accentColor.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                
                // 折线描边
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for pt in points.dropFirst() {
                        path.addLine(to: pt)
                    }
                }
                .stroke(
                    accentColor,
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                )
                
                // 今日节点高亮小圆点
                if let last = points.last {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 4, height: 4)
                        .background(
                            Circle()
                                .fill(accentColor)
                                .frame(width: 8, height: 8)
                        )
                        .position(last)
                }
            }
        }
    }
}

// MARK: - 周统计详情抽屉视图 (WeeklyStatsDetailSheet)
struct WeeklyStatsDetailSheet: View {
    let moduleTitle: String
    let values: [Double]
    let totalText: String
    let accentColor: Color
    
    let days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    
    /// 识别当前模块类型代号（用于匹配文案与读取持久化统计数据）
    private var moduleStorageKey: String {
        if moduleTitle.contains("小说") { return "小说" }
        if moduleTitle.contains("漫画") { return "漫画" }
        if moduleTitle.contains("视频") { return "视频" }
        if moduleTitle.contains("音乐") { return "音乐" }
        return moduleTitle
    }
    
    /// 左小方块标题：读完全本 / 看完全本 / 看完视频 / 听完音乐
    private var completedCardTitle: String {
        switch moduleStorageKey {
        case "小说": return "读完全本"
        case "漫画": return "看完全本"
        case "视频": return "看完视频"
        case "音乐": return "听完音乐"
        default: return "读完全本"
        }
    }
    
    /// 左小方块量词单位
    private var completedCardUnit: String {
        switch moduleStorageKey {
        case "小说", "漫画": return "本"
        case "视频": return "个"
        case "音乐": return "首"
        default: return "项"
        }
    }
    
    /// 左小方块图标
    private var completedCardIcon: String {
        switch moduleStorageKey {
        case "小说": return "book.closed.fill"
        case "漫画": return "photo.on.rectangle.angled"
        case "视频": return "play.rectangle.fill"
        case "音乐": return "music.note"
        default: return "checkmark.circle.fill"
        }
    }
    
    /// 右小方块标题：阅读时长 / 阅读时长 / 观影时长 / 聆听时长
    private var durationCardTitle: String {
        switch moduleStorageKey {
        case "小说", "漫画": return "阅读时长"
        case "视频": return "观影时长"
        case "音乐": return "聆听时长"
        default: return "阅读时长"
        }
    }
    
    /// 读取已完成数量
    private var completedCount: Int {
        UserDefaults.standard.integer(forKey: "stats_completed_\(moduleStorageKey)")
    }
    
    /// 读取累计总时长（小时）
    private var cumulativeDurationHours: Double {
        let saved = UserDefaults.standard.double(forKey: "stats_total_hours_\(moduleStorageKey)")
        let weeklySum = values.reduce(0, +)
        return max(saved, weeklySum)
    }
    
    /// 格式化时长数值与单位
    private var formattedDurationValueAndUnit: (value: String, unit: String) {
        let hours = cumulativeDurationHours
        if hours <= 0.0001 {
            return ("0.0", "小时")
        } else if hours < 0.1 {
            let mins = max(Int(round(hours * 60.0)), 1)
            return ("\(mins)", "分钟")
        } else {
            return (String(format: "%.1f", hours), "小时")
        }
    }
    
    /// 读取当月每一天（1日 ~ 月末）的每日时长数据
    private var monthlyDailyHours: [Double] {
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let daysCount = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        if let saved = UserDefaults.standard.array(forKey: "stats_monthly_hours_\(moduleStorageKey)") as? [Double],
           saved.count == daysCount {
            return saved
        }
        return Array(repeating: 0.0, count: daysCount)
    }
    
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                // 1. 顶部标题与周总时长
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("时光追踪")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                        Text("记录你在这个模块的专注沉浸时长")
                            .font(.system(size: 11))
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("本周时长")
                            .font(.system(size: 10))
                            .foregroundStyle(DSTheme.Colors.secondaryText)
                        Text(totalText)
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundStyle(accentColor)
                    }
                }
                .padding(.top, 16)
                
                // 2. 7天柱状图（新的一周无数据时，周一～周日圆柱高度完全一致）
                HStack(alignment: .bottom, spacing: 10) {
                    let paddedValues: [Double] = {
                        if values.count >= 7 { return Array(values.prefix(7)) }
                        return values + Array(repeating: 0.0, count: 7 - values.count)
                    }()
                    let total = paddedValues.reduce(0, +)
                    let maxVal = max(paddedValues.max() ?? 1.0, 0.1)
                    let weekday = Calendar.current.component(.weekday, from: Date())
                    let todayIndex = (weekday + 5) % 7 // 周一对应 0 ... 周日对应 6
                    let uniformBaseHeight: CGFloat = 20
                    
                    ForEach(0..<7, id: \.self) { idx in
                        let val = paddedValues[idx]
                        let isToday = (idx == todayIndex)
                        // 新的一周无数据时，周一～周日的圆柱严格等高（uniformBaseHeight = 20pt）；
                        // 有数据时，按真实时长比例在 20pt ~ 88pt 之间线性伸缩
                        let barHeight: CGFloat = {
                            guard total > 0.0001 && val > 0.0001 else {
                                return uniformBaseHeight
                            }
                            let ratio = CGFloat(min(max(val / maxVal, 0.0), 1.0))
                            return uniformBaseHeight + ratio * 68
                        }()
                        
                        let valueLabel: String = {
                            guard val > 0.0001 else { return "0.0" }
                            if val < 0.1 { return "<0.1" }
                            return String(format: "%.1f", val)
                        }()
                        
                        VStack(spacing: 6) {
                            Text(valueLabel)
                                .font(.system(size: 9, weight: isToday ? .bold : .regular, design: .monospaced))
                                .foregroundStyle(isToday ? accentColor : DSTheme.Colors.secondaryText)
                            
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isToday ? accentColor.gradient : Color.primary.opacity(0.12).gradient)
                                .frame(height: barHeight)
                            
                            Text(days[idx])
                                .font(.system(size: 10, weight: isToday ? .bold : .medium))
                                .foregroundStyle(isToday ? accentColor : DSTheme.Colors.secondaryText)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 120, alignment: .bottom)
                .padding(14)
                .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                
                // 3. 柱状图下方的 2 个统计小方块（完成数量 + 专注时长）
                HStack(spacing: 12) {
                    // 左方块：读完本书 / 看完本书 / 看完视频 / 听完音乐
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: completedCardIcon)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(accentColor)
                                .frame(width: 24, height: 24)
                                .background(accentColor.opacity(0.14), in: Circle())
                            
                            Text(completedCardTitle)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                            
                            Spacer(minLength: 0)
                        }
                        
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(completedCount)")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.primaryText)
                            Text(completedCardUnit)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                    
                    // 右方块：阅读时长 / 阅读时长 / 观影时长 / 聆听时长
                    let durationInfo = formattedDurationValueAndUnit
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(accentColor)
                                .frame(width: 24, height: 24)
                                .background(accentColor.opacity(0.14), in: Circle())
                            
                            Text(durationCardTitle)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                            
                            Spacer(minLength: 0)
                        }
                        
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(durationInfo.value)
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(accentColor)
                            Text(durationInfo.unit)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(DSTheme.Colors.secondaryText)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
                }
                
                // 4. 小方块下方的整月时长热力图
                MonthlyDurationHeatmapCard(
                    dailyHours: monthlyDailyHours,
                    accentColor: accentColor,
                    durationLabel: durationCardTitle
                )

                // PRIVACY-ENTRY-V1: Shared by all four modules; follows the heatmap in the scroll content.
                PolicyInformationLinksView(accentColor: accentColor)
            }
            .padding(.horizontal, DSTheme.Spacing.md)
            .padding(.bottom, 24)
        }
        .background(DSTheme.Colors.background.ignoresSafeArea())
    }
}

// MARK: - 整月时长热力图卡片 (MonthlyDurationHeatmapCard)
private struct MonthlyDurationHeatmapCard: View {
    let dailyHours: [Double]
    let accentColor: Color
    let durationLabel: String
    
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
    
    private var calendarInfo: (year: Int, month: Int, todayDay: Int, leadingEmptyDays: Int) {
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let year = cal.component(.year, from: now)
        let month = cal.component(.month, from: now)
        let todayDay = cal.component(.day, from: now)
        
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = 1
        let firstDate = cal.date(from: comps) ?? now
        let firstWeekday = cal.component(.weekday, from: firstDate)
        let leadingEmpty = (firstWeekday + 5) % 7 // 周一=0 ... 周日=6
        return (year, month, todayDay, leadingEmpty)
    }
    
    private var monthTotalHoursText: String {
        let total = dailyHours.reduce(0, +)
        if total <= 0.0001 {
            return "0.0h"
        } else if total < 0.1 {
            return "<0.1h"
        }
        return String(format: "%.1fh", total)
    }
    
    private func heatLevelOpacity(for hours: Double, maxHours: Double) -> Double {
        guard hours > 0.0001 else { return 0.0 }
        let ratio = min(max(hours / max(maxHours, 0.5), 0.0), 1.0)
        if ratio < 0.25 { return 0.28 }
        if ratio < 0.55 { return 0.50 }
        if ratio < 0.80 { return 0.72 }
        return 0.92
    }
    
    var body: some View {
        let info = calendarInfo
        let maxDayHours = max(dailyHours.max() ?? 0.5, 0.5)
        
        VStack(alignment: .leading, spacing: 10) {
            // 热力图顶栏：月份标题 + 图例与月度总计
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    // PRIVACY-ENTRY-V1: Treat calendar components as text, without locale digit grouping.
                    Text("\(String(info.year))年\(String(info.month))月 · \(durationLabel)热力图")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.primaryText)
                    Text("本月累计 \(monthTotalHoursText)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
                
                Spacer()
                
                // 颜色深浅图例 (少 -> 多)
                HStack(spacing: 3) {
                    Text("少")
                        .font(.system(size: 9))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                    
                    ForEach([0.0, 0.28, 0.50, 0.72, 0.92], id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(level == 0 ? Color.primary.opacity(0.07) : accentColor.opacity(level))
                            .frame(width: 10, height: 10)
                    }
                    
                    Text("多")
                        .font(.system(size: 9))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                }
            }
            
            // 星期表头 (周一 ~ 周日)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(weekdays, id: \.self) { wd in
                    Text(wd)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(DSTheme.Colors.secondaryText)
                        .frame(maxWidth: .infinity)
                }
            }
            
            // 整月日期热力格网
            LazyVGrid(columns: columns, spacing: 6) {
                // 月初前导空白占位格
                ForEach(0..<info.leadingEmptyDays, id: \.self) { _ in
                    Color.clear
                        .frame(height: 32)
                }
                
                // 1日 ~ 月末每日热力格
                ForEach(0..<dailyHours.count, id: \.self) { idx in
                    let dayNumber = idx + 1
                    let hours = dailyHours[idx]
                    let isToday = (dayNumber == info.todayDay)
                    let heatOpacity = heatLevelOpacity(for: hours, maxHours: maxDayHours)
                    let hasData = hours > 0.0001
                    
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(hasData ? accentColor.opacity(heatOpacity) : Color.primary.opacity(0.06))
                        
                        if isToday {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(accentColor, lineWidth: 1.4)
                        }
                        
                        VStack(spacing: 1) {
                            Text("\(dayNumber)")
                                .font(.system(size: 10, weight: isToday || hasData ? .bold : .medium, design: .rounded))
                                .foregroundStyle(
                                    heatOpacity >= 0.65
                                        ? Color.white
                                        : (isToday ? accentColor : DSTheme.Colors.primaryText)
                                )
                            
                            if hasData {
                                Text(hours < 0.1 ? "<0.1h" : String(format: "%.1fh", hours))
                                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(
                                        heatOpacity >= 0.65
                                            ? Color.white.opacity(0.92)
                                            : accentColor
                                    )
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .frame(height: 32)
                }
            }
        }
        .padding(14)
        .liquidGlass(cornerRadius: DSTheme.CornerRadius.card)
    }
}

// MARK: - 全局底部悬浮搜索状态协调器 (滑动唤醒 3s 自动隐藏 + 原地丝滑放大成液态玻璃搜索栏)
@Observable
public final class FloatingSearchCoordinator: @unchecked Sendable {
    public static let shared = FloatingSearchCoordinator()
    
    /// 搜索药丸按钮是否可见（用户上下滑动时唤起，3秒无滑动且未展开时自动消失）
    public var isPillVisible: Bool = false
    /// 是否已从搜索按钮放大展开为完整液态玻璃搜索栏
    public var isExpanded: Bool = false
    /// 当前搜索关键词
    public var searchText: String = ""
    
    private var autoHideTask: Task<Void, Never>? = nil
    private var lastScrollTriggerTime: TimeInterval = 0
    
    private init() {}
    
    /// 当检测到用户上下滑动列表时调用：立刻显示底部搜索按钮，并重置 3 秒自动隐藏倒计时
    @MainActor
    public func notifyVerticalScroll() {
        let now = ProcessInfo.processInfo.systemUptime
        if !isPillVisible {
            AdaptiveHighRefreshManager.shared.boost(duration: 0.6)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                isPillVisible = true
            }
        }
        // 节流重置计时器，避免每帧滑动都重建 Task
        if now - lastScrollTriggerTime > 0.12 {
            lastScrollTriggerTime = now
            scheduleAutoHide(seconds: 3.0)
        }
    }
    
    /// 点击底部搜索按钮：停止自动隐藏，原地丝滑放大展开成液态玻璃搜索栏
    @MainActor
    public func expandToSearchBar() {
        autoHideTask?.cancel()
        autoHideTask = nil
        AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            isPillVisible = true
            isExpanded = true
        }
    }
    
    /// 点击取消或收起搜索栏：丝滑缩回为搜索按钮，并开启 3 秒后自动消失计时
    @MainActor
    public func collapseToPill(clearText: Bool = true) {
        if clearText {
            searchText = ""
        }
        AdaptiveHighRefreshManager.shared.boost(duration: 0.65)
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            isExpanded = false
        }
        scheduleAutoHide(seconds: 3.0)
    }
    
    /// 切换底部 Tab 或进入正文阅读器时重置搜索状态
    @MainActor
    public func resetOnContextChange() {
        autoHideTask?.cancel()
        autoHideTask = nil
        searchText = ""
        if isExpanded || isPillVisible {
            AdaptiveHighRefreshManager.shared.boost(duration: 0.55)
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                isExpanded = false
                isPillVisible = false
            }
        }
    }
    
    @MainActor
    public func scheduleAutoHide(seconds: Double = 3.0) {
        autoHideTask?.cancel()
        guard !isExpanded else { return }
        let nanoseconds = UInt64(seconds * 1_000_000_000)
        autoHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard let self = self, !Task.isCancelled else { return }
            if !self.isExpanded {
                AdaptiveHighRefreshManager.shared.boost(duration: 0.6)
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                    self.isPillVisible = false
                }
            }
        }
    }
}

// MARK: - 原生苹果 iOS 26 水滴凸透镜液态玻璃胶囊表面 (LiquidGlassCapsuleSurface)
public struct LiquidGlassCapsuleSurface: View {
    public let isLight: Bool
    public let isExpanded: Bool
    public let useMaterialBlur: Bool
    
    public init(isLight: Bool, isExpanded: Bool = false, useMaterialBlur: Bool = true) {
        self.isLight = isLight
        self.isExpanded = isExpanded
        self.useMaterialBlur = useMaterialBlur
    }
    
    public var body: some View {
        ZStack {
            // 1. 系统原生超薄实时高斯模糊材质层（当已处于外层毛玻璃控制栏内部时可关闭，避免多层 CABackdropLayer 嵌套离屏渲染掉帧）
            if useMaterialBlur {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
            }
            
            // 2. 极高通透度的水晶玻璃折射底色（保留底层画面色彩与光影穿透）
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isLight ? [
                            Color.white.opacity(useMaterialBlur ? 0.42 : 0.62),
                            Color.white.opacity(useMaterialBlur ? 0.18 : 0.34),
                            Color.white.opacity(useMaterialBlur ? 0.30 : 0.48)
                        ] : [
                            Color.white.opacity(useMaterialBlur ? 0.16 : 0.22),
                            Color.white.opacity(useMaterialBlur ? 0.06 : 0.10),
                            Color.white.opacity(useMaterialBlur ? 0.11 : 0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            
            // 3. 顶部水滴凸透镜弧面高光层
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isLight ? 0.58 : 0.28),
                            Color.white.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
                .padding(1)
            
            // 4. 对角菲涅尔镜面高光玻璃描边（左上与右下高光折射）
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(isLight ? 0.95 : 0.65), location: 0.0),
                            .init(color: Color.white.opacity(isLight ? 0.35 : 0.16), location: 0.45),
                            .init(color: Color.white.opacity(isLight ? 0.25 : 0.10), location: 0.65),
                            .init(color: Color.white.opacity(isLight ? 0.78 : 0.45), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
        }
        .shadow(
            color: Color.black.opacity(isLight ? 0.10 : 0.28),
            radius: 8,
            x: 0,
            y: 3
        )
    }
}

// MARK: - 统一原生原生液态玻璃搜索栏 (GlassSearchBar)
public struct GlassSearchBar: View {
    @Binding public var text: String
    public var placeholder: String
    @Environment(\.colorScheme) private var colorScheme
    
    public init(text: Binding<String>, placeholder: String = "搜索本地内容...") {
        self._text = text
        self.placeholder = placeholder
    }
    
    private var isLight: Bool { colorScheme == .light }
    
    public var body: some View {
        HStack(spacing: DSTheme.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isLight ? Color.black.opacity(0.50) : Color.white.opacity(0.68))
            
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(.subheadline, design: .rounded))
                .foregroundStyle(isLight ? Color.black.opacity(0.90) : Color.white.opacity(0.95))
            
            if !text.isEmpty {
                Button(action: { text = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(isLight ? Color.black.opacity(0.38) : Color.white.opacity(0.48))
                        .font(.system(size: 15))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, DSTheme.Spacing.md)
        .padding(.vertical, 9)
        .background {
            LiquidGlassCapsuleSurface(isLight: isLight, isExpanded: true)
        }
    }
}

// MARK: - 原地丝滑放大变形的液态玻璃「搜索按钮 <-> 搜索栏」组件 (MorphingGlassSearchPillBar)
public struct MorphingGlassSearchPillBar: View {
    @Environment(\.phoneLayout) private var phoneLayout // [IPHONE-LAYOUT-V4]
    @Bindable public var coordinator: FloatingSearchCoordinator
    public var placeholder: String
    
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isInputFocused: Bool
    @State private var isPressed: Bool = false
    @State private var restingMaxY: CGFloat = 0
    @State private var keyboardLiftOffset: CGFloat = 0
    
    public init(
        coordinator: FloatingSearchCoordinator = .shared,
        placeholder: String = "搜索本地内容..."
    ) {
        self.coordinator = coordinator
        self.placeholder = placeholder
    }
    
    private var isLight: Bool { colorScheme == .light }
    
    private var collapsedWidth: CGFloat { phoneLayout.searchPillWidth }
    private let collapsedHeight: CGFloat = 34
    private let expandedHeight: CGFloat = 44
    
    private func dismissKeyboard() {
        isInputFocused = false
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .forEach { $0.endEditing(true) }
        #endif
    }
    
    public var body: some View {
        GeometryReader { proxy in
            let fullWidth = max(proxy.size.width, collapsedWidth)
            let currentWidth = coordinator.isExpanded ? fullWidth : collapsedWidth
            let currentHeight = coordinator.isExpanded ? expandedHeight : collapsedHeight
            
            ZStack {
                // 单一持久液态玻璃胶囊容器：从 88x34 搜索按钮直接按物理弹簧插值放大为 fullWidthx44 搜索栏
                ZStack {
                    // 1. 紧凑药丸态内容 ("🔍 搜索")
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isLight ? Color.black.opacity(0.72) : Color.white.opacity(0.88))
                        
                        Text("搜索")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(isLight ? Color.black.opacity(0.78) : Color.white.opacity(0.92))
                    }
                    .fixedSize()
                    .opacity(coordinator.isExpanded ? 0 : 1)
                    .scaleEffect(coordinator.isExpanded ? 1.12 : 1.0)
                    .allowsHitTesting(!coordinator.isExpanded)
                    
                    // 2. 放大展开态搜索栏内容 (固定按展开宽度排版，由外层胶囊遮罩丝滑向两侧展开，彻底杜绝 TextField 布局跳变)
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isLight ? Color.black.opacity(0.52) : Color.white.opacity(0.72))
                        
                        TextField(placeholder, text: $coordinator.searchText)
                            .focused($isInputFocused)
                            .disabled(!coordinator.isExpanded)
                            .textFieldStyle(.plain)
                            .font(.system(size: 15, weight: .regular, design: .rounded))
                            .foregroundStyle(isLight ? Color.black.opacity(0.90) : Color.white.opacity(0.95))
                            .submitLabel(.search)
                            .onSubmit {
                                dismissKeyboard()
                            }
                        
                        if !coordinator.searchText.isEmpty {
                            Button {
                                coordinator.searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(isLight ? Color.black.opacity(0.38) : Color.white.opacity(0.48))
                            }
                            .buttonStyle(.plain)
                            .transition(.scale.combined(with: .opacity))
                        }
                        
                        Rectangle()
                            .fill(isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.20))
                            .frame(width: 0.8, height: 15)
                        
                        Button {
                            dismissKeyboard()
                            coordinator.collapseToPill(clearText: true)
                        } label: {
                            Text("取消")
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(isLight ? Color.black.opacity(0.68) : Color.white.opacity(0.84))
                                .padding(.vertical, 4)
                                .padding(.horizontal, 2)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 15)
                    .frame(width: fullWidth, height: expandedHeight)
                    .opacity(coordinator.isExpanded ? 1 : 0)
                    .scaleEffect(coordinator.isExpanded ? 1.0 : 0.92)
                    .allowsHitTesting(coordinator.isExpanded)
                }
                .frame(width: currentWidth, height: currentHeight)
                .clipShape(Capsule(style: .continuous))
                // HOME-SEARCH-GLASS-V1: Match the reader's native glass without changing geometry.
                .nativeReaderSearchGlass()
                .contentShape(Capsule(style: .continuous))
                .scaleEffect(!coordinator.isExpanded && isPressed ? 0.94 : 1.0)
                .onTapGesture {
                    guard !coordinator.isExpanded else { return }
                    coordinator.expandToSearchBar()
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !coordinator.isExpanded && !isPressed {
                                withAnimation(.spring(response: 0.2, dampingFraction: 0.75)) {
                                    isPressed = true
                                }
                            }
                        }
                        .onEnded { _ in
                            if isPressed {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.75)) {
                                    isPressed = false
                                }
                            }
                        }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                if keyboardLiftOffset == 0 && !coordinator.isExpanded {
                    restingMaxY = proxy.frame(in: .global).maxY
                }
            }
            .onChange(of: proxy.frame(in: .global).maxY) { _, newMaxY in
                if keyboardLiftOffset == 0 && !coordinator.isExpanded && abs(restingMaxY - newMaxY) > 2.0 {
                    restingMaxY = newMaxY
                }
            }
        }
        .frame(height: coordinator.isExpanded ? expandedHeight : collapsedHeight)
        .padding(.horizontal, DSTheme.Spacing.md)
        .offset(y: -keyboardLiftOffset)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: coordinator.isExpanded)
        .onChange(of: coordinator.isExpanded) { _, expanded in
            if !expanded {
                dismissKeyboard()
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    keyboardLiftOffset = 0
                }
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notif in
            guard coordinator.isExpanded,
                  let endFrame = notif.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
                return
            }
            let screenHeight = UIScreen.main.bounds.height
            if endFrame.minY >= screenHeight - 10 {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    keyboardLiftOffset = 0
                }
            } else {
                let baseMaxY = restingMaxY > 0 ? restingMaxY : (screenHeight - 95)
                let neededLift = max(0, baseMaxY - endFrame.minY + 10)
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    keyboardLiftOffset = neededLift
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                keyboardLiftOffset = 0
            }
        }
        #endif
    }
}

// MARK: - 列表上下滑动无侵入检测修饰器 (挂载于 ScrollView 内容上，100% 复用原生 UIScrollView.panGestureRecognizer)
public extension View {
    /// 监听所在 ScrollView 的上下滑动操作，唤醒底部搜索按钮并維持 3 秒显示
    func trackVerticalScrollForSearchPill() -> some View {
        #if canImport(UIKit)
        self.background(ScrollVerticalPanObserverView().frame(width: 0, height: 0))
        #else
        self
        #endif
    }
}

#if canImport(UIKit)
@MainActor
public final class ContextMenuStateTracker {
    public static let shared = ContextMenuStateTracker()
    
    private var birthTimes: [ObjectIdentifier: CFTimeInterval] = [:]
    private var readyIDs: Set<ObjectIdentifier> = []
    private var dismissingIDs: Set<ObjectIdentifier> = []
    public private(set) var lastDismissTime: CFTimeInterval = 0
    
    /// 检测当前 App 是否存在正在展示或正在收起的上下文操作菜单
    /// 包含收起过程中的 0.35s 阻断保护期，彻底消除因菜单收起过渡期间点击卡片穿透导致的菜单粘滞与冲突
    public var isMenuInteracting: Bool {
        if hasActiveMenu { return true }
        if CACurrentMediaTime() - lastDismissTime < 0.35 { return true }
        return false
    }
    
    /// 检测任意活跃 UIWindowScene / UIWindow 中是否存在完全展开且尚未收起的 ContextMenu 容器
    public var hasActiveMenu: Bool {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                if activeContainer(in: window) != nil {
                    return true
                }
            }
        }
        return false
    }
    
    // [AUDIT-FIX-S08: 避免强制 removeFromSuperview 破坏系统 ContextMenu 生命周期状态机，交由 dismissMenu 驱动退出并清理过期 ID]
    /// 主动销毁并收起当前窗口中所有活跃的操作菜单
    public func dismissActiveMenu() {
        lastDismissTime = CACurrentMediaTime()
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                if let container = activeContainer(in: window) {
                    markDismissing(container)
                    UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
                        container.alpha = 0
                    }
                }
                dismissInteractions(in: window)
            }
        }
        cleanupStaleTrackingData()
    }
    
    /// 清理已过期的追踪数据，杜绝 ObjectIdentifier 地址碰撞与内存泄漏
    private func cleanupStaleTrackingData() {
        let now = CACurrentMediaTime()
        let staleCutoff = now - 10.0
        birthTimes = birthTimes.filter { $0.value >= staleCutoff }
        if !hasActiveMenu {
            readyIDs.removeAll()
            dismissingIDs.removeAll()
            birthTimes.removeAll()
        }
    }
    // [END AUDIT-FIX-S08]
    
    private func dismissInteractions(in view: UIView) {
        for interaction in view.interactions {
            if let menuInteraction = interaction as? UIContextMenuInteraction {
                menuInteraction.dismissMenu()
            }
        }
        for subview in view.subviews {
            dismissInteractions(in: subview)
        }
    }

    /// Dismiss menus as soon as a vertical outside gesture begins. This also asks
    /// each interaction to dismiss directly, so it does not depend on private UIKit
    /// presentation-view class names being discoverable in the window hierarchy.
    public func dismissMenuForOutsideInteraction(in window: UIWindow?) {
        guard let window else { return }
        let windows = window.windowScene?.windows ?? [window]
        for candidate in windows {
            if let container = activeContainer(in: candidate) {
                markDismissing(container)
            }
            dismissInteractions(in: candidate)
        }
    }
    
    /// 查找当前窗口中「正在展示且尚未进入收起动画」的 UIContextMenu 容器视图
    public func activeContainer(in window: UIWindow?) -> UIView? {
        guard let window else { return nil }
        let now = CACurrentMediaTime()
        
        func findContainer(in view: UIView) -> UIView? {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            let className = NSStringFromClass(type(of: view))
            if className.contains("ContextMenu") || className.contains("_UIClickPresentation") {
                let id = ObjectIdentifier(view)
                if birthTimes[id] == nil {
                    birthTimes[id] = now
                }
                if dismissingIDs.contains(id) || !view.isUserInteractionEnabled {
                    return nil
                }
                // 若容器内子视图的 model alpha 已降至接近 0，说明系统已启动收起过渡动画，立即解除拦截
                let subviews = view.subviews
                if !subviews.isEmpty && subviews.allSatisfy({ $0.isHidden || $0.alpha < 0.05 }) {
                    markDismissing(view)
                    return nil
                }
                return view
            }
            for subview in view.subviews {
                if let found = findContainer(in: subview) {
                    return found
                }
            }
            return nil
        }
        
        return findContainer(in: window)
    }
    
    /// 判断当前窗口中的菜单是否已在前序触摸中完全打开就绪
    func isMenuReady(in window: UIWindow?) -> Bool {
        guard let container = activeContainer(in: window) else { return false }
        let id = ObjectIdentifier(container)
        if readyIDs.contains(id) {
            return true
        }
        if let birth = birthTimes[id], CACurrentMediaTime() - birth > 0.12 {
            readyIDs.insert(id)
            return true
        }
        return false
    }
    
    /// 在打开菜单的手指抬起后，将当前菜单容器标记为已就绪
    func markMenuReadyIfPresent(in window: UIWindow?) {
        guard let container = activeContainer(in: window) else { return }
        readyIDs.insert(ObjectIdentifier(container))
    }
    
    // [AUDIT-FIX-S08: 仅设置 isUserInteractionEnabled 阻止拦截，不再破坏系统 Layer timeOffset 与 speed]
    /// 将菜单容器立即标记为正在收起：0ms 放行底层触摸与滚动
    public func markDismissing(_ containerView: UIView) {
        let id = ObjectIdentifier(containerView)
        guard !dismissingIDs.contains(id) else { return }
        dismissingIDs.insert(id)
        lastDismissTime = CACurrentMediaTime()
        containerView.isUserInteractionEnabled = false
    }
    // [END AUDIT-FIX-S08]
    
    public func dismissActiveMenuContainer(in window: UIWindow?) {
        guard let container = activeContainer(in: window) else { return }
        markDismissing(container)
    }
}

public extension UIWindow {
    /// 检测当前窗口是否正在展示尚未开始关闭的系统 Menu / UIContextMenuInteraction 弹层
    var hasActiveContextMenu: Bool {
        ContextMenuStateTracker.shared.activeContainer(in: self) != nil
    }
}

private struct ScrollVerticalPanObserverView: UIViewRepresentable {
    func makeUIView(context: Context) -> ObserverAttachmentView {
        let view = ObserverAttachmentView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }
    
    func updateUIView(_ uiView: ObserverAttachmentView, context: Context) {
        uiView.attachIfNeeded()
    }
    
    final class ObserverAttachmentView: UIView {
        private weak var attachedScrollView: UIScrollView?
        private var didDismissMenuForCurrentScroll = false
        
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                attachedScrollView?.panGestureRecognizer.removeTarget(self, action: #selector(handleScrollPan(_:)))
                attachedScrollView?.alwaysBounceVertical = false
                attachedScrollView = nil
            } else {
                attachIfNeeded()
            }
        }
        
        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            attachIfNeeded()
        }
        
        func attachIfNeeded() {
            guard window != nil else { return }
            var current: UIView? = superview
            while let candidate = current {
                if let scrollView = candidate as? UIScrollView {
                    if !scrollView.alwaysBounceVertical {
                        scrollView.alwaysBounceVertical = true
                    }
                    if attachedScrollView !== scrollView {
                        attachedScrollView?.panGestureRecognizer.removeTarget(self, action: #selector(handleScrollPan(_:)))
                        attachedScrollView = scrollView
                        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handleScrollPan(_:)))
                    }
                    break
                }
                current = candidate.superview
            }
        }
        
        @objc private func handleScrollPan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                didDismissMenuForCurrentScroll = false
            case .changed:
                let velocity = recognizer.velocity(in: recognizer.view)
                let translation = recognizer.translation(in: recognizer.view)
                if !didDismissMenuForCurrentScroll,
                   abs(translation.y) > 12,
                   abs(translation.y) > abs(translation.x) * 1.1 {
                    didDismissMenuForCurrentScroll = true
                    ContextMenuStateTracker.shared.dismissMenuForOutsideInteraction(in: window)
                }
                if abs(translation.y) > 2 || abs(velocity.y) > 15 {
                    FloatingSearchCoordinator.shared.notifyVerticalScroll()
                }
            case .ended, .cancelled, .failed:
                didDismissMenuForCurrentScroll = false
            default:
                break
            }
        }
    }
}
#endif

// MARK: - 统一空状态视图 (GlassEmptyStateView)
public struct GlassEmptyStateView: View {
    public let iconName: String
    public let title: String
    public let subtitle: String
    public let actionTitle: String
    public let accentColor: Color
    public let action: (() -> Void)?
    
    public init(
        iconName: String,
        title: String,
        subtitle: String,
        actionTitle: String = "立即导入",
        accentColor: Color = DSTheme.Colors.accent,
        action: (() -> Void)? = nil
    ) {
        self.iconName = iconName
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.accentColor = accentColor
        self.action = action
    }
    
    public var body: some View {
        VStack(spacing: DSTheme.Spacing.lg) {
            Image(systemName: iconName)
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(DSTheme.Colors.primaryText)
                .frame(width: 96, height: 96)
                // HOME-EMPTY-STATS-GLASS-V1: Neutral glyph with one native glass background.
                .nativeHeaderControlGlass(in: RoundedRectangle(cornerRadius: DSTheme.CornerRadius.sheet))
            
            VStack(spacing: DSTheme.Spacing.xxs) {
                Text(title)
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                Text(subtitle)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(DSTheme.Colors.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, DSTheme.Spacing.xl)
            }
            
            if let action {
                Button(action: action) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.doc.fill")
                        Text(actionTitle)
                    }
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(DSTheme.Colors.primaryText)
                    .padding(.horizontal, DSTheme.Spacing.xl)
                    .padding(.vertical, DSTheme.Spacing.sm)
                    .nativeHeaderControlGlass(in: Capsule())
                }
                .buttonStyle(HeaderGlassPressButtonStyle())
            }
        }
        .padding(DSTheme.Spacing.xl)
    }
}

// MARK: - 通用苹果原生风格左滑操作卡片容器 (SwipeableRowContainer)
/// 采用底层 UIKit 手势协调器：纵向滚动 100% 秒级放行给 UIScrollView，绝不阻断列表滚动，绝不误触进入详情
public struct SwipeableRowContainer<Content: View>: View {
    private let isSwipedOpen: Bool
    private let cornerRadius: CGFloat
    private let onSwipeOpened: () -> Void
    private let onSwipeClosed: () -> Void
    private let onDelete: () -> Void
    private let onTap: () -> Void
    private let content: () -> Content
    
    @State private var currentOffset: CGFloat = 0
    @State private var isDeleting: Bool = false
    @State private var cardHeight: CGFloat = 0
    
    private let actionWidth: CGFloat = 80
    private let fullSwipeThreshold: CGFloat = 165
    
    public init(
        isSwipedOpen: Bool,
        cornerRadius: CGFloat = DSTheme.CornerRadius.card,
        onSwipeOpened: @escaping () -> Void,
        onSwipeClosed: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onTap: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isSwipedOpen = isSwipedOpen
        self.cornerRadius = cornerRadius
        self.onSwipeOpened = onSwipeOpened
        self.onSwipeClosed = onSwipeClosed
        self.onDelete = onDelete
        self.onTap = onTap
        self.content = content
    }
    
    private var revealedWidth: CGFloat {
        max(0, -currentOffset)
    }
    
    public var body: some View {
        ZStack(alignment: .trailing) {
            // 1. 底层右侧露出的红色删除操作区 (类似 iPhone 短信)
            // 关键：仅在向左滑动露出时按实际宽度 revealedWidth 显示，绝对不延伸到主体卡片下方
            if revealedWidth > 1 {
                ZStack(alignment: .trailing) {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: cornerRadius,
                        topTrailingRadius: cornerRadius
                    )
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.98, green: 0.30, blue: 0.30), Color(red: 0.88, green: 0.15, blue: 0.20)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    
                    Button(role: .destructive) {
                        #if canImport(UIKit)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        #endif
                        isDeleting = true
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            currentOffset = -1000
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            onDelete()
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .scaleEffect(revealedWidth > fullSwipeThreshold ? 1.25 : 1.0)
                                .animation(.spring(response: 0.2, dampingFraction: 0.6), value: revealedWidth > fullSwipeThreshold)
                            Text("删除")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .frame(width: max(actionWidth, revealedWidth))
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: revealedWidth, height: cardHeight > 0 ? cardHeight : nil)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: cornerRadius,
                        topTrailingRadius: cornerRadius
                    )
                )
            }
            
            // 2. 上层主体卡片 (随 currentOffset 偏移)
            content()
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: SwipeableCardHeightPreferenceKey.self, value: geo.size.height)
                    }
                )
                .offset(x: currentOffset)
                #if canImport(UIKit)
                .overlay {
                    DirectionalPanRecognizerView(
                        currentOffset: $currentOffset,
                        isSwipedOpen: isSwipedOpen,
                        actionWidth: actionWidth,
                        fullSwipeThreshold: fullSwipeThreshold,
                        onSwipeOpened: onSwipeOpened,
                        onSwipeClosed: onSwipeClosed,
                        onDelete: {
                            isDeleting = true
                            onDelete()
                        },
                        onTap: onTap
                    )
                }
                #endif
        }
        .onPreferenceChange(SwipeableCardHeightPreferenceKey.self) { height in
            if height > 0 {
                cardHeight = height
            }
        }
        .onChange(of: isSwipedOpen) { _, isOpen in
            let target: CGFloat = isOpen ? -actionWidth : 0
            if currentOffset != target && !isDeleting {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    currentOffset = target
                }
            }
        }
    }
}

private struct SwipeableCardHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

#if canImport(UIKit)
public struct DirectionalPanRecognizerView: UIViewRepresentable {
    @Binding var currentOffset: CGFloat
    let isSwipedOpen: Bool
    let actionWidth: CGFloat
    let fullSwipeThreshold: CGFloat
    let onSwipeOpened: () -> Void
    let onSwipeClosed: () -> Void
    let onDelete: () -> Void
    let onTap: () -> Void
    
    public init(
        currentOffset: Binding<CGFloat>,
        isSwipedOpen: Bool,
        actionWidth: CGFloat = 80,
        fullSwipeThreshold: CGFloat = 165,
        onSwipeOpened: @escaping () -> Void,
        onSwipeClosed: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onTap: @escaping () -> Void
    ) {
        self._currentOffset = currentOffset
        self.isSwipedOpen = isSwipedOpen
        self.actionWidth = actionWidth
        self.fullSwipeThreshold = fullSwipeThreshold
        self.onSwipeOpened = onSwipeOpened
        self.onSwipeClosed = onSwipeClosed
        self.onDelete = onDelete
        self.onTap = onTap
    }
    
    public func makeUIView(context: Context) -> PanBridgeView {
        let view = PanBridgeView()
        view.backgroundColor = .clear
        
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = true
        view.addGestureRecognizer(pan)
        
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        
        return view
    }
    
    public func updateUIView(_ uiView: PanBridgeView, context: Context) {
        context.coordinator.parent = self
    }
    
    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    public class PanBridgeView: UIView {
        public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // 当窗口存在打开的 Menu 菜单时，完全放行给系统背景遮罩与外层 ScrollView，避免卡片手势拦截破坏菜单收起状态机
            if window?.hasActiveContextMenu == true {
                return nil
            }
            return super.hitTest(point, with: event)
        }
    }
    
    public class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: DirectionalPanRecognizerView
        private var startOffset: CGFloat = 0
        private var hasTriggeredHaptic: Bool = false
        
        init(_ parent: DirectionalPanRecognizerView) {
            self.parent = parent
        }
        
        // MARK: - UIGestureRecognizerDelegate
        
        public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer.view?.window?.hasActiveContextMenu == true {
                return false
            }
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else {
                return true
            }
            
            let velocity = pan.velocity(in: view)
            let absX = abs(velocity.x)
            let absY = abs(velocity.y)
            
            // 1. 严格方向判定：必须是明确的水平主导手势 (absX >= absY * 1.3 且 absX >= 10)
            // 否则坚决不启动，100% 放行给外层的 UIScrollView，彻底杜绝上下滑动卡顿！
            if absX < absY * 1.3 || absX < 10 {
                if absY > absX && absY > 12, view.window?.hasActiveContextMenu != true {
                    Task { @MainActor in
                        FloatingSearchCoordinator.shared.notifyVerticalScroll()
                    }
                }
                // 如果当前卡片处于展开状态，一旦用户上下滑动列表，自动平滑收起它
                if parent.isSwipedOpen {
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            self.parent.currentOffset = 0
                        }
                        self.parent.onSwipeClosed()
                    }
                }
                return false
            }
            
            // 2. 如果未展开，且为向右滑动（无右滑功能），直接拒绝，放行其它手势
            if !parent.isSwipedOpen && parent.currentOffset >= 0 && velocity.x > 0 {
                return false
            }
            
            return true
        }
        
        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // 允许与长按上下文菜单 (UILongPressGestureRecognizer) 并行，支持长按弹出操作菜单
            if otherGestureRecognizer is UILongPressGestureRecognizer {
                return true
            }
            return false
        }
        
        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let translation = recognizer.translation(in: view)
            
            switch recognizer.state {
            case .began:
                startOffset = parent.currentOffset
                hasTriggeredHaptic = false
                Task { @MainActor in
                    AdaptiveHighRefreshManager.shared.beginInteraction("swipeable_row")
                }
                
            case .changed:
                let raw = startOffset + translation.x
                let newOffset: CGFloat
                if raw > 0 {
                    newOffset = raw * 0.15
                } else {
                    newOffset = raw
                }
                parent.currentOffset = newOffset
                
                if newOffset < -parent.fullSwipeThreshold {
                    if !hasTriggeredHaptic {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        hasTriggeredHaptic = true
                    }
                } else {
                    hasTriggeredHaptic = false
                }
                
            case .ended, .cancelled, .failed:
                Task { @MainActor in
                    AdaptiveHighRefreshManager.shared.endInteraction("swipeable_row", tailDuration: 0.45)
                }
                let finalOffset = parent.currentOffset
                let velocityX = recognizer.velocity(in: view).x
                
                if finalOffset < -parent.fullSwipeThreshold || (finalOffset < -80 && velocityX < -700) {
                    // 完全左滑：直接删除
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        parent.currentOffset = -1000
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                        self?.parent.onDelete()
                    }
                } else if finalOffset < -35 || velocityX < -250 {
                    // 滑动一小段距离：停留在删除按钮显示状态
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        parent.currentOffset = -parent.actionWidth
                    }
                    parent.onSwipeOpened()
                } else {
                    // 滑动不足：收起
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        parent.currentOffset = 0
                    }
                    parent.onSwipeClosed()
                }
                
            default:
                break
            }
        }
        
        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended {
                if parent.isSwipedOpen || parent.currentOffset < -10 {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        parent.currentOffset = 0
                    }
                    parent.onSwipeClosed()
                } else {
                    parent.onTap()
                }
            }
        }
    }
}
#endif

