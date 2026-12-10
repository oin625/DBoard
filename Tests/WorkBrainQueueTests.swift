import Foundation
import XCTest
@testable import DBoard

final class WorkBrainQueueTests: XCTestCase {
    private var directory: URL!
    private var file: URL { directory.appending(path: "queue.json") }

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testReplyPollingAnchorsTheSentTextAndOnlyReturnsIncomingMessages() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-02T11:00:00+08:00"))
        let message = WorkBrainQueue.Message(id: UUID(), recipient: "东东", destination: "peer", reason: "确认联调", draft: "啥时可调。", state: .sent)
        let watch = WorkBrainQueue.ReplyWatch(messageID: message.id, cursor: now.addingTimeInterval(-600), nextCheck: now)
        let anchor = WorkBrainRuntime.ChatMessage(messageId: "sent", createTime: "2026-12-02 10:53:14", text: message.draft, messageAiSendFlag: "DWS")
        let reply = WorkBrainRuntime.ChatMessage(messageId: "reply", createTime: "2026-12-02 10:53:39", text: "下午可以调", messageAiSendFlag: nil)
        let earlier = WorkBrainRuntime.ChatMessage(messageId: "old", createTime: "2026-12-02 10:52:00", text: "之前的消息", messageAiSendFlag: nil)
        let (updated, incoming) = try WorkBrainRuntime.pollReplies(message: message, watch: watch, until: now) { target, start, _, senderOnly in
            XCTAssertEqual(target, "peer")
            if senderOnly { XCTAssertEqual(start, anchor.date); return [earlier, reply] }
            return [anchor]
        }
        XCTAssertTrue(updated.anchorFound)
        XCTAssertEqual(incoming.map(\.id), ["reply"])
        var entry = WorkBrainQueue.Entry()
        entry.colleagueReplies = incoming
        XCTAssertTrue(entry.hasNewColleagueReply)
        entry.analyzedColleagueReplyID = incoming.last?.id
        XCTAssertFalse(entry.hasNewColleagueReply)
        XCTAssertThrowsError(try WorkBrainRuntime.pollReplies(message: message, watch: watch, until: now) { _, _, _, _ in [earlier] })
    }

    func testRejectedDraftCanRecordOfflineOutcomeAndFollowSenderWithoutSendAnchor() throws {
        let queue = WorkBrainQueue(file: file)
        let now = Date(timeIntervalSince1970: 10_000)
        let message = WorkBrainQueue.Message(id: UUID(), recipient: "东东", destination: "peer", reason: "确认联调",
                                             draft: "复测 submitInfo", state: .rejected)
        _ = try queue.update("D101") { $0.message = message }
        var entry = try XCTUnwrap(queue.load()["D101"])
        XCTAssertNil(entry.replyWatchForPolling(now: now), "拒绝发送本身不会开始读取私聊")
        try entry.followOfflineConversation(messageID: message.id, now: now)
        let watch = try XCTUnwrap(entry.replyWatchForPolling(now: now))
        let date = ISO8601DateFormatter().string(from: now.addingTimeInterval(-60))
        let reply = WorkBrainRuntime.ChatMessage(messageId: "reply", createTime: date,
                                                  text: "submitInfo 复测报错", messageAiSendFlag: nil)
        let (updated, incoming) = try WorkBrainRuntime.pollReplies(message: message, watch: watch, until: now) { destination, start, end, senderOnly in
            XCTAssertEqual(destination, "peer")
            XCTAssertEqual(start, now.addingTimeInterval(-7_200))
            XCTAssertEqual(end, now)
            XCTAssertTrue(senderOnly)
            return [reply]
        }
        XCTAssertFalse(updated.anchorFound)
        XCTAssertEqual(incoming.map(\.id), ["reply"])
        entry.replyWatch = updated
        entry.colleagueReplies = incoming
        try entry.recordOfflineReply(messageID: message.id, text: "线下已沟通，等新错误信息", time: nil)
        _ = try queue.update("D101") { $0 = entry }
        let saved = try XCTUnwrap(queue.load()["D101"])
        XCTAssertEqual(saved.message?.state, .rejected)
        XCTAssertTrue(saved.hasNewOfflineReply)
        XCTAssertEqual(saved.replyWatchForPolling(now: now), updated)
        XCTAssertNil(saved.replyWatchForPolling(now: now.addingTimeInterval(86_400)))
        var pendingDraft = WorkBrainQueue.Entry()
        pendingDraft.message = message
        pendingDraft.message?.state = .review
        try pendingDraft.followOfflineConversation(messageID: message.id, now: now)
        XCTAssertEqual(pendingDraft.message?.state, .rejected)
        XCTAssertNil(pendingDraft.message?.sendStartedAt)
        let prompt = WorkBrainRuntime.replyPrompt(demandTitle: "新车线索", entry: saved, recipients: ["东东"])
        XCTAssertTrue(prompt.contains("未发送的草稿主题：东东：复测 submitInfo"))
        XCTAssertTrue(prompt.contains("submitInfo 复测报错"))
    }

    func testGatewayTargetUsesNamedFacadeAndSingleOfflineInterface() throws {
        let task = DemandReleaseChecklist.Entry(id: "L011", text: "重新上传网关 tesla.submitInfo", updatedBy: .ai,
                                                 details: "AntCarFacade.submitInfo(CarPriceQuery)。/superapi/tesla/antCarFacade/submitInfo")
        let target = try XCTUnwrap(WorkBrainGatewayDelivery.Target(checklist: task))
        XCTAssertEqual(target.arguments, ["apply", "--product", "tesla", "--facade", "AntCarFacade", "--method", "submitInfo",
                                          "--action", "upsert", "--sync-to", "pre"])
        XCTAssertEqual(target.path, "/superapi/tesla/antCarFacade/submitInfo")
        for text in ["下线网关 tesla.submitInfo", "激活网关 tesla.submitInfo", "重新上传所有 tesla 网关"] {
            XCTAssertNil(WorkBrainGatewayDelivery.Target(checklist: .init(id: "L012", text: text, updatedBy: .ai, details: task.details)))
        }
        var changed = task
        changed.details = "OtherFacade.submitInfo(CarPriceQuery)。/superapi/tesla/antCarFacade/submitInfo"
        XCTAssertNil(WorkBrainGatewayDelivery.Target(checklist: changed))
    }

    func testGatewayReceiptRequiresExactInterfaceAndEveryPreflightHop() throws {
        let target = try XCTUnwrap(WorkBrainGatewayDelivery.Target(service: "tesla", interface: "AntCarFacade.submitInfo"))
        let sync = [
            ["env": "dev", "status": true], ["env": "test", "status": true], ["env": "testtrunk", "status": true]
        ]
        func receipt(method: String = "submitInfo", action: String = "change", syncs: [[String: Any]],
                     previouslyUploaded: Bool = false) throws -> WorkBrainGatewayDelivery.Outcome {
            let payload: [String: Any] = [
                "status": true, "product": "tesla", "facade": "AntCarFacade", "method": method, "syncTo": "pre",
                "action": ["status": true, "action": action], "syncResults": syncs
            ]
            let stdout = Data("gateway starting\n".utf8) + (try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]))
            let result = CommandResult(exitCode: 0, stdout: stdout, stderr: Data(), timedOut: false, outputComplete: true)
            return WorkBrainGatewayDelivery.outcome(from: result, target: target, previouslyUploaded: previouslyUploaded)
        }
        XCTAssertTrue(try receipt(syncs: sync).verified)
        XCTAssertFalse(try receipt(method: "submitNewCarClue", syncs: sync).verified)
        let partial = try receipt(syncs: [sync[0], ["env": "test", "status": false, "msg": "受阻"]])
        XCTAssertTrue(partial.uploaded)
        XCTAssertFalse(partial.verified)
        XCTAssertFalse(try receipt(action: "noop", syncs: sync).verified)
        XCTAssertTrue(try receipt(action: "noop", syncs: sync, previouslyUploaded: true).verified)
        XCTAssertFalse(try receipt(action: "remove", syncs: sync).verified)
    }

    func testGatewayRunsWithAReadyPreflightIndependentlyOfReplyAndBoundsRetries() throws {
        var item = try XCTUnwrap(CacheParser.parse(content: "\(ItemPriority.p1.sectionPrefix)\n### D101【】网关测试 #进行中").items.first)
        item.executionScope = "scope"
        let task = DemandReleaseChecklist.Entry(id: "L011", text: "重新上传网关 tesla.AntCarFacade.submitInfo", updatedBy: .ai)
        item.releaseChecklist.items = [task]
        item.environmentRepositories = [.init(path: "/work/tesla", branch: "merge/pre", role: "integration")]
        let target = try XCTUnwrap(WorkBrainGatewayDelivery.Target(checklist: task))
        let now = Date(timeIntervalSince1970: 10_000)
        var entry = WorkBrainQueue.Entry()
        entry.preflightAt = now
        entry.preflightTargets = WorkBrainPreflight.targets(item)
        entry.preflight = [.init(service: "tesla", branch: "merge/pre", artifact: "42", commit: "abc1234", verified: true, detail: "ready")]
        entry.message = .init(id: UUID(), recipient: "前端", destination: "peer", reason: "联调",
                              draft: "可以复测", state: .rejected)
        func canRun(_ time: Date = now) -> Bool {
            WorkBrainGatewayDelivery.canUploadAutomatically(target, task: task, item: item, entry: entry, now: time)
        }
        XCTAssertTrue(canRun())
        XCTAssertFalse(canRun(now.addingTimeInterval(900)))
        entry.preflight = []
        XCTAssertFalse(canRun())
        entry.preflight = [.init(service: "tesla", branch: "merge/pre", artifact: "42", commit: "abc1234", verified: true, detail: "ready")]
        var receipt = WorkBrainGatewayDelivery.Receipt(target: target, scope: "scope", codeRevision: "code",
            result: .init(uploaded: true, verified: false, detail: "同步失败", retryable: true),
            checklistTask: task, startedAt: now, finishedAt: now, uploadedAt: now, attemptCount: 1)
        entry.gatewayReceipts = [task.id: receipt]
        XCTAssertFalse(canRun())
        XCTAssertTrue(canRun(now.addingTimeInterval(120)))
        receipt.attemptCount = 3
        entry.gatewayReceipts = [task.id: receipt]
        XCTAssertFalse(canRun(now.addingTimeInterval(700)))
        receipt.finishedAt = nil
        entry.gatewayReceipts = [task.id: receipt]
        XCTAssertFalse(canRun(now.addingTimeInterval(700)))
        let copy = try JSONDecoder().decode(WorkBrainQueue.Entry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(copy.gatewayReceipts?[task.id]?.uploadedAt, now)
    }

    func testGatewayActionsSurviveRelatedReplyAndResetForNewChange() throws {
        let queue = WorkBrainQueue(file: file)
        let gateway = WorkBrainResult.GatewayUpdate(service: "tesla", interface: "AntCarFacade.submitInfo", reason: "新增 requestId")
        var analysis = WorkBrainResult(summary: "代码已改", nextStep: "准备交付", recipient: nil, reason: nil, draft: nil)
        analysis.gatewayUpdates = [gateway, gateway]
        let reply = WorkBrainResult(summary: "收到复测报错", nextStep: "核对错误", recipient: nil, reason: nil, draft: nil)
        _ = try queue.update("D101") { entry in
            entry.storeResult(analysis)
            entry.storeResult(reply)
        }
        var entry = try XCTUnwrap(queue.load()["D101"])
        XCTAssertEqual(entry.gatewayUpdates, [gateway])
        XCTAssertNil(entry.result?.gatewayUpdates)
        entry.prepareChange("new")
        XCTAssertNil(entry.gatewayUpdates)
    }

    func testOfflineOutcomePersistsAndClosesOnlyTheMatchedReplyWatch() throws {
        let queue = WorkBrainQueue(file: file)
        let now = Date(timeIntervalSince1970: 10_000)
        let message = WorkBrainQueue.Message(id: UUID(), recipient: "前端", destination: "peer", reason: "确认接入",
                                             draft: "啥时可调。", state: .sent)
        _ = try queue.update("D101") { entry in
            entry.message = message
            entry.replyWatch = .init(messageID: message.id, cursor: now, nextCheck: now)
            entry.retryAt = now
            entry.waiting = "等待重试"
        }
        XCTAssertThrowsError(try queue.update("D101") { try $0.recordOfflineReply(messageID: UUID(), text: "今天可调", time: nil) })
        XCTAssertThrowsError(try queue.update("D101") { try $0.recordOfflineReply(messageID: message.id, text: " ", time: nil) })
        let agreed = now.addingTimeInterval(3_600)
        _ = try queue.update("D101") { try $0.recordOfflineReply(messageID: message.id, text: " ", time: agreed) }
        var saved = try XCTUnwrap(WorkBrainQueue(file: file).load()["D101"])
        XCTAssertEqual(saved.message, message)
        XCTAssertEqual(saved.offlineReply?.messageID, message.id)
        XCTAssertEqual(saved.followUpAt, agreed)
        XCTAssertNil(saved.replyWatch)
        XCTAssertNil(saved.retryAt)
        XCTAssertNil(saved.waiting)
        XCTAssertFalse(saved.watchesReply(to: message.id))
        XCTAssertTrue(saved.hasNewOfflineReply)
        XCTAssertTrue(try XCTUnwrap(saved.replyContext).contains(ISO8601DateFormatter().string(from: agreed)))
        saved.analyzedOfflineReplyID = saved.offlineReply?.id
        XCTAssertFalse(saved.hasNewOfflineReply)
        let next = WorkBrainQueue.Message(id: UUID(), recipient: "测试", destination: "other", reason: "同步进度",
                                          draft: "等联调结果。", state: .sent)
        saved.replaceMessage(with: next)
        XCTAssertTrue(saved.watchesReply(to: next.id))
        try saved.recordOfflineReply(messageID: next.id, text: "  已当面同步  ", time: nil)
        XCTAssertEqual(saved.offlineReply?.text, "已当面同步")
        XCTAssertNil(saved.followUpAt)
    }

    func testUnansweredReminderIsPerMessageAndStopsAfterAnAnswer() throws {
        let queue = WorkBrainQueue(file: file)
        let start = Date(timeIntervalSince1970: 10_000)
        let due = start.addingTimeInterval(7_200)
        let message = WorkBrainQueue.Message(id: UUID(), recipient: "前端", destination: "peer", reason: "联调", draft: "什么时候可调？",
                                             sendStartedAt: start, state: .sent)
        let item = try XCTUnwrap(CacheParser.parse(content: "\(ItemPriority.p1.sectionPrefix)\n### D101【】联调 #进行中").items.first)
        var entry = WorkBrainQueue.Entry()
        entry.message = message
        entry.replyWatch = .init(messageID: message.id, cursor: due, nextCheck: due, anchorFound: true)
        entry.colleagueReplies = [.init(id: "previous", sender: message.recipient,
                                       time: ISO8601DateFormatter().string(from: start.addingTimeInterval(-1)), text: "上一条来信")]
        XCTAssertNil(entry.unansweredMessage(now: due.addingTimeInterval(-1)))
        XCTAssertEqual(entry.unansweredMessage(now: due), message)
        entry.followUpAt = due.addingTimeInterval(1)
        XCTAssertNil(entry.unansweredMessage(now: due))
        entry.followUpAt = nil
        entry.replyReminderID = message.id
        _ = try queue.update("D101") { $0 = entry }
        entry = try XCTUnwrap(queue.load()["D101"])
        XCTAssertNil(entry.unansweredMessage(now: due))
        XCTAssertTrue(entry.needsReplyAttention)
        XCTAssertEqual(WorkBrainPanelRow(item: item, entry: entry, activity: nil, archived: false).status, .attention)
        var online = entry
        online.colleagueReplies?.append(.init(id: "current", sender: message.recipient,
                                             time: ISO8601DateFormatter().string(from: due), text: "可以联调"))
        XCTAssertFalse(online.needsReplyAttention)
        try entry.recordOfflineReply(messageID: message.id, text: "已约联调", time: nil)
        XCTAssertFalse(entry.needsReplyAttention)
        XCTAssertNil(entry.unansweredMessage(now: due))
    }

    func testLegacyExecutionFailureRetriesWithPersistedBackoffAndSleepDoesNotSpendAnAttempt() throws {
        let queue = WorkBrainQueue(file: file)
        let now = Date(timeIntervalSince1970: 10_000)
        let revision = "current"
        var entry = WorkBrainQueue.Entry()
        entry.analyzedRevision = revision
        entry.failedRevision = revision
        XCTAssertEqual(entry.legacyExecutionFailure, revision)
        entry.scheduleExecutionRetry(revision: revision, now: now, reason: "旧版执行中断")
        _ = try queue.update("D101") { $0 = entry }
        entry = try XCTUnwrap(queue.load()["D101"])
        XCTAssertNil(entry.legacyExecutionFailure)
        XCTAssertNil(entry.failedRevision)
        XCTAssertFalse(entry.shouldAnalyze(revision: revision, now: now))
        let firstRetry = now.addingTimeInterval(30)
        XCTAssertTrue(entry.shouldAnalyze(revision: revision, now: firstRetry))
        entry.scheduleExecutionRetry(revision: revision, now: firstRetry, reason: "睡眠", interruptedBySleep: true)
        XCTAssertEqual(entry.executionFailureCount, 1)
        let resumed = firstRetry.addingTimeInterval(30)
        XCTAssertTrue(entry.shouldAnalyze(revision: revision, now: resumed))
        entry.scheduleExecutionRetry(revision: revision, now: resumed, reason: "执行失败")
        let secondRetry = resumed.addingTimeInterval(120)
        XCTAssertEqual(entry.retryAt, secondRetry)
        entry.scheduleExecutionRetry(revision: revision, now: secondRetry, reason: "执行失败")
        XCTAssertEqual(entry.failedRevision, revision)
        XCTAssertNil(entry.legacyExecutionFailure)
        XCTAssertFalse(entry.shouldAnalyze(revision: revision, now: .distantFuture))
        XCTAssertTrue(entry.shouldAnalyze(revision: "new", now: secondRetry))
        entry.clearExecutionRetry()
        XCTAssertNil(entry.executionFailureCount)
        XCTAssertFalse(entry.shouldAnalyze(revision: revision, now: .distantFuture))
    }

    func testBudgetPauseSurvivesReloadAndRequiresExplicitRetry() throws {
        let queue = WorkBrainQueue(file: file)
        let revision = "current"
        _ = try queue.update("D101") {
            $0.pauseExecution(revision: revision, reason: "执行上限")
        }
        var entry = try XCTUnwrap(queue.load()["D101"])
        XCTAssertNil(entry.legacyExecutionFailure)
        XCTAssertNil(entry.retryAt)
        XCTAssertFalse(entry.shouldAnalyze(revision: revision, now: .distantFuture))
        XCTAssertTrue(entry.shouldAnalyze(revision: "new", now: .distantFuture))
        entry.clearExecutionRetry()
        XCTAssertTrue(entry.shouldAnalyze(revision: revision, now: .distantFuture))
    }

    func testReplyRunUsesOnlyNewEvidenceAndAcceptsResultWithoutSession() throws {
        var entry = WorkBrainQueue.Entry()
        entry.sessionID = UUID().uuidString
        entry.message = .init(id: UUID(), recipient: "同事", destination: "peer", reason: "确认联调",
                              draft: "旧草稿", approvedBody: "你几点方便联调？", state: .sent)
        entry.analyzedColleagueReplyID = "seen"
        entry.earlierReplies = ["旧用户历史"]
        entry.colleagueReplies = [
            .init(id: "seen", sender: "同事", time: "上午", text: "上一轮处理过了"),
            .init(id: "new", sender: "同事", time: "下午", text: "三点可以" + String(repeating: "长", count: 1_000))
        ]
        let prompt = WorkBrainRuntime.replyPrompt(demandTitle: "接口调整", entry: entry, recipients: ["同事"])
        XCTAssertTrue(prompt.contains("你几点方便联调？"))
        XCTAssertTrue(prompt.contains("三点可以"))
        for omitted in ["旧草稿", "上一轮处理过了", "旧用户历史", try XCTUnwrap(entry.sessionID), String(repeating: "长", count: 400)] {
            XCTAssertFalse(prompt.contains(omitted))
        }

        let data = Data(#"{"type":"result","subtype":"success","is_error":false,"result":"{\"summary\":\"已约好\",\"nextStep\":\"下午联调\",\"replyDisposition\":\"waiting\"}"}"#.utf8)
        let (result, session) = try WorkBrainRuntime.decodeQwenResult(data, requiresSession: false)
        XCTAssertEqual(result.replyDisposition, "waiting")
        XCTAssertNil(session)
        XCTAssertThrowsError(try WorkBrainRuntime.decodeQwenResult(data))
    }

    func testOnlyTimeSpentSuspendedCountsAsSleep() {
        XCTAssertFalse(WorkBrainRuntime.sleptDuringRun(elapsed: .seconds(255), awake: .seconds(255)))
        XCTAssertFalse(WorkBrainRuntime.sleptDuringRun(elapsed: .seconds(255), awake: .seconds(254)))
        XCTAssertTrue(WorkBrainRuntime.sleptDuringRun(elapsed: .seconds(681), awake: .seconds(90)))
    }

    func testContactsRoundTripAndFeedWorkBrain() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data((ItemPriority.p1.sectionPrefix + "\n").utf8).write(to: file)
        var draft = DItemDraft(newID: "D101", priority: .p1)
        draft.name = "联系负责人"
        draft.contacts = ["前端负责人": "前端甲", "测试负责人": "测试乙", "产品负责人": "产品丙", "后端对接人": "后端丁"]
        XCTAssertTrue(DItemStore.create(draft, at: file))
        let saved = try DItemStore.currentItem(id: "D101", at: file)
        XCTAssertEqual(saved.contacts, draft.contacts)
        let input = WorkBrainInput(item: saved, requirement: nil, reply: nil)
        XCTAssertTrue(input.recipients.contains("前端甲"))
        XCTAssertTrue(input.text.contains("测试负责人：测试乙"))
        var changed = DItemDraft(from: saved)
        changed.contacts?["产品负责人"] = nil
        XCTAssertTrue(DItemStore.save(changed, original: saved, at: file))
        let updated = try DItemStore.currentItem(id: "D101", at: file)
        XCTAssertNil(updated.contacts["产品负责人"])
        XCTAssertEqual(updated.contacts["后端对接人"], "后端丁")
        XCTAssertNotEqual(input.revision, WorkBrainInput(item: updated, requirement: nil, reply: nil).revision)
    }

    func testWorkBrainReadsTheCanonicalDBoardContext() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let demand = "\(ItemPriority.p1.sectionPrefix)\n### D101【】托管上下文 #进行中\n- **描述**：核对前端接入资料\n"
        try Data(demand.utf8).write(to: file)
        let item = try DItemStore.currentItem(id: "D101", at: file)
        let context = try WorkBrainDemandContext.read(item, cache: file)
        XCTAssertTrue(context.text.contains("托管上下文"))
        XCTAssertTrue(context.text.contains("D 板压缩判断"))
    }

    func testIntermediateDeliveryDoesNotSendResultAndFinalResultDedupesAcrossReload() throws {
        let queue = WorkBrainQueue(file: file)
        _ = try queue.update("D101") { entry in
            entry.deliveryContinuation = true
            XCTAssertFalse(entry.reserveResultNotification(revision: "current", kind: "result"))
            entry.deliveryContinuation = false
            XCTAssertTrue(entry.reserveResultNotification(revision: "current", kind: "result"))
        }
        var restored = try XCTUnwrap(queue.load()["D101"])
        XCTAssertFalse(restored.reserveResultNotification(revision: "current", kind: "result"))
        XCTAssertTrue(restored.reserveResultNotification(revision: "current", kind: "blocked"))
        XCTAssertFalse(restored.reserveResultNotification(revision: "current", kind: "blocked"))
        XCTAssertTrue(restored.reserveResultNotification(revision: "next", kind: "result"))
    }

    func testRunningArtifactDoesNotImplyCurrentCodeIsDeployed() {
        let running = WorkBrainPreflight.Deployment(service: "tesla", branch: "merge/pre", artifact: "53374",
                                                    commit: "13a5518e", verified: false, detail: "缺少 Git 对象")
        XCTAssertEqual(WorkBrainDeliveryStatus.preflightVerdict(included: false, deployment: running, dirty: false), "本轮提交未部署")
        XCTAssertEqual(WorkBrainDeliveryStatus.preflightVerdict(included: nil, deployment: running, dirty: false), "本轮部署待核实 · 缺少 Git 对象")
    }

    func testDeliveryEvidenceSeparatesPushedCommitFromDirtyChanges() {
        XCTAssertEqual(WorkBrainDeliveryStatus.coverage(true, absent: false, subject: "远端开发分支", dirty: true),
                       "远端开发分支已包含当前 HEAD，不含未提交改动")
        XCTAssertEqual(WorkBrainDeliveryStatus.coverage(nil, absent: false, subject: "运行制品", dirty: false), "运行制品待核实")
        XCTAssertEqual(WorkBrainDeliveryStatus.coverage(false, absent: false, subject: "远端合并分支", dirty: false), "远端合并分支未包含当前 HEAD")
    }

    func testOneEligibleAccountAllowsBackgroundWork() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-02T10:00:00+08:00"))
        let data = Data(#"""
        {"data":[{"provider":"codex","last":true,"readAt":"2026-12-02T10:00:00+08:00","windows":[{"name":"5 hours","remaining":95,"resetsAt":"2026-12-02T11:00:00+08:00"},{"name":"7 days","remaining":95,"resetsAt":"2026-12-04T12:00:00+08:00"}]},{"provider":"codex","readAt":"2026-12-02T10:00:00+08:00","windows":[{"name":"5 hours","remaining":0,"resetsAt":"2026-12-02T12:00:00+08:00"},{"name":"7 days","remaining":95,"resetsAt":"2026-12-04T12:00:00+08:00"}]}]}
        """#.utf8)
        XCTAssertNil(try WorkBrainRuntime.nextQuotaCheck(data: data, now: now))
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
        payload["data"]?[1]["readAt"] = "2026-12-02T09:00:00+08:00"
        XCTAssertNil(try WorkBrainRuntime.nextQuotaCheck(data: JSONSerialization.data(withJSONObject: payload), now: now))
    }

    func testQwenResultUsesFinalEventAndRealSessionIdentifier() throws {
        let session = UUID().uuidString
        let data = Data("""
        {"type":"system","subtype":"init","session_id":"\(session)"}
        {"type":"result","subtype":"success","is_error":false,"session_id":"\(session)","result":"{\\"summary\\":\\"已修改\\",\\"nextStep\\":\\"待验证\\"}"}
        """.utf8)
        let (result, id) = try WorkBrainRuntime.decodeQwenResult(data)
        XCTAssertEqual(id, session)
        XCTAssertEqual(result.summary, "已修改")
        XCTAssertThrowsError(try WorkBrainRuntime.decodeQwenResult(Data(#"{"type":"result","subtype":"error_during_execution","is_error":true}"#.utf8)))
    }

    func testWorkspaceDoesNotEditOriginalCheckoutAndKeepsLocalChanges() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = directory.resolvingSymlinksInPath()
        let repo = root.appending(path: "service")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        func git(_ args: [String], in directory: URL) throws {
            let result = ProcessRunner.run("/usr/bin/git", arguments: ["-C", directory.path] + args, timeout: 5)
            XCTAssertTrue(result.succeeded, String(decoding: result.stderr, as: UTF8.self))
        }
        try git(["init", "-b", "feature/test"], in: repo)
        let source = repo.appending(path: "source.txt")
        try Data("base".utf8).write(to: source)
        try git(["add", "source.txt"], in: repo)
        try git(["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "commit", "-m", "fixture"], in: repo)
        try Data("user's local work".utf8).write(to: source)
        let demand = """
        \(ItemPriority.p1.sectionPrefix)
        ### D101【】工作树 #进行中
        - **描述**：合成验收需求。请直接将隔离工作树的 source.txt 内容改为 Qwen verified，保留其他文件。
        """
        var item = try XCTUnwrap(CacheParser.parse(content: demand).items.first)
        item.executionRepositories = [.init(path: repo.path, branch: "feature/test", role: "development")]
        let input = WorkBrainInput(item: item, requirement: nil, reply: nil)
        let work = try WorkBrainWorkspace.prepare(input, codeRoot: root)
        let checkout = try XCTUnwrap(work.checkouts.first?.url)
        let copy = checkout.appending(path: "source.txt")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "base")
        try Data("AI change".utf8).write(to: copy)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "user's local work")
        XCTAssertEqual(try WorkBrainWorkspace.prepare(input, codeRoot: root).sessionKey, work.sessionKey)
        XCTAssertEqual(work.changes().first?.files, "M source.txt")
        if ProcessInfo.processInfo.environment["DBOARD_VERIFY_QWEN_EDIT"] == "1" {
            guard try WorkBrainRuntime.nextQuotaCheck() == nil else { throw XCTSkip("Magpie 额度保护已生效") }
            let executable = try XCTUnwrap(WorkBrainRuntime.qwen)
            let (_, id) = try WorkBrainRuntime.analyze(input, workspace: work, sessionID: nil, style: [], executable: executable)
            XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8).trimmed, "Qwen verified")
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "user's local work")
            let (_, resumed) = try WorkBrainRuntime.analyze(input, workspace: work, sessionID: try XCTUnwrap(id), style: [], executable: executable)
            XCTAssertEqual(resumed, id)
        }
    }

    func testDeliveryReviewDefaultsOnAndOnlyBypassesCurrentDemandRevision() throws {
        let queue = WorkBrainQueue(file: file)
        let action = WorkBrainDeliveryAction(kind: .commitAndPush, checkout: "/work/isolated", files: ["source.txt"], message: "fix")
        _ = try queue.update("D101") { entry in
            entry.pendingPushRevision = "current"
            entry.pendingPushAction = action
            entry.analyzedRevision = "current"
        }
        _ = try queue.enqueue("D102")
        XCTAssertEqual(try queue.load()["D101"]?.requiresDeliveryReview, true)
        XCTAssertNil(try queue.load()["D101"]?.approvedPush(for: "current"))
        _ = try queue.update("D101") { $0.setDeliveryReview(false, revision: "current") }
        let saved = try queue.load()
        XCTAssertEqual(saved["D101"]?.requiresDeliveryReview, false)
        XCTAssertEqual(saved["D101"]?.approvedPush(for: "current"), action)
        XCTAssertNil(saved["D101"]?.approvedPush(for: "changed"))
        XCTAssertEqual(saved["D101"]?.shouldAnalyze(revision: "current", now: Date()), true)
        XCTAssertEqual(saved["D102"]?.requiresDeliveryReview, true)
        _ = try queue.update("D101") { $0.setDeliveryReview(true, revision: "current") }
        XCTAssertNil(try queue.load()["D101"]?.approvedPush(for: "current"))
    }

    func testDeliveryActionCommitsOnlyVerifiedFilesAndReadsBackRemoteBranch() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = directory.resolvingSymlinksInPath()
        let repo = root.appending(path: "service")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        func git(_ args: [String]) throws -> String {
            let result = ProcessRunner.run("/usr/bin/git", arguments: ["-C", repo.path] + args, timeout: 5)
            XCTAssertTrue(result.succeeded, String(decoding: result.stderr, as: UTF8.self))
            return String(decoding: result.stdout, as: UTF8.self).trimmed
        }
        _ = try git(["init", "-b", "feature/test"])
        _ = try git(["config", "user.name", "Test"])
        _ = try git(["config", "user.email", "test@example.invalid"])
        _ = try git(["config", "commit.gpgsign", "false"])
        let source = repo.appending(path: "source.txt")
        try Data("base\n".utf8).write(to: source)
        _ = try git(["add", "source.txt"])
        _ = try git(["commit", "-m", "base"])
        let remote = repo.appending(path: "test-remote.git")
        _ = try git(["clone", "--bare", repo.path, remote.path])
        _ = try git(["remote", "add", "origin", remote.path])
        let item = try XCTUnwrap(CacheParser.parse(content: "\(ItemPriority.p1.sectionPrefix)\n### D101【】交付 #进行中").items.first)
        var demand = item
        demand.executionRepositories = [.init(path: repo.path, branch: "feature/test", role: "development")]
        let input = WorkBrainInput(item: demand, requirement: nil, reply: nil)
        let work = try WorkBrainWorkspace.prepare(input, codeRoot: root)
        let checkout = try XCTUnwrap(work.checkouts.first?.url)
        try Data("new\n".utf8).write(to: checkout.appending(path: "source.txt"))
        var action = WorkBrainDeliveryAction(kind: .commitAndPush, checkout: checkout.path, files: [], message: "test")
        XCTAssertFalse(action.commitAndPush(in: work).succeeded)
        action.files = ["source.txt"]
        let receipt = action.commitAndPush(in: work)
        XCTAssertTrue(receipt.succeeded, receipt.detail)
        XCTAssertTrue(try git(["ls-remote", "origin", "refs/heads/feature/test"]).hasPrefix(try XCTUnwrap(receipt.commit)))
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "base\n")
        XCTAssertEqual(try WorkBrainWorkspace.prepare(input, codeRoot: root).sessionKey, work.sessionKey)
        var entry = WorkBrainQueue.Entry()
        entry.analyzedRevision = input.revision
        XCTAssertFalse(entry.shouldAnalyze(revision: input.revision, now: Date()))
        entry.deliveryRevision = input.revision
        entry.deliveryContinuation = true
        XCTAssertTrue(entry.shouldAnalyze(revision: input.revision, now: Date()))
        demand.environmentRepositories = [.init(path: repo.path, branch: "merge/pre", role: "integration")]
        entry.codeChanges = []
        entry.deliveryReceipts = [receipt]
        entry.preflightTargets = demand.environmentRepositories
        entry.preflight = [.init(service: "service", branch: "merge/pre", artifact: "123", commit: try git(["rev-parse", "HEAD"]),
                                 verified: false, detail: "本轮未部署")]
        let release = try XCTUnwrap(WorkBrainPreflight.automaticRelease(demand, entry: entry))
        XCTAssertEqual(release.runningArtifact, "123")
        XCTAssertEqual(release.target.branch, "merge/pre")
        entry.automaticPreflightAttempts = [release.key]
        XCTAssertNil(WorkBrainPreflight.automaticRelease(demand, entry: entry))
    }

    func testDevelopmentSupersedesReadOnlyReplyAndReopensLegacyAnalysis() throws {
        let queue = WorkBrainQueue(file: file)
        let now = Date(timeIntervalSince1970: 10_000)
        let message = WorkBrainQueue.Message(id: UUID(), recipient: "前端", destination: "peer", reason: "联调",
                                             draft: "啥时可调。", state: .sent)
        let records = try queue.update("D101") { entry in
            entry.changeIDs = ["C001"]
            entry.analyzedRevision = "legacy"
            entry.message = message
            entry.followUpAt = now.addingTimeInterval(600)
            entry.replyWatch = .init(messageID: message.id, cursor: now, nextCheck: now)
            entry.colleagueReplies = [.init(id: "reply", sender: "前端", time: "2026-12-02 10:53:39", text: "下午可调")]
        }
        let legacy = try XCTUnwrap(records["D101"])
        XCTAssertEqual(legacy.executionMode(changeRevision: nil).approvalMode(hasCheckouts: true), "plan")
        XCTAssertEqual(legacy.executionMode(changeRevision: "new").approvalMode(hasCheckouts: true), "auto-edit")
        XCTAssertEqual(legacy.executionMode(changeRevision: "new").approvalMode(hasCheckouts: false), "plan")
        _ = try queue.update("D101") { $0.prepareChange("new") }
        var saved = try XCTUnwrap(queue.load()["D101"])
        XCTAssertTrue(saved.shouldAnalyze(revision: "legacy", now: now))
        XCTAssertFalse(saved.watchesReply(to: message.id))
        XCTAssertNil(saved.followUpAt)
        XCTAssertEqual(saved.messageHistory, [message])
        XCTAssertTrue(try XCTUnwrap(saved.replyContext).contains("下午可调"))
        XCTAssertFalse(saved.hasNewColleagueReply)
        saved.analyzedRevision = "current"
        saved.prepareChange("new")
        XCTAssertFalse(saved.shouldAnalyze(revision: "current", now: now))
        saved.completedChangeRevision = "new"
        XCTAssertEqual(saved.executionMode(changeRevision: "new"), .regular)
    }

    func testDevelopmentRequiresEvidenceAndFlowOrAnAnswerableBlocker() throws {
        var result = WorkBrainResult(summary: "入口修正", nextStep: "验证", question: nil, recipient: nil, reason: nil, draft: nil)
        XCTAssertThrowsError(try result.validateDevelopment(hasCheckouts: true, hasLocalChanges: false))
        result.developmentOutcome = "blocked"
        XCTAssertThrowsError(try result.validateDevelopment(hasCheckouts: false, hasLocalChanges: false))
        result.question = "使用哪个开发分支？"
        XCTAssertNoThrow(try result.validateDevelopment(hasCheckouts: false, hasLocalChanges: false))
        result.question = nil
        result.developmentOutcome = "implemented"
        XCTAssertThrowsError(try result.validateDevelopment(hasCheckouts: true, hasLocalChanges: true))
        result.technicalFlow = ["用户端调用 submitInfo", "校验凭证后保存线索"]
        XCTAssertThrowsError(try result.validateDevelopment(hasCheckouts: true, hasLocalChanges: false))
        XCTAssertNoThrow(try result.validateDevelopment(hasCheckouts: true, hasLocalChanges: true))
        let queue = WorkBrainQueue(file: file)
        result.drawingEdits = [.init(id: "node", text: "submitInfo")]
        _ = try queue.update("D101") { $0.storeResult(result) }
        let restored = try XCTUnwrap(queue.load()["D101"])
        XCTAssertNil(restored.result?.technicalFlow)
        XCTAssertNil(restored.result?.drawingEdits)
    }

    func testPanelOnlyOffersAnAnswerForAnActiveQuestion() throws {
        let item = try XCTUnwrap(CacheParser.parse(content: "\(ItemPriority.p1.sectionPrefix)\n### D101【】联调 #进行中").items.first)
        var entry = WorkBrainQueue.Entry()
        XCTAssertNil(entry.pendingQuestion)
        entry.result = .init(summary: "等待前端", nextStep: "确认负责人", question: "谁负责前端接入？",
                             recipient: nil, reason: nil, draft: nil)
        XCTAssertNil(entry.pendingQuestion)
        entry.analyzedRevision = "current"
        XCTAssertEqual(entry.pendingQuestion, "谁负责前端接入？")
        XCTAssertEqual(WorkBrainPanelRow(item: item, entry: entry, activity: nil, archived: false, currentAnalysis: false).status, .queued)
        entry.message = .init(id: UUID(), recipient: "前端负责人", destination: "test", reason: "确认接入", draft: "什么时候方便联调？")
        XCTAssertNil(entry.pendingQuestion)
        XCTAssertEqual(WorkBrainPanelRow(item: item, entry: entry, activity: nil, archived: false).status, .attention)
    }

    func testAnalysisInputCarriesFrontendHandoffRuleAndUserCorrection() throws {
        let item = try XCTUnwrap(CacheParser.parse(content: "\(ItemPriority.p1.sectionPrefix)\n### D101【】联调 #进行中").items.first)
        let original = WorkBrainInput(item: item, requirement: nil, reply: nil)
        let reply = "前端是韦东东，联调还没开始。"
        let corrected = WorkBrainInput(item: item, requirement: nil, reply: reply)
        XCTAssertTrue(corrected.text.contains("待办回复：" + reply))
        XCTAssertTrue(corrected.text.contains("测试人员不能代替前端确认接入"))
        XCTAssertTrue(corrected.text.contains("联调通过的证据后才进入提测"))
        XCTAssertNotEqual(original.revision, corrected.revision)
    }

    func testPreflightRequiresReadyRunningArtifactAndUsesOriginalBranch() throws {
        func pods(_ secondID: String, _ readiness: String) -> Data {
            Data("""
            {"items":[
                {"metadata":{"labels":{"goods_id":"100","branch":"merge-pre"}},"status":{"phase":"Running","conditions":[{"type":"Ready","status":"True","observedGeneration":1,"lastProbeTime":null}]}},
                {"metadata":{"labels":{"goods_id":"\(secondID)","branch":"merge-pre"}},"status":{"phase":"Running","conditions":[{"type":"Ready","status":"\(readiness)"}]}}
            ]}
            """.utf8)
        }
        XCTAssertEqual(WorkBrainPreflight.readyArtifact(pods("100", "True"))?.id, "100")
        XCTAssertNil(WorkBrainPreflight.readyArtifact(pods("101", "True")))
        XCTAssertNil(WorkBrainPreflight.readyArtifact(pods("100", "False")))
        let artifacts = Data(#"{"code":200,"data":{"goods":[{"goods_id":100,"git":"merge/pre/01234567"}]}}"#.utf8)
        XCTAssertEqual(WorkBrainPreflight.artifactGitRef(artifacts, id: "100"), "merge/pre/01234567")
        XCTAssertNil(WorkBrainPreflight.artifactGitRef(artifacts, id: "101"))
    }

    func testWorkBrainUsesRegisteredDrawingAndPreservesUnrelatedElements() throws {
        let docs = try XCTUnwrap(WorkBrainTechnicalDrawing.directory("D101", cache: file))
        let figures = docs.appending(path: "figures")
        try FileManager.default.createDirectory(at: figures, withIntermediateDirectories: true)
        let url = figures.appending(path: "技术原图.excalidraw")
        let original = Data(#"{"type":"excalidraw","version":2,"elements":[{"id":"frame","type":"frame","x":10},{"id":"label","type":"text","text":"旧入口","frameId":"frame","fontFamily":5},{"id":"arrow","type":"arrow","frameId":"frame"}]}"#.utf8)
        try original.write(to: url)
        try original.write(to: figures.appending(path: "其他.excalidraw"))
        XCTAssertNil(WorkBrainTechnicalDrawing.locate(demandID: "D101", markdown: "", cache: file))
        XCTAssertEqual(WorkBrainTechnicalDrawing.locate(demandID: "D101", markdown: "[流程](figures/技术原图.excalidraw)", cache: file), url.resolvingSymlinksInPath())
        let drawing = try WorkBrainTechnicalDrawing(url: url)
        XCTAssertThrowsError(try drawing.applying([.init(id: "frame", text: "禁止编辑")]))
        let updated = try drawing.applying([.init(id: "label", text: "新入口")])
        let nodes = try XCTUnwrap(ExcalidrawDocument.parse(updated)["elements"] as? [[String: Any]])
        XCTAssertEqual(nodes[0]["x"] as? Int, 10)
        XCTAssertEqual(nodes[1]["text"] as? String, "新入口")
        XCTAssertEqual(nodes[1]["fontFamily"] as? Int, 5)
        XCTAssertEqual(nodes[2]["frameId"] as? String, "frame")
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testFrontendDocumentRequiresCurrentDeploymentAndVerifiedContent() throws {
        let ready = WorkBrainPreflight.Deployment(service: "service", branch: "merge/pre", artifact: "100", commit: "abcd123",
                                                  verified: true, detail: "就绪")
        XCTAssertNil(WorkBrainFrontendDelivery.version(for: "C001", deployments: []))
        let version = try XCTUnwrap(WorkBrainFrontendDelivery.version(for: "C001", deployments: [ready]))
        XCTAssertNotEqual(WorkBrainFrontendDelivery.version(for: "C002", deployments: [ready]), version)
        let url = try XCTUnwrap(WorkBrainDemandContext.frontendDocument(in: "前端在线文档：https://alidocs.dingtalk.com/i/nodes/Example?utm_scene=team_space"))
        var delivery = WorkBrainFrontendDelivery(url: url, version: version, note: "小程序接入路径已更新。")
        XCTAssertTrue(delivery.shouldSyncAutomatically)
        delivery.attempted = true
        XCTAssertTrue(delivery.shouldSyncAutomatically)
        delivery.error = "读回失败"
        XCTAssertFalse(delivery.shouldSyncAutomatically)
        delivery.error = nil
        let messageID = UUID()
        delivery.notificationID = messageID
        XCTAssertFalse(delivery.shouldSyncAutomatically)
        var entry = WorkBrainQueue.Entry()
        entry.message = .init(id: messageID, recipient: "前端", destination: "test", reason: "同步文档", draft: "看最新版")
        XCTAssertEqual(delivery.notificationStatus(in: entry), "已起草前端通知，发送需确认")
        entry.message?.state = .sent
        XCTAssertEqual(delivery.notificationStatus(in: entry), "已通知前端查看最新版")
        let snapshot = WorkBrainFrontendDelivery.Snapshot(ids: ["body", "attachment"], editableIDs: ["body"], revision: "v1", context: "")
        let patch = WorkBrainFrontendDelivery.Edit(blockID: "body", markdown: "`submitInfo`")
        XCTAssertTrue(snapshot.permits([patch]))
        XCTAssertFalse(snapshot.permits([patch, patch]))
        XCTAssertFalse(snapshot.permits([.init(blockID: "attachment", markdown: "替换附件")]))
        XCTAssertTrue(WorkBrainFrontendDelivery.matchesText(markdown: "| `submitInfo` | `CarPriceQuery` |\n| --- | --- |", readback: "submitInfo | CarPriceQuery"))
        XCTAssertFalse(WorkBrainFrontendDelivery.matchesText(markdown: "`submitInfo`", readback: "submitNewCarClue"))
    }

    func testPreflightArtifactRequiresCompletedDeployment() {
        let building = Data(#"{"code":200,"data":{"goods":[{"goods_id":53374,"git":"merge/pre/c5667003","state":"制品制作中"}]}}"#.utf8)
        XCTAssertEqual(WorkBrainPreflight.artifactGitRef(building, id: "53374"), "merge/pre/c5667003")
        XCTAssertEqual(WorkBrainPreflight.artifactStatus(building, id: "53374").map(WorkBrainPreflight.isDeployedStatus), false)
        XCTAssertTrue(WorkBrainPreflight.isDeployedStatus("预发待验证"))
    }

    func testPreflightReleaseSelectsOnlyRegisteredMergeBranch() {
        let data = Data(#"{"code":200,"data":{"goods":[{"goods_id":1,"state_id":8,"state":"生产环境运行中","git":"merge/pre/abc1234"},{"goods_id":2,"state":"预发待验证","git":"feature/new/abc1234"},{"goods_id":3,"state":"预发待验证","git":"merge/pre/abc1234"}]}}"#.utf8)
        XCTAssertEqual(WorkBrainPreflight.resettableArtifact(data, branch: "merge/pre")?.id, "3")
        XCTAssertNil(WorkBrainPreflight.resettableArtifact(data, branch: "pre"))
    }

    func testPanelDistinguishesActualActivityQuotaDependencyAndResults() throws {
        let item = try XCTUnwrap(CacheParser.parse(content: "\(ItemPriority.p1.sectionPrefix)\n### D101【】面板测试 #进行中").items.first)
        var entry = WorkBrainQueue.Entry()
        func row(activity: WorkBrainActivity? = nil, archived: Bool = false) -> WorkBrainPanelRow {
            WorkBrainPanelRow(item: item, entry: entry, activity: activity, archived: archived)
        }
        XCTAssertEqual(row().status, .queued)
        XCTAssertEqual(row(activity: .init(demandID: item.id, phase: .checkingQuota, selectionReason: "按截止时间")).summary,
                       "正在核对 Codex 额度")
        let running = row(activity: .init(demandID: item.id, phase: .analyzing, selectionReason: "按截止时间"))
        XCTAssertEqual(running.status, .active)
        XCTAssertTrue(running.isVisible(in: .waiting))
        entry.waiting = "等待 Codex 额度"
        XCTAssertEqual(row().status, .waiting)
        XCTAssertFalse(row().isVisible(in: .active))
        XCTAssertEqual(row().summary, "等待 Codex 额度")
        entry.waiting = nil
        entry.analyzedRevision = "current"
        entry.result = .init(summary: "预发已就绪", nextStep: "接入完成后联调", question: nil, recipient: nil, reason: nil, draft: nil,
                             waitReason: "等前端接入")
        XCTAssertEqual(row().status, .blocked)
        XCTAssertEqual(row().summary, "等前端接入")
        entry.followUpAt = .distantFuture
        XCTAssertEqual(row().status, .waiting)
        entry.followUpAt = nil
        entry.message = .init(id: UUID(), recipient: "负责人", destination: "test", reason: "确认接入", draft: "可以开始联调了吗？")
        XCTAssertEqual(row().status, .attention)
        XCTAssertEqual(row().summary, "待确认发给负责人的消息")
        entry.result?.waitReason = nil
        entry.message?.state = .sent
        XCTAssertEqual(row().status, .result)
        XCTAssertEqual(row(archived: true).summary, "需求已完成")
    }

    func testCreationAndRepeatedChangesUseOneDurableEntryPerDemand() throws {
        let queue = WorkBrainQueue(file: file)
        XCTAssertTrue(try queue.load().isEmpty)
        _ = try queue.enqueue("D101")
        _ = try queue.enqueue("D101", changeID: "C001")
        _ = try queue.enqueue("D101", changeID: "C002")
        _ = try queue.enqueue("D101", changeID: "C001")
        _ = try queue.enqueue("D102")

        let restored = try WorkBrainQueue(file: file).load()
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored["D101"]?.changeIDs, ["C001", "C002"])
        XCTAssertEqual(restored["D102"]?.changeIDs, [])
    }

    func testExpeditePersistsAndCancellationKeepsPendingChanges() throws {
        let queue = WorkBrainQueue(file: file)
        _ = try queue.enqueue("D101", changeID: "C001")
        _ = try queue.setExpedited(true, for: "D101")
        let restored = WorkBrainQueue(file: file)
        XCTAssertEqual(try restored.load()["D101"]?.expedited, true)
        let cancelled = try restored.setExpedited(false, for: "D101")
        XCTAssertEqual(cancelled["D101"], WorkBrainQueue.Entry(changeIDs: ["C001"]))
    }

    func testExpediteReleasesExistingWaitAndRunsEvenAfterPriorAnalysis() throws {
        let queue = WorkBrainQueue(file: file)
        let now = Date(timeIntervalSince1970: 10_000)
        let retry = now.addingTimeInterval(3_600)
        let entries = try queue.update("D101") { entry in
            entry.analyzedRevision = "current"
            entry.failedRevision = "current"
            entry.retryAt = retry
            entry.waiting = "等待 Codex 额度"
        }
        XCTAssertEqual(entries["D101"]?.shouldAnalyze(revision: "current", now: now), false)
        let expedited = try queue.setExpedited(true, for: "D101")
        XCTAssertNil(expedited["D101"]?.waiting)
        XCTAssertNil(expedited["D101"]?.retryAt)
        XCTAssertEqual(expedited["D101"]?.shouldAnalyze(revision: "current", now: now), true)

        let blocked = try queue.update("D101") { $0.retryAt = retry }
        XCTAssertEqual(blocked["D101"]?.shouldAnalyze(revision: "current", now: now), false)
        XCTAssertEqual(blocked["D101"]?.shouldAnalyze(revision: "current", now: retry), true)
    }

    func testQuotaUsesActualResetAndRequiresBothWindows() {
        let now = Date(timeIntervalSince1970: 10_000)
        let short = WorkBrainQuota.Window(usedPercent: 97, windowDurationMins: 300, resetsAt: 15_000)
        let week = WorkBrainQuota.Window(usedPercent: 98, windowDurationMins: 10_080, resetsAt: 80_000)
        let availableWeek = WorkBrainQuota.Window(usedPercent: 20, windowDurationMins: 10_080, resetsAt: 80_000)
        let availableShort = WorkBrainQuota.Window(usedPercent: 40, windowDurationMins: 300, resetsAt: 15_000)
        XCTAssertEqual(WorkBrainQuota(windows: [short, availableWeek], usageAllowed: true).nextCheck(now: now),
                       Date(timeIntervalSince1970: 15_010))
        XCTAssertEqual(WorkBrainQuota(windows: [short, week], usageAllowed: true).nextCheck(now: now),
                       Date(timeIntervalSince1970: 80_010))
        XCTAssertNil(WorkBrainQuota(windows: [availableShort, availableWeek], usageAllowed: true).nextCheck(now: now))
        XCTAssertNotNil(WorkBrainQuota(windows: [availableShort], usageAllowed: true).nextCheck(now: now))
        XCTAssertNotNil(WorkBrainQuota(windows: [availableShort, availableWeek], usageAllowed: false).nextCheck(now: now))
    }

    func testMagpieQuotaWaitsForActiveAccountAndRejectsStaleData() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T16:00:00+08:00"))
        let data = Data(#"""
        {"data":[{"provider":"codex","last":true,"readAt":"2026-12-01T16:00:00.123456+08:00","windows":[
            {"name":"5 hours","remaining":4,"resetsAt":"2026-12-01T20:30:00+08:00"},
            {"name":"7 days","remaining":80,"resetsAt":"2026-12-04T20:30:00+08:00"}
        ]}]}
        """#.utf8)
        let reset = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T20:30:10+08:00"))
        XCTAssertEqual(try WorkBrainRuntime.nextQuotaCheck(data: data, now: now), reset)
        XCTAssertNil(try WorkBrainRuntime.nextQuotaCheck(data: data, now: now, expedited: true))
        XCTAssertThrowsError(try WorkBrainRuntime.nextQuotaCheck(data: data, now: now.addingTimeInterval(900)))
    }

    func testExpeditedQuotaUsesAvailableAccountOrEarliestActualReset() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-02T10:00:00+08:00"))
        func account(short: Int, week: Int, shortReset: String, weekReset: String) -> [String: Any] {
            ["provider": "codex", "readAt": "2026-12-02T10:00:00+08:00", "windows": [
                ["name": "5 hours", "remaining": short, "resetsAt": shortReset],
                ["name": "7 days", "remaining": week, "resetsAt": weekReset]
            ]]
        }
        let exhausted = account(short: 5, week: 0, shortReset: "2026-12-02T11:00:00+08:00", weekReset: "2026-12-04T12:00:00+08:00")
        let later = "2026-12-02T12:00:00+08:00"
        let week = "2026-12-04T12:00:00+08:00"
        let usable = try JSONSerialization.data(withJSONObject: ["data": [exhausted, account(short: 1, week: 1, shortReset: later, weekReset: week)]])
        XCTAssertNil(try WorkBrainRuntime.nextQuotaCheck(data: usable, now: now, expedited: true))
        let blocked = try JSONSerialization.data(withJSONObject: ["data": [exhausted, account(short: 0, week: 80, shortReset: later, weekReset: week)]])
        let firstReset = ISO8601DateFormatter().date(from: "2026-12-02T12:00:10+08:00")
        XCTAssertEqual(try WorkBrainRuntime.nextQuotaCheck(data: blocked, now: now, expedited: true), firstReset)
        XCTAssertEqual(try WorkBrainRuntime.nextQuotaCheck(data: blocked, now: now), firstReset)
    }

    func testApprovalStoresExactTextAndCannotBeReplayed() throws {
        let queue = WorkBrainQueue(file: file)
        let message = WorkBrainQueue.Message(id: UUID(), recipient: "同事", destination: "receiver", reason: "联调", draft: "草稿")
        _ = try queue.update("D101") { entry in
            entry.analyzedRevision = "latest"
            entry.message = message
        }
        XCTAssertThrowsError(try queue.approve("D101", messageID: message.id, revision: "old", body: "不应发送"))
        XCTAssertEqual(try queue.load()["D101"]?.message?.state, .review)
        let final = " 改好的正文\n"
        let records = try queue.approve("D101", messageID: message.id, revision: "latest", body: final)
        XCTAssertEqual(records["D101"]?.message?.approvedBody, final)
        XCTAssertEqual(records["D101"]?.message?.state, .sending)
        XCTAssertThrowsError(try queue.approve("D101", messageID: message.id, revision: "latest", body: final))
        let restarted = WorkBrainQueue(file: file)
        XCTAssertEqual(try restarted.recoverInterruptedSends()["D101"]?.message?.state, .uncertain)
        XCTAssertEqual(try restarted.load()["D101"]?.message?.approvedBody, final)
        XCTAssertThrowsError(try restarted.approve("D101", messageID: message.id, revision: "latest", body: final))
    }

    func testInvalidQueueIsPreserved() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = Data("{ invalid".utf8)
        try original.write(to: file)
        XCTAssertThrowsError(try WorkBrainQueue(file: file).enqueue("D101"))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }
}
