import Foundation

extension WorkBrainPreflight {
    struct AutomaticRelease {
        let source: DemandVersion.Repository
        let target: DemandVersion.Repository
        let service: String
        let checkout: String
        let commit: String
        let runningArtifact: String
        var key: String { [target.path, target.branch, commit].joined(separator: "\n") }
    }

    static func automaticRelease(_ item: DItem, entry: WorkBrainQueue.Entry) -> AutomaticRelease? {
        let revision = WorkBrainInput.changeRevision(item)
        guard entry.completedChangeRevision == revision, entry.codeChanges?.isEmpty == true,
              let deployments = entry.preflight, entry.preflightTargets == targets(item) else { return nil }
        for deployment in deployments where !deployment.verified && deployment.commit != nil {
            for target in targets(item) where target.branch == deployment.branch {
                guard let common = git(target, ["rev-parse", "--path-format=absolute", "--git-common-dir"]),
                      URL(fileURLWithPath: common).deletingLastPathComponent().lastPathComponent == deployment.service,
                      let receipt = entry.deliveryReceipts?.last(where: { receipt in
                          guard receipt.succeeded, let checkout = receipt.checkout, receipt.commit != nil else { return false }
                          return git(.init(path: checkout, branch: ""), ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common
                      }), let checkout = receipt.checkout, let commit = receipt.commit,
                      WorkBrainDeliveryStatus.contains(commit, in: deployment.commit, repository: target.path) == false else { continue }
                let sources = item.executionRepositories.filter {
                    git($0, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common
                }
                guard sources.count == 1, let source = sources.first, source.branch != target.branch,
                      let artifact = deployment.artifact else { continue }
                let release = AutomaticRelease(source: source, target: target, service: deployment.service,
                                               checkout: checkout, commit: commit, runningArtifact: artifact)
                if entry.automaticPreflightAttempts?.contains(release.key) != true { return release }
            }
        }
        return nil
    }

    static func deploy(_ release: AutomaticRelease) -> String {
        let home = URL.homeDirectory
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        let script = home.appending(path: ".claude/skills/tmyc-deploy/deploy-api.sh")
        func skill(_ args: [String]) -> CommandResult {
            ProcessRunner.run("/bin/bash", arguments: [script.path] + args, environment: environment, timeout: 25)
        }
        func repo(_ args: [String], timeout: TimeInterval = 10) -> CommandResult {
            ProcessRunner.run("/usr/bin/git", arguments: ["-C", release.target.path] + args, environment: environment, timeout: timeout)
        }
        let scope = "\(release.service) · \(release.target.branch)"
        func message(_ text: String) -> String { scope + " · " + text }
        func output(_ result: CommandResult) -> String? {
            result.succeeded ? String(decoding: result.stdout, as: UTF8.self).trimmed : nil
        }
        func hash(_ value: String) -> Bool { value.range(of: #"^[a-f0-9]{40}$"#, options: .regularExpression) != nil }
        let sourceRef = "refs/heads/" + release.source.branch
        let targetRef = "refs/heads/" + release.target.branch
        func remote(_ ref: String) -> String? {
            guard let listing = output(repo(["ls-remote", "--exit-code", "origin", ref], timeout: 15)) else { return nil }
            let fields = listing.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2, fields[1] == ref, hash(String(fields[0])) else { return nil }
            return String(fields[0])
        }
        guard release.service.range(of: #"^[a-z][a-z0-9-]{0,62}$"#, options: .regularExpression) != nil,
              hash(release.commit), sourceRef != targetRef,
              repo(["check-ref-format", sourceRef]).succeeded, repo(["check-ref-format", targetRef]).succeeded,
              git(.init(path: release.checkout, branch: ""), ["status", "--porcelain"]) == "",
              let sourceHead = remote(sourceRef), let mergeHead = remote(targetRef),
              repo(["fetch", "--no-tags", "--no-write-fetch-head", "--refmap=", "origin", sourceRef, targetRef], timeout: 30).succeeded,
              repo(["merge-base", "--is-ancestor", release.commit, sourceHead]).succeeded else {
            return message("无法确认工作树干净且远端开发分支包含本轮提交，尚未发布")
        }
        guard output(skill(["check-env"]))?.split(separator: "\n").first == "ENV_OK",
              output(skill(["check-token"]))?.split(separator: "\n").contains(where: { $0.hasPrefix("TOKEN_OK") }) == true else {
            return message("发布技能未就绪，请检查 DevOps 登录或发布配置")
        }
        let listing = skill(["list", release.service])
        guard listing.succeeded, let artifact = resettableArtifact(listing.stdout, branch: release.target.branch, artifactID: release.runningArtifact) else {
            return message("当前运行制品不可重制或正在构建；尚未发起重制")
        }
        let inclusion = repo(["merge-base", "--is-ancestor", release.commit, mergeHead])
        var publishHead = mergeHead
        if inclusion.exitCode == 1 && !inclusion.timedOut && inclusion.outputComplete {
            let merge = repo(["merge-tree", "--write-tree", mergeHead, release.commit], timeout: 25)
            guard let tree = output(merge)?.split(separator: "\n").first.map(String.init), hash(tree) else {
                return message("自动合并未成功，可能存在冲突；远端合并分支未改动")
            }
            guard let commit = output(repo(["commit-tree", tree, "-p", mergeHead, "-p", release.commit,
                                           "-m", "Merge \(release.source.branch) into \(release.target.branch)"])), hash(commit) else {
                return message("无法生成合并提交，远端合并分支未改动")
            }
            guard remote(targetRef) == mergeHead else { return message("远端合并分支已变化，尚未发布") }
            _ = repo(["push", "--porcelain", "origin", "\(commit):\(targetRef)"], timeout: 45)
            guard remote(targetRef) == commit else { return message("合并推送未核实，尚未发布") }
            publishHead = commit
        } else if !inclusion.succeeded {
            return message("无法比较远端合并分支与本轮提交，尚未发布")
        }
        if artifact.commit.map({ publishHead.hasPrefix($0) }) == true {
            return message("制品 #\(artifact.id) 已构建目标版本，正在复查 Pod")
        }
        guard remote(targetRef) == publishHead else { return message("发布前远端合并分支已变化，尚未重制") }
        let request = skill(["reset", release.service, artifact.id])
        guard request.succeeded, let json = (try? JSONSerialization.jsonObject(with: request.stdout)) as? [String: Any],
              json["code"] as? Int == 200 else {
            return message("制品 #\(artifact.id) 重制请求结果待核实，先回查运行状态")
        }
        return message("已提交制品 #\(artifact.id) 重制（\(publishHead.prefix(9))），正在复查 Pod")
    }
}
