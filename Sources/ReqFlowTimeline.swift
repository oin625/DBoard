import SwiftUI

enum ReqFlowWorkloadMode: String, CaseIterable {
    case people = "人员"
    case timeline = "时间轴"
    case completed = "历史完成"
    case estimate = "预估"
}

enum ReqFlowDayState: String {
    case occupied = "占用"
    case waiting = "待开始"
    case gap = "空闲"

    var tint: Color {
        switch self {
        case .occupied: return .blue
        case .waiting: return .orange
        case .gap: return .green
        }
    }
}

struct ReqFlowTimelineDay: Identifiable {
    let date: Date
    let state: ReqFlowDayState
    let occupied: [BizPRDItem]
    let waiting: [BizPRDItem]
    let projected: Bool
    var id: Date { date }
    var title: String { projected ? "预计" + state.rawValue : state.rawValue }
}

/// 按关联需求的阶段展示每天的需求占用；没有占用或待开始需求时显示空闲。
struct ReqFlowTimelineModel {
    struct Event {
        let date: Date
        let from: String
        let to: String
        let sequence: Int
    }
    struct Record {
        let submitted: Date?
        let plannedLaunch: Date?
        let events: [Event]
        let complete: Bool
    }

    let reference: Date
    let calendar: Calendar
    private let records: [Int: Record]

    init(workload: ReqFlowWorkload, generated: String?, now: Date = Date(), calendar: Calendar = .current) {
        self.calendar = calendar
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.isLenient = false
        let reference = generated.flatMap { formatter.date(from: $0) } ?? now
        self.reference = reference
        let year = calendar.component(.year, from: reference)
        var records: [Int: Record] = [:]
        for item in workload.items {
            let submitted = item.submitTime.flatMap { PRDStartDevelopmentDraft.date(String($0.prefix(10))) }
            let flow = item.flow ?? []
            var events: [Event] = []
            // 原记录是倒序；同一分钟的回退和重新进入也保持原先的先后顺序。
            for (sequence, event) in flow.reversed().enumerated() {
                let stamp = String(event.t.prefix(11))
                let date: Date?
                if event.t.range(of: #"^\d{4}-"#, options: .regularExpression) != nil {
                    date = formatter.date(from: String(event.t.prefix(16)))
                } else {
                    date = [year, year - 1].compactMap { candidate -> Date? in
                        let text = "\(candidate)-\(stamp)"
                        guard let parsed = formatter.date(from: text), formatter.string(from: parsed) == text,
                              parsed <= reference,
                              submitted.map({ parsed >= $0 }) ?? true else { return nil }
                        return parsed
                    }.first
                }
                if let date, date <= reference {
                    events.append(Event(date: date, from: event.from, to: event.to, sequence: sequence))
                }
            }
            events.sort { $0.date == $1.date ? $0.sequence < $1.sequence : $0.date < $1.date }
            let plannedLaunch = item.launchTime.flatMap { PRDStartDevelopmentDraft.date(String($0.prefix(10))) }
            records[item.id] = Record(submitted: submitted, plannedLaunch: plannedLaunch,
                                     events: events, complete: events.count == flow.count && !flow.isEmpty)
        }
        self.records = records
    }

    func days(ending end: Date, count: Int = 14) -> [Date] {
        let end = calendar.startOfDay(for: end)
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0 - count + 1, to: end) }
    }

    func row(for member: ReqFlowMemberLoad, days: [Date]) -> [ReqFlowTimelineDay] {
        days.map { day in
            var occupied: [BizPRDItem] = []
            var waiting: [BizPRDItem] = []
            for item in member.items {
                switch state(of: item, role: member.role, on: day) {
                case .occupied: occupied.append(item)
                case .waiting: waiting.append(item)
                case .gap: break
                }
            }
            let state: ReqFlowDayState = !occupied.isEmpty ? .occupied : !waiting.isEmpty ? .waiting : .gap
            return ReqFlowTimelineDay(date: day, state: state, occupied: occupied, waiting: waiting,
                                      projected: calendar.startOfDay(for: day) > calendar.startOfDay(for: reference))
        }
    }

    func state(of item: BizPRDItem, role: ReqFlowMemberRole, on day: Date) -> ReqFlowDayState {
        let start = calendar.startOfDay(for: day)
        let referenceDay = calendar.startOfDay(for: reference)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start), let record = records[item.id] else { return .gap }
        if start > referenceDay {
            // 沿用当前角色阶段至计划上线日（含当天）。未填日期或已逾期仍进行中时，不假定需求今天结束。
            if let launch = record.plannedLaunch.map({ calendar.startOfDay(for: $0) }),
               launch >= referenceDay && start > launch { return .gap }
            return currentState(of: item, role: role)
        }
        if let submitted = record.submitted, end <= submitted { return .gap }
        let busy = role == .testing ? "测试中" : "开发中"
        // 当天只要曾进入过角色的进行中阶段，即计为当天占用。
        if record.events.contains(where: { $0.date >= start && $0.date < end && ($0.from == busy || $0.to == busy) }) {
            return .occupied
        }
        if start == referenceDay { return currentState(of: item, role: role) }
        guard record.complete else { return .gap }
        if let event = record.events.last(where: { $0.date < end }) {
            if event.to == busy { return .occupied }
            if ["已提交", "已接收", "方案设计完成"].contains(event.to)
                || role == .testing && ["开发中", "开发完成"].contains(event.to) { return .waiting }
        }
        return .gap
    }

    private func currentState(of item: BizPRDItem, role: ReqFlowMemberRole) -> ReqFlowDayState {
        let member = ReqFlowMemberLoad(name: "", role: role, items: [])
        switch member.stage(for: item) {
        case .developing: return .occupied
        case .waiting: return .waiting
        case .paused, .following, nil: return .gap
        }
    }
}

struct ReqFlowTimelineRange: Hashable {
    static let maximumDays = 90
    let start: Date
    let end: Date

    init(start: Date, end: Date, calendar: Calendar = .current) {
        self.start = calendar.startOfDay(for: start)
        let limit = calendar.date(byAdding: .day, value: Self.maximumDays - 1, to: self.start) ?? self.start
        self.end = max(self.start, min(calendar.startOfDay(for: end), limit))
    }

    static func recent(_ count: Int = 14, ending end: Date = Date(), calendar: Calendar = .current) -> Self {
        let end = calendar.startOfDay(for: end)
        let count = max(1, min(count, maximumDays))
        let start = calendar.date(byAdding: .day, value: 1 - count, to: end) ?? end
        return Self(start: start, end: end, calendar: calendar)
    }

    func days(calendar: Calendar = .current) -> [Date] {
        let count = min(Self.maximumDays, max(1, (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1))
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func shifted(_ direction: Int, calendar: Calendar = .current) -> Self {
        let offset = days(calendar: calendar).count * direction
        return Self(start: calendar.date(byAdding: .day, value: offset, to: start) ?? start,
                    end: calendar.date(byAdding: .day, value: offset, to: end) ?? end, calendar: calendar)
    }
}

struct ReqFlowTimelineView: View {
    let workload: ReqFlowWorkload
    let generated: String?
    @Binding var selectedMember: String?
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var fm: FontManager
    @State private var range = ReqFlowTimelineRange.recent()
    @State private var draftStart = Date()
    @State private var draftEnd = Date()
    @State private var editingRange = false
    @State private var gapsOnly = false
    @State private var selectedDay: Selection?
    @State private var displayed: (range: ReqFlowTimelineRange, snapshot: RenderedSnapshot)?
    @State private var historyError: String?
    @State private var historyAttempt = 0

    private static let refreshInterval: TimeInterval = 12 * 60 * 60
    private static var cachedRanges: [ReqFlowTimelineRange: RenderedSnapshot] = [:]

    private struct Request: Hashable {
        let range: ReqFlowTimelineRange
        let attempt: Int
    }

    private struct RenderedSnapshot {
        let rows: [MemberRow]
        let readAt: Date
        let generated: String?
    }

    private struct MemberRow: Identifiable {
        let member: ReqFlowMemberLoad
        let days: [ReqFlowTimelineDay]
        var id: String { member.id }
    }

    private struct Selection: Identifiable {
        let member: ReqFlowMemberLoad
        let day: ReqFlowTimelineDay
        var id: String { member.name + String(day.date.timeIntervalSince1970) }
    }

    var body: some View {
        let request = Request(range: range, attempt: historyAttempt)
        let snapshot = displayed?.range == range ? displayed?.snapshot : Self.cachedRanges[range]
        let rows = snapshot?.rows.filter { !gapsOnly || $0.days.contains { $0.state == .gap } } ?? []
        let days = range.days()
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { range = range.shifted(-1) } label: { Image(systemName: "chevron.left") }
                    .help("前一时段")
                Button {
                    draftStart = range.start
                    draftEnd = range.end
                    editingRange = true
                } label: {
                    Label("\(shortDate(range.start)) — \(shortDate(range.end))", systemImage: "calendar")
                        .font(fm.font(13).weight(.medium)).monospacedDigit()
                }
                .help("调整起止日期")
                .accessibilityIdentifier("reqflow-timeline-range")
                .popover(isPresented: $editingRange) { rangeEditor }
                Button { range = range.shifted(1) } label: { Image(systemName: "chevron.right") }
                    .help("后一时段")
                Button("今天") { range = .recent(days.count) }
                Spacer()
                Toggle("仅看空闲", isOn: $gapsOnly).toggleStyle(.switch).controlSize(.small)
                    .font(fm.font(13))
            }
            HStack(spacing: 16) {
                ForEach([ReqFlowDayState.occupied, .waiting, .gap], id: \.self) { state in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(state.tint.opacity(0.65)).frame(width: 12, height: 12)
                        Text(state.rawValue).font(fm.font(13))
                    }
                    .help(state == .gap ? "当天没有关联的占用或待开始需求" : "当天关联需求的开发或测试阶段")
                }
                Spacer()
                if let readTime = snapshot?.generated {
                    Text(snapshot?.readAt == .distantPast ? "需求快照 \(readTime)" : "历史更新于 \(readTime)")
                        .font(fm.font(11)).foregroundStyle(theme.current.textSecondary)
                }
                if let historyError {
                    Button("重试历史加载") { historyAttempt += 1 }
                        .font(fm.font(13)).help(historyError)
                }
            }
            if snapshot == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(24)
            } else if rows.isEmpty {
                Text("该时段暂无空闲人员").font(fm.font(14)).foregroundStyle(theme.current.textSecondary)
                    .frame(maxWidth: .infinity).padding(24)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 5) {
                        Color.clear.frame(width: 90, height: 28)
                        ForEach(rows) { row in
                            Button {
                                selectedMember = selectedMember == row.member.name ? nil : row.member.name
                            } label: {
                                Text(row.member.name).font(fm.font(13).weight(.medium)).lineLimit(1)
                                    .foregroundStyle(selectedMember == row.member.name ? theme.current.accentPrimary : theme.current.textPrimary)
                                    .frame(width: 90, height: 36, alignment: .leading)
                            }.buttonStyle(DBoardPlainButtonStyle())
                        }
                    }
                    ScrollView(.horizontal) {
                        LazyHGrid(rows: [GridItem(.fixed(28), spacing: 5)]
                                  + rows.map { _ in GridItem(.fixed(36), spacing: 5) }, spacing: 4) {
                            ForEach(Array(days.enumerated()), id: \.element) { index, date in
                                Text(shortDate(date))
                                    .font(fm.font(12).weight(Calendar.current.isDateInToday(date) ? .bold : .regular))
                                    .foregroundStyle(Calendar.current.isDateInToday(date) ? theme.current.accentPrimary : theme.current.textSecondary)
                                    .frame(width: 48, height: 28)
                                ForEach(rows) { row in
                                    if row.days.indices.contains(index) {
                                        dayCell(row.days[index], member: row.member)
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 12)
                    }
                    .frame(height: 28 + CGFloat(rows.count) * 41 + 12)
                    .id(range)
                }
            }
        }
        .foregroundStyle(theme.current.textPrimary)
        .task(id: request) {
            selectedDay = nil
            historyError = nil
            let cached = Self.cachedRanges[request.range]
            displayed = cached.map { (request.range, $0) }
            if let cached, Date().timeIntervalSince(cached.readAt) < Self.refreshInterval { return }

            // 时间轴独立于需求列表刷新，同一半天复用已读的历史列表和明细。
            let readWindow = Int(Date().timeIntervalSince1970 / Self.refreshInterval)
            do {
                let history = try await ReqFlowHistoryStore.shared.load(range: request.range, revision: "timeline-\(readWindow)")
                guard !Task.isCancelled else { return }
                let snapshot = render(workload: history.workload, generated: history.generated, readAt: history.readAt, range: request.range)
                Self.cachedRanges[request.range] = snapshot
                if Self.cachedRanges.count > 8, let oldest = Self.cachedRanges.min(by: { $0.value.readAt < $1.value.readAt })?.key {
                    Self.cachedRanges.removeValue(forKey: oldest)
                }
                displayed = (request.range, snapshot)
            } catch {
                guard !Task.isCancelled else { return }
                historyError = error.localizedDescription
                if cached == nil {
                    displayed = (request.range, render(workload: workload, generated: generated, readAt: .distantPast, range: request.range))
                }
            }
        }
        .popover(item: $selectedDay) { selection in
            VStack(alignment: .leading, spacing: 12) {
                Text("\(selection.member.name) · \(shortDate(selection.day.date))")
                    .font(fm.font(15).weight(.semibold))
                Text(selection.day.title).font(fm.font(14)).foregroundStyle(selection.day.state.tint)
                let items = selection.day.occupied + selection.day.waiting
                if items.isEmpty {
                    Text("当天没有关联需求占用。")
                        .font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
                } else {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            if let url = URL(string: item.url), url.scheme == "https" {
                                Link(item.name, destination: url).font(fm.font(13)).fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text(item.name).font(fm.font(13)).fixedSize(horizontal: false, vertical: true)
                            }
                            if selection.day.projected {
                                Text(item.launchTime.flatMap { $0.isEmpty ? nil : "计划上线：\($0)" } ?? "未填上线日期，沿用当前阶段")
                                    .font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
                            }
                        }
                    }
                }
                Button("查看关联需求") { selectedMember = selection.member.name; selectedDay = nil }
            }
            .padding(16).frame(width: 300)
            .environmentObject(theme).environmentObject(fm)
        }
    }

    private func render(workload: ReqFlowWorkload, generated: String?, readAt: Date, range: ReqFlowTimelineRange) -> RenderedSnapshot {
        let model = ReqFlowTimelineModel(workload: workload, generated: generated)
        let dates = range.days(calendar: model.calendar)
        let rows = workload.members.map { MemberRow(member: $0, days: model.row(for: $0, days: dates)) }
        return RenderedSnapshot(rows: rows, readAt: readAt, generated: generated)
    }

    private var rangeEditor: some View {
        ReqFlowRangeCalendar(start: $draftStart, end: $draftEnd,
            onCancel: { editingRange = false },
            onApply: { applyRange(ReqFlowTimelineRange(start: draftStart, end: draftEnd)) })
    }

    private func applyRange(_ value: ReqFlowTimelineRange) {
        range = value
        selectedDay = nil
        editingRange = false
    }

    private func dayCell(_ day: ReqFlowTimelineDay, member: ReqFlowMemberLoad) -> some View {
        Button { selectedDay = Selection(member: member, day: day) } label: {
            Text(cellLabel(day))
                .font(fm.font(13).weight(.medium)).monospacedDigit()
                .foregroundStyle(day.state.tint)
                .frame(width: 48, height: 36)
                .background(RoundedRectangle(cornerRadius: 5).fill(day.state.tint.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Calendar.current.isDateInToday(day.date) ? theme.current.accentPrimary.opacity(0.35) : .clear, lineWidth: 1))
        }
        .buttonStyle(DBoardPlainButtonStyle())
        .help("\(member.name) · \(shortDate(day.date)) · \(day.title)" + (day.projected ? "（按当前阶段和计划上线日期推算）" : ""))
        .accessibilityLabel("\(member.name)，\(shortDate(day.date))，\(day.title)")
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd"
        return formatter
    }()

    private func shortDate(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }

    private func cellLabel(_ day: ReqFlowTimelineDay) -> String {
        switch day.state {
        case .occupied: return "\(day.occupied.count)"
        case .waiting: return "待"
        case .gap: return "—"
        }
    }
}
