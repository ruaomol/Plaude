import Foundation

public enum ProjectFolderCreation {
    /// Prepare the complete folder beside its destination, then publish it in one move.
    /// Existing destinations and duplicate attachment names are never overwritten.
    public static func create(name: String, parent: URL, instructions: String, files: [URL]) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw failure("请输入有效的项目名称")
        }
        let fm = FileManager.default
        let parent = parent.standardizedFileURL.resolvingSymlinksInPath()
        var directory: ObjCBool = false
        guard fm.fileExists(atPath: parent.path, isDirectory: &directory), directory.boolValue else {
            throw failure("请选择一个存在的存储位置")
        }
        let destination = parent.appendingPathComponent(name, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else { throw failure("这个位置已经有同名文件或文件夹") }
        let instructionText = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        var names = Set<String>()
        for file in files {
            let key = file.lastPathComponent.lowercased()
            guard names.insert(key).inserted else { throw failure("添加的文件存在同名：\(file.lastPathComponent)") }
            guard instructionText.isEmpty || key != "agents.md" else { throw failure("已有 AGENTS.md 文件，请移除它或清空项目说明") }
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw failure("无法添加这个文件：\(file.lastPathComponent)")
            }
        }
        let staging = parent.appendingPathComponent(".plaude-project-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        for file in files { try fm.copyItem(at: file, to: staging.appendingPathComponent(file.lastPathComponent)) }
        if !instructionText.isEmpty {
            try (instructionText + "\n").write(to: staging.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        }
        try fm.moveItem(at: staging, to: destination)
        return destination
    }
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "Plaude.Project", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
