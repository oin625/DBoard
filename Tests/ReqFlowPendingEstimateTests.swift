import XCTest
import SwiftUI
@testable import DBoard

final class ReqFlowPendingEstimateTests: XCTestCase {
    private func delivery(id: Int, author: String, score: String = "", projects: String? = nil, remark: String? = nil) -> ReqFlowHistoryStore.Delivery {
        .init(id: id, authorName: author, createTime: nil, deliverableScore: score,
              deliverableDevProject: projects, deliverableScoreRemark: remark)
    }

    func testDeclaredProjectsParsing() {
        let row = delivery(id: 1, author: "甲", projects: "fox:feature/R1; ultra:feature/R1 ;broken;:nobr;audi:feature/R1;")
        XCTAssertEqual(row.declaredProjects.map(\.project), ["fox", "ultra", "audi"])
        XCTAssertEqual(row.declaredProjects.map(\.branch), ["feature/R1", "feature/R1", "feature/R1"])
        let commas = delivery(id: 2, author: "甲", projects: "saleinventory:feature/a,ttrade:feature/a，aftersalecenter:feature/a")
        XCTAssertEqual(commas.declaredProjects.map(\.project), ["saleinventory", "ttrade", "aftersalecenter"])
    }

    func testNicknameAbbreviationAttribution() {
        // 杜明明 git 署名 dumm（QQ 邮箱），无工号线索时按姓氏全拼+名字首字母归并。
        let row = delivery(id: 40, author: "334036 - 杜明明(酷飞)", projects: "ultra:feature/a")
        let ultra = ReqFlowPendingGit.RepoLines(total: 10385, byEmail: ["2656309272@qq.com": 10385],
                                               authorNames: ["2656309272@qq.com": "dumm"])
        let estimate = ReqFlowPendingEstimate(row: row, repoLines: ["ultra": ultra], authorID: "334036")
        XCTAssertEqual(estimate.authorLines["杜明明"], 10385)
        XCTAssertEqual(estimate.points, 50)
        XCTAssertTrue(ReqFlowPendingEstimate.abbreviationMatches("dumm", person: "杜明明"))
        XCTAssertFalse(ReqFlowPendingEstimate.abbreviationMatches("dumm", person: "王超"))
        XCTAssertFalse(ReqFlowPendingEstimate.abbreviationMatches("wc", person: "王超"), "过短账号不认缩写")
    }

    func testEstimateStatusesAndFormula() {
        let ready = ReqFlowPendingEstimate(row: delivery(id: 1, author: "甲", projects: "ultra:feature/a;nczorderweb:feature/a"),
                                           lines: ["ultra": 2350, "nczorderweb": 1200])
        XCTAssertEqual(ready.points, 55)
        if case .ready(_, let code, let multi, let lines, let qualified) = ready.status {
            XCTAssertEqual(code, 35)
            XCTAssertEqual(multi, 20)
            XCTAssertEqual(lines, 3550)
            XCTAssertEqual(qualified, 2)
        } else { XCTFail("应为可估算状态") }

        let smallSecondRepo = ReqFlowPendingEstimate(row: delivery(id: 2, author: "甲", projects: "ultra:feature/a;fox:feature/a"),
                                                     lines: ["ultra": 900, "fox": 40])
        XCTAssertEqual(smallSecondRepo.points, 9)

        let audiExcluded = ReqFlowPendingEstimate(row: delivery(id: 3, author: "甲", projects: "ultra:feature/a;audi:feature/a"),
                                                  lines: ["ultra": 900])
        XCTAssertEqual(audiExcluded.points, 9)
        XCTAssertEqual(audiExcluded.repositories.count, 2)

        let awaiting = ReqFlowPendingEstimate(row: delivery(id: 4, author: "甲", projects: "ultra:feature/a", remark: "正在评分中..."),
                                              lines: ["ultra": 900])
        XCTAssertEqual(awaiting.points, 9)
        XCTAssertTrue(awaiting.scoringInFlight)
        let awaitingNoLines = ReqFlowPendingEstimate(row: delivery(id: 4, author: "甲", projects: "ultra:feature/a", remark: "正在评分中..."), lines: [:])
        XCTAssertEqual(awaitingNoLines.points, 0)
        XCTAssertEqual(awaitingNoLines.missingRepos, 1)

        let missingRepo = ReqFlowPendingEstimate(row: delivery(id: 5, author: "甲", projects: "ultra:feature/a;fox:feature/a"),
                                                 lines: ["ultra": 900])
        XCTAssertEqual(missingRepo.points, 9)
        XCTAssertEqual(missingRepo.missingRepos, 1)
        let noLines = ReqFlowPendingEstimate(row: delivery(id: 5, author: "甲", projects: "ultra:feature/a;fox:feature/a"), lines: [:])
        XCTAssertEqual(noLines.points, 0, "全部缺仓库时按 0 行给出下限")
        XCTAssertEqual(noLines.missingRepos, 2)

        let notDeclared = ReqFlowPendingEstimate(row: delivery(id: 6, author: "甲", projects: nil), lines: [:])
        if case .notDeclared = notDeclared.status {} else { XCTFail("未登记工程时应为未登记状态") }

        let failed = ReqFlowPendingEstimate(row: delivery(id: 7, author: "甲", projects: "ultra:feature/a", remark: #"{"状态":"失败","触发方式":"BACKFILL"}"#), lines: [:])
        XCTAssertEqual(failed.points, 0)
        XCTAssertEqual(failed.missingRepos, 1)
        let failedButCounted = ReqFlowPendingEstimate(row: delivery(id: 8, author: "甲", projects: "ultra:feature/a", remark: #"{"状态":"失败"}"#), lines: ["ultra": 500])
        XCTAssertEqual(failedButCounted.points, 5)

        let merged = ReqFlowPendingEstimate(row: delivery(id: 9, author: "甲", projects: "ultra:feature/a"), lines: ["ultra": 0])
        if case .mergedUnknownBase = merged.status {} else { XCTFail("零新增应识别为已并入主干") }
        XCTAssertTrue(merged.status.isFinal)
    }

    func testAddedLinesAttribution() {
        let numstat = "10\t0\tsrc/A.java\n5\t2\tsrc/B.java\n-\t-\tassets/logo.png"
        let single = ReqFlowPendingEstimate.addedLines(numstat: numstat, authorEmails: ["a@x.com"]) { _ in [:] }
        XCTAssertEqual(single, 15)
        let multi = ReqFlowPendingEstimate.addedLines(numstat: numstat, authorEmails: ["a@x.com", "b@x.com"]) { file in
            file == "src/A.java" ? [1: "a@x.com", 2: "b@x.com"] : [1: "a@x.com"]
        }
        XCTAssertEqual(multi, 3)
        let unknownAuthors = ReqFlowPendingEstimate.addedLines(numstat: numstat, authorEmails: []) { _ in [:] }
        XCTAssertNil(unknownAuthors)
    }

    func testAuthorResolutionAcrossEmailAliases() {
        let repo = ReqFlowPendingGit.RepoLines(total: 392,
                                               byEmail: ["zzh02513336@taobao.com": 227, "zhouzihan@pxb7.com": 100, "574401281@qq.com": 65],
                                               authorNames: ["zzh02513336@taobao.com": "zhouzihan", "zhouzihan@pxb7.com": "zhouzihan", "574401281@qq.com": "夏飞"])
        let repoLines = ["saleinventory": repo]
        XCTAssertEqual(ReqFlowPendingEstimate.resolvedPerson(email: "zzh02513336@taobao.com", repoLines: repoLines,
                                                             authorID: "711280", authorName: "711280 - 周子涵(见山)"), "周子涵")
        XCTAssertEqual(ReqFlowPendingEstimate.resolvedPerson(email: "zhouzihan@pxb7.com", repoLines: repoLines,
                                                             authorID: "711280", authorName: "711280 - 周子涵(见山)"), "周子涵")
        XCTAssertEqual(ReqFlowPendingEstimate.resolvedPerson(email: "574401281@qq.com", repoLines: repoLines,
                                                             authorID: "711280", authorName: "711280 - 周子涵(见山)"), "夏飞")
        let row = delivery(id: 30, author: "711280 - 周子涵(见山)", projects: "saleinventory:feature/a")
        let estimate = ReqFlowPendingEstimate(row: row, repoLines: repoLines, authorID: "711280")
        XCTAssertEqual(estimate.authorPoints["周子涵"], 3)
        XCTAssertEqual(estimate.authorLines["周子涵"], 327)
        XCTAssertEqual(estimate.points, 3)
    }

    @MainActor
    func testEstimateViewAggregatesPendingPerPerson() throws {
        let entries = try JSONDecoder().decode([ReqFlowHistoryStore.Entry].self, from: Data(#"[{"id":1,"finishTime":"2026-12-01","devLeadName":"甲"},{"id":2,"finishTime":"2026-12-02","devLeadName":"甲"}]"#.utf8))
        let scores = [
            1: ReqFlowLocal.Scores(rows: [
                delivery(id: 11, author: "甲", score: "12"),
                delivery(id: 12, author: "甲", projects: "ultra:feature/a;fox:feature/a"),
                delivery(id: 13, author: "甲", projects: "ultra:feature/b", remark: "正在评分中...")
            ], checked: Date(), version: ""),
            2: ReqFlowLocal.Scores(rows: [
                delivery(id: 21, author: "甲", projects: "ultra:feature/c")
            ], checked: Date(), version: "")
        ]
        let estimates = [
            12: ReqFlowPendingEstimate(row: scores[1]!.rows[1], lines: ["ultra": 1500, "fox": 300], author: "甲"),
            13: ReqFlowPendingEstimate(row: scores[1]!.rows[2], lines: [:])
        ]
        let items = ReqFlowEstimateView.pendingItems(catalog: ReqFlowLocal.Catalog(entries: entries, checked: Date(), revision: nil),
                                                     scores: scores, estimates: estimates)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.first?.id, 12)
        XCTAssertEqual(items.first?.points, 36)
        XCTAssertEqual(items.compactMap(\.points).reduce(0, +), 36)
        XCTAssertEqual(Set(items.map(\.entry.id)), [1, 2])
    }

    @MainActor
    func testEstimateViewRendersOffscreen() throws {
        let name = try XCTUnwrap(ReqFlowScoreReport.team.first)
        let entries = try JSONDecoder().decode([ReqFlowHistoryStore.Entry].self, from: Data(#"[{"id":1,"finishTime":"2026-12-20","reqNo":"R1","reqName":"演示需求"}]"#.utf8))
        let row = delivery(id: 11, author: name, projects: "ultra:feature/a;nczorderweb:feature/a")
        let estimate = ReqFlowPendingEstimate(row: row, lines: ["ultra": 1500, "nczorderweb": 300], author: name)
        let items = ReqFlowEstimateView.pendingItems(catalog: ReqFlowLocal.Catalog(entries: entries, checked: Date(), revision: nil),
                                                     scores: [1: ReqFlowLocal.Scores(rows: [row], checked: Date(), version: "")],
                                                     estimates: [11: estimate])
        XCTAssertEqual(items.first?.points, 36)
        let content = VStack(alignment: .leading, spacing: 10) {
            ForEach(items) { item in
                EstimateRow(item: item)
            }
        }
        .environmentObject(ThemeManager.shared).environmentObject(FontManager.shared)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: 980, height: 260)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "/tmp/reqflow_estimate_check.png"))
    }

    @MainActor
    func testPersonalLanguageAndOPT() throws {
        let row = delivery(id: 11, author: "甲", projects: "web:feature/a;api:feature/a")
        let names = ["a@example.com": "甲", "b@example.com": "乙"]
        let web = ReqFlowPendingGit.RepoLines(total: 400, byEmail: ["a@example.com": 300, "b@example.com": 100],
                                              authorNames: names, frontend: ["a@example.com": 300, "b@example.com": 100])
        let api = ReqFlowPendingGit.RepoLines(total: 450, byEmail: ["a@example.com": 450], authorNames: names)
        let estimate = ReqFlowPendingEstimate(row: row, repoLines: ["web": web, "api": api], authorID: nil)
        XCTAssertEqual(estimate.crossLanguagePoints, 3)
        XCTAssertEqual(estimate.points, 17)
        let entry = try JSONDecoder().decode(ReqFlowHistoryStore.Entry.self, from: Data(#"{"id":1}"#.utf8))
        let items = ReqFlowEstimateView.pendingItems(catalog: .init(entries: [entry], checked: Date(), revision: nil),
                                                    scores: [1: .init(rows: [row], checked: Date(), version: "")],
                                                    estimates: [11: estimate], optIDs: [11])
        XCTAssertEqual(items.first?.points, 27)
    }

    func testFileFiltersAndWindowsLineEndings() {
        XCTAssertFalse(ReqFlowPendingGit.counted("docs/CRM.MD"))
        XCTAssertFalse(ReqFlowPendingGit.counted("package-lock.json"))
        XCTAssertTrue(ReqFlowPendingGit.counted("src/test/java/ExampleTest.java"))
        let diff = "@@ -0,0 +1,28 @@\r\n+example\r\n@@ -2 +30 @@\r\n"
        let ranges = diff.split(whereSeparator: \.isNewline).compactMap(ReqFlowPendingGit.hunkRange)
        XCTAssertEqual(ranges.map(\.count), [28, 1])
    }
}
