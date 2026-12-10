import SwiftUI

struct WorkBrainCard: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let id: String
    let entry: WorkBrainQueue.Entry
    var interactionOnly = false
    var onReplySaved: () -> Void = {}
    @State private var response = ""

    var body: some View {
        let item = vm.items.first { $0.id == id }
        let active = item?.status == .pending || item?.status == .inProgress
        let current = item.map { vm.hasCurrentWorkBrainAnalysis($0, entry: entry) } ?? false
        let question = current ? entry.pendingQuestion : nil
        let needsAction = question != nil || entry.failedRevision != nil || entry.needsReplyAttention
            || entry.message?.state == .uncertain || (current && entry.message?.state == .review)
        VStack(alignment: .leading, spacing: 8) {
            Label(interactionOnly ? (needsAction ? "待你处理" : "沟通记录") : "工作大脑", systemImage: "sparkles")
                .dboardFont(size: 12, weight: .semibold)
            if entry.failedRevision != nil {
                Button("重试分析") { vm.retryWorkBrain(id) }
                    .demandButtonStyle(WorkspaceActionStyle())
            }
            if !interactionOnly, current, let result = entry.result {
                Text(result.summary)
                Text(result.nextStep).foregroundStyle(.secondary)
            }
            if !interactionOnly, let item {
                WorkBrainGatewaySummary(item: item, entry: entry)
            }
            if let reply = entry.reply {
                Text("已保存的回答 · " + reply).foregroundStyle(.secondary)
            }
            if let question {
                Text(question).fontWeight(.semibold)
                TextField("回答这个问题", text: $response, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                Button("提交回答") {
                    if vm.replyToWorkBrain(id, question: question, text: response) {
                        response = ""
                        onReplySaved()
                    }
                }
                .demandButtonStyle(WorkspaceActionStyle())
                .disabled(response.trimmed.isEmpty)
                .onChange(of: question) { _, _ in response = "" }
            }
            if let message = entry.message, current || message.state != .review {
                VStack(alignment: .leading, spacing: 8) {
                    WorkBrainMessageReview(demandID: id, message: message)
                    if active, message.state == .rejected {
                        if entry.replyWatchForPolling(now: Date())?.offlineStartedAt != nil {
                            Text(entry.replyWatch?.lastCheckFailed == true
                                 ? "钉钉私聊暂未读到，稍后重试。也可直接粘贴报错。"
                                 : "正在跟进\(message.recipient)的钉钉私聊").foregroundStyle(.secondary)
                        } else {
                            Button("查钉钉回复并跟进") { vm.followWorkBrainOfflineConversation(id, messageID: message.id) }
                                .demandButtonStyle(WorkspaceActionStyle())
                                .help("从近两小时开始，只查看这位联系人发来的私聊，最多继续跟进一天。")
                        }
                        WorkBrainOfflineReplyForm(demandID: id, messageID: message.id, onSaved: onReplySaved)
                    } else if active, message.state == .sent, entry.offlineReply?.messageID != message.id {
                        if entry.needsReplyAttention {
                            Text("还在等\(message.recipient)回复。若已当面说过，可以记下结果。")
                                .foregroundStyle(.secondary)
                        }
                        WorkBrainOfflineReplyForm(demandID: id, messageID: message.id, onSaved: onReplySaved)
                    }
                }
                .id(message.id)
            }
            if let offline = entry.offlineReply {
                Text("已记录与\(offline.sender)的线下沟通")
                if !offline.text.isEmpty {
                    Text(offline.text).textSelection(.enabled)
                }
                if let time = offline.followUpAt {
                    Text("约定复查 · " + time.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
            }
            if let history = entry.messageHistory, !history.isEmpty {
                DisclosureGroup("消息记录") {
                    ForEach(history, id: \.id) { message in
                        Text("\(message.recipient) · \(message.state == .sent ? "已送达" : "未发送")")
                        Text(message.approvedBody ?? message.draft).textSelection(.enabled)
                    }
                }
            }
        }
        .dboardFont(size: 12)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .workspaceSurface()
    }
}

struct WorkBrainGatewaySummary: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let item: DItem
    let entry: WorkBrainQueue.Entry

    var body: some View {
        let outstanding = item.releaseChecklist.items.compactMap { task in
            WorkBrainGatewayDelivery.Target(checklist: task).map { (task, $0) }
        }
        let receipts = (entry.gatewayReceipts ?? [:]).filter { $0.value.scope == item.executionScope }
        let pending = (entry.gatewayUpdates ?? []).filter { update in
            guard let target = WorkBrainGatewayDelivery.Target(service: update.service, interface: update.interface) else { return false }
            return !outstanding.contains { $0.1.id == target.id } && !receipts.values.contains { $0.target.id == target.id }
        }
        if !outstanding.isEmpty || !pending.isEmpty || !receipts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("预发网关交付").fontWeight(.semibold)
                ForEach(outstanding, id: \.0.id) { task, target in
                    if let receipt = WorkBrainGatewayDelivery.receipt(target, task: task, scope: item.executionScope, entry: entry) {
                        if vm.workBrainActivity?.demandID != item.id {
                            retry(target, task: task, verified: receipt.result.verified)
                        }
                    } else {
                        Label("\(target.id) · 等待自动上传", systemImage: "clock")
                            .help(target.path)
                    }
                }
                ForEach(pending) { update in
                    Label("\(update.service).\(update.interface) · 待登记上线清单", systemImage: "doc.text")
                    Text(update.reason).foregroundStyle(.secondary).textSelection(.enabled)
                }
                ForEach(receipts.keys.sorted(), id: \.self) { key in
                    if let receipt = receipts[key] {
                        let status = receipt.result.verified ? "已同步预发"
                            : (receipt.result.uploaded ? "已上传 · 预发待确认"
                                : (receipt.finishedAt == nil ? "上传结果待确认" : "未确认上传"))
                        Label("\(receipt.target.id) · \(status)", systemImage: receipt.result.verified ? "checkmark.circle" : "clock")
                        Text(receipt.summary).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func retry(_ target: WorkBrainGatewayDelivery.Target, task: DemandReleaseChecklist.Entry, verified: Bool) -> some View {
        if (item.status == .pending || item.status == .inProgress), vm.allowsRemoteOperations {
            Button(verified ? "补记上线清单" : "重试网关上传") {
                vm.uploadWorkBrainGateway(target, item: item, task: task)
            }
            .demandButtonStyle(WorkspaceActionStyle())
            .disabled(vm.workBrainActivity != nil)
            .help(target.path)
        }
    }
}

private struct WorkBrainOfflineReplyForm: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let demandID: String
    let messageID: UUID
    let onSaved: () -> Void
    @State private var outcome = ""
    @State private var hasAgreedTime = false
    @State private var agreedTime = Date().addingTimeInterval(3_600)

    var body: some View {
        DisclosureGroup("记录线下沟通或报错") {
            VStack(alignment: .leading, spacing: 8) {
                TextField("记录线下结果，或粘贴对方的报错", text: $outcome, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                Toggle("约了下次跟进时间", isOn: $hasAgreedTime)
                if hasAgreedTime {
                    DatePicker("跟进时间", selection: $agreedTime, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                }
                Button("保存线下结果") {
                    if vm.recordWorkBrainOfflineReply(demandID, messageID: messageID, text: outcome,
                                                      time: hasAgreedTime ? agreedTime : nil) {
                        onSaved()
                    }
                }
                .demandButtonStyle(WorkspaceActionStyle(prominent: true))
                .disabled((outcome.trimmed.isEmpty && !hasAgreedTime) || outcome.utf8.count > 8_192
                          || (hasAgreedTime && agreedTime <= Date()))
            }
            .padding(.top, 6)
        }
    }
}

private struct WorkBrainMessageReview: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let demandID: String
    let message: WorkBrainQueue.Message
    @State private var bodyText: String

    init(demandID: String, message: WorkBrainQueue.Message) {
        self.demandID = demandID
        self.message = message
        _bodyText = State(initialValue: message.draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("发给 \(message.recipient)").fontWeight(.semibold)
            Text(message.reason).foregroundStyle(.secondary)
            switch message.state {
            case .review:
                TextField("完整消息", text: $bodyText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("确认用 DWS 发送") { vm.approveWorkBrainMessage(demandID, messageID: message.id, body: bodyText) }
                        .demandButtonStyle(WorkspaceActionStyle(prominent: true))
                        .disabled(bodyText.trimmed.isEmpty || bodyText.utf8.count > 8_192)
                    Button("不发送") { vm.rejectWorkBrainMessage(demandID, messageID: message.id) }
                        .demandButtonStyle(WorkspaceActionStyle())
                    Button("不发送，查钉钉回复") { vm.followWorkBrainOfflineConversation(demandID, messageID: message.id) }
                        .demandButtonStyle(WorkspaceActionStyle())
                        .help("线下已沟通时，只跟进这位联系人发来的私聊。")
                }
            case .sending:
                Text("DWS 正在确认投递。")
            case .uncertain:
                Text("投递尚未确认，请在核对后记录结果。")
                Text(message.approvedBody ?? message.draft).textSelection(.enabled)
                HStack {
                    Button("已核实送达") { vm.recordWorkBrainDelivery(demandID, messageID: message.id, delivered: true) }
                    Button("已核实未发送") { vm.recordWorkBrainDelivery(demandID, messageID: message.id, delivered: false) }
                }
            case .sent:
                Text("已送达")
                Text(message.approvedBody ?? message.draft).textSelection(.enabled)
            case .rejected:
                Text("未发送")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
