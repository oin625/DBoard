import XCTest
@testable import DBoard

final class ReqFlowHistoryTests: XCTestCase {
    func testCompletedDeliveryHistory() async throws {
        let transport = Transport([
            list: Data(#"{"success":true,"total":2,"data":[{"id":1,"currentStatus":"XQWC","devLeadName":"甲","devTeam":"甲,乙","finishTime":"2026-11-02"},{"id":2,"currentStatus":"KFZ"}]}"#.utf8),
            "deliverable/list/1": Data(#"{"success":true,"data":{"2":[{"deliverableScore":"90"}],"3":[{"deliverableScore":"0"},{"deliverableScore":""},{"deliverableScore":null},{"deliverableScore":"71"}]}}"#.utf8)
        ])
        let store = ReqFlowHistoryStore { try await transport.fetch($0) }
        let rows = try await store.completed(revision: nil)
        XCTAssertEqual(rows.map(\.id), [1])
        let entry = try XCTUnwrap(rows.first)
        XCTAssertTrue(entry.matches("乙", leadOnly: false, month: "2026-11"))
        XCTAssertFalse(entry.matches("乙", leadOnly: true, month: ""))
        XCTAssertFalse(entry.matches("甲", leadOnly: true, month: "2026-12"))
        let deliveries = try await store.deliveries(entry.id)
        XCTAssertEqual(deliveries.map(\.score), ["0", nil, nil, "71"])
    }

    func testScorableIncludesDevelopedButExcludesInProgressAndClosed() async throws {
        let transport = Transport([
            list: Data(#"{"success":true,"total":6,"data":[{"id":1,"currentStatus":"XQWC","finishTime":"2026-11-02"},{"id":2,"currentStatus":"KFZ"},{"id":3,"currentStatus":"KFWC"},{"id":4,"currentStatus":"CSWC"},{"id":5,"currentStatus":"YQX"},{"id":6,"currentStatus":"CPYSWC"}]}"#.utf8)
        ])
        let store = ReqFlowHistoryStore { try await transport.fetch($0) }
        let rows = try await store.scorable(revision: nil)
        XCTAssertEqual(Set(rows.map(\.id)), [1, 3, 4, 6])
        XCTAssertEqual(rows.first?.id, 1)
    }

    @MainActor func testPrivateLocalHistoryResumeAndOffline() async throws {
        let folder = URL.cachesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = Transport([
            list: Data(#"{"success":true,"total":2,"data":[{"id":1,"currentStatus":"XQWC","flowLog":[{}]},{"id":2,"currentStatus":"XQWC"}]}"#.utf8),
            "deliverable/list/1": Data(#"{"success":true,"data":{"3":[{"deliverableScore":"0"}]}}"#.utf8),
            "deliverable/list/2": Data(#"{"success":true,"data":{"3":[{"deliverableScore":""}]}}"#.utf8)
        ])
        let store = ReqFlowHistoryStore { try await fixture.fetch($0) }
        let disk = ReqFlowLocal(directory: folder)
        let first = ReqFlowSync(disk: disk, source: store)
        await first.sync("a")
        XCTAssertEqual(first.scores.count, 2, first.message)
        let file = folder.appendingPathComponent("history.sqlite")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let offline = ReqFlowHistoryStore { _ in throw URLError(.notConnectedToInternet) }
        let second = ReqFlowSync(disk: ReqFlowLocal(directory: folder), source: offline)
        await second.sync("b")
        XCTAssertEqual(second.catalog?.entries.count, 2)
        XCTAssertNil(second.catalog?.entries.last?.flowLog)
        XCTAssertEqual(second.scores[1]?.rows.first?.score, "0")
        let pending = try XCTUnwrap(second.scores[2])
        try await disk.save(.init(rows: pending.rows, checked: Date().addingTimeInterval(-90000), version: pending.version), id: 2)
        let third = ReqFlowSync(disk: ReqFlowLocal(directory: folder), source: store)
        await third.sync("a")
        let paths = await fixture.paths
        XCTAssertEqual(paths.count, 4)
        XCTAssertEqual(paths.last, "deliverable/list/2")
    }

    func testLegacySnapshotWithoutEstimateFieldsIsDue() throws {
        let legacyJSON = Data(#"{"rows":[{"id":9,"authorName":"甲","createTime":null,"deliverableScore":""}],"checked":0,"version":"v"}"#.utf8)
        let legacy = try JSONDecoder().decode(ReqFlowLocal.Scores.self, from: legacyJSON)
        XCTAssertFalse(legacy.hasEstimateFields)
        let entry = try JSONDecoder().decode(ReqFlowHistoryStore.Entry.self, from: Data(#"{"id":1,"version":"v"}"#.utf8))
        XCTAssertTrue(legacy.due(entry, now: Date(timeIntervalSinceReferenceDate: 10)))
        let modern = ReqFlowLocal.Scores(rows: [.init(id: 9, authorName: "甲", createTime: nil, deliverableScore: "12")],
                                         checked: Date(timeIntervalSinceReferenceDate: 0), version: "||||||")
        XCTAssertTrue(modern.hasEstimateFields)
        let reencoded = try JSONDecoder().decode(ReqFlowLocal.Scores.self, from: JSONEncoder().encode(modern))
        XCTAssertTrue(reencoded.hasEstimateFields)
        let scoredEntry = try JSONDecoder().decode(ReqFlowHistoryStore.Entry.self, from: Data(#"{"id":9}"#.utf8))
        XCTAssertFalse(modern.due(scoredEntry, now: Date(timeIntervalSinceReferenceDate: 86400)))
    }

    private actor Transport {
        let responses: [String: Data]
        var paths: [String] = []
        init(_ responses: [String: Data]) { self.responses = responses }
        func fetch(_ path: String) throws -> Data {
            paths.append(path)
            return try XCTUnwrap(responses[path], "Unexpected request: \(path)")
        }
    }

    private let list = "list?pageNum=1&pageSize=100&roleDeptNoList=1004500"
    private func date(_ text: String) -> Date { PRDStartDevelopmentDraft.date(text)! }
    private func range(_ start: String, _ end: String) -> ReqFlowTimelineRange {
        ReqFlowTimelineRange(start: date(start), end: date(end))
    }
    private func response(_ data: Any, total: Int? = nil) throws -> Data {
        var object: [String: Any] = ["success": true, "data": data]
        if let total { object["total"] = total }
        return try JSONSerialization.data(withJSONObject: object)
    }
    private func entry(_ id: Int = 2515, created: String = "2026-11-02 15:19:41",
                       finished: String? = "2026-12-09 10:35:39", code: String = "XQWC") -> [String: Any] {
        var value: [String: Any] = ["id": id, "reqNo": "R2611020017", "reqName": "会员卡周期及数据治理",
            "currentStatus": code, "currentStatusName": code == "XQWC" ? "需求完成" : "开发中",
            "createTime": created, "devLeadName": "王超", "devTeam": "711308-王超,333845-韦东东",
            "testTeam": "702245-张震,701838-肖雨萌"]
        if let finished { value["finishTime"] = finished }
        return value
    }
    private func flow(_ time: String, _ from: String, _ to: String) -> [String: String] {
        ["operateTime": time, "fromStatusName": from, "toStatusName": to, "operatorName": "711308 - 王超(蛋挞)"]
    }

    func testCompletedDemandRestoresWangChaoHistoryAndPauseLeavesDemandFree() async throws {
        let demand = entry()
        var detail = demand
        detail["flowLog"] = [flow("2026-12-09 10:35:39", "承接人验收完成", "需求完成"),
            flow("2026-12-01 14:51:43", "开发中", "开发完成"),
            flow("2026-11-19 09:52:48", "暂停", "开发中"),
            flow("2026-11-05 19:44:29", "开发中", "暂停"),
            flow("2026-11-03 10:17:33", "方案设计完成", "开发中"),
            flow("2026-11-02 15:19:41", "开始", "已提交")]
        let transport = Transport([list: try response([demand], total: 1), "detail/2515": try response(detail)])
        let store = ReqFlowHistoryStore(fetch: { try await transport.fetch($0) })
        let snapshot = try await store.load(range: range("2026-11-01", "2026-12-05"), revision: "v1")
        XCTAssertEqual(snapshot.workload.activeCount, 0)
        let member = try XCTUnwrap(snapshot.workload.members.first { $0.name == "王超" })
        XCTAssertEqual(member.items.map(\.id), [2515])
        let model = ReqFlowTimelineModel(workload: snapshot.workload, generated: "2026-12-09 12:00")
        let days = ["2026-11-01", "2026-11-02", "2026-11-03", "2026-11-05", "2026-11-06", "2026-11-18", "2026-11-19", "2026-11-30", "2026-12-01", "2026-12-02"].map(date)
        XCTAssertEqual(model.row(for: member, days: days).map(\.state),
                       [.gap, .waiting, .occupied, .occupied, .gap, .gap, .occupied, .occupied, .occupied, .gap])
        XCTAssertEqual(member.items.first?.flow?.first?.t, "2026-12-09 10:35")
    }

    func testRangeChangesReuseCatalogAndDetailsAndDoNotUseOnlineDateAsCompletion() async throws {
        var demand = entry()
        demand["onlineTime"] = "2026-10-01 20:00:00"
        let future = entry(2935, created: "2026-12-07 10:23:13", finished: nil, code: "KFZ")
        let transport = Transport([list: try response([demand, future], total: 2), "detail/2515": try response(demand)])
        let store = ReqFlowHistoryStore(fetch: { try await transport.fetch($0) })
        _ = try await store.load(range: range("2026-12-01", "2026-12-05"), revision: "v1")
        _ = try await store.load(range: range("2026-11-01", "2026-11-30"), revision: "v1")
        let paths = await transport.paths
        XCTAssertEqual(paths, [list, "detail/2515"])
    }

    func testLaunchDateSurvivesAPIConversionAndDrivesFutureOccupancy() async throws {
        var demand = entry(2935, created: "2026-12-07 10:23:13", finished: nil, code: "KFZ")
        demand["launchTime"] = "2026-12-28 00:00:00"
        demand["onlineTime"] = "2026-12-02 20:00:00"
        demand["planDeliveryTime"] = "2026-12-07 16:51:21"
        let transport = Transport([list: try response([demand], total: 1), "detail/2935": try response(demand)])
        let store = ReqFlowHistoryStore(fetch: { try await transport.fetch($0) })
        let snapshot = try await store.load(range: range("2026-12-10", "2026-12-31"), revision: "v1")
        let item = try XCTUnwrap(snapshot.workload.items.first)
        XCTAssertEqual(item.launchTime, "2026-12-28")
        XCTAssertEqual(item.onlineTime, "2026-12-02")
        let model = ReqFlowTimelineModel(workload: snapshot.workload, generated: "2026-12-09 12:00")
        XCTAssertEqual(model.state(of: item, role: .development, on: date("2026-12-10")), .occupied)
        XCTAssertEqual(model.state(of: item, role: .development, on: date("2026-12-28")), .occupied)
        XCTAssertEqual(model.state(of: item, role: .development, on: date("2026-12-29")), .gap)
    }

    func testRefreshReloadsActiveDetailsButReusesCompletedDetails() async throws {
        let completed = entry()
        let active = entry(2935, created: "2026-12-07 10:23:13", finished: nil, code: "KFZ")
        let transport = Transport([list: try response([completed, active], total: 2),
            "detail/2515": try response(completed), "detail/2935": try response(active)])
        let store = ReqFlowHistoryStore(fetch: { try await transport.fetch($0) })
        let interval = range("2026-12-01", "2026-12-09")
        _ = try await store.load(range: interval, revision: "v1")
        _ = try await store.load(range: interval, revision: "v1")
        _ = try await store.load(range: interval, revision: "v2")
        let paths = await transport.paths
        XCTAssertEqual(paths.filter { $0 == list }.count, 2)
        XCTAssertEqual(paths.filter { $0 == "detail/2515" }.count, 1)
        XCTAssertEqual(paths.filter { $0 == "detail/2935" }.count, 2)
    }

    func testPaginationIncludesAllPagesAndExcludesDemandsFinishedBeforeRange() async throws {
        let old = entry(2058, created: "2026-10-10 15:08:31", finished: "2026-10-20 10:00:00")
        let demand = entry()
        let second = "list?pageNum=2&pageSize=100&roleDeptNoList=1004500"
        let transport = Transport([list: try response([old], total: 2), second: try response([demand], total: 2),
            "detail/2515": try response(demand)])
        let store = ReqFlowHistoryStore(fetch: { try await transport.fetch($0) })
        let snapshot = try await store.load(range: range("2026-11-01", "2026-11-30"), revision: "v1")
        XCTAssertEqual(snapshot.workload.items.map(\.id), [2515])
        let paths = await transport.paths
        XCTAssertEqual(paths, [list, second, "detail/2515"])
    }

    func testLiveHistoryRestoresVerifiedNovemberDevelopmentWhenOptedIn() async throws {
        guard ProcessInfo.processInfo.environment["DBOARD_LIVE_PRD_HISTORY"] == "1" else {
            throw XCTSkip("需显式开启本机需求流只读集成验证")
        }
        let store = ReqFlowHistoryStore()
        let started = Date()
        let snapshot = try await store.load(range: range("2026-11-01", "2026-12-05"), revision: "live-verification")
        let loaded = Date()
        let member = try XCTUnwrap(snapshot.workload.members.first { $0.name == "王超" })
        let demand = try XCTUnwrap(member.items.first { $0.id == 2515 })
        let model = ReqFlowTimelineModel(workload: snapshot.workload, generated: snapshot.generated)
        for day in ["2026-11-03", "2026-11-05", "2026-11-19", "2026-11-30", "2026-12-01"] {
            XCTAssertEqual(model.state(of: demand, role: .development, on: date(day)), .occupied, day)
        }
        XCTAssertEqual(model.state(of: demand, role: .development, on: date("2026-11-06")), .gap)
        _ = try await store.load(range: range("2026-11-19", "2026-11-25"), revision: "live-verification")
        print(String(format: "真实历史验证：%d 条相关需求，首次 %.2f 秒，缓存切换 %.3f 秒",
                     snapshot.workload.items.count, loaded.timeIntervalSince(started), Date().timeIntervalSince(loaded)))
        let future = try await store.load(range: range("2026-12-10", "2026-12-31"), revision: "live-verification")
        let scheduled = try XCTUnwrap(future.workload.items.first { $0.id == 2935 })
        let launch = try XCTUnwrap(scheduled.launchTime.flatMap { PRDStartDevelopmentDraft.date($0) })
        XCTAssertEqual(scheduled.launchTime, "2026-12-28")
        let forecast = ReqFlowTimelineModel(workload: future.workload, generated: future.generated)
        XCTAssertEqual(forecast.state(of: scheduled, role: .development, on: date("2026-12-10")), .occupied)
        XCTAssertEqual(forecast.state(of: scheduled, role: .development, on: launch), .occupied)
        let afterLaunch = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: launch))
        XCTAssertEqual(forecast.state(of: scheduled, role: .development, on: afterLaunch), .gap)
        print("真实排期验证：门店经营状态需求延续至 \(scheduled.launchTime ?? "")，未来关联需求 \(future.workload.items.count) 条")
    }

    func testIncompletePaginationAndWrongDetailAreRejected() async throws {
        let second = "list?pageNum=2&pageSize=100&roleDeptNoList=1004500"
        let transport = Transport([list: try response([entry()], total: 2), second: try response([], total: 2)])
        let store = ReqFlowHistoryStore(fetch: { try await transport.fetch($0) })
        do {
            _ = try await store.load(range: range("2026-11-01", "2026-11-30"), revision: "v1")
            XCTFail("Incomplete history must not be accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("分页不完整")) }

        let wrong = Transport([list: try response([entry()], total: 1), "detail/2515": try response(entry(999))])
        let wrongStore = ReqFlowHistoryStore(fetch: { try await wrong.fetch($0) })
        do {
            _ = try await wrongStore.load(range: range("2026-11-01", "2026-11-30"), revision: "v1")
            XCTFail("Mismatched demand must not be accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("明细读取失败")) }
    }
}
