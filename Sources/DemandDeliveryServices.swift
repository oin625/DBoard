import Foundation

extension DemandDeliveryServices {
    static var live: Self {
        Self(generate: { plan in
            plan.document()
        }, validate: { link in
            let response = try DemandDeliveryRemote.request("detail/\(link.id)")
            guard let detail = response["data"] as? [String: Any],
                  detail["id"] as? Int == link.id, detail["reqNo"] as? String == link.no else {
                throw DemandDeliveryError.message("需求流编号与关联记录不一致，已停止提交，请重新关联。")
            }
            _ = try DemandDeliveryRemote.folderInfo()
        }, findDocument: { title in
            let info = try DemandDeliveryRemote.folderInfo()
            var cursor: String?
            var seen = Set<String>()
            var matches: [String] = []
            repeat {
                var args = ["drive", "list", "--workspace", info.workspace, "--folder", DemandDeliveryPlan.folder, "--limit", "50"]
                if let cursor { args += ["--cursor", cursor] }
                let page = try DemandDeliveryRemote.dws(args)
                guard let nodes = page["nodes"] as? [[String: Any]], let more = page["hasMore"] as? Bool else {
                    throw DemandDeliveryError.message("无法核验技术交付物目录，未创建文档。")
                }
                for node in nodes where node["name"] as? String == title {
                    matches.append(try DemandDeliveryRemote.documentURL(node))
                }
                cursor = more ? page["nextPageToken"] as? String : nil
                if more {
                    guard let cursor, !cursor.isEmpty, seen.insert(cursor).inserted else {
                        throw DemandDeliveryError.message("技术交付物目录分页异常，未创建文档；请重试。")
                    }
                }
            } while cursor != nil
            guard matches.count <= 1 else { throw DemandDeliveryError.message("目录中有多份同名技术说明，请先核对，避免关联错误。") }
            return matches.first
        }, createDocument: { title, markdown in
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("DBoardDelivery-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let file = temporary.appendingPathComponent("technical.md")
            do {
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try markdown.write(to: file, atomically: true, encoding: .utf8)
            } catch { throw DemandDeliveryDocumentRejected(message: "本地技术说明暂存失败，未创建文档；请重试。") }
            let result = try DemandDeliveryRemote.dws(["doc", "create", "--name", title,
                "--content-file", file.path, "--folder", DemandDeliveryPlan.folder])
            return try DemandDeliveryRemote.documentURL(result)
        }, verifyDocument: { url, expected in
            let document = try DemandDeliveryRemote.dws(["doc", "read", "--node", url])
            guard let markdown = document["markdown"] as? String else {
                throw DemandDeliveryError.message("技术说明已创建，但正文暂时无法核验，尚未提交交付物；可打开文档查看。")
            }
            guard DemandDeliveryDocumentVerification.matches(actual: markdown, expected: expected) else {
                throw DemandDeliveryError.message("技术文档正文与本次说明不一致，已保留链接，尚未提交交付物；请打开核对。")
            }
        }, listDeliverables: { id in
            let data = try DemandDeliveryRemote.requestData("deliverable/list/\(id)")
            return try DevelopmentDeliverables.decode(data)
        }, submit: { plan, url in
            let body: [String: Any] = ["reqId": plan.link.id, "deliverableType": 3,
                "deliverableContent": url, "attachmentIds": [], "deliverableAiCreate": 0,
                "deliverableDevProject": DemandDeliveryProject.deliverableDevProject(plan.projects)]
            _ = try DemandDeliveryRemote.requestData("deliverable/uploadWithAttachments", body: body)
        }, readDocument: { url in
            let value = try DemandDeliveryRemote.dws(["doc", "read", "--node", url])
            guard let markdown = value["markdown"] as? String else {
                throw DemandDeliveryError.message("技术方案正文暂时无法读取，未更新远端文档。")
            }
            return markdown
        }, updateDocument: { url, markdown in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DBoardPlan-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("plan.md")
            try markdown.write(to: file, atomically: true, encoding: .utf8)
            _ = try DemandDeliveryRemote.dws(["doc", "update", "--node", url, "--content-file", file.path,
                "--mode", "overwrite", "--yes"])
        }, renameDocument: { url, previous, title in
            let current = try DemandDeliveryRemote.dws(["doc", "read", "--node", url])
            if current["title"] as? String == title { return }
            guard current["title"] as? String == previous else {
                throw DemandDeliveryError.message("远端方案标题已被修改，请核对后再提交。")
            }
            _ = try DemandDeliveryRemote.dws(["drive", "rename", "--node", url, "--name", title])
        }, uploadImage: { url, file in
            let result = try DemandDeliveryRemote.dws(["doc", "media", "upload", "--node", url, "--file", file.path, "--yes"])
            guard let id = (result["resourceId"] as? String).flatMap(UUID.init(uuidString:)),
                  let resourceURL = result["resourceUrl"] as? String,
                  resourceURL.range(of: #"^/core/api/resources/img/[a-fA-F0-9]+$"#, options: .regularExpression) != nil else {
                throw DemandDeliveryError.message("钉钉未返回可核验的图片资源。")
            }
            return DemandDeliveryImage(resourceID: id, resourceURL: resourceURL)
        }, replaceImage: { url, path, image in
            var start = 0
            var ids: [String] = []
            while true {
                let result = try DemandDeliveryRemote.dws(["doc", "block", "list", "--node", url,
                    "--start-index", String(start), "--end-index", String(start + 49)])
                guard let blocks = result["blocks"] as? [[String: Any]], let more = result["hasMore"] as? Bool else {
                    throw DemandDeliveryError.message("无法读取技术方案的图片位置。")
                }
                for block in blocks {
                    guard let element = block["element"] as? [String: Any], let id = element["id"] as? String,
                          let paragraph = element["paragraph"] as? [String: Any], paragraph["text"] as? String == "",
                          let children = paragraph["elements"] as? [[String: Any]], children.count == 1,
                          let media = children[0]["image"] as? [String: Any], let src = media["src"] as? String,
                          src == path || DemandDeliveryDocumentVerification.exportedPath(src) == path else { continue }
                    ids.append(id)
                }
                if !more { break }
                guard !blocks.isEmpty else { throw DemandDeliveryError.message("技术方案图片位置分页异常。") }
                start += blocks.count
            }
            guard !ids.isEmpty else { throw DemandDeliveryError.message("技术方案里的本机图片引用已变化，请核对后重试。") }
            for id in ids {
                _ = try DemandDeliveryRemote.dws(["doc", "block", "update", "--node", url, "--block-id", id,
                    "--content-format", "markdown", "--content", "![](\(image.resourceURL))"])
            }
        })
    }
}

enum DemandDeliveryRemote {
    static func requestData(_ path: String, body: [String: Any]? = nil) throws -> Data {
        guard let cookie = BizMapViewModel.readStatusCookie() else {
            throw DemandDeliverySubmissionRejected(message: "需求流尚未登录，请先刷新登录信息。")
        }
        var request = URLRequest(url: URL(string: "https://ai.tmallyc.com/prd/api/requirement/" + path)!)
        request.timeoutInterval = 20
        if body == nil {
            // Use the verified PRD session, not cached login redirects or old shared cookies.
            request.httpShouldHandleCookies = false
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try URLSession.shared.syncData(for: request)
        guard let http = response as? HTTPURLResponse else { throw DemandDeliveryError.message("需求流未返回有效响应。") }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw DemandDeliverySubmissionRejected(message: "需求流登录已过期，请更新登录信息后重试。")
        }
        guard (200..<300).contains(http.statusCode) else {
            // Server errors can occur after committing a write; preserve the pending checkpoint.
            if body != nil && http.statusCode >= 500 {
                throw DemandDeliveryError.message("需求流返回异常，提交结果待核验（HTTP \(http.statusCode)）。")
            }
            throw DemandDeliverySubmissionRejected(message: "需求流请求失败（HTTP \(http.statusCode)），请重试。")
        }
        if body == nil, !BusinessResponse.succeeded(data) {
            try validateRead(data, response: http, requestedURL: request.url)
            return data
        }
        guard BusinessResponse.succeeded(data) else {
            let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if value?["success"] as? Bool == false {
                throw DemandDeliverySubmissionRejected(message: "需求流操作失败：" + (value?["message"] as? String ?? "请核对项目分支与需求权限。"))
            }
            throw DemandDeliveryError.message("需求流返回无法核验，提交结果待确认。")
        }
        return data
    }

    static func validateRead(_ data: Data, response: HTTPURLResponse, requestedURL: URL?) throws {
        if let actual = response.url, let requestedURL, actual.host != requestedURL.host || actual.path != requestedURL.path {
            throw DemandDeliveryError.message("需求流读取被重定向（HTTP \(response.statusCode)）；请在浏览器确认登录后重试。")
        }
        if response.mimeType == "text/html" {
            throw DemandDeliveryError.message("需求流返回了网页而不是 JSON（HTTP \(response.statusCode)）；请检查登录态或网关。")
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw DemandDeliveryError.message("需求流响应不是有效的 JSON 对象（HTTP \(response.statusCode)）。")
        }
        if BusinessResponse.succeeded(data) { return }
        if object["success"] as? Bool == false {
            throw DemandDeliveryError.message("需求流拒绝读取（HTTP \(response.statusCode)，success=false）；请检查访问权限和查询条件。")
        }
        throw DemandDeliveryError.message("需求流响应缺少有效的 success 字段（HTTP \(response.statusCode)）。")
    }

    static func request(_ path: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: requestData(path)) as? [String: Any] else {
            throw DemandDeliveryError.message("需求流返回格式异常。")
        }
        return object
    }

    static func dws(_ arguments: [String]) throws -> [String: Any] {
        let result = ProcessRunner.run(NSHomeDirectory() + "/.qoderwork/bin/dws",
            arguments: arguments + ["--format", "json", "--timeout", "20"],
            environment: ProcessInfo.processInfo.environment, timeout: 35)
        return try decodeDWS(result, arguments: arguments)
    }

    /// Long document writes print progress before their final JSON. Only accept known
    /// diagnostic lines followed by one complete response, never a partial success.
    static func replyObject(_ data: Data) -> [String: Any]? {
        if let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return value }
        guard let text = String(data: data, encoding: .utf8),
              let start = text.firstIndex(of: "{") else { return nil }
        let prefix = text[..<start].components(separatedBy: .newlines).filter { !$0.trimmed.isEmpty }
        guard !prefix.isEmpty,
              prefix.allSatisfy({ $0.hasPrefix("[INFO] ") || $0.hasPrefix("[WARN] ") }),
              let json = String(text[start...]).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
    }

    static func decodeDWS(_ result: CommandResult, arguments: [String]) throws -> [String: Any] {
        let object = replyObject(result.stdout)
        if result.succeeded, let object {
            if arguments.prefix(3) == ["doc", "media", "upload"],
               object["error"] == nil, object["resourceId"] is String, object["resourceUrl"] is String {
                return object
            }
            if let bytes = try? JSONSerialization.data(withJSONObject: object), BusinessResponse.succeeded(bytes) {
                return object
            }
        }
        let failure = replyObject(result.stderr) ?? object
        let detail = failure?["error"] as? [String: Any]
        let category = detail?["category"] as? String ?? ""
        let action = arguments.prefix(2).joined(separator: " ")
        let reason: String
        if result.timedOut { reason = "请求超时，操作结果待核验" }
        else if !result.outputComplete { reason = "返回内容不完整，操作结果待核验" }
        else if let message = detail?["message"] as? String ?? failure?["message"] as? String {
            reason = message
        } else if result.exitCode == -1 { reason = "无法启动本机 dws 工具" }
        else { reason = "返回内容无法解析或未确认成功" }
        if arguments.prefix(2) == ["doc", "create"], !result.timedOut, result.outputComplete,
           ["auth", "validation"].contains(category) {
            throw DemandDeliveryDocumentRejected(message: "钉钉未创建文档（\(action)）：\(reason)")
        }
        throw DemandDeliveryError.message("钉钉文档操作失败（\(action)）：\(reason)；已有文档会保留。")
    }

    static func folderInfo() throws -> (workspace: String, node: String) {
        let info = try dws(["doc", "info", "--node", DemandDeliveryPlan.folder])
        guard info["nodeType"] as? String == "folder",
              let workspace = info["workspaceId"] as? String, !workspace.isEmpty,
              let node = info["nodeId"] as? String,
              node == URL(string: DemandDeliveryPlan.folder)?.lastPathComponent else {
            throw DemandDeliveryError.message("技术交付物目标目录无法确认，未创建文档。")
        }
        return (workspace, node)
    }

    static func documentURL(_ object: [String: Any]) throws -> String {
        if let text = object["docUrl"] as? String, let url = URL(string: text),
           url.host == "alidocs.dingtalk.com", url.path.hasPrefix("/i/nodes/") {
            // Canonicalize links so query parameters do not break retry matching.
            return "https://alidocs.dingtalk.com" + url.path
        }
        guard let node = object["nodeId"] as? String ?? object["dentryUuid"] as? String,
              node.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            throw DemandDeliveryError.message("钉钉没有返回可用技术文档链接，未提交交付物。")
        }
        return "https://alidocs.dingtalk.com/i/nodes/" + node
    }
}
