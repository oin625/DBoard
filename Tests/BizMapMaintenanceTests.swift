import XCTest
@testable import DBoard

final class BizMapMaintenanceTests: XCTestCase {
    @MainActor func testWeekStartsOnPreviousMondayAcrossYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let monday = calendar.date(from: DateComponents(year: 2027, month: 1, day: 4))!
        let (start, end) = BizMapMaintenance.week(now: monday, calendar: calendar)
        XCTAssertEqual(start, "2026-12-28"); XCTAssertEqual(end, "2027-01-04")
    }

    @MainActor func testAutomaticCheckWaitsForMondayAtFiveAndRetriesAfterCooldown() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        XCTAssertFalse(BizMapMaintenance.canRunAutomatically(now: date(14, 16, 59), calendar: calendar))
        XCTAssertTrue(BizMapMaintenance.canRunAutomatically(now: date(14, 17), calendar: calendar))
        XCTAssertFalse(BizMapMaintenance.canRunAutomatically(now: date(14, 17, 59), retryAfter: date(14, 18), calendar: calendar))
        XCTAssertTrue(BizMapMaintenance.canRunAutomatically(now: date(14, 18), retryAfter: date(14, 18), calendar: calendar))
        XCTAssertTrue(BizMapMaintenance.canRunAutomatically(now: date(15, 9), calendar: calendar))
    }

    func testWeeklyReadExplainsRedirectAndRejectsUnverifiedList() throws {
        let requested = try XCTUnwrap(URL(string: "https://prd.example/requirement/list"))
        let redirected = try XCTUnwrap(URL(string: "https://login.example/sign-in"))
        let html = Data("<html>sign in</html>".utf8)
        let response = try XCTUnwrap(HTTPURLResponse(url: redirected, statusCode: 200, httpVersion: nil,
                                                    headerFields: ["Content-Type": "text/html"]))
        XCTAssertThrowsError(try BizMapAnalysis.completed(start: "2026-12-07", end: "2026-12-14") { _ in
            try DemandDeliveryRemote.validateRead(html, response: response, requestedURL: requested)
            return html
        }) { error in
            XCTAssertTrue(error.localizedDescription.contains("第 1 页"))
            XCTAssertTrue(error.localizedDescription.contains("重定向"))
            XCTAssertFalse(error.localizedDescription.contains("提交"))
        }
        XCTAssertThrowsError(try BizMapAnalysis.completed(start: "2026-12-07", end: "2026-12-14") { _ in
            Data(#"{"success":false,"total":0,"data":[]}"#.utf8)
        })
    }

    func testWeeklyPopulationUsesCompletionAndParticipantsAcrossPages() throws {
        func row(_ id: Int, _ date: String, _ participant: String, _ role: String = "devTeam") -> [String: Any] {
            ["id": id, "currentStatus": "XQWC", "finishTime": date, role: participant, "onlineTime": "2026-12-07"]
        }
        let rows = [row(1, "2026-12-07 00:00:00", "711280-周子涵"), row(2, "2026-12-14", "王超"), row(3, "2026-12-13", "肖雨萌", "testTeam"), row(4, "2026-12-13", "外组成员"), row(5, "2026-12-06", "王超")]
        var page = 0
        let result = try BizMapAnalysis.completed(start: "2026-12-07", end: "2026-12-14") { path in
            page += 1; XCTAssertTrue(path.contains("pageNum=\(page)"))
            return try JSONSerialization.data(withJSONObject: ["success": true, "total": 5, "data": page == 1 ? Array(rows.prefix(2)) : Array(rows.suffix(3))])
        }
        XCTAssertEqual(result.map(\.id), [1, 3]); XCTAssertEqual(page, 2)
    }

    func testUncertainOrNovelActionsStayPendingAndEvidenceMustMatch() throws {
        var ledger = BizMapLedger()
        let domain = try XCTUnwrap(ledger.domains.first), scene = try XCTUnwrap(domain.scenes.first)
        let route = try XCTUnwrap(ledger.routes(scene.name).first), step = try XCTUnwrap(route.steps.first)
        let p = ["domain":domain.name, "scene":scene.name, "route":route.name, "step":step.name, "action":"更新动作", "detail":"可观察结果", "evidence":"repo:branch@sha/path", "question":"", "classification":"clear"]
        var candidate = p; candidate["evidence"] = "E2"
        let numbered = String(decoding: try JSONSerialization.data(withJSONObject: [candidate]), as: UTF8.self)
        XCTAssertEqual(try BizMapAnalysis.classify(numbered, evidence: ["other", p["evidence"]!], no: "R1", id: 1, week: "2026-12-07", ledger: ledger).first?.evidence, p["evidence"])
        XCTAssertThrowsError(try BizMapAnalysis.classify(numbered, evidence: [p["evidence"]!], no: "R1", id: 1, week: "2026-12-07", ledger: ledger))
        var ambiguous = p; ambiguous["classification"] = "pending"
        var novel = p; novel["scene"] = "新场景"
        var append = p; append["step"] = "可能独立的动作"
        let json = String(decoding: try JSONSerialization.data(withJSONObject: [p, ambiguous, novel, append]), as: UTF8.self)
        ledger.changes = try BizMapAnalysis.classify(json, evidence: [p["evidence"]!], no: "R1", id: 1, week: "2026-12-07", ledger: ledger)
        XCTAssertEqual(ledger.changes.map(\.status), ["applied", "pending", "pending", "pending"])
        XCTAssertFalse(ledger.domains.flatMap(\.scenes).contains { $0.name == "新场景" })
        XCTAssertTrue(ledger.routes(scene.name)[0].steps[0].detail.contains("可观察结果"))
        XCTAssertEqual(ledger.routes(scene.name)[0].steps.count, route.steps.count)
        XCTAssertThrowsError(try BizMapAnalysis.classify(json, evidence: [], no: "R1", id: 1, week: "2026-12-07", ledger: ledger))
    }

    @MainActor func testClassificationDecisionPersistsAndReentersCatalog() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("ledger.json")
        var ledger = BizMapLedger()
        let change = BizMapChange(id: "1", requirement: "R101", week: "2026-12-07", domain: "", scene: "", route: "", step: "动作", action: "交付动作", detail: "已核对业务结果", evidence: "证据", question: "属于哪一类？", status: "pending")
        ledger.changes = [change]; try JSONEncoder().encode(ledger).write(to: url)
        let store = BizMapMaintenance(url: url)
        store.resolve(change, status: "deferred", domain: "", scene: "", route: "", rule: "")
        XCTAssertEqual(store.ledger.changes.first?.status, "deferred")
        store.resolve(change, status: "applied", domain: "车主流量", scene: "新场景", route: "新分支", rule: "此动作由车主发起")
        let restored = BizMapMaintenance(url: url).ledger
        XCTAssertTrue(restored.catalog.contains("此动作由车主发起"))
        XCTAssertEqual(restored.routes("新场景").first?.steps.first?.name, "动作")
        XCTAssertTrue(try String(contentsOf: directory.appendingPathComponent("business-map.md"), encoding: .utf8).contains("R101"))
    }

    func testDeliveryReadsOnlyDeclaredBranchAndSuppliesActualPatch() throws {
        let entry = try JSONDecoder().decode(ReqFlowHistoryStore.Entry.self, from: Data(#"{"id":4,"reqNo":"R100"}"#.utf8))
        var fetches: [String] = []
        let changes = try BizMapAnalysis.analyzeDelivery(entry: entry, week: "2026-12-07", ledger: BizMapLedger(), no: "R100", prd: "需求说明", declarations: [.init(project: "ultra", branch: "feature/demo")], git: { repo, args in
            XCTAssertEqual(repo, "ultra")
            switch args.first {
            case "fetch": fetches.append(args.last!); return ""
            case "rev-parse", "log": return "1234567890abcdef"
            case "check-ref-format": return ""
            case "show": return "新增业务动作的源码差异"
            case "diff-tree": return "src/File.java"
            default: XCTFail("意外 Git 命令"); return ""
            }
        }, analyze: { prompt in
            XCTAssertTrue(prompt.contains("新增业务动作的源码差异")); XCTAssertTrue(prompt.contains("ultra:feature/demo@1234567890ab/src/File.java"))
            return "[]"
        })
        XCTAssertEqual(fetches, ["+refs/heads/feature/demo:refs/remotes/origin/feature/demo"])
        XCTAssertTrue(changes.isEmpty)
    }

    func testSourceGapsSurviveRescanAndStayOutsideProcessedSet() throws {
        let entry = try JSONDecoder().decode(ReqFlowHistoryStore.Entry.self, from: Data(#"{"id":4,"reqNo":"R100"}"#.utf8))
        var ledger = BizMapLedger()
        let week = "2026-12-07"
        let gap = BizMapSourceGap(id: week + "/4", week: week, requirement: "R100", title: "需求", projects: [UUID().uuidString], detail: "摘要")
        ledger.sourceGaps = [gap.id: gap]
        ledger.recordScan(week: week, entries: [entry])
        ledger = try JSONDecoder().decode(BizMapLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(ledger.missingSources.map(\.id), [gap.id])
        XCTAssertFalse(ledger.processed.contains(gap.id))
        XCTAssertFalse(gap.ready)
        ledger.recordScan(week: "2026-12-14", entries: [])
        XCTAssertEqual(ledger.missingSources.count, 1)
        ledger.recordScan(week: week, entries: [])
        XCTAssertTrue(ledger.missingSources.isEmpty)
    }

    func testLargeDeliveryBatchesPatchesWithoutLosingCommitEvidence() throws {
        let entry = try JSONDecoder().decode(ReqFlowHistoryStore.Entry.self, from: Data(#"{"id":4,"reqNo":"R100"}"#.utf8))
        let ids = (1...10).map { String(format: "%012x", $0) }
        var summaries = 0
        _ = try BizMapAnalysis.analyzeDelivery(entry: entry, week: "2026-12-07", ledger: BizMapLedger(), no: "R100", prd: "说明", declarations: [.init(project: "demo", branch: "task")], git: { _, args in
            switch args.first {
            case "fetch", "check-ref-format": return ""
            case "rev-parse": return ids.last!
            case "log": return ids.joined(separator: "\n")
            case "show": return String(repeating: "x", count: 10000)
            case "diff-tree": return "src/file"
            default: throw BizMapFailure("意外命令")
            }
        }, analyze: { prompt in
            if prompt.contains("源码差异：") {
                summaries += 1
                return ids.filter { prompt.contains("@" + $0 + "/") }.joined(separator: "\n")
            }
            for id in ids { XCTAssertTrue(prompt.contains(id)) }
            return "[]"
        })
        XCTAssertEqual(summaries, 2)
    }

    func testIntentCombinesPRDMapAndReadOnlySourceBeforeAcceptance() throws {
        let sections = DemandPromptSections(intent: "高德门店不对")
        var calls = 0
        let answer = try BizMapAnalysis.intent(sections, title: "门店归属", link: .init(id: 9, no: "R9"), ledger: BizMapLedger(), analyze: { prompt in
            calls += 1
            XCTAssertTrue(prompt.contains("高德门店不对")); XCTAssertTrue(prompt.contains("关联需求的实际说明"))
            if calls == 1 { return #"{"scenes":["外部预约"],"probes":[{"repo":"sample","symbol":"shopInfos"}],"relatedPRD":null}"# }
            XCTAssertTrue(prompt.contains("外部预约 / ")); XCTAssertTrue(prompt.contains("当前实现返回预约门店"))
            return "待确认预约或交易归属"
        }, lookup: { link in XCTAssertEqual(link.id, 9); return "关联需求的实际说明" }, repositories: ["sample"], readGit: { _, args in
            args.first == "grep" ? "src/Booking.java:8 当前实现返回预约门店" : "abc123"
        })
        XCTAssertEqual(calls, 2); XCTAssertEqual(answer, "待确认预约或交易归属"); XCTAssertEqual(sections.intent, "高德门店不对"); XCTAssertTrue(sections.supplement.isEmpty)
    }

    @MainActor func testPendingReviewPreservesIdentityAndBatchPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("ledger.json")
        var ledger = BizMapLedger()
        let domain = try XCTUnwrap(ledger.domains.first)
        let scene = try XCTUnwrap(domain.scenes.first).name
        let row = BizMapChange(id: "2026-12-07/123/0", requirement: "R123", week: "2026-12-07", domain: domain.name, scene: scene, route: "新增候选", step: "节点甲", action: "新增", detail: "测试", evidence: "repo:main@123456789abc/src/file", question: "范围？", status: "pending")
        var second = row; second.id = "2026-12-07/123/1"; second.step = "节点乙"; second.route = "其他路线"
        ledger.changes = [row, second]; ledger.processed.insert(row.group)
        let answer = #"[{"id":"2026-12-07/123/0","verified":true,"reason":"可核实","quote":"verifiedLine"},{"id":"2026-12-07/123/1","verified":true,"reason":"不足","quote":"missingLine"}]"#
        let reviewed = try BizMapAnalysis.review(ledger.changes, ledger: ledger, read: { _ in "R123\n测试标题" }, patch: { _,_ in "+verifiedLine" }, analyze: { _ in answer })
        XCTAssertEqual(reviewed.map(\.status), ["applied", "pending"])
        XCTAssertThrowsError(try BizMapAnalysis.review(ledger.changes, ledger: ledger, read: { _ in "R123" }, patch: { _,_ in "+verifiedLine" }, analyze: { _ in "[]" }))
        try JSONEncoder().encode(ledger).write(to: url)
        let store = BizMapMaintenance(url: url)
        store.confirm([row, second], reason: "同一交付")
        store.confirm([row, second], reason: "同一交付")
        let saved = BizMapMaintenance(url: url).ledger
        XCTAssertEqual(saved.scopeNotes[scene], "同一交付")
        XCTAssertEqual(saved.changes.map(\.id), [row.id, second.id])
        XCTAssertTrue(saved.groups.isEmpty)
        XCTAssertEqual(saved.routes(scene).filter { $0.name == row.route }.count, 1)
    }

    func testLiveCompletedRequirementsAndDeclaredBranches() throws {
        guard ProcessInfo.processInfo.environment["DBOARD_BIZMAP_PRD"] == "1" else { throw XCTSkip("需显式读取正式需求交付物") }
        let entries = try BizMapAnalysis.completed(start: "2026-11-30", end: "2026-12-07")
        XCTAssertFalse(entries.isEmpty)
        var declarations = 0
        for entry in entries {
            let response = try DevelopmentDeliverables.decode(DemandDeliveryRemote.requestData("deliverable/list/\(entry.id)"))
            declarations += response.projects.filter { $0.branch != nil }.count
        }
        XCTAssertGreaterThan(declarations, 0)
        print("车主组完成需求 \(entries.count)，声明的工程分支 \(declarations)")
    }

    func testLiveReadOnlyIntakeAndCompletionList() throws {
        guard ProcessInfo.processInfo.environment["DBOARD_BIZMAP_LIVE"] == "1" else { throw XCTSkip("需显式使用只读 PRD 和配置的 AI") }
        let entries = try BizMapAnalysis.completed(start: "2026-11-30", end: "2026-12-07")
        XCTAssertTrue(entries.allSatisfy { $0.currentStatus == "XQWC" })
        let text = try BizMapAnalysis.intent(DemandPromptSections(intent: "高德线上单门店归属有问题，想确认订单归哪家店"), title: "", link: nil, ledger: BizMapLedger())
        XCTAssertTrue(text.contains("门店"))
    }
}
