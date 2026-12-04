import Foundation

enum SkillRemoteDocument {
    static func read(location: String, machine: String) -> Result<String, Error> {
        guard ["cloudcli", "opencodecli"].contains(machine),
              location.hasSuffix("/SKILL.md"),
              let data = try? Data(contentsOf: URL(fileURLWithPath: NSHomeDirectory() + "/.skills/cloudcli-bridge.json")),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let host = config["expectedHost"] as? String else {
            return .failure(NSError(domain: "SkillRemoteDocument", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "云端文件位置或主机绑定无效"]))
        }
        let source = "import pathlib,socket,sys\nif socket.gethostname()!=sys.argv[1]: raise RuntimeError('host binding changed')\np=pathlib.Path(sys.argv[2])\nif p.stat().st_size>524288: raise RuntimeError('skill document too large')\nprint(p.read_text())"
        let result = ProcessRunner.run(NSHomeDirectory() + "/.local/bin/hc",
            arguments: ["exec", "--on", machine, "--timeout", "10", "python3", "-c", source, host, location], timeout: 13)
        guard result.succeeded, let text = String(data: result.stdout, encoding: .utf8) else {
            return .failure(NSError(domain: "SkillRemoteDocument", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "云端正文暂不可读，可稍后重试"]))
        }
        return .success(text)
    }
}
