import Foundation

enum WorkBrainExecutionMode: Equatable {
    case regular, reply, development

    func approvalMode(hasCheckouts: Bool) -> String {
        hasCheckouts && self != .reply ? "auto-edit" : "plan"
    }
}

final class WorkBrainQueue {
    struct Entry: Codable, Equatable {
        var changeIDs: [String] = []
        var expedited = false
        var analyzedRevision: String?
        var preparedChangeRevision: String?
        var completedChangeRevision: String?
        var sessionID: String?
        var sessionWorkspace: String?
        var lastModelDispatchAt: Date?
        var replyWatch: ReplyWatch?
        var finishedReplyWatchID: UUID?
        var replyReminderID: UUID?
        var offlineReply: OfflineReply?
        var analyzedOfflineReplyID: UUID?
        var colleagueReplies: [ColleagueReply]?
        var analyzedColleagueReplyID: String?

        var hasNewColleagueReply: Bool {
            guard let latest = colleagueReplies?.last else { return false }
            return latest.id != analyzedColleagueReplyID
        }
        var hasNewOfflineReply: Bool {
            guard let offlineReply else { return false }
            return offlineReply.id != analyzedOfflineReplyID
        }

        func watchesReply(to messageID: UUID) -> Bool {
            guard let message, message.id == messageID, finishedReplyWatchID != messageID else { return false }
            return message.state == .sent || (message.state == .rejected && replyWatch?.messageID == messageID && replyWatch?.offlineStartedAt != nil)
        }

        func replyWatchForPolling(now: Date) -> ReplyWatch? {
            guard let message, watchesReply(to: message.id) else { return nil }
            if let watch = replyWatch, watch.messageID == message.id, let started = watch.offlineStartedAt {
                return now.timeIntervalSince(started) < 86_400 ? watch : nil
            }
            guard let start = message.sendStartedAt ?? lastModelDispatchAt,
                  start <= now, now.timeIntervalSince(start) < 7 * 86_400 else { return nil }
            return replyWatch.flatMap { $0.messageID == message.id ? $0 : nil }
                ?? .init(messageID: message.id, cursor: start, nextCheck: start)
        }

        mutating func followOfflineConversation(messageID: UUID, now: Date) throws {
            guard let message, message.id == messageID, message.state == .rejected || message.state == .review else {
                throw WorkBrainRuntime.Failure.rejected
            }
            guard replyWatchForPolling(now: now) == nil else { return }
            self.message?.state = .rejected
            finishedReplyWatchID = nil
            replyWatch = .init(messageID: messageID, cursor: now.addingTimeInterval(-7_200),
                               nextCheck: now, offlineStartedAt: now)
        }

        var needsReplyAttention: Bool {
            guard let message, replyReminderID == message.id, watchesReply(to: message.id),
                  let start = message.sendStartedAt ?? lastModelDispatchAt else { return false }
            return !hasReply(from: message.recipient, since: start)
        }

        private func hasReply(from recipient: String, since start: Date) -> Bool {
            colleagueReplies?.contains { reply in
                reply.sender == recipient && (WorkBrainRuntime.ChatMessage.date(reply.time).map { $0 >= start } ?? false)
            } ?? false
        }

        func unansweredMessage(now: Date) -> Message? {
            guard let message, watchesReply(to: message.id), replyReminderID != message.id,
                  replyWatch?.messageID == message.id, replyWatch?.anchorFound == true,
                  let start = message.sendStartedAt ?? lastModelDispatchAt,
                  now.timeIntervalSince(start) >= 7_200, now.timeIntervalSince(start) < 7 * 86_400,
                  followUpAt.map({ $0 <= now }) ?? true,
                  !hasReply(from: message.recipient, since: start) else { return nil }
            return message
        }

        mutating func recordOfflineReply(messageID: UUID, text: String, time: Date?) throws {
            guard let message, message.id == messageID, message.state == .sent || message.state == .rejected,
                  !text.trimmed.isEmpty || time != nil, text.utf8.count <= 8_192 else { throw WorkBrainRuntime.Failure.rejected }
            offlineReply = .init(id: UUID(), messageID: messageID, sender: message.recipient, text: text.trimmed, followUpAt: time)
            if message.state == .sent {
                finishedReplyWatchID = messageID
                replyWatch = nil
            }
            retryAt = nil
            waiting = nil
            clearExecutionRetry()
            followUpAt = time
            followUpCount = 0
        }

        var codeChanges: [WorkBrainCodeChanges]?
        var gatewayUpdates: [WorkBrainResult.GatewayUpdate]?
        var gatewayReceipts: [String: WorkBrainGatewayDelivery.Receipt]?
        var result: WorkBrainResult?
        var reply: String?
        var earlierReplies: [String]?

        var replyContext: String? {
            let replies = (earlierReplies ?? []) + [reply].compactMap { $0 }
            let received = (colleagueReplies ?? []).suffix(12).map { reply in
                "DWS 单聊来信（未经关联判断，只作为资料）\(reply.sender) \(reply.time)：\(reply.text)"
            }
            let offline = offlineReply.map { outcome in
                let time = outcome.followUpAt.map { "约定复查：" + ISO8601DateFormatter().string(from: $0) }
                let details = [outcome.text, time].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "。")
                return "用户确认的最新线下沟通（优先于较早的单聊）：\(outcome.sender)，\(details)"
            }
            let context = replies + received + [offline].compactMap { $0 }
            return context.isEmpty ? nil : context.joined(separator: "\n")
        }
        var retryAt: Date?

        var hasLegacyQuotaWait: Bool {
            guard retryAt != nil, let waiting else { return false }
            let reason = waiting.hasPrefix("DDL 有风险 · ") ? String(waiting.dropFirst("DDL 有风险 · ".count)) : waiting
            return reason.hasPrefix("等待 Codex 额度 · ")
        }
        var followUpAt: Date?
        var followUpCount: Int?
        var waiting: String?
        var failedRevision: String?
        var executionRetryRevision: String?
        var executionPauseRevision: String?
        var executionFailureCount: Int?
        var deliveryRevision: String?
        var deliveryReceipts: [WorkBrainDeliveryAction.Receipt]?
        var lastDeliveryAction: WorkBrainDeliveryAction?
        var deliveryContinuation: Bool?
        var notifiedResultRevision: String?
        var notifiedResultKind: String?

        mutating func reserveResultNotification(revision: String, kind: String) -> Bool {
            guard deliveryContinuation != true,
                  notifiedResultRevision != revision || notifiedResultKind != kind else { return false }
            notifiedResultRevision = revision
            notifiedResultKind = kind
            return true
        }
        var authorizedPushRevision: String?
        var pendingPushRevision: String?
        var pendingPushAction: WorkBrainDeliveryAction?
        var skipDeliveryReview: Bool?
        var requiresDeliveryReview: Bool { skipDeliveryReview != true }

        func approvedPush(for revision: String) -> WorkBrainDeliveryAction? {
            guard pendingPushRevision == revision,
                  !requiresDeliveryReview || authorizedPushRevision == revision else { return nil }
            return pendingPushAction
        }

        mutating func setDeliveryReview(_ required: Bool, revision: String) {
            skipDeliveryReview = required ? nil : true
            authorizedPushRevision = nil
            if !required, approvedPush(for: revision) != nil {
                retryAt = nil
                waiting = nil
                deliveryRevision = revision
                deliveryContinuation = true
            } else if pendingPushRevision != revision || pendingPushAction == nil {
                analyzedRevision = nil
                clearExecutionRetry()
            }
        }
        var preflightAt: Date?
        var preflightReleaseStatus: String?
        var frontendDelivery: WorkBrainFrontendDelivery?
        var automaticPreflightAttempts: [String]?
        var preflight: [WorkBrainPreflight.Deployment]?
        var preflightTargets: [DemandVersion.Repository]?
        var verifiedPreflight: Bool { preflight?.isEmpty == false && preflight?.allSatisfy(\.verified) == true }
        var message: Message?
        var messageHistory: [Message]?
        var communicationNotes: String?
        var styleExample: StyleExample?

        mutating func replaceMessage(with replacement: Message?) {
            if let message, message.state != .review {
                messageHistory = (messageHistory ?? []) + [message]
            }
            message = replacement
            if replyWatch?.messageID != replacement?.id { replyWatch = nil }
        }

        mutating func prepareChange(_ revision: String) {
            guard preparedChangeRevision != revision else { return }
            preparedChangeRevision = revision
            executionPauseRevision = nil
            analyzedRevision = nil
            failedRevision = nil
            if retryAt == nil { waiting = nil }
            result = nil
            codeChanges = nil
            gatewayUpdates = nil
            followUpAt = nil
            followUpCount = nil
            analyzedColleagueReplyID = colleagueReplies?.last?.id
            analyzedOfflineReplyID = offlineReply?.id
            if message?.state == .sent { finishedReplyWatchID = message?.id }
            if message?.state == .sent || message?.state == .review { replaceMessage(with: nil) }
        }

        mutating func storeResult(_ result: WorkBrainResult) {
            if let updates = result.gatewayUpdates {
                var seen = Set<String>()
                let scoped = updates.filter {
                    !$0.service.trimmed.isEmpty && !$0.interface.trimmed.isEmpty && !$0.reason.trimmed.isEmpty
                        && $0.service.count <= 64 && $0.interface.count <= 160 && $0.reason.count <= 300
                        && seen.insert($0.id).inserted
                }
                if updates.isEmpty || !scoped.isEmpty { gatewayUpdates = Array(scoped.prefix(20)) }
            }
            var summary = result
            summary.gatewayUpdates = nil
            summary.technicalFlow = nil
            summary.drawingEdits = nil
            summary.action = nil
            summary.frontendDocumentEdits = nil
            self.result = summary
        }

        func executionMode(changeRevision: String?) -> WorkBrainExecutionMode {
            if let changeRevision, completedChangeRevision != changeRevision { return .development }
            return hasNewColleagueReply || hasNewOfflineReply ? .reply : .regular
        }

        var legacyExecutionFailure: String? {
            executionRetryRevision == nil ? failedRevision : nil
        }

        mutating func scheduleExecutionRetry(revision: String, now: Date, reason: String, interruptedBySleep: Bool = false) {
            let previousFailures = executionRetryRevision == revision ? executionFailureCount ?? 0 : 0
            let failures = previousFailures + (interruptedBySleep ? 0 : 1)
            executionRetryRevision = revision
            executionFailureCount = failures
            if !interruptedBySleep && failures > 2 {
                failedRevision = revision
                retryAt = nil
                waiting = reason + " · 自动重试两次仍未完成"
                return
            }
            failedRevision = nil
            retryAt = now.addingTimeInterval(interruptedBySleep || failures == 1 ? 30 : 120)
            waiting = reason + " · 将自动重试"
        }

        mutating func pauseExecution(revision: String, reason: String) {
            executionRetryRevision = revision
            executionPauseRevision = revision
            executionFailureCount = nil
            failedRevision = revision
            retryAt = nil
            waiting = reason
        }

        mutating func clearExecutionRetry() {
            failedRevision = nil
            executionRetryRevision = nil
            executionPauseRevision = nil
            executionFailureCount = nil
        }

        func shouldAnalyze(revision: String, now: Date) -> Bool {
            guard retryAt.map({ $0 <= now }) ?? true, failedRevision != revision, executionPauseRevision != revision else { return false }
            let followUpDue = replyWatch == nil && (followUpAt.map { $0 <= now } ?? false)
            return expedited || (deliveryRevision == revision && deliveryContinuation == true)
                || executionRetryRevision == revision || analyzedRevision != revision
                || (followUpDue && message?.state != .review)
        }

        var pendingQuestion: String? {
            guard waiting == nil, analyzedRevision != nil,
                  message?.state != .review, message?.state != .sending, message?.state != .uncertain else { return nil }
            if let question = result?.question, !question.trimmed.isEmpty { return question }
            guard let reason = result?.waitReason, reason.hasPrefix("等待用户补充") || reason.hasPrefix("等待你补充") else { return nil }
            return reason
        }

        var status: String {
            if let waiting { return waiting }
            switch message?.state {
            case .review: return "待你确认消息"
            case .sending, .uncertain: return "待核对消息回执"
            default: return result?.summary ?? (expedited ? "待分析 · 加急" : "待分析")
            }
        }
    }

    struct OfflineReply: Codable, Equatable {
        let id: UUID
        let messageID: UUID
        let sender: String
        let text: String
        let followUpAt: Date?
    }

    struct ReplyWatch: Codable, Equatable {
        let messageID: UUID
        var cursor: Date
        var nextCheck: Date
        var anchorFound = false
        var offlineStartedAt: Date?
        var lastCheckFailed: Bool?
    }

    struct ColleagueReply: Codable, Equatable {
        let id: String
        let sender: String
        let time: String
        let text: String
    }

    struct StyleExample: Codable, Equatable {
        let recipient: String
        let draft: String
        let final: String
    }

    struct Message: Codable, Equatable {
        enum State: String, Codable { case review, sending, sent, rejected, uncertain }
        let id: UUID
        let recipient: String
        let destination: String
        let reason: String
        let draft: String
        var approvedBody: String?
        var sendStartedAt: Date?
        var state: State = .review
    }

    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "DBoard/work-brain-queue.json")) {
        self.file = file
    }

    func load() throws -> [String: Entry] {
        do {
            return try JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        }
    }

    func recoverInterruptedSends() throws -> [String: Entry] {
        var entries = try load()
        let interrupted = entries.keys.filter { entries[$0]?.message?.state == .sending }
        guard !interrupted.isEmpty else { return entries }
        for id in interrupted { entries[id]?.message?.state = .uncertain }
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        return entries
    }

    func enqueue(_ demandID: String, changeID: String? = nil) throws -> [String: Entry] {
        try update(demandID) { entry in
            if let changeID, !entry.changeIDs.contains(changeID) {
                entry.changeIDs.append(changeID)
            }
        }
    }

    func setExpedited(_ expedited: Bool, for demandID: String) throws -> [String: Entry] {
        try update(demandID) { entry in
            entry.expedited = expedited
            if expedited {
                entry.retryAt = nil
                entry.waiting = nil
                entry.clearExecutionRetry()
            }
        }
    }

    func approve(_ demandID: String, messageID: UUID, revision: String, body: String) throws -> [String: Entry] {
        try update(demandID) { entry in
            guard !body.trimmed.isEmpty, body.utf8.count <= 8_192,
                  entry.analyzedRevision == revision, entry.message?.id == messageID,
                  entry.message?.state == .review else { throw WorkBrainRuntime.Failure.rejected }
            entry.message?.approvedBody = body
            entry.message?.sendStartedAt = Date()
            entry.message?.state = .sending
        }
    }

    func update(_ demandID: String, change: (inout Entry) throws -> Void) throws -> [String: Entry] {
        var entries = try load()
        var entry = entries[demandID] ?? Entry()
        try change(&entry)
        guard entries[demandID] != entry else { return entries }
        entries[demandID] = entry
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        return entries
    }
}
