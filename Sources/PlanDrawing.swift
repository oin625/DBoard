import Foundation
import CryptoKit
import ImageIO

enum PlanDrawing {
    static let saved = Notification.Name("DBoardPlanDrawingSaved")

    static func parts(_ markdown: String) -> [(text: String, drawing: String?)] {
        var blocks: [(String, String?)] = []
        var lines: [String] = []
        func flush() {
            for part in lines.joined(separator: "\n").components(separatedBy: "\n\n") where !part.trimmed.isEmpty {
                blocks.append((part, nil))
            }
            lines.removeAll()
        }
        for (line, path) in DemandDeliveryDocumentVerification.imageLines(markdown) {
            if let path, path.hasPrefix("/"), path.lowercased().hasSuffix(".excalidraw") {
                flush()
                blocks.append(("", path))
            } else { lines.append(line) }
        }
        flush()
        return blocks
    }

    static func root(cache: URL, id: String) -> URL {
        cache.deletingLastPathComponent().appendingPathComponent("dboard-artifacts").appendingPathComponent(id)
    }

    static func source(_ path: String, root: URL) throws -> Data {
        let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard path.hasPrefix("/"), ExcalidrawDocument.handles(file),
              file.path.hasPrefix(root.standardizedFileURL.resolvingSymlinksInPath().path + "/"),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw DemandDeliveryError.message("请检查本需求目录内的图源：\(file.lastPathComponent)")
        }
        let data = try Data(contentsOf: file)
        _ = try ExcalidrawDocument.parse(data)
        return data
    }

    static func revision(_ markdown: String, root: URL) throws -> String {
        let paths = Set(parts(markdown).compactMap(\.drawing))
        return try paths.sorted().map { path in
            Data(SHA256.hash(data: try source(path, root: root))).base64EncodedString()
        }.joined()
    }

    static func render(_ source: Data, preview: Bool) throws -> Data {
        var env = ProcessInfo.processInfo.environment
        let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        env["PATH"] = "\(bin.path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let result = ProcessRunner.run(bin.appendingPathComponent("excalidraw").path,
            arguments: ["render", "-", "--format", "png", "--out", "-"] +
                (preview ? ["--max-width", "1800", "--max-height", "2400"] : []),
            environment: env, standardInput: source, stdoutLimit: 32 * 1024 * 1024)
        guard result.succeeded, let image = CGImageSourceCreateWithData(result.stdout as CFData, nil),
              CGImageSourceGetStatus(image) == .statusComplete else {
            throw DemandDeliveryError.message("绘图渲染失败，请检查图源和本机 Excalidraw CLI 后重试。")
        }
        return result.stdout
    }

    static func withUpload<T>(_ file: URL, root: URL, upload: (URL) throws -> T) throws -> T {
        guard ExcalidrawDocument.handles(file) else { return try upload(file) }
        let png = try render(source(file.path, root: root), preview: false)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("drawing.png")
        try png.write(to: target)
        return try upload(target)
    }
}
