import Foundation

enum WorkBrainGatewayDelivery {
    struct Target: Codable, Equatable, Identifiable {
        let service: String
        let facade: String
        let method: String

        var shortFacade: String { String(facade.split(separator: ".").last ?? "") }
        var id: String { "\(service).\(shortFacade).\(method)" }
        var path: String { "/superapi/\(service)/\(shortFacade.prefix(1).lowercased())\(shortFacade.dropFirst())/\(method)" }

        init?(service: String, interface: String) {
            guard service.range(of: #"^[A-Za-z][A-Za-z0-9-]{0,62}$"#, options: .regularExpression) != nil,
                  interface.count <= 160,
                  interface.range(of: #"^(?:[A-Za-z_][A-Za-z0-9_]*\.)+[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil,
                  let dot = interface.lastIndex(of: ".") else { return nil }
            self.service = service
            self.facade = String(interface[..<dot])
            self.method = String(interface[interface.index(after: dot)...])
        }

        init?(checklist task: DemandReleaseChecklist.Entry) {
            guard !task.done,
                  task.text.range(of: #"^(?:重新)?(?:上传|录入|更新)网关\s"#, options: .regularExpression) != nil,
                  !["删除", "下线", "激活", "线上", "生产"].contains(where: task.text.contains) else { return nil }
            let titleParts = task.text.split { !$0.isASCII || !($0.isLetter || $0.isNumber || "._-".contains($0)) }
            let identifiers = titleParts.filter { $0.contains(".") }
            guard identifiers.count == 1, let field = identifiers.first, let dot = field.firstIndex(of: ".") else { return nil }
            let service = String(field[..<dot])
            let methodOrInterface = String(field[field.index(after: dot)...])
            if let target = Self(service: service, interface: methodOrInterface) {
                self = target
                return
            }
            let routes = Set(task.details.matches(of: #/\/superapi\/([A-Za-z][A-Za-z0-9-]*)\/([A-Za-z_][A-Za-z0-9_]*)\/([A-Za-z_][A-Za-z0-9_]*)/#)
                .filter { String($0.1) == service && String($0.3) == methodOrInterface }
                .map { String($0.2) })
            let declarations = Set(task.details.matches(of: #/((?:[A-Za-z_][A-Za-z0-9_]*\.)*[A-Za-z_][A-Za-z0-9_]*Facade)\.([A-Za-z_][A-Za-z0-9_]*)\(/#)
                .filter { String($0.2) == methodOrInterface }.map { String($0.1) })
            guard routes.count <= 1, declarations.count <= 1 else { return nil }
            let fromRoute = routes.first.map { $0.prefix(1).uppercased() + $0.dropFirst() }
            if let declaration = declarations.first, let fromRoute,
               declaration.split(separator: ".").last.map(String.init) != fromRoute { return nil }
            guard let facade = declarations.first ?? fromRoute,
                  let target = Self(service: service, interface: "\(facade).\(methodOrInterface)") else { return nil }
            self = target
        }

        var arguments: [String] {
            ["apply", "--product", service, "--facade", facade, "--method", method,
             "--action", "upsert", "--sync-to", "pre"]
        }
    }

    struct Outcome: Codable, Equatable {
        let uploaded: Bool
        let verified: Bool
        let detail: String
        var retryable: Bool? = nil
    }

    struct Receipt: Codable, Equatable {
        let target: Target
        let scope: String
        let codeRevision: String?
        let result: Outcome
        var checklistTask: DemandReleaseChecklist.Entry? = nil
        var startedAt: Date? = nil
        var finishedAt: Date? = nil
        var uploadedAt: Date? = nil
        var attemptCount: Int? = nil

        var summary: String {
            var parts = [result.detail]
            if let startedAt { parts.append("发起 \(startedAt.formatted(date: .numeric, time: .standard))") }
            if let uploadedAt { parts.append("确认上传 \(uploadedAt.formatted(date: .numeric, time: .standard))") }
            if let finishedAt { parts.append("结果记录 \(finishedAt.formatted(date: .numeric, time: .standard))") }
            return parts.joined(separator: " · ")
        }
    }

    static func receipt(_ target: Target, task: DemandReleaseChecklist.Entry, scope: String, entry: WorkBrainQueue.Entry) -> Receipt? {
        guard let receipt = entry.gatewayReceipts?[task.id],
              receipt.target == target, receipt.scope == scope, receipt.checklistTask == task else { return nil }
        return receipt
    }

    static func canUploadAutomatically(_ target: Target, task: DemandReleaseChecklist.Entry, item: DItem,
                                       entry: WorkBrainQueue.Entry, now: Date) -> Bool {
        guard !item.isIncident, item.status == .pending || item.status == .inProgress,
              !item.executionScope.isEmpty, item.releaseChecklistReadError == nil, item.changeReadError == nil,
              item.releaseChecklist.items.contains(task), Target(checklist: task) == target,
              entry.completedChangeRevision == WorkBrainInput.changeRevision(item),
              entry.codeChanges?.isEmpty != false, entry.pendingPushAction == nil,
              entry.preflightTargets == WorkBrainPreflight.targets(item),
              let checked = entry.preflightAt, now.timeIntervalSince(checked) < 900,
              entry.preflight?.contains(where: {
                  $0.service == target.service && $0.verified && $0.artifact != nil && $0.commit != nil
              }) == true else { return false }
        guard let prior = receipt(target, task: task, scope: item.executionScope, entry: entry) else { return true }
        guard prior.result.retryable == true, let finished = prior.finishedAt,
              let attempts = prior.attemptCount, attempts < 3 else { return false }
        return now.timeIntervalSince(finished) >= (attempts == 1 ? 120 : 600)
    }

    private struct CLIResult: Decodable {
        struct Action: Decodable { let status: Bool; let action: String?; let msg: String? }
        struct Sync: Decodable { let env: String; let status: Bool; let msg: String? }
        let status: Bool
        let product: String?
        let facade: String?
        let facadeFullName: String?
        let method: String?
        let syncTo: String?
        let action: Action?
        let syncResults: [Sync]?
        let msg: String?
    }

    static func outcome(from command: CommandResult, target: Target, previouslyUploaded: Bool) -> Outcome {
        guard command.succeeded else {
            return .init(uploaded: false, verified: false,
                         detail: command.timedOut ? "网关操作超时，结果待核实" : "网关工具运行失败或返回不完整",
                         retryable: true)
        }
        let stdout = String(decoding: command.stdout, as: UTF8.self)
        let decoder = JSONDecoder()
        let response = ([stdout.startIndex] + stdout.indices.filter { index in
            stdout[index] == "{" && (index == stdout.startIndex || stdout[stdout.index(before: index)] == "\n")
        }).lazy.compactMap { try? decoder.decode(CLIResult.self, from: Data(stdout[$0...].utf8)) }.first
        guard let response else {
            return .init(uploaded: false, verified: false, detail: "网关工具未返回可核验回执")
        }
        guard response.status else {
            let reason = (response.msg ?? response.action?.msg).map { String($0.prefix(200)) } ?? "网关录入或更新失败"
            return .init(uploaded: false, verified: false, detail: reason)
        }
        guard response.product == target.service, response.method == target.method, response.syncTo == "pre",
              response.facade == target.shortFacade,
              (!target.facade.contains(".") || response.facadeFullName == target.facade),
              let action = response.action, action.status, let actionName = action.action,
              ["new", "change", "noop"].contains(actionName) else {
            return .init(uploaded: false, verified: false, detail: "网关回执与已确认的接口不一致")
        }
        let uploaded = actionName != "noop" || previouslyUploaded
        guard uploaded else {
            return .init(uploaded: false, verified: false,
                         detail: "未检测到接口契约差异。请核对已发布的 Facade 制品版本。")
        }
        let syncs = response.syncResults ?? []
        guard syncs.map(\.env) == ["dev", "test", "testtrunk"], syncs.allSatisfy(\.status) else {
            let failed = syncs.first { !$0.status }
            let reason = failed?.msg.map { String($0.prefix(160)) } ?? "缺少完整的预发同步回执"
            return .init(uploaded: uploaded, verified: false, detail: "预发同步未完成 · \(reason)", retryable: true)
        }
        return .init(uploaded: true, verified: true, detail: "\(target.id) 已上传网关并同步到预发")
    }

    static func upload(_ target: Target, previouslyUploaded: Bool) -> Outcome {
        let home = URL.homeDirectory
        let script = home.appending(path: ".aone_copilot/skills/gateway-auto-register/gateway_register.py")
        let config = script.deletingLastPathComponent().appending(path: "config.json")
        guard FileManager.default.isReadableFile(atPath: script.path),
              let data = try? Data(contentsOf: config),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let operatorID = values["operator"] as? String, !operatorID.trimmed.isEmpty else {
            return .init(uploaded: false, verified: false, detail: "本机网关工具或操作人配置未就绪")
        }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "\(home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        let arguments = target.arguments + (previouslyUploaded ? [] : ["--require-diff"])
        let command = ProcessRunner.run("/usr/bin/env", arguments: ["python3", script.path] + arguments,
                                        environment: environment, timeout: 360)
        return outcome(from: command, target: target, previouslyUploaded: previouslyUploaded)
    }
}
