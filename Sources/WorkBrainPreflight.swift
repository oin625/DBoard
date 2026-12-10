import Foundation

struct WorkBrainPreflight {
    struct Deployment: Codable, Equatable {
        let service: String
        let branch: String
        let artifact: String?
        let commit: String?
        let verified: Bool
        let detail: String

        var summary: String {
            "\(service) · \(branch) · \(detail)" + (artifact.map { " · 制品 \($0)" } ?? "")
                + (commit.map { " · \($0)" } ?? "")
        }
    }

    static func targets(_ item: DItem) -> [DemandVersion.Repository] {
        item.environmentRepositories.filter { $0.role == "integration" }
    }

    static func inspect(_ item: DItem, receipts: [WorkBrainDeliveryAction.Receipt] = []) -> [Deployment] {
        targets(item).map { target in
            let common = git(target, ["rev-parse", "--path-format=absolute", "--git-common-dir"])
            let service = common.map { URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent } ?? "未知服务"
            var artifact: String?
            var commit: String?
            func result(_ detail: String, verified: Bool = false) -> Deployment {
                Deployment(service: service, branch: target.branch, artifact: artifact, commit: commit, verified: verified, detail: detail)
            }
            guard service.range(of: #"^[a-z][a-z0-9-]{0,62}$"#, options: .regularExpression) != nil else {
                return result("无法识别登记工程")
            }
            let home = FileManager.default.homeDirectoryForCurrentUser
            let kubectl = ["/opt/homebrew/bin/kubectl", "/usr/local/bin/kubectl"].first { FileManager.default.isExecutableFile(atPath: $0) }
            guard let kubectl else { return result("本机缺少 kubectl") }
            var environment = ProcessInfo.processInfo.environment
            environment["HOME"] = home.path
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            let kubeconfig = home.appending(path: ".kube/config").path
            let podArguments = ["--kubeconfig", kubeconfig, "--context", "pre", "-n", "i0", "get", "pods", "-l", "name=\(service)", "--request-timeout=8s", "-o", "json"]
            let pods = ProcessRunner.run(kubectl, arguments: podArguments, environment: environment, timeout: 10)
            guard pods.succeeded else {
                let diagnostic = String(decoding: pods.stderr, as: UTF8.self).lowercased()
                let reason: String
                if diagnostic.contains("forbidden") || diagnostic.contains("unauthorized") { reason = "访问权限不足" }
                else if diagnostic.contains("operation not permitted") { reason = "应用进程的网络访问受限" }
                else if diagnostic.contains("no such file") || diagnostic.contains("context was not found") { reason = "本机预发配置不可用" }
                else if pods.timedOut || diagnostic.contains("timeout") || diagnostic.contains("deadline exceeded") { reason = "预发查询超时" }
                else if diagnostic.contains("no such host") { reason = "无法解析预发地址" }
                else { reason = "kubectl 退出码 \(pods.exitCode)" }
                return result("预发运行状态暂不可查 · \(reason)")
            }
            guard let running = readyArtifact(pods.stdout) else { return result("未核实到单一且全部就绪的运行制品") }
            artifact = running.id
            let script = home.appending(path: ".claude/skills/tmyc-deploy/deploy-api.sh")
            let listing = ProcessRunner.run("/bin/bash", arguments: [script.path, "list", service], environment: environment, timeout: 12)
            guard listing.succeeded, listing.outputComplete,
                  let gitRef = artifactGitRef(listing.stdout, id: running.id) else {
                return result("Pod 已就绪，制品分支和提交待核实")
            }
            guard Self.artifactStatus(listing.stdout, id: running.id).map(Self.isDeployedStatus) == true else {
                return result("制品尚未确认部署完成，现有 Pod 可能仍运行旧镜像")
            }
            guard let separator = gitRef.lastIndex(of: "/") else { return result("制品缺少 Git 提交") }
            let deployedBranch = String(gitRef[..<separator])
            let deployedCommit = String(gitRef[gitRef.index(after: separator)...])
            guard deployedBranch == target.branch, deployedCommit.range(of: #"^[0-9a-f]{7,40}$"#, options: .regularExpression) != nil else {
                return result("运行制品记录为 \(gitRef)，未匹配登记分支")
            }
            let refreshedPods = ProcessRunner.run(kubectl, arguments: podArguments, environment: environment, timeout: 10)
            guard refreshedPods.succeeded, let refreshed = readyArtifact(refreshedPods.stdout), refreshed == running,
                  readyImage(refreshedPods.stdout) != nil else {
                return result("制品记录已更新，等待对应 Pod 全部就绪")
            }
            commit = deployedCommit
            let sources = item.executionRepositories.filter {
                git($0, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common
                    && git($0, ["branch", "--show-current"]) == $0.branch
            }
            var heads = Set(sources.compactMap { git($0, ["rev-parse", "--verify", "HEAD^{commit}"]) })
            if let receipt = receipts.reversed().first(where: { receipt in
                guard let checkout = receipt.checkout, receipt.commit != nil else { return false }
                return git(.init(path: checkout, branch: ""), ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common
            }), let requiredCommit = receipt.commit {
                heads.insert(requiredCommit)
            }
            guard !heads.isEmpty else { return result("Pod 已就绪，缺少本轮需求提交证据") }
            if git(target, ["rev-parse", "--verify", "\(deployedCommit)^{commit}"]) == nil,
               git(target, ["check-ref-format", "refs/heads/\(target.branch)"]) != nil {
                _ = ProcessRunner.run("/usr/bin/git", arguments: ["-C", target.path, "fetch", "--no-tags", "--no-write-fetch-head",
                    "--refmap=", "origin", "refs/heads/\(target.branch)"],
                    environment: ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { _, value in value }, timeout: 12)
            }
            guard git(target, ["rev-parse", "--verify", "\(deployedCommit)^{commit}"]) != nil else {
                return result("Pod 已就绪，本机缺少制品提交对象，当前需求部署待核实")
            }
            let checks = heads.sorted().map { ancestor in
                (ancestor, WorkBrainDeliveryStatus.contains(ancestor, in: deployedCommit, repository: target.path))
            }
            if let missing = checks.first(where: { $0.1 == false }) {
                return result("当前需求提交 \(missing.0.prefix(9)) 未部署 · 运行制品缺少该提交")
            }
            guard checks.allSatisfy({ $0.1 == true }) else {
                return result("Pod 已就绪，当前需求部署待核实 · 无法比较 Git 提交")
            }
            return result("当前需求已部署，Pod 已就绪", verified: true)
        }
    }

    static func resettableArtifact(_ data: Data, branch: String, artifactID: String? = nil) -> (id: String, commit: String?)? {
        guard let response = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              response["code"] as? Int == 200,
              let payload = response["data"] as? [String: Any], let goods = payload["goods"] as? [[String: Any]] else { return nil }
        let matching: [(id: String, commit: String?)] = goods.compactMap { item in
            guard let id = item["goods_id"] as? Int, id > 0, artifactID == nil || artifactID == String(id),
                  let ref = item["git"] as? String, let slash = ref.lastIndex(of: "/"), String(ref[..<slash]) == branch,
                  let state = item["state"] as? String,
                  ["预发待验证", "允许预发环境发布", "预发验证通过"].contains(state),
                  item["state_id"] as? Int != 8 else { return nil }
            let commit = String(ref[ref.index(after: slash)...])
            return (String(id), commit.range(of: #"^[0-9a-f]{7,40}$"#, options: .regularExpression) == nil ? nil : commit)
        }
        return matching.count == 1 ? matching.first : nil
    }

    static func readyArtifact(_ data: Data) -> (id: String, branch: String)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = object["items"] as? [[String: Any]] else { return nil }
        let live = items.filter { ($0["metadata"] as? [String: Any])?["deletionTimestamp"] == nil }
        let artifacts: [(String, String)] = live.compactMap { item in
            guard let meta = item["metadata"] as? [String: Any], let labels = meta["labels"] as? [String: String],
                  let id = labels["goods_id"], Int(id) != nil, let branch = labels["branch"], !branch.isEmpty,
                  let status = item["status"] as? [String: Any], status["phase"] as? String == "Running",
                  let conditions = status["conditions"] as? [[String: Any]],
                  conditions.contains(where: { $0["type"] as? String == "Ready" && $0["status"] as? String == "True" }) else { return nil }
            return (id, branch)
        }
        guard let first = artifacts.first, artifacts.count == live.count,
              artifacts.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    static func readyImage(_ data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = object["items"] as? [[String: Any]] else { return nil }
        let live = items.filter { ($0["metadata"] as? [String: Any])?["deletionTimestamp"] == nil }
        let images = live.compactMap { item -> String? in
            let status = item["status"] as? [String: Any]
            let containers = status?["containerStatuses"] as? [[String: Any]]
            return containers?.first { $0["name"] as? String == "main" && $0["ready"] as? Bool == true }?["imageID"] as? String
        }
        guard let image = images.first, !image.isEmpty, images.count == live.count,
              images.allSatisfy({ $0 == image }) else { return nil }
        return image
    }

    static func isDeployedStatus(_ status: String) -> Bool {
        ["预发待验证", "预发验证通过"].contains(status)
    }

    static func artifactStatus(_ data: Data, id: String) -> String? {
        artifactRecord(data, id: id)?["state"] as? String
    }

    static func artifactGitRef(_ data: Data, id: String) -> String? {
        artifactRecord(data, id: id)?["git"] as? String
    }

    private static func artifactRecord(_ data: Data, id: String) -> [String: Any]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], root["code"] as? Int == 200,
              let payload = root["data"] as? [String: Any], let goods = payload["goods"] as? [[String: Any]] else { return nil }
        return goods.first { ($0["goods_id"] as? Int).map(String.init) == id }
    }

    static func git(_ repository: DemandVersion.Repository, _ args: [String]) -> String? {
        guard repository.path.hasPrefix("/") else { return nil }
        let result = ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path] + args, timeout: 3)
        return result.succeeded && result.outputComplete ? String(decoding: result.stdout, as: UTF8.self).trimmed : nil
    }
}
