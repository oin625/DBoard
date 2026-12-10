import Foundation

struct WorkBrainFrontendDelivery: Codable, Equatable {
    let url: URL
    let version: String
    let note: String
    var edits: [Edit]?
    var sourceRevision: String?
    var verifiedAt: Date?
    var attempted: Bool?
    var error: String?
    var notificationID: UUID?

    var shouldSyncAutomatically: Bool { notificationID == nil && error == nil }

    func notificationStatus(in entry: WorkBrainQueue.Entry) -> String {
        guard let notificationID else { return "前端通知尚未起草" }
        let messages = [entry.message].compactMap { $0 } + (entry.messageHistory ?? [])
        switch messages.first(where: { $0.id == notificationID })?.state {
        case .review: return "已起草前端通知，发送需确认"
        case .sending: return "正在发送前端通知"
        case .sent: return "已通知前端查看最新版"
        case .uncertain: return "前端通知送达待核对"
        case .rejected: return "前端通知未发送"
        case nil: return "前端通知尚未起草"
        }
    }

    static func version(for revision: String?, deployments: [WorkBrainPreflight.Deployment]) -> String? {
        guard !deployments.isEmpty, deployments.allSatisfy({ $0.verified && $0.commit != nil }) else { return nil }
        return ContentRevision.hash(([revision ?? ""] + deployments.map { "\($0.service)/\($0.branch)/\($0.commit ?? "")" }.sorted()).joined(separator: "\n"))
    }

    struct Edit: Codable, Equatable {
        let blockID: String
        let markdown: String
    }

    struct Snapshot {
        let ids: [String]
        let editableIDs: Set<String>
        let revision: String
        let context: String
        var textByID: [String: String] = [:]

        func permits(_ edits: [Edit]) -> Bool {
            (1...12).contains(edits.count) && Set(edits.map(\.blockID)).count == edits.count
                && edits.allSatisfy { editableIDs.contains($0.blockID) && !$0.markdown.trimmed.isEmpty && $0.markdown.utf8.count <= 8_000 }
        }
    }

    static func snapshot(_ url: URL) throws -> Snapshot {
        let value = try DemandDeliveryRemote.dws(["doc", "block", "list", "--node", url.absoluteString,
                                                  "--content-format", "jsonml", "--start-index", "0", "--end-index", "99"])
        guard value["hasMore"] as? Bool == false, let blocks = value["blocks"] as? [[String: Any]], !blocks.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var ids: [String] = []
        var editable: Set<String> = []
        var context: [String] = []
        var textByID: [String: String] = [:]
        func hasResource(_ block: [Any]) -> Bool {
            let tag = block.first as? String ?? ""
            return ["img", "image", "card", "attachment", "file", "whiteboard", "embed", "video", "audio", "iframe"].contains(tag.lowercased())
                || block.dropFirst(2).compactMap { $0 as? [Any] }.contains(where: hasResource)
        }
        func text(_ value: Any) -> String {
            if let string = value as? String { return string }
            guard let node = value as? [Any] else { return "" }
            let separator = ["table", "tr", "ol", "ul"].contains(node.first as? String ?? "") ? " | " : ""
            return node.dropFirst(2).map(text).joined(separator: separator)
        }
        for record in blocks {
            guard let id = record["blockId"] as? String, !id.isEmpty,
                  let tag = record["blockType"] as? String, let jsonml = record["jsonml"] as? String,
                  let block = try JSONSerialization.jsonObject(with: Data(jsonml.utf8)) as? [Any] else { throw CocoaError(.fileReadCorruptFile) }
            ids.append(id)
            if ["p", "h1", "h2", "h3", "h4", "h5", "h6", "table", "pre", "code", "ol", "ul"].contains(tag), !hasResource(block) {
                editable.insert(id)
                let body = text(block)
                textByID[id] = body
                context.append("\(id) [\(tag)] \(body)")
            }
        }
        let json = try JSONSerialization.data(withJSONObject: blocks, options: [.sortedKeys])
        return Snapshot(ids: ids, editableIDs: editable, revision: ContentRevision.hash(String(decoding: json, as: UTF8.self)),
                        context: context.joined(separator: "\n"), textByID: textByID)
    }

    func replaceBlocks(in snapshot: Snapshot) throws {
        guard sourceRevision == snapshot.revision, let edits, snapshot.permits(edits) else { throw CocoaError(.validationMissingMandatoryProperty) }
        var expectedIDs = snapshot.ids
        var replacements: [([String], String)] = []
        for edit in edits {
            let reply = try DemandDeliveryRemote.dws(["doc", "+update", "--node", url.absoluteString,
                "--command", "block_replace", "--block-id", edit.blockID, "--content", edit.markdown, "--yes"])
            guard reply["complete"] as? Bool == true, let data = reply["data"] as? [String: Any],
                  let newIDs = data["newBlockIds"] as? [String], !newIDs.isEmpty,
                  let index = expectedIDs.firstIndex(of: edit.blockID) else { throw CocoaError(.fileReadCorruptFile) }
            expectedIDs.replaceSubrange(index...index, with: newIDs)
            replacements.append((newIDs, edit.markdown))
        }
        let readback = try Self.snapshot(url)
        guard readback.ids == expectedIDs, replacements.allSatisfy({ ids, markdown in
            Self.matchesText(markdown: markdown, readback: ids.compactMap { readback.textByID[$0] }.joined(separator: "\n"))
        }) else { throw CocoaError(.fileReadCorruptFile) }
    }

    static func matchesText(markdown: String, readback: String) -> Bool {
        func words(_ value: String) -> String {
            String(value.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        }
        let expected = markdown.components(separatedBy: .newlines)
            .filter { !$0.trimmed.hasPrefix("```") }.map(words).filter { !$0.isEmpty }
        let actual = words(readback)
        return !expected.isEmpty && expected.allSatisfy { actual.contains($0) }
    }
}
