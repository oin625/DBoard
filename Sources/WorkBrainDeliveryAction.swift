import Foundation

struct WorkBrainDeliveryAction: Codable, Equatable {
    enum Kind: String, Codable { case commitAndPush, verifyPreflight }
    let kind: Kind
    var checkout: String?
    var files: [String]?
    var message: String?

    struct Receipt: Codable, Equatable {
        let detail: String
        let succeeded: Bool
        var commit: String?
        var checkout: String?
    }

    func commitAndPush(in workspace: WorkBrainWorkspace) -> Receipt {
        guard kind == .commitAndPush, let checkout,
              let target = workspace.checkouts.first(where: { $0.url.path == checkout }),
              let files, Set(files).count == files.count, files.count <= 100,
              files.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..") && !$0.contains("\0") }) else {
            return Receipt(detail: "提交请求缺少登记工作树或明确的文件范围", succeeded: false)
        }
        let branch = "refs/heads/" + target.source.branch
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        func git(_ arguments: [String], timeout: TimeInterval = 10) -> CommandResult {
            ProcessRunner.run("/usr/bin/git", arguments: ["-C", target.url.path, "--literal-pathspecs"] + arguments,
                              environment: environment, timeout: timeout)
        }
        func text(_ result: CommandResult) -> String? {
            result.succeeded ? String(decoding: result.stdout, as: UTF8.self).trimmed : nil
        }
        var head = text(git(["rev-parse", "--verify", "HEAD^{commit}"]))
        func failure(_ detail: String) -> Receipt {
            Receipt(detail: detail, succeeded: false, commit: head, checkout: checkout)
        }
        func remoteHead() -> String? {
            guard let output = text(git(["ls-remote", "--exit-code", "origin", branch], timeout: 15)) else { return nil }
            let fields = output.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2, fields[1] == branch else { return nil }
            return String(fields[0])
        }
        guard let initial = head, let remote = remoteHead(),
              git(["merge-base", "--is-ancestor", remote, initial]).succeeded else {
            return failure("远端开发分支无法核实或已分叉，提交与推送暂停")
        }
        let status = git(["status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all"])
        guard status.succeeded else { return failure("无法核对隔离工作树状态") }
        let records = String(decoding: status.stdout, as: UTF8.self).split(separator: "\0")
        let paths = Set(records.map { String($0.dropFirst(3)) })
        guard paths == Set(files) else { return failure("工作树变化与已核对文件清单不一致") }
        if !files.isEmpty {
            guard let message, !message.trimmed.isEmpty, message.utf8.count <= 512,
                  git(["diff", "--check", "HEAD", "--"] + files).succeeded,
                  git(["add", "--"] + files).succeeded,
                  git(["diff", "--cached", "--check"]).succeeded,
                  git(["commit", "--only", "-m", message, "--"] + files, timeout: 30).succeeded,
                  let committed = text(git(["rev-parse", "--verify", "HEAD^{commit}"])) else {
                return failure("提交检查或 Git 提交失败，保留隔离工作树供核对")
            }
            head = committed
        }
        guard let commit = head else { return failure("未取得本地提交") }
        if remote != commit {
            _ = git(["push", "--porcelain", "origin", "\(commit):\(branch)"], timeout: 45)
            guard remoteHead() == commit else { return failure("本地提交 \(commit.prefix(9)) 已存在，远端推送尚未核实") }
        }
        return Receipt(detail: "已核实远端 \(target.source.branch) 指向 \(commit.prefix(9))", succeeded: true,
                       commit: commit, checkout: checkout)
    }
}
