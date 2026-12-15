import Foundation

// The file, not a preference bit, is the source of truth. Only edit an exact Perch block.
struct PlanningRules {
    static let marker = "perch-task-planning:"
    static let block = "\n" + """
    <!-- perch-task-planning:begin -->
    默认不规划。仅用户明确要求或复杂执行任务有至少三个独立可验收成果时，按成果列3–7阶段，不拆琐碎步骤。优先用update_plan，仅阶段变化时更新。无此工具则在正常进度首行写「任务阶段｜甲 → 乙 → 丙」，随后按实际进展写「已完成阶段｜N」（累计数）。不为汇报增加调用。
    <!-- perch-task-planning:end -->
    """ + "\n"
    static let legacyBlock = "\n" + """
    <!-- perch-task-planning:begin -->
    对适合分阶段的多步骤执行任务，主动制定 3–7 个以交付成果为单位的大阶段，简单问答、微小改动和只讨论方案时跳过。遵守用户范围，不增加操作权限。不要把读文件、单条命令列成阶段。
    优先用原生 update_plan，开始及阶段变化时更新完整计划，标明已完成、进行中和待办。无此工具时，首次进度消息第一行用“任务阶段｜阶段名 → 阶段名 → 阶段名”（换成实际名称），按顺序完成阶段后在正常进度消息第一行用“已完成阶段｜N”（N 为累计完成数）。仅汇报真实完成情况，计划改变时重新列出，不为汇报单独调用工具。
    <!-- perch-task-planning:end -->
    """ + "\n"
    enum Issue: String, Error {
        case conflict = "规划规则有变动，已保留原文件"
        case unavailable = "无法安全读取全局规则"
        case changed = "文件已变化，请重新确认"
        case size = "规则过长，请先精简后再开启"
    }
    let root: URL
    let file: URL
    let original: Data?
    let text: String
    let enabled: Bool
    let legacy: Bool
    let similar: Bool
    let shadowed: Bool
    private static func read(_ url: URL) throws -> Data? {
        let attr: [FileAttributeKey:Any]
        do { attr = try FileManager.default.attributesOfItem(atPath:url.path) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile || e.code == .fileNoSuchFile { return nil }
        guard attr[.type] as? FileAttributeType == .typeRegular,
              (attr[.size] as? NSNumber)?.intValue ?? Int.max <= 1048576 else { throw Issue.unavailable }
        return try Data(contentsOf:url)
    }
    init(root:URL) throws {
        self.root = root
        let standard = root.appendingPathComponent("AGENTS.md")
        let override = root.appendingPathComponent("AGENTS.override.md")
        let a = try Self.read(standard), b = try Self.read(override)
        guard let normal = String(data:a ?? Data(),encoding:.utf8),
              let special = String(data:b ?? Data(),encoding:.utf8) else { throw Issue.unavailable }
        let useOverride = !special.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        let ownStandard = normal.contains(Self.marker), ownOverride = special.contains(Self.marker)
        guard !(ownStandard && ownOverride) else { throw Issue.conflict }
        let pickOverride = ownOverride || (useOverride && !ownStandard)
        file = pickOverride ? override : standard
        original = pickOverride ? b : a
        text = pickOverride ? special : normal
        enabled = text.contains(Self.marker)
        shadowed = ownStandard && useOverride
        legacy = text.contains(Self.legacyBlock)
        if enabled && (text.components(separatedBy:Self.marker).count != 3 || (!legacy && !text.contains(Self.block))) { throw Issue.conflict }
        let existing = text
        similar = !enabled && ["update_plan","任务阶段｜","主动制定计划","主动规划","阶段计划","task planning"].contains { existing.localizedCaseInsensitiveContains($0) }
    }
    func apply(_ on:Bool) throws {
        guard enabled != on || (on && legacy) else { return }
        if on && shadowed { throw Issue.conflict }
        let previous = legacy ? Self.legacyBlock : Self.block
        let next = enabled ? text.replacingOccurrences(of:previous,with:on ? Self.block : "") : text + Self.block
        if on && next.utf8.count > 32768 { throw Issue.size }
        let fm = FileManager.default
        let fresh = try PlanningRules(root:root)
        guard fresh.file == file, fresh.original == original else { throw Issue.changed }
        let backup = root.appendingPathComponent("perch-rule-backups",isDirectory:true)
        try fm.createDirectory(at:backup,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard try fm.attributesOfItem(atPath:backup.path)[.type] as? FileAttributeType == .typeDirectory else { throw Issue.unavailable }
        if let original {
            let saved = backup.appendingPathComponent(file.lastPathComponent+"."+UUID().uuidString+".bak")
            try original.write(to:saved,options:.withoutOverwriting)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:saved.path)
        }
        guard try Self.read(file) == original else { throw Issue.changed }
        let bytes = Data(next.utf8)
        try bytes.write(to:file,options:original == nil ? .withoutOverwriting : .atomic)
        guard try Self.read(file) == bytes else { throw Issue.changed }
    }
}
