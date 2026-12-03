import Foundation

/// Compare a Dingtalk Markdown round trip without discarding technical punctuation.
/// Export may escape prose punctuation and resize table rulers; code remains literal.
enum DemandDeliveryDocumentVerification {
    static func matches(actual: String, expected: String) -> Bool {
        let expected = canonical(expected, expected: true)
        return !expected.isEmpty && (canonical(actual) == expected || canonical(actual, decodeTableCode: true) == expected)
    }

    static func imageTarget(_ line: String) -> String? {
        let pattern = #"^!\[[^\]]*\]\((?:<([^>]+)>|([^\s)]+))(?:\s+\"[^\"]*\")?\)$"#
        let text = line.trimmed
        guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: text,
            range: NSRange(text.startIndex..., in: text)) else { return nil }
        return [1, 2].compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }.first
    }

    static func replacingImages(in markdown: String, with targets: [String: String]) -> String {
        mapImages(in: markdown) { targets[$0] }
    }

    static func mapImages(in markdown: String, transform: (String) -> String?) -> String {
        var fence: Character?
        return markdown.components(separatedBy: "\n").map { line in
            let trimmed = line.trimmed
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if fence == nil { fence = trimmed.first }
                else if fence == trimmed.first && trimmed.allSatisfy({ $0 == fence }) { fence = nil }
                return line
            }
            guard fence == nil, let target = imageTarget(line), let replacement = transform(target) else { return line }
            return "![](\(replacement))"
        }.joined(separator: "\n")
    }

    static func imageIdentity(_ target: String) -> String {
        guard let url = URL(string: target), url.scheme == "https",
              url.host?.hasPrefix("alidocs2.oss-") == true, url.host?.hasSuffix(".aliyuncs.com") == true,
              url.path.hasPrefix("/res/"), url.deletingLastPathComponent().lastPathComponent == "img",
              let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return target }
        return "dingtalk-image:" + id.uuidString.lowercased()
    }

    private static func canonical(_ markdown: String, expected: Bool = false, decodeTableCode: Bool = false) -> String {
        let punctuation = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")
        var result = ""
        var fence: String?
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmed
            if let marker = fence {
                if line.hasPrefix(marker), line.dropFirst(marker.count).allSatisfy(\.isWhitespace) {
                    result += marker + "\n"
                    fence = nil
                } else {
                    result += line + "\n"
                }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                let character = line.first!
                let marker = String(line.prefix(while: { $0 == character }))
                fence = marker
                result += "\n" + line + "\n"
                continue
            }
            // A Markdown table ruler has no document content.
            if line.range(of: #"^\|(?:\s*:?-+:?\s*\|)+$"#, options: .regularExpression) != nil { continue }

            if let target = imageTarget(line) {
                let identity = !expected && target.hasPrefix("dingtalk-image:") ? "invalid:" + target : imageIdentity(target)
                result += "\n![](\(identity))\n"
                continue
            }
            let unwrappedLinks = line.replacingOccurrences(of: #"\]\(<([^>]+)>\)"#, with: "]($1)", options: .regularExpression)
            let characters = Array(unwrappedLinks)
            var index = 0
            var inlineDelimiter = 0
            while index < characters.count {
                let character = characters[index]
                if character == "`" {
                    var end = index + 1
                    while end < characters.count && characters[end] == "`" { end += 1 }
                    let count = end - index
                    if inlineDelimiter == 0 { inlineDelimiter = count }
                    else if inlineDelimiter == count { inlineDelimiter = 0 }
                    result += String(repeating: "`", count: count)
                    index = end
                    continue
                }
                if inlineDelimiter == 0 && character == "\\" && index + 1 < characters.count,
                   punctuation.contains(characters[index + 1]) {
                    result.append(characters[index + 1])
                    index += 2
                    continue
                }
                if decodeTableCode && line.hasPrefix("|") && inlineDelimiter != 0 && character == "&" {
                    let remaining = characters[index...]
                    if let entity = [("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")].first(where: { remaining.starts(with: $0.0) }) {
                        result += entity.1
                        index += entity.0.count
                        continue
                    }
                }
                if inlineDelimiter != 0 || !character.isWhitespace { result.append(character) }
                index += 1
            }
        }
        return result
    }
}
