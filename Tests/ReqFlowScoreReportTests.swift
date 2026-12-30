import XCTest
@testable import DBoard

final class ReqFlowScoreReportTests: XCTestCase {
    func testPersonalScoresAcrossMonthsAndRoles() throws {
        let entries = try JSONDecoder().decode([ReqFlowHistoryStore.Entry].self, from: Data(#"[{"id":1,"finishTime":"2026-09-30","devLeadName":"甲"},{"id":2,"finishTime":"2026-10-01"},{"id":3,"finishTime":"2026-06-30"},{"id":4,"finishTime":"2025-10-01"},{"id":5,"finishTime":"2026-07-01"}]"#.utf8))
        func snapshot(_ values: [(String, String)]) -> ReqFlowLocal.Scores {
            .init(rows: values.map { .init(id: nil, authorName: $0.0, createTime: nil, deliverableScore: $0.1) }, checked: Date(), version: "")
        }
        let scores = [1: snapshot([("甲", "12"), ("甲", "18"), ("乙", "90")]), 2: snapshot([("甲", "0")]), 3: snapshot([("甲", "88")]), 4: snapshot([("甲", "100")]), 5: snapshot([("甲", "")])]
        let report = ReqFlowScoreReport(entries: entries, scores: scores, person: "甲", leadOnly: false, period: "2026 下半年")
        let person = try XCTUnwrap(report.members["甲"])
        XCTAssertEqual(person.total, 30)
        let reordered = ReqFlowScoreReport(entries: Array(entries.reversed()), scores: scores, person: "甲", leadOnly: false, period: "2026 下半年")
        XCTAssertEqual(reordered.rankedEntries.map(\.id), [1, 2, 5])
        let team = ReqFlowScoreReport.team
        let group = ReqFlowScoreReport(entries: entries, scores: [1: snapshot([(team[1], "0"), (team[2], "20"), (team[3], "9"), (team[3], "15")])], person: "", leadOnly: false, period: "")
        XCTAssertTrue(group.rankedTeam.starts(with: [team[3], team[2], team[1], team[0]]))
        XCTAssertEqual(person.average, 15)
        XCTAssertEqual(person.highest?.id, 1)
        XCTAssertEqual(person.lowest?.id, 2)
        XCTAssertEqual(person.pending, 1)
        XCTAssertEqual(report.months, ["2026-09": 30, "2026-10": 0])
        XCTAssertEqual(ReqFlowScoreReport(entries: entries, scores: scores, person: "", leadOnly: false, period: "2026-09").members["乙"]?.total, 90)
        XCTAssertEqual(ReqFlowScoreReport(entries: entries, scores: scores, person: "甲", leadOnly: true, period: "2026").filtered.map(\.id), [1])
    }
}
