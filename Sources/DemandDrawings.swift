import Foundation

struct DrawingDemandSource: Equatable {
    let demandID: String
    let markdown: String
    let baseDirectory: URL

    static func sources(items: [DItem], artifacts: URL) -> [Self] {
        items.map { item in
            var texts = [item.prompt, item.technicalPlan?.markdown ?? "", item.handoffNotes,
                         item.version?.background ?? ""]
            texts += item.changes.map(\.intent)
            texts += item.milestones.map { $0.content + "\n" + $0.details }
            if let handoff = item.handoff {
                texts += [handoff.sections.completed, handoff.sections.pending, handoff.sections.decisions,
                          handoff.sections.verification] + handoff.references
                texts += (handoff.resources ?? []).map(\.source)
            }
            return Self(demandID: item.id, markdown: texts.joined(separator: "\n"),
                        baseDirectory: artifacts.appendingPathComponent(item.id, isDirectory: true))
        }
    }
}

struct DrawingDemandReference: Equatable {
    let demandID: String
    let url: URL
}

/// Only explicit document links are references; mentioning a filename does not embed a drawing.
enum DemandDrawingLinks {
    private static let links = try! NSRegularExpression(
        pattern: #"!?\[[^\]\n]*\]\(\s*(?:<([^>\n]+)>|([^\s)\n]+)(?:\s+\"[^\"\n]*\")?)\s*\)"#)

    static func references(in sources: [DrawingDemandSource]) -> [DrawingDemandReference] {
        var seen = Set<String>()
        return sources.flatMap { source -> [DrawingDemandReference] in
            let text = source.markdown as NSString
            return links.matches(in: source.markdown, range: NSRange(location: 0, length: text.length)).compactMap { match in
                let range = match.range(at: match.range(at: 1).location == NSNotFound ? 2 : 1)
                let target = text.substring(with: range)
                let url: URL
                if target.lowercased().hasPrefix("file://") {
                    guard let file = URL(string: target), file.isFileURL else { return nil }
                    url = file
                } else if target.hasPrefix("/") || target.hasPrefix("~/") {
                    url = URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
                } else {
                    guard URL(string: target)?.scheme == nil else { return nil }
                    url = source.baseDirectory.appendingPathComponent(target.removingPercentEncoding ?? target)
                }
                guard ExcalidrawDocument.handles(url) else { return nil }
                let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
                guard seen.insert(source.demandID + "\0" + canonical.path).inserted else { return nil }
                return DrawingDemandReference(demandID: source.demandID, url: canonical)
            }
        }
    }
}
