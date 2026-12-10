import Foundation
import UserNotifications

struct WorkBrainActivity: Equatable {
    enum Phase { case checkingPreflight, deployingPreflight, checkingQuota, analyzing, developing, deliveringCode, syncingGateway, syncingFrontendDocument, checkingRecipient, checkingReplies }
    let demandID: String
    let phase: Phase
    let selectionReason: String

    var label: String {
        switch phase {
        case .checkingPreflight: return "正在核对预发运行版本"
        case .deployingPreflight: return "正在发布登记的预发合并分支"
        case .checkingQuota: return "正在核对 Codex 额度"
        case .analyzing: return "正在分析需求与下一步"
        case .developing: return "正在执行开发变更"
        case .deliveringCode: return "正在提交并核对远端开发分支"
        case .syncingGateway: return "正在上传网关并同步到预发"
        case .syncingFrontendDocument: return "正在同步前端文档并核验"
        case .checkingRecipient: return "正在核对待发消息的收件人"
        case .checkingReplies: return "正在通过 DWS 检查单聊回复"
        }
    }
}

extension DBoardViewModel {
    func processWorkBrain(now: Date = Date()) {
        guard workBrainActivity == nil, !workBrainEntries.isEmpty else { return }
        for item in items where !item.isIncident && (item.status == .pending || item.status == .inProgress) {
            guard let entry = workBrainEntries[item.id], item.changeReadError == nil,
                  entry.message?.state != .sending, entry.message?.state != .uncertain else { continue }
            if let revision = WorkBrainInput.changeRevision(item), entry.preparedChangeRevision != revision {
                guard updateWorkBrain(item.id, change: { $0.prepareChange(revision) }) else { return }
            } else if let delivery = entry.frontendDelivery, delivery.edits == nil, delivery.verifiedAt == nil {
                guard updateWorkBrain(item.id, change: { entry in
                    entry.frontendDelivery = nil
                    entry.analyzedRevision = nil
                }) else { return }
            } else if entry.hasLegacyQuotaWait {
                guard updateWorkBrain(item.id, change: { entry in
                    entry.retryAt = nil
                    entry.waiting = nil
                }) else { return }
            } else if let revision = entry.legacyExecutionFailure {
                guard updateWorkBrain(item.id, change: {
                    $0.scheduleExecutionRetry(revision: revision, now: now, reason: "上次 Qwen Code 执行中断")
                }) else { return }
            }
        }
        for item in items {
            guard let entry = workBrainEntries[item.id] else { continue }
            for task in item.releaseChecklist.items {
                guard let target = WorkBrainGatewayDelivery.Target(checklist: task),
                      WorkBrainGatewayDelivery.canUploadAutomatically(target, task: task, item: item, entry: entry, now: now) else { continue }
                uploadWorkBrainGateway(target, item: item, task: task, automatic: true)
                if workBrainActivity != nil { return }
            }
        }
        for item in items where !item.isIncident && (item.status == .pending || item.status == .inProgress) {
            guard let delivery = workBrainEntries[item.id]?.frontendDelivery, delivery.shouldSyncAutomatically else { continue }
            syncWorkBrainFrontendDocument(item.id, expected: delivery)
            if workBrainActivity != nil { return }
        }
        remindWorkBrainAboutUnansweredMessages(now: now)
        let candidates = items.compactMap { item -> (DItem, WorkBrainQueue.Entry, WorkBrainInput)? in
            guard let entry = workBrainEntries[item.id], !item.isIncident,
                  item.status == .pending || item.status == .inProgress,
                  entry.message?.state != .sending, entry.message?.state != .uncertain,
                  item.changeReadError == nil else { return nil }
            let input = workBrainInput(for: item, reply: entry.replyContext)
            guard entry.shouldAnalyze(revision: input.revision, now: now) else { return nil }
            return (item, entry, input)
        }.sorted { lhs, rhs in
            if lhs.1.expedited != rhs.1.expedited { return lhs.1.expedited }
            let left = lhs.0.daysRemaining ?? Int.max
            let right = rhs.0.daysRemaining ?? Int.max
            if left != right { return left < right }
            if lhs.0.priority != rhs.0.priority { return lhs.0.priority < rhs.0.priority }
            return lhs.0.id < rhs.0.id
        }
        let startsBeforeBackgroundChecks = candidates.first.map { item, entry, _ in
            entry.expedited || entry.executionMode(changeRevision: WorkBrainInput.changeRevision(item)) == .development
        } ?? false
        if !startsBeforeBackgroundChecks {
            if let item = items.first(where: { item in
                guard !item.isIncident, (item.status == .pending || item.status == .inProgress),
                      let entry = workBrainEntries[item.id], entry.message?.state != .sending else { return false }
                let targets = WorkBrainPreflight.targets(item)
                let interval: TimeInterval = entry.verifiedPreflight ? 900 : 120
                let elapsed = entry.preflightAt.map { now.timeIntervalSince($0) >= interval } ?? true
                return !targets.isEmpty && (entry.preflightTargets != targets || elapsed
                    || (!entry.verifiedPreflight && !workBrainPreflightChecked.contains(item.id)))
            }) {
                checkWorkBrainPreflight(item)
                return
            }
            if let (id, message, watch) = nextWorkBrainReplyCheck(now: now) {
                checkWorkBrainReplies(id, message: message, watch: watch, now: now)
                return
            }
        }
        guard let (item, entry, input) = candidates.first else { return }
        let id = item.id
        let changeRevision = WorkBrainInput.changeRevision(item)
        let mode = entry.executionMode(changeRevision: changeRevision)
        let examples = workBrainEntries.keys.sorted().compactMap { workBrainEntries[$0]?.styleExample }.suffix(6)
        let selectionReason: String
        if entry.expedited {
            selectionReason = "手动加急，立即核对可用额度。"
        } else if candidates.count == 1 {
            selectionReason = "当前唯一进入本轮额度检查的需求。"
        } else if let days = item.daysRemaining, days < (candidates[1].0.daysRemaining ?? Int.max) {
            selectionReason = "这条需求的截止时间更紧。"
        } else {
            selectionReason = "按需求优先级和 D 单编号排序。"
        }
        workBrainActivity = WorkBrainActivity(demandID: id, phase: .checkingQuota, selectionReason: selectionReason)
        workBrainWorker.async { [weak self] in
            var result: WorkBrainResult?
            var session: String?
            var sessionWorkspace: String?
            var changes: [WorkBrainCodeChanges]?
            var attemptedResume = false
            var draft: WorkBrainQueue.Message?
            var drawing: WorkBrainTechnicalDrawing?
            var drawingUpdate: Data?
            var drawingIssue: String?
            var actionReceipt: WorkBrainDeliveryAction.Receipt?
            var preparedFrontendDelivery: WorkBrainFrontendDelivery?
            var pendingPush = false
            var actionDeployments: [WorkBrainPreflight.Deployment]?
            var wait: (Date, String)?
            var analysisFailed = false
            var interruptedBySleep = false
            var executionPause: String?
            do {
                guard let executable = WorkBrainRuntime.qwen else { throw WorkBrainRuntime.Failure.unavailable }
                let approvedAction = entry.approvedPush(for: input.revision)
                if approvedAction == nil, let retry = try WorkBrainRuntime.nextQuotaCheck(expedited: entry.expedited) {
                    let reason = entry.expedited ? "加急等待 · 暂无可用 Codex 账号" : "暂无达到额度保护线的 Codex 账号"
                    wait = (retry, "\(reason) · \(retry.formatted(date: .abbreviated, time: .shortened)) 复查")
                } else {
                    DispatchQueue.main.async { [weak self] in
                        let phase: WorkBrainActivity.Phase = mode == .development ? .developing : .analyzing
                        self?.workBrainActivity = WorkBrainActivity(demandID: id, phase: phase, selectionReason: selectionReason)
                    }
                    let runsReply = mode == .reply && approvedAction == nil
                    let demandContext = runsReply ? nil : try WorkBrainDemandContext.read(item)
                    let workspace = runsReply ? WorkBrainWorkspace(directory: URL.homeDirectory, checkouts: []) : try WorkBrainWorkspace.prepare(input)
                    let sessionScope = mode == .development ? "development:" + (changeRevision ?? "") : "regular"
                    let sessionKey = workspace.sessionKey + "\n" + sessionScope
                    let resume = !runsReply && entry.sessionWorkspace == sessionKey ? entry.sessionID : nil
                    attemptedResume = resume != nil
                    sessionWorkspace = runsReply ? entry.sessionWorkspace : sessionKey
                    defer { if !runsReply { changes = workspace.changes() } }
                    let reserved = DispatchQueue.main.sync { [weak self] in
                        guard let self, let current = try? DItemStore.currentItem(id: id),
                              current.status == .pending || current.status == .inProgress,
                              self.workBrainInput(for: current, reply: self.workBrainEntries[id]?.replyContext).revision == input.revision else { return false }
                        return self.updateWorkBrain(id) { $0.lastModelDispatchAt = Date() }
                    }
                    guard reserved else {
                        DispatchQueue.main.async { [weak self] in self?.workBrainActivity = nil }
                        return
                    }
                    var drawingContext: String?
                    if mode != .reply, let url = WorkBrainTechnicalDrawing.locate(demandID: id, markdown: item.technicalPlan?.markdown ?? "") {
                        do {
                            let original = try WorkBrainTechnicalDrawing(url: url)
                            drawingContext = try original.context()
                            drawing = original
                        } catch {
                            drawingIssue = "未能读取 D 单原图或本机 Excalidraw 绘图技能"
                        }
                    }
                    let frontendVersion = !runsReply && entry.preflightTargets == WorkBrainPreflight.targets(item) && workspace.changes().isEmpty
                        ? WorkBrainFrontendDelivery.version(for: changeRevision, deployments: entry.preflight ?? []) : nil
                    var frontendSnapshot: WorkBrainFrontendDelivery.Snapshot?
                    if mode != .reply, approvedAction == nil, let url = demandContext?.frontendDocument, let frontendVersion,
                       entry.frontendDelivery?.version != frontendVersion || entry.frontendDelivery?.url != url
                           || (entry.frontendDelivery?.edits == nil && entry.frontendDelivery?.verifiedAt == nil) {
                        frontendSnapshot = try? WorkBrainFrontendDelivery.snapshot(url)
                    }
                    let analysis: (WorkBrainResult, String?)
                    do {
                        if let approvedAction, var approved = entry.result {
                            approved.action = approvedAction
                            approved.waitReason = nil
                            analysis = (approved, resume)
                        } else if runsReply {
                            let reply = try WorkBrainRuntime.analyzeReply(demandTitle: item.displayTitle, entry: entry,
                                                                        recipients: input.recipients, executable: executable)
                            analysis = (reply, entry.sessionID)
                        } else {
                            let sent = ((entry.messageHistory ?? []) + [entry.message].compactMap { $0 }).filter { $0.state == .sent }
                            analysis = try WorkBrainRuntime.analyze(input, workspace: workspace, sessionID: resume, style: Array(examples),
                                                                   executable: executable, sentMessages: sent, communicationNotes: entry.communicationNotes,
                                                                   preflight: mode != .development && entry.preflightTargets == WorkBrainPreflight.targets(item)
                                                                       && workspace.changes().isEmpty ? entry.preflight ?? [] : [],
                                                                   mode: mode, drawingContext: drawingContext, demandContext: demandContext,
                                                                   deliveryReceipts: entry.deliveryReceipts ?? [],
                                                                   requiresDeliveryReview: entry.requiresDeliveryReview, frontendSnapshot: frontendSnapshot?.context)
                        }
                    } catch {
                        analysisFailed = true
                        throw error
                    }
                    result = analysis.0
                    if let url = demandContext?.frontendDocument, let frontendVersion, let frontendSnapshot,
                       let edits = analysis.0.frontendDocumentEdits, frontendSnapshot.permits(edits), workspace.changes().isEmpty {
                        preparedFrontendDelivery = .init(url: url, version: frontendVersion, note: "",
                                                         edits: edits, sourceRevision: frontendSnapshot.revision)
                    }
                    if let drawing, let edits = analysis.0.drawingEdits, !edits.isEmpty {
                        do { drawingUpdate = try drawing.applying(edits) }
                        catch { drawingIssue = "原图更新未通过节点校验" }
                    }
                    session = analysis.1
                    if let action = analysis.0.action, mode != .reply, analysis.0.question?.trimmed.isEmpty != false,
                       analysis.0.draft?.trimmed.isEmpty != false {
                        let currentReceipts = entry.deliveryRevision == input.revision ? entry.deliveryReceipts ?? [] : []
                        if action.kind == .commitAndPush && entry.requiresDeliveryReview && approvedAction != action {
                            pendingPush = true
                            result?.waitReason = "待授权：提交已核对的改动并推送到登记开发分支"
                        } else if currentReceipts.count < 4, currentReceipts.isEmpty || entry.lastDeliveryAction != action {
                            let current = DispatchQueue.main.sync { [weak self] in
                                guard let self, let saved = try? DItemStore.currentItem(id: id),
                                      saved.status == .pending || saved.status == .inProgress,
                                      saved.environmentRepositories == item.environmentRepositories,
                                      self.workBrainInput(for: saved, reply: self.workBrainEntries[id]?.replyContext).revision == input.revision else { return false }
                                self.workBrainActivity = .init(demandID: id, phase: action.kind == .verifyPreflight ? .checkingPreflight : .deliveringCode,
                                                               selectionReason: analysis.0.nextStep)
                                return true
                            }
                            if current {
                                switch action.kind {
                                case .commitAndPush:
                                    actionReceipt = action.commitAndPush(in: workspace)
                                case .verifyPreflight:
                                    let checked = WorkBrainPreflight.inspect(item, receipts: entry.deliveryReceipts ?? [])
                                    actionDeployments = checked
                                    actionReceipt = .init(detail: checked.isEmpty ? "D 单未登记预发合并分支" : checked.map(\.summary).joined(separator: "；"),
                                                          succeeded: !checked.isEmpty && checked.allSatisfy(\.verified))
                                }
                            }
                        } else {
                            result?.waitReason = "交付动作重复或本轮已达执行上限，请查看交付回执。"
                        }
                    }
                    if preparedFrontendDelivery == nil,
                       entry.frontendDelivery?.verifiedAt != nil || entry.frontendDelivery?.version != WorkBrainFrontendDelivery.version(for: changeRevision, deployments: entry.preflight ?? []) || entry.frontendDelivery == nil,
                       (mode != .development || analysis.0.developmentOutcome == "noCodeNeeded"),
                       analysis.0.question?.trimmed.isEmpty != false,
                       let name = analysis.0.recipient, let body = analysis.0.draft, let reason = analysis.0.reason,
                       input.recipients.contains(name), !reason.trimmed.isEmpty, !body.trimmed.isEmpty, body.utf8.count <= 8_192 {
                        DispatchQueue.main.async { [weak self] in
                            self?.workBrainActivity = WorkBrainActivity(demandID: id, phase: .checkingRecipient, selectionReason: selectionReason)
                        }
                        if let destination = try? WorkBrainRuntime.destination(name: name, draft: body) {
                            draft = .init(id: UUID(), recipient: name, destination: destination, reason: reason, draft: body)
                        } else {
                            result?.question = "DWS 无法核实 \(name) 的私聊接收人，请确认联系渠道。"
                        }
                    }
                }
            } catch WorkBrainRuntime.Failure.interruptedBySleep {
                interruptedBySleep = true
                wait = (Date(), "执行期间 Mac 进入睡眠")
            } catch WorkBrainRuntime.Failure.budgetExceeded {
                executionPause = "已达到本轮执行上限 · 可从现有进度手动继续"
            } catch WorkBrainRuntime.Failure.incompleteDevelopment {
                executionPause = "开发结果缺少实现证据、技术流程或可回答的问题 · 可手动继续"
            } catch WorkBrainRuntime.Failure.malformed where mode == .development {
                executionPause = "开发结果未通过格式校验 · 可从现有进度手动继续"
            } catch is WorkBrainDemandContext.ReadError {
                wait = (Date().addingTimeInterval(120), "D 板任务上下文暂不可读 · 将自动重试")
            } catch WorkBrainRuntime.Failure.workspace(let path, let branch) {
                wait = (Date().addingTimeInterval(300), "无法准备开发工作树 · \(URL(fileURLWithPath: path).lastPathComponent) \(branch)")
            } catch WorkBrainRuntime.Failure.unavailable {
                wait = (Date().addingTimeInterval(300), "找不到本机 Qwen Code · 稍后重试")
            } catch {
                wait = analysisFailed ? (Date(), "Qwen Code 执行失败")
                    : (Date().addingTimeInterval(300), "Magpie 额度读取或工作区准备失败 · 稍后重试")
            }
            let outcome = (result, session, draft, wait, analysisFailed, attemptedResume, sessionWorkspace, changes, interruptedBySleep)
            let originalDrawing = drawing
            let updatedDrawing = drawingUpdate
            let drawingFailure = drawingIssue
            let paused = executionPause
            let frontendDelivery = preparedFrontendDelivery
            let deliveryReceipt = actionReceipt
            let verifiedDeployments = actionDeployments
            let needsPushAuthorization = pendingPush
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.workBrainActivity = nil
                if let deliveryReceipt {
                    guard self.updateWorkBrain(id, change: { state in
                        let receipts = state.deliveryRevision == input.revision ? state.deliveryReceipts ?? [] : []
                        state.deliveryRevision = input.revision
                        state.deliveryReceipts = receipts + [deliveryReceipt]
                        state.lastDeliveryAction = outcome.0?.action
                        state.deliveryContinuation = true
                        if deliveryReceipt.commit != nil {
                            state.preflight = nil
                            state.preflightAt = nil
                        }
                        if let verifiedDeployments {
                            state.preflight = verifiedDeployments
                            state.preflightAt = Date()
                            state.preflightTargets = WorkBrainPreflight.targets(item)
                        }
                    }) else { return }
                }
                guard let saved = try? DItemStore.currentItem(id: id),
                      saved.status == .pending || saved.status == .inProgress,
                      self.workBrainInput(for: saved, reply: self.workBrainEntries[id]?.replyContext).revision == input.revision else { return }
                let updated = self.updateWorkBrain(id) { state in
                    if state.expedited && !entry.expedited && outcome.0 == nil { return }
                    state.retryAt = outcome.3?.0
                    state.waiting = outcome.3?.1
                    if let changes = outcome.7 {
                        state.codeChanges = changes
                    }
                    if let paused {
                        state.pauseExecution(revision: input.revision, reason: paused)
                    } else if outcome.4, let (failedAt, reason) = outcome.3 {
                        if outcome.5 && !outcome.8 {
                            state.sessionID = nil
                            state.sessionWorkspace = nil
                        }
                        state.scheduleExecutionRetry(revision: input.revision, now: failedAt, reason: reason,
                                                     interruptedBySleep: outcome.8)
                    }
                    if let retry = state.retryAt, let days = saved.daysRemaining,
                       let cutoff = Calendar.current.date(byAdding: .day, value: days + 1, to: Calendar.current.startOfDay(for: now)),
                       retry > cutoff {
                        state.waiting = "DDL 有风险 · " + (state.waiting ?? "等待复查")
                    }
                    guard let result = outcome.0 else { return }
                    state.clearExecutionRetry()
                    if let frontendDelivery { state.frontendDelivery = frontendDelivery }
                    state.deliveryContinuation = deliveryReceipt != nil
                    state.pendingPushRevision = needsPushAuthorization ? input.revision : nil
                    state.pendingPushAction = needsPushAuthorization ? result.action : nil
                    state.authorizedPushRevision = nil
                    if entry.hasNewOfflineReply {
                        state.analyzedOfflineReplyID = entry.offlineReply?.id
                    }
                    if entry.hasNewColleagueReply {
                        state.analyzedColleagueReplyID = entry.colleagueReplies?.last?.id
                        if result.replyDisposition == "ready", let watch = state.replyWatch, watch.offlineStartedAt == nil {
                            state.finishedReplyWatchID = watch.messageID
                            state.replyWatch = nil
                        }
                    }
                    if mode != .reply || entry.hasNewOfflineReply || result.replyDisposition != "unrelated" {
                        state.storeResult(result)
                    }
                    if mode == .development && result.developmentOutcome != "blocked" {
                        state.completedChangeRevision = changeRevision
                    }
                    let followUps = state.analyzedRevision == input.revision ? min(2, (state.followUpCount ?? 0) + 1) : 0
                    state.followUpCount = followUps
                    let agreedTime = entry.offlineReply?.followUpAt.flatMap { $0 == entry.followUpAt && $0 > now ? $0 : nil }
                    state.followUpAt = agreedTime ?? (followUps < 2 ? result.followUpAt.flatMap { ISO8601DateFormatter().date(from: $0) }
                        .flatMap { $0.timeIntervalSince(now) >= 1_800 ? $0 : nil } : nil)
                    state.sessionID = outcome.1
                    state.sessionWorkspace = outcome.6
                    state.analyzedRevision = input.revision
                    state.expedited = entry.expedited && deliveryReceipt != nil
                    if mode == .reply && !entry.hasNewOfflineReply && result.replyDisposition == "unrelated" { return }
                    if let draft = outcome.2 {
                        let previous = (state.messageHistory ?? []) + [state.message].compactMap { $0 }
                        let duplicate = previous.contains {
                            $0.destination == draft.destination && ($0.draft == draft.draft || $0.approvedBody == draft.draft)
                        }
                        if !duplicate {
                            state.replaceMessage(with: draft)
                        } else if state.message?.state == .review,
                                  state.message?.destination != draft.destination || state.message?.draft != draft.draft {
                            state.replaceMessage(with: nil)
                        }
                    } else if state.message?.state == .review {
                        state.replaceMessage(with: nil)
                    }
                }
                guard updated else { return }
                var diagramIssue = drawingFailure
                if let originalDrawing, let updatedDrawing {
                    do {
                        guard WorkBrainTechnicalDrawing.locate(demandID: id, markdown: saved.technicalPlan?.markdown ?? "") == originalDrawing.url,
                              !ExcalidrawWindowManager.shared.hasOpenDrawing(originalDrawing.url),
                              try Data(contentsOf: originalDrawing.url) == originalDrawing.data else {
                            throw ExcalidrawDocument.DocumentError.changedOnDisk
                        }
                        try updatedDrawing.write(to: originalDrawing.url, options: .atomic)
                    } catch {
                        diagramIssue = "原图正在打开或已变化，保留原图。关闭图窗后可加急重新核对。"
                    }
                }
                if let diagramIssue { WorkBrainNotifications.post(id, diagramIssue) }
                defer {
                    if frontendDelivery != nil || deliveryReceipt != nil || self.workBrainEntries.values.contains(where: { $0.expedited && $0.retryAt == nil }) {
                        self.processWorkBrain()
                    }
                }
                if let updatedEntry = self.workBrainEntries[id], let waiting = updatedEntry.waiting,
                   (waiting.hasPrefix("DDL 有风险") && entry.waiting?.hasPrefix("DDL 有风险") != true)
                       || (updatedEntry.failedRevision == input.revision && entry.failedRevision != input.revision) {
                    WorkBrainNotifications.post(id, waiting)
                }
                guard let result = outcome.0,
                      mode != .reply || entry.hasNewOfflineReply || result.replyDisposition != "unrelated" else { return }
                guard frontendDelivery == nil else { return }
                if let draft = outcome.2, self.workBrainEntries[id]?.message?.id == draft.id {
                    WorkBrainNotifications.post(id, "有一条发给\(draft.recipient)的消息待确认")
                } else if let question = self.workBrainEntries[id]?.pendingQuestion {
                    if entry.pendingQuestion != question || entry.analyzedRevision != input.revision {
                        WorkBrainNotifications.post(id, "有一个问题需要你回答")
                    }
                } else if result != entry.result, self.workBrainEntries[id]?.message?.state != .review {
                    let state = self.workBrainEntries[id]
                    let pendingAction = result.waitReason?.trimmed.isEmpty == false && state?.followUpAt == nil && state?.replyWatch == nil
                    let kind = pendingAction ? "blocked" : "result"
                    var reserved = false
                    if self.updateWorkBrain(id, change: { reserved = $0.reserveResultNotification(revision: input.revision, kind: kind) }), reserved {
                        let text: String
                        if pendingAction {
                            text = "有后续事项待推进，打开工作大脑查看卡点和接续动作"
                        } else if updatedDrawing != nil && diagramIssue == nil {
                            text = "本轮处理结果及 D 单技术原图已更新"
                        } else {
                            text = "本轮处理结果已更新"
                        }
                        WorkBrainNotifications.post(id, text)
                    }
                }
            }
        }
    }

    private func remindWorkBrainAboutUnansweredMessages(now: Date) {
        for item in items where item.status == .pending || item.status == .inProgress {
            guard let message = workBrainEntries[item.id]?.unansweredMessage(now: now) else { continue }
            if updateWorkBrain(item.id, change: { $0.replyReminderID = message.id }) {
                WorkBrainNotifications.post(item.id, "还在等\(message.recipient)回复。已经线下沟通的话，可以在 D 板记下结果。")
            }
        }
    }

    func recordWorkBrainOfflineReply(_ id: String, messageID: UUID, text: String, time: Date?) -> Bool {
        guard let item = try? DItemStore.currentItem(id: id), item.status == .pending || item.status == .inProgress,
              time.map({ $0 > Date() }) ?? true else { return false }
        guard updateWorkBrain(id, change: { try $0.recordOfflineReply(messageID: messageID, text: text, time: time) }) else { return false }
        processWorkBrain()
        return true
    }

    func followWorkBrainOfflineConversation(_ id: String, messageID: UUID, now: Date = Date()) {
        guard let item = try? DItemStore.currentItem(id: id), item.status == .pending || item.status == .inProgress,
              let message = workBrainEntries[id]?.message, message.id == messageID,
              message.state == .rejected || message.state == .review else { return }
        let hasOtherWatch = items.contains { other in
            guard other.id != id, other.status == .pending || other.status == .inProgress,
                  let entry = workBrainEntries[other.id], entry.message?.destination == message.destination else { return false }
            return entry.replyWatchForPolling(now: now) != nil
        }
        guard !hasOtherWatch else {
            flash("该联系人已有另一张需求在跟进，请在本单直接粘贴报错")
            return
        }
        guard updateWorkBrain(id, change: { try $0.followOfflineConversation(messageID: messageID, now: now) }) else { return }
        processWorkBrain(now: now)
    }

    private func nextWorkBrainReplyCheck(now: Date) -> (String, WorkBrainQueue.Message, WorkBrainQueue.ReplyWatch)? {
        let watches = items.compactMap { item -> (String, WorkBrainQueue.Message, WorkBrainQueue.ReplyWatch)? in
            guard item.status == .pending || item.status == .inProgress,
                  let entry = workBrainEntries[item.id], let message = entry.message,
                  let watch = entry.replyWatchForPolling(now: now) else { return nil }
            return (item.id, message, watch)
        }
        let destinations = Dictionary(grouping: watches, by: { $0.1.destination })
        return watches.filter { $0.2.nextCheck <= now && destinations[$0.1.destination]?.count == 1 }
            .min { $0.2.nextCheck < $1.2.nextCheck }
    }

    private func checkWorkBrainReplies(_ id: String, message: WorkBrainQueue.Message, watch: WorkBrainQueue.ReplyWatch, now: Date) {
        let reason = watch.offlineStartedAt == nil ? "已送达的单聊到了复查时间。" : "你已要求跟进线下沟通后的单聊。"
        workBrainActivity = .init(demandID: id, phase: .checkingReplies, selectionReason: reason)
        workBrainWorker.async { [weak self] in
            let result = try? WorkBrainRuntime.pollReplies(message: message, watch: watch, until: now)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.workBrainActivity = nil
                guard self.items.contains(where: { $0.id == id && ($0.status == .pending || $0.status == .inProgress) }),
                      self.workBrainEntries[id]?.replyWatchForPolling(now: Date())?.messageID == message.id else {
                    self.processWorkBrain()
                    return
                }
                var nextWatch = result?.0 ?? watch
                nextWatch.nextCheck = Date().addingTimeInterval(result == nil ? 300 : 120)
                nextWatch.lastCheckFailed = result == nil ? true : nil
                let updated = self.updateWorkBrain(id) { entry in
                    entry.replyWatch = nextWatch
                    guard let result else { return }
                    var replies = entry.colleagueReplies ?? []
                    let known = Set(replies.map(\.id))
                    let incoming = result.1.filter { !known.contains($0.id) }
                    guard !incoming.isEmpty else { return }
                    replies.append(contentsOf: incoming)
                    entry.colleagueReplies = Array(replies.suffix(100))
                    entry.failedRevision = nil
                }
                if updated { self.processWorkBrain() }
            }
        }
    }

    private func checkWorkBrainPreflight(_ item: DItem) {
        let id = item.id
        let targets = WorkBrainPreflight.targets(item)
        let explanation = "核对运行制品、合并分支和需求提交。"
        workBrainPreflightChecked.insert(id)
        workBrainActivity = .init(demandID: id, phase: .checkingPreflight, selectionReason: explanation)
        let original = workBrainEntries[id]
        let receipts = original?.deliveryReceipts ?? []
        workBrainWorker.async { [weak self] in
            let results = WorkBrainPreflight.inspect(item, receipts: receipts)
            var releaseStatus: String?
            if var checked = original {
                checked.preflight = results
                checked.preflightTargets = targets
                if let release = WorkBrainPreflight.automaticRelease(item, entry: checked) {
                    let reserved = DispatchQueue.main.sync { [weak self] in
                        guard let self, let current = try? DItemStore.currentItem(id: id),
                              current.status == .pending || current.status == .inProgress,
                              current.executionRepositories == item.executionRepositories,
                              WorkBrainPreflight.targets(current) == targets,
                              WorkBrainInput.changeRevision(current) == WorkBrainInput.changeRevision(item),
                              self.workBrainEntries[id]?.deliveryReceipts == original?.deliveryReceipts else { return false }
                        guard self.updateWorkBrain(id, change: { entry in
                            entry.automaticPreflightAttempts = (entry.automaticPreflightAttempts ?? []) + [release.key]
                            entry.preflightReleaseStatus = "正在合并并发布 \(release.service) · \(release.target.branch)"
                        }) else { return false }
                        self.workBrainActivity = .init(demandID: id, phase: .deployingPreflight,
                                                       selectionReason: "运行制品缺少已推送的需求提交")
                        return true
                    }
                    if reserved { releaseStatus = WorkBrainPreflight.deploy(release) }
                }
            }
            let releaseResult = releaseStatus
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.workBrainActivity = nil
                guard let current = try? DItemStore.currentItem(id: id),
                      current.status == .pending || current.status == .inProgress,
                      WorkBrainPreflight.targets(current) == targets,
                      current.executionRepositories == item.executionRepositories else { return }
                let updated = self.updateWorkBrain(id) { entry in
                    entry.preflightAt = Date()
                    let readinessChanged = entry.preflightTargets != targets
                        || entry.preflight?.map(\.verified) != results.map(\.verified)
                    entry.preflight = results
                    entry.preflightTargets = targets
                    if let releaseResult { entry.preflightReleaseStatus = releaseResult }
                    if !results.isEmpty, results.allSatisfy(\.verified),
                       entry.automaticPreflightAttempts?.isEmpty == false {
                        entry.preflightReleaseStatus = "已核实本轮提交在预发运行，Pod 已就绪"
                    }
                    guard readinessChanged || releaseResult != nil else { return }
                    entry.analyzedRevision = nil
                    if entry.executionPauseRevision == nil { entry.failedRevision = nil }
                    entry.result = nil
                    if entry.message?.state == .review { entry.replaceMessage(with: nil) }
                }
                if updated { self.processWorkBrain() }
            }
        }
    }

    func syncWorkBrainFrontendDocument(_ id: String, expected: WorkBrainFrontendDelivery) {
        guard workBrainActivity == nil, let item = try? DItemStore.currentItem(id: id),
              item.status == .pending || item.status == .inProgress,
              let entry = workBrainEntries[id], entry.frontendDelivery == expected,
              entry.codeChanges?.isEmpty == true, entry.message?.state != .sending, entry.message?.state != .uncertain,
              expected.verifiedAt == nil || entry.message?.state != .review,
              entry.preflightTargets == WorkBrainPreflight.targets(item),
              WorkBrainFrontendDelivery.version(for: WorkBrainInput.changeRevision(item), deployments: entry.preflight ?? []) == expected.version else { return }
        let revision = workBrainInput(for: item, reply: entry.replyContext).revision
        workBrainActivity = .init(demandID: id, phase: .syncingFrontendDocument, selectionReason: "更新原文档并读回核对")
        workBrainWorker.async { [weak self] in
            var delivery = expected
            delivery.error = nil
            var draft: WorkBrainQueue.Message?
            do {
                guard try WorkBrainDemandContext.read(item).frontendDocument == delivery.url else { throw CocoaError(.validationMissingMandatoryProperty) }
                var verified = delivery.verifiedAt != nil
                if !verified, delivery.edits == nil {
                    throw CocoaError(.validationMissingMandatoryProperty)
                }
                if !verified, delivery.attempted != true {
                    let snapshot = try WorkBrainFrontendDelivery.snapshot(delivery.url)
                    guard snapshot.revision == delivery.sourceRevision else {
                        delivery.error = "前端原文档已变化，需要重新生成原位更新稿。"
                        throw CocoaError(.fileWriteFileExists)
                    }
                    let reserved = DispatchQueue.main.sync { [weak self] in
                        guard let self, let current = try? DItemStore.currentItem(id: id),
                              current.status == .pending || current.status == .inProgress,
                              self.workBrainInput(for: current, reply: self.workBrainEntries[id]?.replyContext).revision == revision,
                              self.workBrainEntries[id]?.frontendDelivery == expected else { return false }
                        return self.updateWorkBrain(id) { $0.frontendDelivery?.attempted = true }
                    }
                    guard reserved else { throw CocoaError(.userCancelled) }
                    delivery.attempted = true
                    try delivery.replaceBlocks(in: snapshot)
                    verified = true
                }
                if verified {
                    delivery.verifiedAt = Date()
                    if delivery.notificationID == nil, entry.message?.state != .review {
                        if let name = item.contacts["前端负责人"], !name.trimmed.isEmpty {
                            let body = "\(item.displayTitle)的预发已经更新了，文档已更新：\n\(delivery.url.absoluteString)"
                            if let destination = try? WorkBrainRuntime.destination(name: name, draft: body) {
                                draft = .init(id: UUID(), recipient: name, destination: destination,
                                              reason: "同步已验证的预发和最新前端接入文档", draft: body)
                            } else { delivery.error = "文档已更新，DWS 暂未核实前端收件人" }
                        } else { delivery.error = "文档已更新，请登记前端负责人以便起草通知" }
                    }
                } else { delivery.error = "原文档更新结果待核实，请查看正文后重新生成原位更新稿。" }
            } catch {
                if delivery.error == nil {
                    delivery.error = delivery.attempted == true ? "原位更新未完整核实，请查看原文档。"
                        : "暂无法读取原文档，请检查 DWS 登录、文档链接和权限。"
                }
            }
            let checked = delivery
            let message = draft
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.workBrainActivity = nil
                guard let current = try? DItemStore.currentItem(id: id),
                      current.status == .pending || current.status == .inProgress,
                      self.workBrainInput(for: current, reply: self.workBrainEntries[id]?.replyContext).revision == revision else { return }
                var queued = false
                if self.updateWorkBrain(id, change: { state in
                    state.frontendDelivery = checked
                    if let message, state.message?.state != .review, state.message?.state != .sending, state.message?.state != .uncertain {
                        state.replaceMessage(with: message)
                        state.frontendDelivery?.notificationID = message.id
                        state.analyzedRevision = revision
                        state.waiting = nil
                        state.retryAt = nil
                        queued = true
                    }
                }) {
                    if queued {
                        WorkBrainNotifications.post(id, "前端文档更新已核实，通知前端的消息待确认")
                    } else if let error = checked.error, error != expected.error {
                        WorkBrainNotifications.post(id, error)
                    }
                }
            }
        }
    }

    func setWorkBrainDeliveryReview(_ id: String, required: Bool) {
        guard workBrainActivity?.demandID != id,
              let item = try? DItemStore.currentItem(id: id), item.status == .pending || item.status == .inProgress,
              let entry = workBrainEntries[id], entry.requiresDeliveryReview != required else { return }
        let revision = workBrainInput(for: item, reply: entry.replyContext).revision
        if updateWorkBrain(id, change: { $0.setDeliveryReview(required, revision: revision) }) {
            processWorkBrain()
        }
    }

    func approveWorkBrainPush(_ id: String) {
        guard let item = try? DItemStore.currentItem(id: id), item.status == .pending || item.status == .inProgress,
              let entry = workBrainEntries[id], entry.pendingPushAction != nil,
              entry.message?.state != .sending, entry.message?.state != .uncertain else { return }
        let revision = workBrainInput(for: item, reply: entry.replyContext).revision
        guard entry.pendingPushRevision == revision else {
            flash("需求已变化，等待工作大脑重新核对提交范围")
            return
        }
        if updateWorkBrain(id, change: { state in
            state.authorizedPushRevision = revision
            state.deliveryRevision = revision
            state.deliveryContinuation = true
            state.retryAt = nil
            state.waiting = nil
        }) { processWorkBrain() }
    }

    func recordWorkBrainProgress(_ id: String, text: String) -> Bool {
        guard !text.trimmed.isEmpty, text.utf8.count <= 8_192,
              let item = try? DItemStore.currentItem(id: id), item.status == .pending || item.status == .inProgress,
              let entry = workBrainEntries[id], entry.message?.state != .sending,
              entry.message?.state != .uncertain else { return false }
        return saveWorkBrainFeedback(id, text: "用户补充进展：" + text.trimmed)
    }

    func retryWorkBrain(_ id: String) {
        guard updateWorkBrain(id, change: { entry in
            let revision = entry.failedRevision
            entry.clearExecutionRetry()
            entry.executionRetryRevision = revision
            entry.retryAt = nil
            entry.waiting = nil
        }) else { return }
        processWorkBrain()
    }

    func hasCurrentWorkBrainAnalysis(_ item: DItem, entry: WorkBrainQueue.Entry) -> Bool {
        guard let revision = entry.analyzedRevision,
              item.status == .pending || item.status == .inProgress else { return false }
        return workBrainInput(for: item, reply: entry.replyContext).revision == revision
    }

    func replyToWorkBrain(_ id: String, question: String, text: String) -> Bool {
        guard !text.trimmed.isEmpty, let current = try? DItemStore.currentItem(id: id),
              current.status == .pending || current.status == .inProgress,
              let entry = workBrainEntries[id], entry.pendingQuestion == question,
              workBrainInput(for: current, reply: entry.replyContext).revision == entry.analyzedRevision else {
            flash("问题已更新，请查看最新待办")
            return false
        }
        return saveWorkBrainFeedback(id, text: "问题：\(question)\n回答：\(text)")
    }

    private func saveWorkBrainFeedback(_ id: String, text: String) -> Bool {
        guard updateWorkBrain(id, change: { entry in
            if let previous = entry.reply {
                entry.earlierReplies = (entry.earlierReplies ?? []) + [previous]
            }
            entry.reply = text
            entry.clearExecutionRetry()
            entry.analyzedRevision = nil
            entry.retryAt = nil
            entry.waiting = nil
            entry.result = nil
            if entry.message?.state == .review { entry.replaceMessage(with: nil) }
        }) else { return false }
        processWorkBrain()
        return true
    }

    func rejectWorkBrainMessage(_ id: String, messageID: UUID) {
        _ = updateWorkBrain(id) { entry in
            guard entry.message?.id == messageID, entry.message?.state == .review else { return }
            entry.message?.state = .rejected
        }
    }

    func recordWorkBrainDelivery(_ id: String, messageID: UUID, delivered: Bool) {
        guard updateWorkBrain(id, change: { entry in
            guard let message = entry.message, message.id == messageID,
                  message.state == .uncertain else { throw WorkBrainRuntime.Failure.rejected }
            entry.message?.state = delivered ? .sent : .rejected
            if delivered, let start = message.sendStartedAt {
                entry.replyWatch = .init(messageID: message.id, cursor: start, nextCheck: Date().addingTimeInterval(120))
            }
            if delivered, let body = message.approvedBody, body != message.draft {
                entry.styleExample = .init(recipient: message.recipient, draft: message.draft, final: body)
            }
        }) else { return }
        processWorkBrain()
    }

    func approveWorkBrainMessage(_ id: String, messageID: UUID, body: String) {
        guard !body.trimmed.isEmpty, body.utf8.count <= 8_192,
              let message = workBrainEntries[id]?.message, message.id == messageID, message.state == .review,
              let current = try? DItemStore.currentItem(id: id), current.status == .pending || current.status == .inProgress,
              let state = workBrainEntries[id] else {
            flash("需求或消息已变更，请等待最新草稿")
            return
        }
        do {
            let revision = workBrainInput(for: current, reply: state.replyContext).revision
            workBrainEntries = try workBrainQueue.approve(id, messageID: messageID, revision: revision, body: body)
        } catch {
            flash("确认未保存，请核对最新消息")
            return
        }
        workBrainWorker.async { [weak self] in
            let valid = DispatchQueue.main.sync {
                guard let self, let entry = self.workBrainEntries[id],
                      entry.message?.id == messageID, entry.message?.state == .sending,
                      entry.message?.approvedBody == body,
                      let current = try? DItemStore.currentItem(id: id),
                      current.status == .pending || current.status == .inProgress else { return false }
                if let delivery = entry.frontendDelivery, delivery.notificationID == messageID {
                    guard delivery.verifiedAt != nil, entry.preflightTargets == WorkBrainPreflight.targets(current),
                          delivery.version == WorkBrainFrontendDelivery.version(for: WorkBrainInput.changeRevision(current),
                                                                              deployments: entry.preflight ?? []) else { return false }
                }
                return self.workBrainInput(for: current, reply: entry.replyContext).revision == entry.analyzedRevision
            }
            let delivered = valid && (try? WorkBrainRuntime.send(destination: message.destination, body: body, id: messageID)) == true
            DispatchQueue.main.async { [weak self] in
                _ = self?.updateWorkBrain(id) { entry in
                    guard entry.message?.id == messageID, entry.message?.state == .sending else { return }
                    entry.message?.state = valid ? (delivered ? .sent : .uncertain) : .rejected
                    if delivered, let start = entry.message?.sendStartedAt {
                        entry.replyWatch = .init(messageID: messageID, cursor: start, nextCheck: Date().addingTimeInterval(120))
                    }
                    if delivered && body != message.draft {
                        entry.styleExample = .init(recipient: message.recipient, draft: message.draft, final: body)
                    }
                }
            }
        }
    }

    func uploadWorkBrainGateway(_ target: WorkBrainGatewayDelivery.Target, item: DItem, task: DemandReleaseChecklist.Entry,
                                automatic: Bool = false) {
        guard allowsRemoteOperations, workBrainActivity == nil,
              let current = try? DItemStore.currentItem(id: item.id), current.executionScope == item.executionScope,
              !current.isIncident, current.status == .pending || current.status == .inProgress,
              current.releaseChecklistReadError == nil, let entry = workBrainEntries[item.id],
              current.releaseChecklist.items.contains(task), WorkBrainGatewayDelivery.Target(checklist: task) == target else { return }
        if automatic {
            guard WorkBrainGatewayDelivery.canUploadAutomatically(target, task: task, item: current, entry: entry, now: Date()) else { return }
        }
        let id = current.id
        let scope = current.executionScope
        let key = task.id
        let prior = WorkBrainGatewayDelivery.receipt(target, task: task, scope: scope, entry: entry)
        let started = Date()
        workBrainActivity = .init(demandID: id, phase: .syncingGateway, selectionReason: target.path)
        workBrainWorker.async { [weak self] in
            let code = DemandTechnicalPlan.currentCodeRevision(repositories: current.executionRepositories)
            let previousUpload = code != nil && prior?.codeRevision == code && prior?.result.uploaded == true
            let reserved = DispatchQueue.main.sync {
                guard let self, self.workBrainActivity?.demandID == id,
                      let saved = try? DItemStore.currentItem(id: id), saved.executionScope == scope,
                      saved.status == .pending || saved.status == .inProgress,
                      saved.releaseChecklistReadError == nil, saved.releaseChecklist.items.contains(task),
                      let latest = self.workBrainEntries[id] else { return false }
                if automatic {
                    guard WorkBrainGatewayDelivery.canUploadAutomatically(target, task: task, item: saved, entry: latest, now: Date()) else { return false }
                }
                let reservation = WorkBrainGatewayDelivery.Receipt(
                    target: target, scope: scope, codeRevision: code,
                    result: .init(uploaded: previousUpload, verified: false, detail: "已发起，尚未收到完整网关回执"),
                    checklistTask: task, startedAt: started, uploadedAt: previousUpload ? prior?.uploadedAt : nil,
                    attemptCount: (prior?.attemptCount ?? 0) + 1
                )
                return self.updateWorkBrain(id) { state in
                    state.gatewayReceipts = (state.gatewayReceipts ?? [:]).merging([key: reservation]) { _, new in new }
                }
            }
            guard reserved else {
                DispatchQueue.main.async { [weak self] in self?.workBrainActivity = nil }
                return
            }
            let result: WorkBrainGatewayDelivery.Outcome
            if code == nil {
                result = .init(uploaded: false, verified: false, detail: "缺少可核实的本地代码版本，未发起网关上传")
            } else if previousUpload, let prior, prior.result.verified {
                result = prior.result
            } else {
                result = WorkBrainGatewayDelivery.upload(target, previouslyUploaded: previousUpload)
            }
            let finished = Date()
            let sameCode = code != nil && code == DemandTechnicalPlan.currentCodeRevision(repositories: current.executionRepositories)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.workBrainActivity = nil
                let saved = try? DItemStore.currentItem(id: id)
                let sameScope = saved?.executionScope == scope && (saved?.status == .pending || saved?.status == .inProgress)
                let detail = sameScope && (sameCode || code == nil)
                    ? result.detail : result.detail + "。代码或需求已变化，需核对本次回执。"
                let outcome = WorkBrainGatewayDelivery.Outcome(uploaded: result.uploaded || previousUpload,
                                                               verified: result.verified && sameCode && sameScope,
                                                               detail: detail, retryable: result.retryable)
                let uploadedAt = previousUpload ? prior?.uploadedAt : (result.uploaded ? finished : nil)
                let receipt = WorkBrainGatewayDelivery.Receipt(target: target, scope: scope, codeRevision: code,
                                                               result: outcome, checklistTask: task,
                                                               startedAt: started, finishedAt: finished, uploadedAt: uploadedAt,
                                                               attemptCount: (prior?.attemptCount ?? 0) + 1)
                guard self.updateWorkBrain(id, change: { state in
                    state.gatewayReceipts = (state.gatewayReceipts ?? [:]).merging([key: receipt]) { _, new in new }
                }) else { return }
                if outcome.verified {
                    _ = self.writeReleaseChecklist(id) { checklist in
                        guard checklist.items.contains(task), checklist.toggle(task) else { return false }
                        return !task.evidence.isEmpty || checklist.setEvidence(task.id, text: receipt.summary, expected: "")
                    }
                }
                WorkBrainNotifications.post(id, outcome.detail)
                self.processWorkBrain()
            }
        }
    }

    private func workBrainInput(for item: DItem, reply: String?) -> WorkBrainInput {
        let requirement = item.reqFlow.flatMap { link in reqFlow.prdItems.first { $0.id == link.id && $0.no == link.no } }
        return WorkBrainInput(item: item, requirement: requirement, reply: reply)
    }

    @discardableResult
    private func updateWorkBrain(_ id: String, change: (inout WorkBrainQueue.Entry) throws -> Void) -> Bool {
        do {
            workBrainEntries = try workBrainQueue.update(id, change: change)
            return true
        } catch {
            flash("工作大脑状态未保存")
            return false
        }
    }
}

enum WorkBrainNotifications {
    static let key = "workBrainDemandID"

    static func post(_ id: String, _ body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = "D 板 · \(id)"
            content.body = body
            content.sound = .default
            content.userInfo = [key: id]
            center.add(UNNotificationRequest(identifier: "work-brain-\(id)", content: content, trigger: nil))
        }
    }
}
