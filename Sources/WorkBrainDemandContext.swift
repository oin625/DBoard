import Foundation

struct WorkBrainDemandContext {
    private struct Response: Decodable {
        let success: Bool
        let context: String?
        let history_read_required: Bool?
        let compression_check: Compression?
        struct Compression: Decodable {
            let summary_state: String?
            let reasons: [String]?
        }
    }

    let text: String
    let frontendDocument: URL?

    static func read(_ item: DItem, cache: URL = URL(fileURLWithPath: CacheFile.path)) throws -> Self {
        let home = URL.homeDirectory
        let bundled = Bundle.main.resourceURL?.appending(path: "CLI/dboard_ai.py")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Tools/dboard_ai.py")
        let cli = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? source
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        environment["PATH"] = "\(home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        func read(_ command: String) throws -> Data {
            let result = ProcessRunner.run("/usr/bin/env", arguments: ["python3", cli.path, "--cache", cache.path, command, item.id],
                                           environment: environment, timeout: 15)
            guard result.succeeded else { throw ReadError.unavailable }
            return result.stdout
        }
        let response = try JSONDecoder().decode(Response.self, from: read("context"))
        guard response.success, let context = response.context, !context.trimmed.isEmpty else { throw ReadError.unavailable }
        let history = response.history_read_required == true ? String(decoding: try read("history"), as: UTF8.self) : "无需按规则补读"
        let compression = ([response.compression_check?.summary_state].compactMap { $0 } + (response.compression_check?.reasons ?? [])).joined(separator: "；")
        let plan = item.technicalPlan?.markdown ?? "未登记技术方案"
        return Self(text: """
        D 板技能的权威任务上下文（包含关联资料，历史内容优先让位于后续变更与实测）：
        \(context)
        D 板压缩判断：\(compression)
        D 板按规则补读的历史：\(history)
        D 板当前技术方案：\(plan)
        文档地址、图源和合并分支以这份任务上下文及实际证据为准。已经关联的前端在线文档沿用同一链接；本轮没有远端文档写回能力时明确记录待同步，不能声称已更新。
        """, frontendDocument: frontendDocument(in: context))
    }

    static func frontendDocument(in context: String) -> URL? {
        let expression = #/https:\/\/alidocs\.dingtalk\.com\/i\/nodes\/([A-Za-z0-9]+)/#
        let nodes = Set(context.split(separator: "\n").filter { $0.contains("前端在线文档") }.flatMap { line in
            line.matches(of: expression).map { String($0.1) }
        })
        guard nodes.count == 1, let node = nodes.first else { return nil }
        return URL(string: "https://alidocs.dingtalk.com/i/nodes/" + node)
    }

    enum ReadError: Error { case unavailable }
}
