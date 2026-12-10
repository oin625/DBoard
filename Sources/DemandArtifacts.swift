import SwiftUI
import AppKit

enum DemandArtifactsCLI {
    private struct Response: Decodable {
        let success: Bool
        let artifacts: Directory?
        let error: Failure?
        struct Directory: Decodable { let directory: String }
        struct Failure: Decodable { let message: String }
    }

    /// Directory preparation is explicit and runs off the UI thread; rendering never scans files.
    static func prepare(cache: URL, id: String, archiveRevision: String? = nil) throws -> URL {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("CLI/dboard_ai.py")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tools/dboard_ai.py")
        let cli = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? source
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let snapshot = archiveRevision.map { ["--archive-revision", $0] } ?? []
        let result = ProcessRunner.run("/usr/bin/env",
            arguments: ["python3", cli.path, "--cache", cache.path] + snapshot + ["artifacts", "prepare", id],
            environment: environment, timeout: 15)
        guard result.outputComplete, !result.timedOut else {
            throw failure("过程文件目录暂时无法准备，请重试。")
        }
        let response = try JSONDecoder().decode(Response.self, from: result.stdout)
        guard result.succeeded, response.success, let directory = response.artifacts?.directory,
              directory.hasPrefix("/") else {
            throw failure(response.error?.message ?? "过程文件目录准备失败，请重试。")
        }
        return URL(fileURLWithPath: directory, isDirectory: true)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "DemandArtifacts", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

struct DemandWorktreesSection: View {
    let item: DItem
    var cacheURL = URL(fileURLWithPath: CacheFile.path)
    var archiveRevision: String? = nil
    @EnvironmentObject private var vm: DBoardViewModel
    @State private var preparing = false
    @State private var migration: Migration?
    @State private var summary: DemandWorktreeSummary?
    @State private var showingWorktrees = false
    @State private var refresh = 0

    private struct Migration: Decodable {
        let summary: String
        let details: String
    }
    private struct MigrationFile: Decodable { let records: [Migration] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("工作树", systemImage: "arrow.triangle.branch").dboardFont(size: 12, weight: .medium)
                Text(summaryText).dboardFont(size: 11)
                    .foregroundStyle(summary?.error == nil ? Color.secondary : .orange)
                Spacer(minLength: 0)
                Button("打开过程文件", systemImage: "folder") { open() }
                    .controlSize(.small).fixedSize()
                    .disabled(preparing)
                    .accessibilityIdentifier("artifacts-open-" + item.id)
                if preparing { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
                Button(item.status == .completed ? "清理工作树" : "查看／登记") { showingWorktrees = true }
                    .controlSize(.small).fixedSize().accessibilityIdentifier("worktrees-open-" + item.id)
            }
            if let migration {
                DisclosureGroup(migration.summary) {
                    Text(migration.details).dboardFont(size: 12).textSelection(.enabled)
                        .padding(.top, 4)
                }.dboardFont(size: 11).foregroundStyle(.secondary)
            }
        }
        .task(id: item.id + String(refresh)) {
            summary = await Task.detached(priority: .utility) {
                do { return try DemandWorktreeCLI.run(cache: cacheURL, mode: "summary", id: item.id).summary }
                catch { return DemandWorktreeSummary(error: error.localizedDescription) }
            }.value
        }
        .sheet(isPresented: $showingWorktrees, onDismiss: { refresh += 1 }) {
            DemandWorktreesManager(item: item, cacheURL: cacheURL)
        }
        .task(id: cacheURL.path + item.id) {
            let url = cacheURL.deletingLastPathComponent().appendingPathComponent("dboard-artifacts")
                .appendingPathComponent(item.id).appendingPathComponent("docs/file-migrations.json")
            migration = await Task.detached(priority: .utility) {
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_000_000,
                      let data = try? Data(contentsOf: url),
                      let record = try? JSONDecoder().decode(MigrationFile.self, from: data) else { return nil as Migration? }
                return record.records.last
            }.value
        }
    }

    private var summaryText: String {
        guard let summary else { return "读取中" }
        if summary.error != nil { return "台账待核对" }
        let registered = summary.registered ?? 0
        return registered == 0 ? "尚未登记" : "登记 \(registered) 个 · 已清理 \(summary.removed ?? 0) 个"
    }

    private func open() {
        guard !preparing else { return }
        preparing = true
        let cache = cacheURL
        let id = item.id
        let snapshot = archiveRevision
        Task { @MainActor in
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try DemandArtifactsCLI.prepare(cache: cache, id: id, archiveRevision: snapshot) }
            }.value
            preparing = false
            switch outcome {
            case .success(let directory):
                if !NSWorkspace.shared.open(directory) {
                    vm.showFeedback("过程文件已保留，但未能打开文件夹，请重试。", failed: true)
                }
            case .failure(let error):
                vm.showFeedback(error.localizedDescription, failed: true)
            }
        }
    }
}
