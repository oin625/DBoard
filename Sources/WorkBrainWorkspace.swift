import CryptoKit
import Foundation

struct WorkBrainWorkspace {
    struct Checkout {
        let source: DemandVersion.Repository
        let url: URL
    }

    let directory: URL
    let checkouts: [Checkout]
    var sessionKey: String { ([directory.path] + checkouts.map { $0.url.path }).joined(separator: "\n") }

    static func prepare(_ input: WorkBrainInput, codeRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: "work/code")) throws -> Self {
        guard input.demandID.range(of: #"^D[0-9]{3,}$"#, options: .regularExpression) != nil else {
            throw WorkBrainRuntime.Failure.malformed
        }
        let root = codeRoot.resolvingSymlinksInPath()
        let directory = root.appending(path: "worktrees/work-brain/\(input.demandID)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard directory.resolvingSymlinksInPath().path == directory.path else { throw WorkBrainRuntime.Failure.rejected }
        var checkouts: [Checkout] = []
        for source in input.repositories where source.role == nil || source.role == "development" {
            let repo = URL(fileURLWithPath: source.path).resolvingSymlinksInPath()
            guard source.path.hasPrefix("/"), repo.path.hasPrefix(root.path + "/"),
                  let top = git(repo, ["rev-parse", "--show-toplevel"]),
                  URL(fileURLWithPath: top).resolvingSymlinksInPath().path == repo.path,
                  let common = git(repo, ["rev-parse", "--path-format=absolute", "--git-common-dir"]),
                  let base = git(repo, ["rev-parse", "--verify", "refs/heads/\(source.branch)^{commit}"]) else {
                throw WorkBrainRuntime.Failure.workspace(source.path, source.branch)
            }
            let digest = SHA256.hash(data: Data((common + "\n" + source.branch + "\n" + base).utf8))
                .prefix(8).map { String(format: "%02x", $0) }.joined()
            let checkout = directory.appending(path: repo.lastPathComponent + "-" + digest)
            if checkouts.contains(where: { $0.url == checkout }) { continue }
            if !FileManager.default.fileExists(atPath: checkout.path) {
                guard git(repo, ["-c", "core.hooksPath=/dev/null", "worktree", "add", "--detach", checkout.path, base], timeout: 30) != nil else {
                    throw WorkBrainRuntime.Failure.workspace(source.path, source.branch)
                }
            }
            guard checkout.resolvingSymlinksInPath().path == checkout.path,
                  let checkoutTop = git(checkout, ["rev-parse", "--show-toplevel"]),
                  URL(fileURLWithPath: checkoutTop).resolvingSymlinksInPath().path == checkout.path,
                  git(checkout, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) == common,
                  git(checkout, ["merge-base", "--is-ancestor", base, "HEAD"]) != nil,
                  git(checkout, ["branch", "--show-current"]) == "" else {
                throw WorkBrainRuntime.Failure.workspace(source.path, source.branch)
            }
            checkouts.append(.init(source: source, url: checkout))
        }
        return Self(directory: directory, checkouts: checkouts)
    }

    func changes() -> [WorkBrainCodeChanges] {
        checkouts.compactMap { checkout in
            guard let status = Self.git(checkout.url, ["--no-optional-locks", "status", "--porcelain=v1", "--untracked-files=normal"]), !status.isEmpty else { return nil }
            return WorkBrainCodeChanges(path: checkout.url.path, files: String(status.prefix(4_096)))
        }
    }

    private static func git(_ directory: URL, _ arguments: [String], timeout: TimeInterval = 4) -> String? {
        let result = ProcessRunner.run("/usr/bin/git", arguments: ["-C", directory.path] + arguments, timeout: timeout)
        return result.succeeded && result.outputComplete ? String(decoding: result.stdout, as: UTF8.self).trimmed : nil
    }
}

struct WorkBrainCodeChanges: Codable, Equatable {
    let path: String
    let files: String
}
