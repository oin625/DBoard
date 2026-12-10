import Foundation

struct WorkBrainDeliveryStatus: Identifiable {
    let id: String
    let service: String
    let branch: String
    let edit: String
    let commit: String
    let push: String
    let merge: String
    let preflight: String

    static func inspect(item: DItem, changes: [WorkBrainCodeChanges], deployments: [WorkBrainPreflight.Deployment],
                        checkedAt: Date?, receipts: [WorkBrainDeliveryAction.Receipt] = []) -> [Self] {
        let sources = item.executionRepositories.filter { $0.role == nil || $0.role == "development" }
        return sources.map { source in
            let servicePath = URL(fileURLWithPath: source.path)
            let common = git(source.path, ["rev-parse", "--path-format=absolute", "--git-common-dir"])
            let service = common.map { URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent } ?? servicePath.lastPathComponent
            let localHead = git(source.path, ["rev-parse", "--verify", "refs/heads/\(source.branch)^{commit}"])
            let receipt = receipts.reversed().first { receipt in
                guard let common, let path = receipt.checkout else { return false }
                return receipt.commit != nil && git(path, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common
            }
            let head = receipt?.commit ?? localHead
            let short = head.map { String($0.prefix(9)) }
            let sameRepository = changes.filter { change in
                guard let common else { return false }
                return git(change.path, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common
            }
            var dirty = false
            var worktreeStatusKnown = false
            for change in sameRepository {
                if let status = git(change.path, ["--no-optional-locks", "status", "--porcelain=v1"]) {
                    worktreeStatusKnown = true
                    dirty = dirty || !status.isEmpty
                }
            }
            if git(source.path, ["branch", "--show-current"]) == source.branch,
               let status = git(source.path, ["--no-optional-locks", "status", "--porcelain=v1"]) {
                worktreeStatusKnown = true
                dirty = dirty || !status.isEmpty
            }
            let edit = dirty ? "有未提交改动" : (worktreeStatusKnown ? "未发现未提交改动" : "工作树状态待核实")
            let commit = short.map { (receipt == nil ? "登记开发分支 HEAD " : "隔离工作树提交 ") + $0 + (dirty ? "，上述改动未全部提交" : "") } ?? "开发分支提交待核实"
            let targets = WorkBrainPreflight.targets(item).filter { target in
                guard let common else { return false }
                return git(target.path, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common
            }
            let names = ([source.branch] + targets.map(\.branch)).map { "refs/heads/" + $0 }
            let remote = head.flatMap { _ in
                git(source.path, ["ls-remote", "--heads", "origin"] + names, timeout: 6)
            }
            let refs = Dictionary((remote ?? "").split(separator: "\n").compactMap { line -> (String, String)? in
                let pair = line.split(whereSeparator: \.isWhitespace)
                guard pair.count == 2 else { return nil }
                return (String(pair[1]), String(pair[0]))
            }, uniquingKeysWith: { first, _ in first })
            let remoteSource = refs["refs/heads/" + source.branch]
            let pushed = contains(head, in: remoteSource, repository: source.path)
            let push = coverage(pushed, absent: remote != nil && remoteSource == nil, subject: "远端开发分支", dirty: dirty)
            let merge = targets.isEmpty ? "未登记合并分支" : targets.map { target in
                let remoteHead = refs["refs/heads/" + target.branch]
                return target.branch + " · " + coverage(contains(head, in: remoteHead, repository: source.path),
                                                          absent: remote != nil && remoteHead == nil, subject: "远端合并分支", dirty: dirty)
            }.joined(separator: "\n")
            let related = deployments.filter { $0.service == service && targets.map(\.branch).contains($0.branch) }
            let preflight = related.isEmpty ? "尚无登记合并分支的运行制品证据" : related.map { deployment in
                let included = contains(head, in: deployment.commit, repository: source.path)
                let result = preflightVerdict(included: included, deployment: deployment, dirty: dirty)
                let timestamp = checkedAt.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
                let running = deployment.artifact.map { " · 运行制品 #\($0)" } ?? ""
                let builtAt = deployment.commit.map { " / \($0)" } ?? ""
                return "\(result) · \(deployment.branch)" + running + builtAt + timestamp
            }.joined(separator: "\n")
            return Self(id: source.path + "\n" + source.branch, service: service, branch: source.branch,
                        edit: edit, commit: commit, push: push, merge: merge, preflight: preflight)
        }
    }

    static func coverage(_ included: Bool?, absent: Bool, subject: String, dirty: Bool) -> String {
        if absent { return "\(subject)不存在" }
        guard let included else { return "\(subject)待核实" }
        if !included { return "\(subject)未包含当前 HEAD" }
        return "\(subject)已包含当前 HEAD" + (dirty ? "，不含未提交改动" : "")
    }

    static func preflightVerdict(included: Bool?, deployment: WorkBrainPreflight.Deployment, dirty: Bool) -> String {
        if included == false { return "本轮提交未部署" }
        if deployment.verified, included == true {
            return dirty ? "已部署的版本包含当前提交，未包含本地未提交改动" : "本轮提交已部署，Pod 已就绪"
        }
        return "本轮部署待核实 · " + deployment.detail
    }

    static func contains(_ head: String?, in revision: String?, repository: String) -> Bool? {
        guard let head, let revision, revision.range(of: #"^[a-f0-9]{7,40}$"#, options: .regularExpression) != nil else { return nil }
        if head.hasPrefix(revision) { return true }
        let result = ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository, "merge-base", "--is-ancestor", head, revision], timeout: 3)
        guard !result.timedOut, result.outputComplete, [0, 1].contains(result.exitCode) else { return nil }
        return result.exitCode == 0
    }

    private static func git(_ path: String, _ arguments: [String], timeout: TimeInterval = 3) -> String? {
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        let result = ProcessRunner.run("/usr/bin/git", arguments: ["-C", path] + arguments, environment: environment, timeout: timeout)
        return result.succeeded ? String(decoding: result.stdout, as: UTF8.self).trimmed : nil
    }
}
