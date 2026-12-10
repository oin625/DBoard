import SwiftUI

struct ReqFlowCalendarMonth {
    static func start(of date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    static func slots(for date: Date, calendar: Calendar = .current) -> [Date?] {
        let start = start(of: date, calendar: calendar)
        let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        return (0..<42).map { index in
            guard index >= offset, index < offset + count else { return nil }
            return calendar.date(byAdding: .day, value: index - offset, to: start)
        }
    }
}

/// 只在弹出时展示两个自然月；固定 84 个日期格，不参与需求时间轴的计算。
struct ReqFlowRangeCalendar: View {
    @Binding var start: Date
    @Binding var end: Date
    let onCancel: () -> Void
    let onApply: () -> Void
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var fm: FontManager
    @State private var month = Date()
    @State private var choosingEnd = false
    private let calendar = Calendar.current

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("时间范围").font(fm.font(15).weight(.semibold))
                Spacer()
                Text("最多90天").font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
            }
            HStack(spacing: 12) {
                endpoint("开始", date: start, active: !choosingEnd) {
                    choosingEnd = false
                    month = ReqFlowCalendarMonth.start(of: start)
                }
                endpoint("结束", date: end, active: choosingEnd) {
                    choosingEnd = true
                    month = ReqFlowCalendarMonth.start(of: end)
                }
            }
            HStack(alignment: .top, spacing: 20) {
                monthPanel(month, first: true)
                monthPanel(calendar.date(byAdding: .month, value: 1, to: month) ?? month, first: false)
            }
            Divider().opacity(0.5)
            HStack(spacing: 8) {
                ForEach([7, 14, 30], id: \.self) { count in
                    Button("近\(count)天") {
                        let range = ReqFlowTimelineRange.recent(count)
                        start = range.start
                        end = range.end
                        month = ReqFlowCalendarMonth.start(of: start)
                        choosingEnd = false
                    }
                    .buttonStyle(.bordered).controlSize(.regular)
                    .accessibilityLabel("选择最近\(count)天")
                }
                Spacer()
                Button("取消", action: onCancel).buttonStyle(.bordered)
                Button("应用", action: onApply).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("应用时间范围")
            }
            .font(fm.font(13))
        }
        .padding(20).frame(width: 600)
        .foregroundStyle(theme.current.textPrimary)
        .tint(theme.current.accentPrimary)
        .background(theme.current.cardFill)
        .onAppear { month = ReqFlowCalendarMonth.start(of: start); choosingEnd = false }
    }

    private func endpoint(_ title: String, date: Date, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
                Text(Self.fullDate.string(from: date)).font(fm.font(15).weight(.medium)).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.current.accentPrimary.opacity(active ? 0.10 : 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? theme.current.accentPrimary : theme.current.separator, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(DBoardPlainButtonStyle())
        .accessibilityLabel("选择\(title)日期，当前\(Self.fullDate.string(from: date))")
    }

    private func monthPanel(_ date: Date, first: Bool) -> some View {
        let slots = ReqFlowCalendarMonth.slots(for: date, calendar: calendar)
        let symbols = ["日", "一", "二", "三", "四", "五", "六"]
        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                if first {
                    Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(DBoardPlainButtonStyle()).frame(width: 36)
                        .accessibilityLabel("上个月")
                } else { Color.clear.frame(width: 36, height: 36) }
                Text(Self.monthTitle.string(from: date)).font(fm.font(14).weight(.semibold))
                    .frame(maxWidth: .infinity)
                if first { Color.clear.frame(width: 36, height: 36) }
                else {
                    Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(DBoardPlainButtonStyle()).frame(width: 36)
                        .accessibilityLabel("下个月")
                }
            }
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { index in
                    Text(symbols[(calendar.firstWeekday - 1 + index) % 7])
                        .font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
                        .frame(width: 36, height: 24)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 2), count: 7), spacing: 4) {
                ForEach(slots.indices, id: \.self) { index in
                    if let day = slots[index] { dateCell(day) }
                    else { Color.clear.frame(width: 36, height: 36).accessibilityHidden(true) }
                }
            }
        }
        .frame(width: 264)
    }

    private func dateCell(_ date: Date) -> some View {
        let endpoint = calendar.isDate(date, inSameDayAs: start) || calendar.isDate(date, inSameDayAs: end)
        let within = date >= start && date <= end
        let limit = calendar.date(byAdding: .day, value: ReqFlowTimelineRange.maximumDays - 1, to: start) ?? start
        let disabled = choosingEnd && (date < start || date > limit)
        return Button {
            if choosingEnd {
                end = date
                choosingEnd = false
            } else {
                let range = ReqFlowTimelineRange(start: date, end: end)
                start = range.start
                end = range.end
                choosingEnd = true
            }
        } label: {
            Text("\(calendar.component(.day, from: date))")
                .font(fm.font(14).weight(endpoint ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(endpoint ? Color.white : disabled ? theme.current.textSecondary.opacity(0.45) : theme.current.textPrimary)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.current.accentPrimary.opacity(endpoint ? 1 : within ? 0.10 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(calendar.isDateInToday(date) && !endpoint ? theme.current.accentPrimary.opacity(0.5) : .clear, lineWidth: 1))
        }
        .buttonStyle(DBoardPlainButtonStyle()).disabled(disabled)
        .accessibilityLabel("\(Self.fullDate.string(from: date))\(endpoint ? "，范围端点" : within ? "，范围内" : "")")
        .accessibilityIdentifier("reqflow-range-day-\(Self.dayID.string(from: date))")
    }

    private func moveMonth(_ offset: Int) {
        month = calendar.date(byAdding: .month, value: offset, to: month) ?? month
    }

    private static let fullDate: DateFormatter = {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy/MM/dd"; return formatter
    }()
    private static let monthTitle: DateFormatter = {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy年M月"; return formatter
    }()
    private static let dayID: DateFormatter = {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"; return formatter
    }()
}
