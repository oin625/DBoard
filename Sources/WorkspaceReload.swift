import Foundation

extension DBoardViewModel {
    struct WorkspaceSnapshot {
        let content: String
        let started: Bool
        let failed: Bool
        let parsed: (items: [DItem], todaySec: TodoSection?, prevSecs: [TodoSection], syncTime: String?)
    }

    static func readWorkspaceSnapshot(at url: URL? = nil) -> WorkspaceSnapshot {
        let cache = url ?? URL(fileURLWithPath: CacheFile.path)
        func read() -> String { (try? String(contentsOf: cache, encoding: .utf8)) ?? "" }
        return CacheFile.withLock(at: cache) {
            let source = read()
            let parsed = CacheParser.parse(content: source)
            let update = DemandCycle.reconcile(source, items: parsed.items)
            guard !update.startedIDs.isEmpty else {
                return WorkspaceSnapshot(content: source, started: false, failed: false, parsed: parsed)
            }
            do {
                try update.content.write(to: cache, atomically: true, encoding: .utf8)
                return WorkspaceSnapshot(content: update.content, started: true, failed: false,
                    parsed: CacheParser.parse(content: update.content))
            } catch {
                return WorkspaceSnapshot(content: source, started: false, failed: true, parsed: parsed)
            }
        } ?? {
            let source = read()
            return WorkspaceSnapshot(content: source, started: false, failed: false,
                parsed: CacheParser.parse(content: source))
        }()
    }

    /// File notifications and calendar/wake events must not wait for writers or parse on the UI thread.
    func reloadInBackground(at url: URL? = nil) {
        workspaceReloadGeneration &+= 1
        let request = workspaceReloadGeneration
        workspaceReadQueue.async { [weak self] in
            let snapshot = Self.readWorkspaceSnapshot(at: url)
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.workspaceReloadGeneration == request else {
                    // Reconciliation may already have persisted a due start; never lose its sync request.
                    if snapshot.started { self.scheduleSync() }
                    return
                }
                self.applyWorkspaceSnapshot(snapshot, skipUnchanged: true)
            }
        }
    }

    func applyWorkspaceSnapshot(_ outcome: WorkspaceSnapshot, skipUnchanged: Bool = false) {
        let content = outcome.content
        let day = DemandDates.today() + ":" + TimeZone.current.identifier
        if skipUnchanged, !outcome.failed, workspaceAppliedContent == content, workspaceAppliedDay == day {
            if syncKind == .fail { updateSyncDisplay(content: content) }
            return
        }
        reqFlow.load()
        workspaceAppliedContent = content
        workspaceAppliedDay = day
        if outcome.started { markSelfWrite(); scheduleSync() }
        if outcome.failed { showFeedback("周期已开始，但自动更新状态失败，请检查本地数据文件", failed: true) }
        let r = outcome.parsed
        items = r.items
        refreshCodeReviews()
        syncTime = r.syncTime

        // 把历史未完成项顺延显示在今日零碎顶部
        var carriedOver: [TodoItem] = []
        for sec in r.prevSecs {
            for item in sec.items where !item.isCompleted {
                var carried = item
                guard sec.dateLabel < DemandDates.today() else { continue }
                carried.isCarriedOver = true
                carriedOver.append(carried)
            }
        }

        if let today = r.todaySec {
            let merged = carriedOver + today.items
            todaySec = TodoSection(dateLabel: today.dateLabel, items: merged, isToday: true)
        } else if !carriedOver.isEmpty {
            let todayStr: String = {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date())
            }()
            todaySec = TodoSection(dateLabel: todayStr, items: carriedOver, isToday: true)
        } else {
            todaySec = r.todaySec
        }

        // 保留所有历史块用于展示（不过滤）
        prevSecs = r.prevSecs
        updateSyncDisplay(content: content)
    }
}
