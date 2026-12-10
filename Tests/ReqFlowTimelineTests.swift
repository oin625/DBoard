import XCTest
@testable import DBoard

final class ReqFlowTimelineTests: XCTestCase {
    private func date(_ value: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: value)!
    }

    private func item(_ id: Int = 1, code: String = "CSWC", status: String = "测试完成",
                      submitted: String = "2026-12-01", launch: String? = nil,
                      flow: [[String: String]] = []) throws -> BizPRDItem {
        var object: [String: Any] = ["id": id, "no": "R\(id)", "name": "需求\(id)", "code": code,
                                    "status": status, "scopes": ["dept"], "services": [], "docs": [], "url": "",
                                    "dev": "周子涵", "devTeam": [], "testTeam": ["张震"],
                                    "submitTime": submitted, "flow": flow]
        if let launch { object["launchTime"] = launch }
        return try JSONDecoder().decode(BizPRDItem.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func step(_ time: String, _ from: String, _ to: String) -> [String: String] {
        ["t": time, "from": from, "to": to, "by": "周子涵"]
    }

    func testDevelopmentAndTestingUseTheirOwnActualIntervals() throws {
        let demand = try item(flow: [step("12-07 15:00", "测试中", "测试完成"),
                                    step("12-06 10:00", "开发完成", "测试中"),
                                    step("12-05 16:00", "开发中", "开发完成"),
                                    step("12-03 10:00", "方案设计完成", "开发中"),
                                    step("12-01 09:00", "开始", "已提交")])
        let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [demand]), generated: "2026-12-09 12:00")
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-02 00:00")), .waiting)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-03 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-04 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-05 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-06 00:00")), .gap)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-04 00:00")), .waiting)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-06 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-07 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-08 00:00")), .gap)
    }

    func testSameMinuteReentryRetainsSourceOrdering() throws {
        let demand = try item(code: "KFWC", status: "开发完成", flow: [
            step("12-05 16:00", "开发中", "开发完成"),
            step("12-05 16:00", "开发完成", "开发中"),
            step("12-03 10:00", "开发中", "开发完成"),
            step("12-01 09:00", "开始", "开发中")])
        let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [demand]), generated: "2026-12-09 12:00")
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-05 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-06 00:00")), .gap)
    }

    func testUnrecordedHistoryIsFreeButCurrentDemandContinuesWithoutEndDate() throws {
        let demand = try item(code: "KFZ", status: "开发中")
        let workload = ReqFlowWorkload(items: [demand])
        let model = ReqFlowTimelineModel(workload: workload, generated: "2026-12-09 12:00")
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-08 00:00")), .gap)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-09 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-10 00:00")), .occupied)
        let member = try XCTUnwrap(workload.members.first { $0.name == "夏飞" })
        let row = model.row(for: member, days: [date("2026-12-09 00:00"), date("2026-12-10 00:00")])
        XCTAssertEqual(row.map(\.state), [.gap, .gap])
    }

    func testDifferentLaunchDatesKeepFutureDemandCountsUntilEachInclusiveDeadline() throws {
        let first = try item(code: "KFZ", status: "开发中", launch: "2026-12-15")
        let second = try item(2, code: "KFZ", status: "开发中", launch: "2026-12-28 00:00:00")
        let workload = ReqFlowWorkload(items: [first, second])
        let model = ReqFlowTimelineModel(workload: workload, generated: "2026-12-09 12:00")
        let member = try XCTUnwrap(workload.members.first { $0.name == "周子涵" })
        let days = ["2026-12-10", "2026-12-15", "2026-12-16", "2026-12-28", "2026-12-29"].map { date($0 + " 00:00") }
        let row = model.row(for: member, days: days)
        XCTAssertEqual(row.map { $0.occupied.count }, [2, 2, 1, 1, 0])
        XCTAssertEqual(row.map(\.state), [.occupied, .occupied, .occupied, .occupied, .gap])
        XCTAssertTrue(row.allSatisfy(\.projected))
        XCTAssertEqual(row[0].title, "预计占用")
        let tester = try XCTUnwrap(workload.members.first { $0.name == "张震" })
        XCTAssertEqual(model.row(for: tester, days: days).map(\.state), [.waiting, .waiting, .waiting, .waiting, .gap])
    }

    func testTestingAndFinishedDevelopmentForecastUseTheirOwnCurrentStages() throws {
        let demand = try item(code: "CSZ", status: "测试中", launch: "2026-12-31")
        let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [demand]), generated: "2026-12-09 12:00")
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-10 00:00")), .gap)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-10 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2027-01-01 00:00")), .gap)
    }

    func testMissingInvalidAndOverdueDatesDoNotEndOngoingDemandToday() throws {
        for launch in [nil, "", "not-a-date", "2026-12-08"] as [String?] {
            let demand = try item(code: "KFZ", status: "开发中", launch: launch)
            let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [demand]), generated: "2026-12-09 12:00")
            XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-20 00:00")), .occupied)
            XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-20 00:00")), .waiting)
        }
        let today = try item(code: "KFZ", status: "开发中", launch: "2026-12-09")
        let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [today]), generated: "2026-12-09 12:00")
        XCTAssertEqual(model.state(of: today, role: .development, on: date("2026-12-09 00:00")), .occupied)
        XCTAssertEqual(model.state(of: today, role: .development, on: date("2026-12-10 00:00")), .gap)
    }

    func testPausedAndCompletedDemandsDoNotAcquireFutureOccupancyFromLaunchDate() throws {
        for (code, status) in [("ZT", "暂停"), ("XQWC", "需求完成"), ("CPYSWC", "承接人验收完成"), ("CSWC", "测试完成")] {
            let demand = try item(code: code, status: status, launch: "2026-12-31")
            let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [demand]), generated: "2026-12-09 12:00")
            XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-10 00:00")), .gap)
            XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-10 00:00")), .gap)
        }
    }

    func testMonthDayLogResolvesAcrossNewYearUsingSnapshotAndSubmission() throws {
        let demand = try item(code: "KFZ", status: "开发中", submitted: "2026-12-29", flow: [
            step("12-31 10:00", "方案设计完成", "开发中"), step("12-29 09:00", "开始", "已提交")])
        let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [demand]), generated: "2027-01-02 12:00")
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-12-30 00:00")), .waiting)
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2027-01-01 00:00")), .occupied)
    }

    func testIncompleteLogCountsRecordedOccupancyAndLeavesOtherDaysFree() throws {
        let demand = try item(flow: [step("12-07 15:00", "测试中", "测试完成")])
        let model = ReqFlowTimelineModel(workload: ReqFlowWorkload(items: [demand]), generated: "2026-12-09 12:00")
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-06 00:00")), .gap)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-07 00:00")), .occupied)
        XCTAssertEqual(model.state(of: demand, role: .testing, on: date("2026-12-08 00:00")), .gap)
    }

    func testDaysBeforeCurrentDemandAndAfterItsDevelopmentAreFree() throws {
        let demand = try item(code: "KFZ", status: "开发中", submitted: "2026-12-07",
                              flow: [step("12-08 09:42", "方案设计完成", "开发中"),
                                     step("12-07 10:23", "开始", "已提交")])
        let workload = ReqFlowWorkload(items: [demand])
        let model = ReqFlowTimelineModel(workload: workload, generated: "2026-12-09 12:00")
        let member = try XCTUnwrap(workload.members.first { $0.name == "周子涵" })
        XCTAssertEqual(model.row(for: member, days: [date("2026-11-01 00:00"), date("2026-12-05 00:00")]).map(\.state), [.gap, .gap])

        let completed = try item(code: "XQWC", status: "需求完成", flow: [
            step("12-07 15:00", "开发中", "需求完成"), step("12-01 09:00", "开始", "开发中")])
        let archived = ReqFlowWorkload(items: [completed])
        let history = ReqFlowTimelineModel(workload: archived, generated: "2026-12-09 12:00")
        let developer = try XCTUnwrap(archived.members.first { $0.name == "周子涵" })
        XCTAssertEqual(history.row(for: developer, days: [date("2026-12-06 00:00"), date("2026-12-08 00:00")]).map(\.state), [.occupied, .gap])
    }

    func testCustomRangeIncludesBothEndpointsAndBoundsWork() {
        let range = ReqFlowTimelineRange(start: date("2026-12-02 15:00"), end: date("2026-12-06 09:00"))
        XCTAssertEqual(range.days(), (2...6).map { date("2026-12-0\($0) 00:00") })
        let sameDay = ReqFlowTimelineRange(start: date("2026-12-02 15:00"), end: date("2026-12-02 09:00"))
        XCTAssertEqual(sameDay.days().count, 1)
        let reversed = ReqFlowTimelineRange(start: date("2026-12-06 00:00"), end: date("2026-12-02 00:00"))
        XCTAssertEqual(reversed.days(), [date("2026-12-06 00:00")])
        let long = ReqFlowTimelineRange(start: date("2026-01-01 00:00"), end: date("2026-12-31 00:00"))
        XCTAssertEqual(long.days().count, 90)
        XCTAssertEqual(long.end, date("2026-03-31 00:00"))
    }

    func testRangePagingKeepsChosenLengthAndAdjacentBoundaries() {
        let range = ReqFlowTimelineRange(start: date("2026-12-28 00:00"), end: date("2027-01-03 00:00"))
        let next = range.shifted(1)
        XCTAssertEqual(next.start, date("2027-01-04 00:00"))
        XCTAssertEqual(next.end, date("2027-01-10 00:00"))
        XCTAssertEqual(next.shifted(-1), range)
        XCTAssertEqual(ReqFlowTimelineRange.recent(30, ending: date("2026-12-09 12:00")).days().count, 30)
        XCTAssertEqual(ReqFlowTimelineRange.recent(0).days().count, 1)
        XCTAssertEqual(ReqFlowTimelineRange.recent(1000).days().count, 90)
    }

    func testCustomRangeUsesCalendarDaysAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10)))
        let range = ReqFlowTimelineRange(start: start, end: end, calendar: calendar)
        let days = range.days(calendar: calendar)
        XCTAssertEqual(days.count, 4)
        XCTAssertEqual(days.map { calendar.component(.hour, from: $0) }, [0, 0, 0, 0])
        XCTAssertEqual(range.shifted(1, calendar: calendar).shifted(-1, calendar: calendar), range)
    }

    func testCalendarMonthContainsAllLeapMonthDaysAndRespectsWeekStart() {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        let slots = ReqFlowCalendarMonth.slots(for: date("2028-02-15 12:00"), calendar: calendar)
        XCTAssertEqual(slots.count, 42)
        let days = slots.compactMap { $0 }
        XCTAssertEqual(days.count, 29)
        XCTAssertEqual(days.first, date("2028-02-01 00:00"))
        XCTAssertEqual(days.last, date("2028-02-29 00:00"))
        XCTAssertNil(slots[0])
        XCTAssertEqual(slots[1], days.first)
        XCTAssertEqual(Set(days).count, days.count)
    }

    func testCalendarMonthHandlesSixWeekMonthWithoutDroppingLastDays() {
        var calendar = Calendar.current
        calendar.firstWeekday = 1
        let slots = ReqFlowCalendarMonth.slots(for: date("2026-08-01 12:00"), calendar: calendar)
        XCTAssertEqual(slots.compactMap { $0 }.count, 31)
        XCTAssertEqual(slots[6], date("2026-08-01 00:00"))
        XCTAssertEqual(slots[36], date("2026-08-31 00:00"))
    }

    func testMultipleDemandsAggregateAndDaysStayInOrder() throws {
        let known = try item(code: "KFZ", status: "开发中", flow: [step("12-01 09:00", "开始", "开发中")])
        let unrecorded = try item(2)
        let workload = ReqFlowWorkload(items: [known, known, unrecorded])
        let model = ReqFlowTimelineModel(workload: workload, generated: "2026-12-09 12:00")
        let member = try XCTUnwrap(workload.members.first { $0.name == "周子涵" })
        let row = model.row(for: member, days: [date("2026-12-08 00:00")])
        XCTAssertEqual(row[0].state, .occupied)
        XCTAssertEqual(row[0].occupied.map(\.id), [1])
        XCTAssertTrue(row[0].waiting.isEmpty)
        let waiting = try item(3, code: "YTJ", status: "已提交", flow: [step("12-01 09:00", "开始", "已提交")])
        let backlog = ReqFlowWorkload(items: [unrecorded, waiting])
        let backlogModel = ReqFlowTimelineModel(workload: backlog, generated: "2026-12-09 12:00")
        let backlogMember = try XCTUnwrap(backlog.members.first { $0.name == "周子涵" })
        let backlogDay = try XCTUnwrap(backlogModel.row(for: backlogMember, days: [date("2026-12-08 00:00")]).first)
        XCTAssertEqual(backlogDay.state, .waiting)
        XCTAssertEqual(backlogDay.waiting.map(\.id), [3])
        let days = model.days(ending: date("2026-12-09 12:00"))
        XCTAssertEqual(days.count, 14)
        XCTAssertEqual(days.first, date("2026-11-26 00:00"))
        XCTAssertEqual(days.last, date("2026-12-09 00:00"))
    }
}
