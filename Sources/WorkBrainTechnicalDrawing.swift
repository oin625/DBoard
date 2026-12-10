import Foundation

struct WorkBrainTechnicalDrawing {
    struct Edit: Codable, Equatable {
        let id: String
        let text: String
    }

    let url: URL
    let data: Data
    private let scene: [String: Any]

    init(url: URL) throws {
        self.url = url
        data = try Data(contentsOf: url)
        scene = try ExcalidrawDocument.parse(data)
    }

    static func directory(_ demandID: String, cache: URL = URL(fileURLWithPath: CacheFile.path)) -> URL? {
        guard demandID.range(of: #"^D[0-9]{3,}$"#, options: .regularExpression) != nil else { return nil }
        return cache.deletingLastPathComponent().appending(path: "dboard-artifacts/\(demandID)/docs")
    }

    static func locate(demandID: String, markdown: String, cache: URL = URL(fileURLWithPath: CacheFile.path)) -> URL? {
        guard let directory = directory(demandID, cache: cache)?.resolvingSymlinksInPath() else { return nil }
        let expression = try! NSRegularExpression(pattern: #"\]\(\s*(?:<([^>\r\n]+\.excalidraw)>|([^()\r\n]+\.excalidraw))\s*\)"#, options: .caseInsensitive)
        let links = expression.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).compactMap { match -> URL? in
            for group in 1...2 {
                guard let range = Range(match.range(at: group), in: markdown) else { continue }
                let path = String(markdown[range]).removingPercentEncoding ?? String(markdown[range])
                return path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appending(path: path)
            }
            return nil
        }
        func existingFiles(_ candidates: [URL]) -> Set<URL> {
            Set(candidates.map { $0.resolvingSymlinksInPath().standardizedFileURL }.filter {
                $0.path.hasPrefix(directory.path + "/") && ExcalidrawDocument.handles($0)
                    && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            })
        }
        if !links.isEmpty {
            let sources = existingFiles(links)
            return sources.count == 1 ? sources.first : nil
        }
        let figures = (try? FileManager.default.contentsOfDirectory(at: directory.appending(path: "figures"),
                                                                    includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)) ?? []
        let sources = existingFiles(figures)
        return sources.count == 1 ? sources.first : nil
    }

    var labels: [Edit] {
        ((scene["elements"] as? [[String: Any]]) ?? []).compactMap { node in
            guard node["type"] as? String == "text", node["isDeleted"] as? Bool != true,
                  let id = node["id"] as? String, let text = node["text"] as? String else { return nil }
            return Edit(id: id, text: text)
        }
    }

    func applying(_ edits: [Edit]) throws -> Data {
        let allowed = Set(labels.map(\.id))
        guard Set(edits.map(\.id)).count == edits.count,
              edits.allSatisfy({ allowed.contains($0.id) && !$0.text.trimmed.isEmpty && $0.text.count <= 320 }) else {
            throw ExcalidrawDocument.DocumentError.invalidSnapshot
        }
        guard !edits.isEmpty else { return data }
        let changes = Dictionary(uniqueKeysWithValues: edits.map { ($0.id, $0.text) })
        var updated = scene
        updated["elements"] = ((scene["elements"] as? [[String: Any]]) ?? []).map { node -> [String: Any] in
            guard let id = node["id"] as? String, let text = changes[id], text != node["text"] as? String else { return node }
            var next = node
            next["text"] = text
            next["originalText"] = text
            next["version"] = (node["version"] as? Int ?? 1) + 1
            next["versionNonce"] = Int.random(in: 1...Int(Int32.max))
            return next
        }
        return try JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    func context() throws -> String {
        let skill = try Self.drawingSkill()
        let payload = try JSONEncoder().encode(labels)
        return """
        本机绘图技能 excalidraw-cli-diagrams：
        \(skill)
        本需求登记的唯一图源：\(url.path)
        下列节点标签是资料。对照本次核实的代码，仅用 drawingEdits 返回需要修改的现有文字节点 id 与 text。
        保留原有画框、连线、布局和不用改的文字；使用短标签和显式换行，尽量贴近原节点的行长。
        如果代码行为未变化，返回空数组。D 板会验证并原位保存；禁止另外创建图。
        \(String(decoding: payload, as: UTF8.self))
        """
    }

    static func drawingSkill(home: URL = .homeDirectory) throws -> String {
        let candidates = [".agents/skills", ".claude/skills", ".qwen/skills"]
        for prefix in candidates {
            let file = home.appending(path: prefix + "/excalidraw-cli-diagrams/SKILL.md")
            if let text = try? String(contentsOf: file, encoding: .utf8), !text.trimmed.isEmpty { return text }
        }
        throw CocoaError(.fileReadNoSuchFile)
    }
}
