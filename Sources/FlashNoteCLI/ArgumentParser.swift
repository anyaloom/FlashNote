import FlashNoteCore
import Foundation

enum CLIOperation: Equatable, Sendable {
    case help(String)
    case version
    case taskAdd(texts: [String], useStdin: Bool, dayKey: String?, done: Bool)
    case taskList(scope: TaskListScope, doneOnly: Bool)
    case taskDone(idQuery: String)
    case noteAdd(content: String, tag: String?, pinned: Bool)
    case noteList(tag: String?)
}

struct ParsedCLIRequest: Equatable, Sendable {
    let operation: CLIOperation
    let jsonOutput: Bool
}

enum ArgumentParser {
    /// 预先在 `--` 之前探测是否指定了 `--json`，保证参数解析报错也能以合法 JSON 输出到 stdout
    static func wantsJSON(arguments: [String]) -> Bool {
        for arg in arguments {
            if arg == "--" { break }
            if arg == "--json" { return true }
        }
        return false
    }

    static func parse(arguments: [String]) throws -> ParsedCLIRequest {
        let jsonMode = wantsJSON(arguments: arguments)

        guard let first = arguments.first else {
            return ParsedCLIRequest(operation: .help(mainHelpText), jsonOutput: false)
        }

        if first == "--help" || first == "-h" || first == "help" {
            return ParsedCLIRequest(operation: .help(mainHelpText), jsonOutput: jsonMode)
        }
        if first == "--version" || first == "-v" {
            return ParsedCLIRequest(operation: .version, jsonOutput: jsonMode)
        }

        switch first {
        case "task":
            let op = try parseTask(Array(arguments.dropFirst()))
            return ParsedCLIRequest(operation: op, jsonOutput: jsonMode)
        case "note":
            let op = try parseNote(Array(arguments.dropFirst()))
            return ParsedCLIRequest(operation: op, jsonOutput: jsonMode)
        default:
            throw FlashNoteError.invalidArgument("未知命令：\(first)（支持 task / note，运行 flashnote --help 查看用法）")
        }
    }

    /// 校验需要参数值的选项：禁止缺失值或把紧随其后的其他选项（如 --json / --pin）误当成参数值
    private static func requireOptionValue(_ args: [String], index: Int, option: String) throws -> String {
        guard index + 1 < args.count else {
            throw FlashNoteError.invalidArgument("\(option) 缺少参数值")
        }
        let next = args[index + 1]
        if next.hasPrefix("-") {
            throw FlashNoteError.invalidArgument("\(option) 缺少有效参数值（收到选项：\(next)）")
        }
        return next
    }

    // MARK: - task

    private static func parseTask(_ args: [String]) throws -> CLIOperation {
        guard let sub = args.first else {
            return .help(taskHelpText)
        }
        if sub == "--help" || sub == "-h" {
            return .help(taskHelpText)
        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "add":
            return try parseTaskAdd(rest)
        case "list":
            return try parseTaskList(rest)
        case "done":
            return try parseTaskDone(rest)
        default:
            throw FlashNoteError.invalidArgument("未知 task 子命令：\(sub)（支持 add / list / done）")
        }
    }

    private static func parseTaskAdd(_ args: [String]) throws -> CLIOperation {
        var texts: [String] = []
        var useStdin = false
        var done = false
        var dayKey: String? = nil
        var afterDoubleDash = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if afterDoubleDash {
                texts.append(arg)
                i += 1
                continue
            }
            if arg == "--" {
                afterDoubleDash = true
                i += 1
                continue
            }
            if arg == "--help" || arg == "-h" {
                return .help(taskHelpText)
            }
            if arg == "--json" {
                i += 1
                continue
            }
            if arg == "--done" {
                done = true
                i += 1
                continue
            }
            if arg == "--stdin" {
                useStdin = true
                i += 1
                continue
            }
            if arg == "--day" {
                let value = try requireOptionValue(args, index: i, option: "--day")
                guard dayKey == nil else {
                    throw FlashNoteError.conflictingOptions("请勿重复指定 --day")
                }
                dayKey = value
                i += 2
                continue
            }
            if arg.hasPrefix("--day=") {
                guard dayKey == nil else {
                    throw FlashNoteError.conflictingOptions("请勿重复指定 --day")
                }
                dayKey = String(arg.dropFirst("--day=".count))
                i += 1
                continue
            }
            if arg.hasPrefix("-") {
                throw FlashNoteError.invalidArgument("未知选项：\(arg)（如果任务内容以 - 开头，请在前面加 -- 分隔）")
            }
            texts.append(arg)
            i += 1
        }

        if useStdin && !texts.isEmpty {
            throw FlashNoteError.conflictingOptions("--stdin 与位置参数任务内容不能同时使用")
        }
        if !useStdin && texts.isEmpty {
            throw FlashNoteError.emptyInput("请提供至少一条任务内容，或使用 --stdin 从标准输入批量读取")
        }
        if let dayKey {
            _ = try PlainDataEngine.resolveTaskDayKey(dayKey)
        }
        return .taskAdd(texts: texts, useStdin: useStdin, dayKey: dayKey, done: done)
    }

    private static func parseTaskList(_ args: [String]) throws -> CLIOperation {
        var scopeFlags = 0
        var scope: TaskListScope = .today
        var doneOnly = false
        var afterDoubleDash = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if afterDoubleDash {
                throw FlashNoteError.invalidArgument("task list 不接受位置参数：\(arg)")
            }
            if arg == "--" {
                afterDoubleDash = true
                i += 1
                continue
            }
            if arg == "--help" || arg == "-h" {
                return .help(taskHelpText)
            }
            if arg == "--json" {
                i += 1
                continue
            }
            if arg == "--today" {
                scopeFlags += 1
                scope = .today
                i += 1
                continue
            }
            if arg == "--all" {
                scopeFlags += 1
                scope = .all
                i += 1
                continue
            }
            if arg == "--done-only" {
                doneOnly = true
                i += 1
                continue
            }
            if arg == "--day" {
                let val = try requireOptionValue(args, index: i, option: "--day")
                scopeFlags += 1
                guard DateKeyHelper.isValidDayKey(val.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw FlashNoteError.invalidDate(val)
                }
                scope = .day(val.trimmingCharacters(in: .whitespacesAndNewlines))
                i += 2
                continue
            }
            if arg.hasPrefix("--day=") {
                scopeFlags += 1
                let val = String(arg.dropFirst("--day=".count))
                guard DateKeyHelper.isValidDayKey(val.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw FlashNoteError.invalidDate(val)
                }
                scope = .day(val.trimmingCharacters(in: .whitespacesAndNewlines))
                i += 1
                continue
            }
            throw FlashNoteError.invalidArgument("task list 未知参数：\(arg)")
        }

        if scopeFlags > 1 {
            throw FlashNoteError.conflictingOptions("--today、--day 与 --all 互斥，每次最多指定一个")
        }
        return .taskList(scope: scope, doneOnly: doneOnly)
    }

    private static func parseTaskDone(_ args: [String]) throws -> CLIOperation {
        var positionals: [String] = []
        var afterDoubleDash = false

        for arg in args {
            if afterDoubleDash {
                positionals.append(arg)
                continue
            }
            if arg == "--" {
                afterDoubleDash = true
                continue
            }
            if arg == "--help" || arg == "-h" {
                return .help(taskHelpText)
            }
            if arg == "--json" {
                continue
            }
            if arg.hasPrefix("-") {
                throw FlashNoteError.invalidArgument("task done 未知选项：\(arg)")
            }
            positionals.append(arg)
        }

        guard positionals.count == 1 else {
            if positionals.isEmpty {
                throw FlashNoteError.invalidArgument("task done 缺少任务 ID（用法：flashnote task done <id>）")
            }
            throw FlashNoteError.invalidArgument("task done 仅接受单个任务 ID，收到 \(positionals.count) 个参数")
        }
        return .taskDone(idQuery: positionals[0])
    }

    // MARK: - note

    private static func parseNote(_ args: [String]) throws -> CLIOperation {
        guard let sub = args.first else {
            return .help(noteHelpText)
        }
        if sub == "--help" || sub == "-h" {
            return .help(noteHelpText)
        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "add":
            return try parseNoteAdd(rest)
        case "list":
            return try parseNoteList(rest)
        default:
            throw FlashNoteError.invalidArgument("未知 note 子命令：\(sub)（支持 add / list）")
        }
    }

    private static func parseNoteAdd(_ args: [String]) throws -> CLIOperation {
        var positionals: [String] = []
        var tag: String? = nil
        var pinned = false
        var afterDoubleDash = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if afterDoubleDash {
                positionals.append(arg)
                i += 1
                continue
            }
            if arg == "--" {
                afterDoubleDash = true
                i += 1
                continue
            }
            if arg == "--help" || arg == "-h" {
                return .help(noteHelpText)
            }
            if arg == "--json" {
                i += 1
                continue
            }
            if arg == "--pin" {
                pinned = true
                i += 1
                continue
            }
            if arg == "--tag" {
                let val = try requireOptionValue(args, index: i, option: "--tag")
                guard tag == nil else {
                    throw FlashNoteError.conflictingOptions("请勿重复指定 --tag")
                }
                // 校验合法性但保留原值，由 PlainDataEngine 统一归一化一次（避免双剥前导 #）
                _ = try PlainDataEngine.normalizeExplicitTag(val)
                tag = val
                i += 2
                continue
            }
            if arg.hasPrefix("--tag=") {
                guard tag == nil else {
                    throw FlashNoteError.conflictingOptions("请勿重复指定 --tag")
                }
                let val = String(arg.dropFirst("--tag=".count))
                _ = try PlainDataEngine.normalizeExplicitTag(val)
                tag = val
                i += 1
                continue
            }
            if arg.hasPrefix("-") {
                throw FlashNoteError.invalidArgument("note add 未知选项：\(arg)（如果随手记以 - 开头，请在前面加 -- 分隔）")
            }
            positionals.append(arg)
            i += 1
        }

        guard positionals.count == 1 else {
            if positionals.isEmpty {
                throw FlashNoteError.emptyInput("note add 缺少随手记内容（用法：flashnote note add \"内容\" [--tag 标签] [--pin]）")
            }
            throw FlashNoteError.invalidArgument("note add 仅接受单条内容参数，请用引号包裹完整正文")
        }
        let trimmed = positionals[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw FlashNoteError.emptyInput("随手记内容不能为空")
        }
        return .noteAdd(content: positionals[0], tag: tag, pinned: pinned)
    }

    private static func parseNoteList(_ args: [String]) throws -> CLIOperation {
        var tag: String? = nil
        var afterDoubleDash = false

        var i = 0
        while i < args.count {
            let arg = args[i]
            if afterDoubleDash {
                throw FlashNoteError.invalidArgument("note list 不接受位置参数：\(arg)")
            }
            if arg == "--" {
                afterDoubleDash = true
                i += 1
                continue
            }
            if arg == "--help" || arg == "-h" {
                return .help(noteHelpText)
            }
            if arg == "--json" {
                i += 1
                continue
            }
            if arg == "--tag" {
                let val = try requireOptionValue(args, index: i, option: "--tag")
                guard tag == nil else {
                    throw FlashNoteError.conflictingOptions("请勿重复指定 --tag")
                }
                // 校验合法性但保留原值，由 PlainDataEngine 统一归一化一次（避免双剥前导 #）
                _ = try PlainDataEngine.normalizeExplicitTag(val)
                tag = val
                i += 2
                continue
            }
            if arg.hasPrefix("--tag=") {
                guard tag == nil else {
                    throw FlashNoteError.conflictingOptions("请勿重复指定 --tag")
                }
                let val = String(arg.dropFirst("--tag=".count))
                _ = try PlainDataEngine.normalizeExplicitTag(val)
                tag = val
                i += 1
                continue
            }
            throw FlashNoteError.invalidArgument("note list 未知参数：\(arg)")
        }

        return .noteList(tag: tag)
    }

    // MARK: - Help Text

    static let mainHelpText = """
    flashnote \(FlashNoteVersion.current) — 闪记 FlashNote 官方本机 CLI

    用法：
      flashnote task add "内容" [...] [--done] [--day YYYY-MM-DD] [--stdin] [--json]
      flashnote task list [--today | --day YYYY-MM-DD | --all] [--done-only] [--json]
      flashnote task done <id> [--json]
      flashnote note add "内容" [--tag 标签] [--pin] [--json]
      flashnote note list [--tag 标签] [--json]
      flashnote --version | --help

    说明：
      • App 运行中时自动通过本机 0600 Unix Socket 实时同步 UI 与菜单栏待办数字；
      • App 未运行时自动加文件锁安全读写 data.json；
      • 仅开放任务与随手记，不暴露私密区（vault.enc）任何读写能力；
      • 可设置 FLASHNOTE_DATA_DIR 环境变量指向隔离目录。
    """

    static let taskHelpText = """
    任务命令用法：
      flashnote task add "内容" [...] [--done] [--day YYYY-MM-DD] [--stdin] [--json]
      flashnote task list [--today | --day YYYY-MM-DD | --all] [--done-only] [--json]
      flashnote task done <id> [--json]

    说明：
      • --stdin 从标准输入按行批量添加（自动忽略空行），与位置参数互斥；
      • --day 仅允许今天或历史日期（YYYY-MM-DD）；
      • task done 支持完整 UUID 或至少 4 位十六进制唯一前缀；
      • 若正文以 - 开头，可使用 -- 分隔选项与正文。
    """

    static let noteHelpText = """
    随手记命令用法：
      flashnote note add "内容" [--tag 标签] [--pin] [--json]
      flashnote note list [--tag 标签] [--json]

    说明：
      • 不指定 --tag 时自动复用内置 AutoTagger（支持 "#标签 内容"、#地址、#命令、#备忘）；
      • 显式指定 --tag 时保留正文原文并归一化前导 #；
      • 若正文以 - 开头，可使用 -- 分隔选项与正文。
    """
}
