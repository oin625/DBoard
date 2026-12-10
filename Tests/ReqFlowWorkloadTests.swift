import XCTest
@testable import DBoard

final class ReqFlowWorkloadTests: XCTestCase {
    private func item(_ id: Int, code: String, status: String = "", dev: String? = "周子涵", scopes: [String] = ["dept"], devTeam: [String] = [], testTeam: [String] = []) throws -> BizPRDItem {
        var value: [String: Any] = ["id": id, "no": "R\(id)", "name": "需求\(id)", "code": code,
                                    "status": status, "scopes": scopes, "services": [], "docs": [], "url": ""]
        value["devTeam"] = devTeam
        value["testTeam"] = testTeam
        if let dev { value["dev"] = dev }
        return try JSONDecoder().decode(BizPRDItem.self, from: JSONSerialization.data(withJSONObject: value))
    }

    func testDepartmentCountsIncludeMineDeduplicateAndExcludeTerminals() throws {
        let developing = try item(1, code: "KFZ", scopes: ["mine", "dept"])
        let workload = try ReqFlowWorkload(items: [developing, developing,
            item(2, code: "CSZ"), item(3, code: "CPYSWC"), item(4, code: "XQWC"),
            item(5, code: "YQX"), item(6, code: "XQGB"), item(7, code: "KFZ", scopes: ["mine"]),
            item(8, code: "SJWC", dev: nil)])
        XCTAssertEqual(workload.activeCount, 3)
        XCTAssertEqual(workload.count(.developing), 1)
        XCTAssertEqual(workload.count(.following), 1)
        XCTAssertEqual(workload.count(.waiting), 1)
        XCTAssertEqual(workload.unassignedCount, 1)
        XCTAssertEqual(workload.members.count, 12)
        XCTAssertEqual(workload.members[0].activeCount, 2)
        XCTAssertFalse(workload.members[0].available)
    }

    func testAvailableReferenceKeepsFollowingAndPausedWorkVisible() throws {
        let workload = try ReqFlowWorkload(items: [item(1, code: "KFWC", dev: "711280-周子涵(见山)"),
            item(2, code: "CSWC", dev: "周子涵（见山）"), item(3, code: "ZT", dev: "周子涵"),
            item(4, code: "CPYSWC", dev: "王超"), item(5, code: "FASJWC", dev: "裘烈"),
            item(6, code: "YJSR", dev: "裘烈")])
        XCTAssertEqual(workload.members.count, 12)
        XCTAssertTrue(Set(workload.availableMembers.map(\.name)).isSuperset(of: ["周子涵", "王超"]))
        XCTAssertFalse(workload.availableMembers.contains { $0.name == "裘烈" })
        let member = try XCTUnwrap(workload.members.first { $0.name == "周子涵" })
        XCTAssertEqual(member.activeCount, 3)
        XCTAssertEqual(member.count(.following), 2)
        XCTAssertEqual(member.count(.paused), 1)
        XCTAssertEqual(workload.count(.waiting), 2)
        XCTAssertEqual(workload.members.first?.name, "裘烈")
    }

    func testPersonSelectionUsesExactNormalizedLeadAndRespectsSearch() throws {
        let vm = BizMapViewModel(loadBackgroundData: false)
        vm.cache = BizMapCache(generated: "", phase: BizPhase(done: [], current: "", rest: []), groups: [],
                              services: [], routes: [], dItemsAll: [], prdGenerated: nil,
                              prdItemsAll: [try item(1, code: "KFZ", dev: "711280-周子涵(见山)", scopes: ["mine", "dept"]),
                                            try item(2, code: "CSWC", dev: "周子涵"),
                                            try item(3, code: "KFZ", dev: "王超")])
        vm.workloadMember = "周子涵"
        XCTAssertEqual(Set(vm.workloadMemberItems.map(\.id)), [1, 2])
        vm.query = "需求2"
        XCTAssertEqual(vm.workloadMemberItems.map(\.id), [2])
        vm.workloadMember = "王超"
        XCTAssertTrue(vm.workloadMemberItems.isEmpty)
    }

    func testDepartmentParticipationDoesNotMakeConfirmedNonMembersGroupMembers() throws {
        let workload = try ReqFlowWorkload(items: [
            item(1, code: "KFWC", dev: "188643-闫现超（花名）"),
            item(2, code: "CPYSWC", dev: "钱丽朋(鎏马)"),
            item(3, code: "KFZ", dev: "钱丽朋"),
            item(4, code: "CSWC", dev: "周子涵"),
            item(5, code: "KFZ", dev: "裘烈")])
        XCTAssertFalse(workload.members.contains { ["闫现超", "钱丽朋"].contains($0.name) })
        XCTAssertFalse(workload.availableMembers.contains { ["闫现超", "钱丽朋", "裘烈"].contains($0.name) })
        XCTAssertTrue(workload.availableMembers.contains { $0.name == "周子涵" })
        XCTAssertEqual(workload.activeCount, 4)
        XCTAssertEqual(workload.crossGroupCount, 2)
        XCTAssertEqual(workload.unassignedCount, 0)
    }

    func testCollaboratorsAndTestersAreAssociatedOnceWithoutAddingOutsiders() throws {
        let demand = try item(1, code: "CSZ", dev: "周子涵",
                              devTeam: ["711280-周子涵(见山)", "333845-韦东东", "闫现超", "跨组开发"],
                              testTeam: ["702245-张震", "张震（亦心）", "701838-肖雨萌", "跨组测试"])
        let workload = ReqFlowWorkload(items: [demand, demand])
        XCTAssertEqual(workload.activeCount, 1)
        XCTAssertEqual(workload.members.first { $0.name == "周子涵" }?.activeCount, 1)
        XCTAssertEqual(workload.members.first { $0.name == "韦东东" }?.activeCount, 1)
        let tester = try XCTUnwrap(workload.members.first { $0.name == "张震" })
        XCTAssertEqual(tester.role, .testing)
        XCTAssertEqual(tester.activeCount, 1)
        XCTAssertEqual(tester.count(.developing), 1)
        XCTAssertFalse(tester.available)
        XCTAssertEqual(workload.members.first { $0.name == "肖雨萌" }?.activeCount, 1)
        XCTAssertFalse(workload.members.contains { $0.name.contains("跨组") || $0.name == "闫现超" })
        let noAssociation = try XCTUnwrap(workload.members.first { $0.name == "夏飞" })
        XCTAssertEqual(noAssociation.activeCount, 0)
        XCTAssertTrue(noAssociation.available)
    }

    func testTesterBacklogAndFollowingUseTestingStages() throws {
        let workload = try ReqFlowWorkload(items: [
            item(1, code: "KFZ", testTeam: ["张震"]),
            item(2, code: "KFWC", testTeam: ["张震"]),
            item(3, code: "YCS", testTeam: ["张震"]),
            item(4, code: "CSWC", testTeam: ["张震"]),
            item(5, code: "CPYSWC", testTeam: ["张震"])])
        let tester = try XCTUnwrap(workload.members.first { $0.name == "张震" })
        XCTAssertEqual(tester.activeCount, 4)
        XCTAssertEqual(tester.count(.waiting), 2)
        XCTAssertEqual(tester.count(.developing), 1)
        XCTAssertEqual(tester.count(.following), 1)
        XCTAssertFalse(tester.available)
        let developer = try XCTUnwrap(workload.members.first { $0.name == "周子涵" })
        XCTAssertEqual(developer.count(.developing), 1)
        XCTAssertEqual(developer.count(.following), 3)
    }

    func testPersonSelectionIncludesDevelopmentCollaborationAndTesting() throws {
        let vm = BizMapViewModel(loadBackgroundData: false)
        vm.cache = BizMapCache(generated: "", phase: BizPhase(done: [], current: "", rest: []), groups: [],
                              services: [], routes: [], dItemsAll: [], prdGenerated: nil,
                              prdItemsAll: [try item(1, code: "KFZ", devTeam: ["韦东东"], testTeam: ["张震"]),
                                            try item(2, code: "CSZ", testTeam: ["张震", "肖雨萌"])])
        vm.workloadMember = "张震"
        XCTAssertEqual(Set(vm.workloadMemberItems.map(\.id)), [1, 2])
        vm.query = "需求2"
        XCTAssertEqual(vm.workloadMemberItems.map(\.id), [2])
        vm.query = ""
        vm.workloadMember = "韦东东"
        XCTAssertEqual(vm.workloadMemberItems.map(\.id), [1])
    }

    func testStatusNamesSupportLegacyCodesAndUnknownIsNotCalledDeveloping() throws {
        XCTAssertEqual(ReqFlowWorkStage.stage(for: try item(1, code: "legacy", status: "方案设计完成")), .waiting)
        XCTAssertEqual(ReqFlowWorkStage.stage(for: try item(2, code: "legacy", status: "测试中")), .following)
        XCTAssertNil(ReqFlowWorkStage.stage(for: try item(3, code: "legacy", status: "承接人验收完成")))
        XCTAssertEqual(ReqFlowWorkStage.stage(for: try item(4, code: "unknown")), .paused)
    }
}
