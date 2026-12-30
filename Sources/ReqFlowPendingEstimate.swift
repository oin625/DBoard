import Foundation

struct ReqFlowPendingEstimate {
    struct Repository {
        let name: String
        let branch: String
        let lines: Int?
        var fetched = false
        var counted: Bool { name.caseInsensitiveCompare("audi") != .orderedSame }
    }
    enum Status {
        case notDeclared
        case awaitingServer
        case serverFailed
        case mergedUnknownBase
        case unavailable
        case ready(points: Int, codePoints: Int, multiRepoPoints: Int, lines: Int, qualifiedRepos: Int)
        var isFinal: Bool {
            switch self {
            case .notDeclared, .mergedUnknownBase: return true
            case .awaitingServer, .serverFailed, .unavailable, .ready: return false
            }
        }
        var label: String {
            switch self {
            case .ready: return "已估"
            case .awaitingServer: return "平台评分中"
            case .serverFailed: return "平台评分失败"
            case .mergedUnknownBase: return "分支已并入主干"
            case .notDeclared: return "未登记工程"
            case .unavailable: return "本机无法统计"
            }
        }
    }
    let repositories: [Repository]
    private(set) var status: Status
    var scoringInFlight = false
    private(set) var crossLanguagePoints = 0
    var authorPoints: [String: Int] = [:]
    var authorLines: [String: Int] = [:]
    var authorNames: [String: String] = [:]
    var failureReason: String?
    var missingRepos: Int { repositories.filter { $0.counted && !$0.fetched }.count }
    var points: Int? { if case .ready(let points, _, _, _, _) = status { return points } else { return nil } }
    static let excludedProject = "audi"

    init(row: ReqFlowHistoryStore.Delivery, lines: [String: Int], author: String? = nil) {
        self.init(row: row, repoLines: lines.mapValues { ReqFlowPendingGit.RepoLines(total: $0, byEmail: [:], authorNames: [:]) }, authorID: nil)
        if let author, let points { authorPoints[author] = points }
    }

    init(row: ReqFlowHistoryStore.Delivery, repoLines: [String: ReqFlowPendingGit.RepoLines], authorID: String?) {
        repositories = row.declaredProjects.map { project in
            let excluded = project.project.caseInsensitiveCompare(Self.excludedProject) == .orderedSame
            let repo = excluded ? nil : repoLines[project.project.lowercased()]
            return Repository(name: project.project, branch: project.branch,
                              lines: repo.map { repo in
                                  guard !repo.byEmail.isEmpty else { return repo.total }
                                  return repo.byEmail.reduce(0) { sum, pair in
                                      let person = Self.resolvedPerson(email: pair.key, repoLines: repoLines, authorID: authorID, authorName: row.authorName)
                                      return person == ReqFlowWorkload.personName(row.authorName) ? sum + pair.value : sum
                                  }
                              },
                              fetched: excluded || repo != nil)
        }
        for (project, repo) in repoLines {
            for (email, name) in repo.authorNames { authorNames[email] = name }
            guard project.caseInsensitiveCompare(Self.excludedProject) != .orderedSame else { continue }
            for email in repo.byEmail.keys {
                let person = Self.resolvedPerson(email: email, repoLines: repoLines, authorID: authorID, authorName: row.authorName)
                authorLines[person, default: 0] += repo.byEmail[email] ?? 0
            }
        }
        if repositories.isEmpty { status = .notDeclared; return }
        let remark = row.deliverableScoreRemark ?? ""
        scoringInFlight = remark.contains("正在评分中")
        let serverFailed = remark.contains("\"状态\":\"失败\"")
        if serverFailed, let data = remark.data(using: .utf8),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            failureReason = object["失败原因"] as? String
        }
        let counted = repositories.filter { $0.counted }
        let measured = counted.filter { $0.lines != nil }
        guard !measured.isEmpty else {
            // 本机取不到任何仓库时按 0 行给出下限（≥0 分），不再显示单独的缺仓库状态。
            if counted.isEmpty {
                status = serverFailed ? .serverFailed : .unavailable
            } else {
                status = .ready(points: 0, codePoints: 0, multiRepoPoints: 0, lines: 0, qualifiedRepos: 0)
            }
            return
        }
        let total = measured.reduce(0) { $0 + ($1.lines ?? 0) }
        let qualified = Set(measured.filter { ($0.lines ?? 0) >= 100 }.map { $0.name.lowercased() }).count
        let owner = ReqFlowWorkload.personName(row.authorName)
        let front = measured.reduce(0) { sum, repo in
            guard let data = repoLines[repo.name.lowercased()] else { return sum }
            return sum + data.frontend.reduce(0) { subtotal, pair in
                let person = Self.resolvedPerson(email: pair.key, repoLines: repoLines, authorID: authorID, authorName: row.authorName)
                return subtotal + (person == owner ? pair.value : 0)
            }
        }
        crossLanguagePoints = min(20, min(front, total - front) / 100)
        let codePoints = min(50, total / 100)
        let multiRepoPoints = qualified >= 2 ? min(20, total / 100) : 0
        status = .ready(points: codePoints + multiRepoPoints + crossLanguagePoints, codePoints: codePoints,
                        multiRepoPoints: multiRepoPoints, lines: total, qualifiedRepos: qualified)
        if !owner.isEmpty { authorPoints[owner] = points }
        if total == 0, authorLines.isEmpty { status = .mergedUnknownBase }
    }

    static func authorID(from authorName: String?) -> String? {
        guard let raw = authorName?.trimmingCharacters(in: .whitespaces) else { return nil }
        let digits = raw.prefix { $0.isNumber }
        return digits.isEmpty ? nil : String(digits)
    }

    private static func emailMatches(_ email: String, authorID: String?, authorName: String?, names: [String: String]) -> Bool {
        if let authorID, email.contains(authorID) { return true }
        let name = names[email]?.lowercased() ?? ""
        let person = ReqFlowWorkload.personName(authorName).lowercased()
        if !person.isEmpty, !name.isEmpty, name.contains(person) || person.contains(name) { return true }
        let account = email.split(separator: "@").first.map(String.init) ?? email
        if !person.isEmpty, Self.pinyinMatches(account: account, person: person) { return true }
        if !person.isEmpty, !name.isEmpty, Self.pinyinMatches(account: name, person: person) { return true }
        // 昵称缩写：git 署名 dumm ↔ 杜明明（du + mingming 首字母 mm）。
        if !person.isEmpty, Self.abbreviationMatches(name, person: person) { return true }
        if !person.isEmpty, Self.abbreviationMatches(account, person: person) { return true }
        return false
    }

    /// 姓氏全拼 + 名字各字首字母（或反向）的昵称，如 dumm=杜明明、zzh=周子涵。
    /// 至少 4 个字母才认，避免 zc 之类短账号误撞。
    static func abbreviationMatches(_ account: String, person: String) -> Bool {
        let letters = account.lowercased().filter { $0.isLetter && $0.isASCII }
        guard letters.count >= 4 else { return false }
        let syllables = person.applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased().split(separator: " ").map(String.init) ?? []
        guard syllables.count >= 3 else { return false }
        let surname = syllables[0]
        let givenInitials = syllables.dropFirst().map { String($0.prefix(1)) }.joined()
        let given = syllables.dropFirst().joined()
        let surnameInitial = String(surname.prefix(1))
        return [surname + givenInitials, givenInitials + surname,
                given + surnameInitial, surnameInitial + given].contains(letters)
    }

    private static func pinyinMatches(account: String, person: String) -> Bool {
        let accountLetters = String(account.prefix { $0.isLetter })
        let accountInitials = account.filter { $0.isLetter || $0.isNumber }
        let transformed = person.applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased().replacingOccurrences(of: " ", with: "") ?? ""
        guard transformed.count >= 5 else { return false }
        if accountLetters.count >= 4, accountLetters.hasPrefix(transformed) || transformed.hasPrefix(accountLetters) { return true }
        let syllables = person.applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased().split(separator: " ").map(String.init) ?? []
        if syllables.count >= 2 {
            let surname = syllables[0]
            let given = syllables.dropFirst().joined()
            for candidate in [given + surname, surname + given] {
                if accountLetters.count >= 4, accountLetters.hasPrefix(candidate) || candidate.hasPrefix(accountLetters) { return true }
            }
            let initials = syllables.map { String($0.prefix(1)) }.joined()
            let initialsReordered = syllables.dropFirst().map { String($0.prefix(1)) }.joined() + String(surname.prefix(1))
            for candidate in [initials, initialsReordered] where candidate.count >= 3 {
                if accountInitials.hasPrefix(candidate) { return true }
            }
        }
        return false
    }

    static func resolvedPerson(email: String, repoLines: [String: ReqFlowPendingGit.RepoLines],
                               authorID: String?, authorName: String?) -> String {
        for repo in repoLines.values {
            if emailMatches(email, authorID: authorID, authorName: authorName, names: repo.authorNames) {
                let person = ReqFlowWorkload.personName(authorName)
                if !person.isEmpty { return person }
            }
        }
        for repo in repoLines.values {
            if let name = repo.authorNames[email] {
                let person = ReqFlowWorkload.personName(name)
                if !person.isEmpty { return person }
            }
        }
        return email.split(separator: "@").first.map(String.init) ?? email
    }

    static func addedLines(numstat: String, authorEmails: Set<String>,
                           blameAuthors: (_ file: String) -> [Int: String]) -> Int? {
        let singleAuthor = authorEmails.count == 1
        var total = 0
        var needsAttribution = false
        for line in numstat.split(separator: "\n") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 3 else { return nil }
            guard let added = Int(columns[0]) else { continue }
            let file = columns[2...].joined(separator: "\t")
            guard ReqFlowPendingGit.counted(file) else { continue }
            if singleAuthor {
                total += added
            } else {
                needsAttribution = true
                let authors = blameAuthors(file)
                total += authors.values.count { authorEmails.contains($0.lowercased()) }
            }
        }
        if needsAttribution && authorEmails.isEmpty { return nil }
        return total
    }
}

enum ReqFlowPendingGit {
    static let workspace = URL(fileURLWithPath: NSString(string: "~/work/code").expandingTildeInPath, isDirectory: true)

    static func repositoryDirectory(_ project: String) -> URL? {
        let fm = FileManager.default
        let candidates = [
            workspace.appendingPathComponent(project, isDirectory: true),
            workspace.appendingPathComponent("other", isDirectory: true).appendingPathComponent(project, isDirectory: true)
        ]
        for candidate in candidates where fm.fileExists(atPath: candidate.appendingPathComponent(".git").path) {
            return candidate
        }
        return nil
    }

    struct RepoLines {
        let total: Int
        let byEmail: [String: Int]
        let authorNames: [String: String]
        var frontend: [String: Int] = [:]
    }

    static func counted(_ file: String) -> Bool {
        let path = file.lowercased()
        let ext = (path as NSString).pathExtension
        return !["md", "markdown", "rst", "adoc", "excalidraw", "lock"].contains(ext)
            && ![".gitignore", ".gitattributes", "package-lock.json"].contains((path as NSString).lastPathComponent)
            && !path.hasSuffix(".min.js") && !path.hasSuffix(".min.css")
    }

    struct Snapshot {
        let tip: String
        let trunk: String
        let lines: RepoLines
    }

    static func addedLines(project: String, branch: String, cached: Snapshot? = nil) async -> Snapshot? {
        guard let directory = repositoryDirectory(project) else { return nil }
        return await Task.detached(priority: .utility) { () -> Snapshot? in
            guard let refs = run(directory, ["ls-remote", "origin", "refs/heads/\(branch)", "refs/heads/master", "refs/heads/main"]) else { return nil }
            var heads = [String: String]()
            for line in refs.split(separator: "\n") {
                let fields = line.split(separator: "\t")
                if fields.count == 2 { heads[String(fields[1])] = String(fields[0]) }
            }
            guard let trunk = heads["refs/heads/master"] ?? heads["refs/heads/main"],
                  ensureCommit(directory, trunk) else { return nil }
            let local = run(directory, ["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let tip = heads["refs/heads/\(branch)"] ?? deletedBranchTip(directory: directory, branch: branch, trunk: trunk) ?? local,
                  ensureCommit(directory, tip) else { return nil }
            if let cached, cached.tip == tip, cached.trunk == trunk { return cached }
            guard let lines = measure(directory: directory, trunk: trunk, tip: tip) else { return nil }
            return Snapshot(tip: tip, trunk: trunk, lines: lines)
        }.value
    }

    private static func ensureCommit(_ directory: URL, _ sha: String) -> Bool {
        if run(directory, ["cat-file", "-e", "\(sha)^{commit}"]) != nil { return true }
        guard run(directory, ["fetch", "--no-tags", "origin", sha]) != nil else { return false }
        return run(directory, ["cat-file", "-e", "\(sha)^{commit}"]) != nil
    }

    private static func deletedBranchTip(directory: URL, branch: String, trunk: String) -> String? {
        guard let merges = run(directory, ["log", "--first-parent", "--merges", "--format=%P%x09%s", "-800", trunk]) else { return nil }
        for line in merges.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 1)
            guard fields.count == 2, fields[1].hasSuffix(" from \(branch)") || fields[1].contains("'\(branch)'") else { continue }
            return fields[0].split(separator: " ").dropFirst().first.map(String.init)
        }
        return nil
    }

    static func measure(directory: URL, trunk: String, tip: String) -> RepoLines? {
        // A normal merge-base loses earlier work once the branch has been merged and synced back.
        guard let main = run(directory, ["rev-list", "--first-parent", trunk]),
              let history = run(directory, ["rev-list", "--first-parent", tip]) else { return nil }
        let spine = Set(main.split(separator: "\n").map(String.init))
        let branch = history.split(separator: "\n").map(String.init)
        guard let base = branch.first(where: spine.contains) else { return nil }
        if base == tip { return RepoLines(total: 0, byEmail: [:], authorNames: [:]) }
        guard let log = run(directory, ["log", "--format=%H%x09%P%x09%ae%x09%an", "\(base)..\(tip)"]) else { return nil }
        var parents = [String: [String]]()
        var identities = [String: (email: String, name: String)]()
        for line in log.split(separator: "\n") {
            let fields = line.components(separatedBy: "\t")
            guard fields.count == 4 else { return nil }
            parents[fields[0]] = fields[1].split(separator: " ").map(String.init)
            identities[fields[0]] = (fields[2].lowercased(), fields[3])
        }
        // A collaborator's fork shares a development commit. A side branch
        // forked directly from master must not contribute even for the same author.
        let development = Set(branch.prefix(while: { $0 != base }))
        var pending = [tip]
        var included = Set<String>()
        var names = [String: String]()
        while let sha = pending.popLast() {
            guard !spine.contains(sha), included.insert(sha).inserted,
                  let previous = parents[sha], let author = identities[sha] else { continue }
            names[author.email] = author.name
            if let first = previous.first, !spine.contains(first) { pending.append(first) }
            for side in previous.dropFirst() where !spine.contains(side) {
                var fork = side
                while !development.contains(fork), !spine.contains(fork), let parent = parents[fork]?.first {
                    fork = parent
                }
                if development.contains(fork) { pending.append(side) }
            }
        }
        let commits = included.sorted()
        var paths = Set<String>()
        for offset in stride(from: 0, to: commits.count, by: 500) {
            let batch = commits[offset..<min(offset + 500, commits.count)]
            guard let files = run(directory, ["log", "--no-walk", "--no-merges", "--format=", "--name-only", "-z"] + batch) else { return nil }
            paths.formUnion(files.split(separator: "\0").map(String.init).filter(counted))
        }
        var byEmail = [String: Int]()
        var frontend = [String: Int]()
        for file in paths {
            guard let diff = run(directory, ["--literal-pathspecs", "diff", "--no-renames", "--diff-filter=AM", "-U0", base, tip, "--", file]) else { return nil }
            let ranges = diff.split(whereSeparator: \.isNewline).compactMap(hunkRange).filter { $0.count > 0 }
            guard !ranges.isEmpty else { continue }
            guard let blame = run(directory, ["--literal-pathspecs", "blame", "--line-porcelain", tip, "--", file]) else { return nil }
            let isFrontend = ["js", "jsx", "ts", "tsx", "mjs", "cjs", "vue", "css", "scss", "sass", "less", "svelte"]
                .contains((file as NSString).pathExtension.lowercased())
            var index = 0
            for line in blame.split(whereSeparator: \.isNewline) where line.first?.isHexDigit == true {
                let parts = line.split(separator: " ", maxSplits: 3)
                guard parts.count >= 3, parts[0].count == 40, let number = Int(parts[2]) else { continue }
                while index < ranges.count && number >= ranges[index].start + ranges[index].count { index += 1 }
                if index == ranges.count { break }
                let sha = String(parts[0])
                guard number >= ranges[index].start, included.contains(sha), let author = identities[sha] else { continue }
                byEmail[author.email, default: 0] += 1
                if isFrontend { frontend[author.email, default: 0] += 1 }
            }
        }
        return RepoLines(total: byEmail.values.reduce(0, +), byEmail: byEmail, authorNames: names, frontend: frontend)
    }

    static func hunkRange(_ line: Substring) -> (start: Int, count: Int)? {
        guard line.hasPrefix("@@ ") else { return nil }
        for token in line.split(separator: " ") where token.hasPrefix("+") {
            let body = token.dropFirst()
            let parts = body.split(separator: ",")
            if let start = Int(parts[0]) {
                let count = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
                return (start, count)
            }
        }
        return nil
    }

    private static func run(_ directory: URL, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = directory
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging([
            "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0", "GIT_NO_REPLACE_OBJECTS": "1"
        ]) { _, new in new }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
