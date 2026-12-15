import FlashNoteCore
import Foundation

private func readStdinTaskLines() throws -> [String] {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard data.count <= IPCProtocol.maxFrameBytes else {
        throw FlashNoteError.requestTooLarge("标准输入超过 \(IPCProtocol.maxFrameBytes) 字节上限")
    }
    guard let raw = String(data: data, encoding: .utf8) else {
        throw FlashNoteError.invalidArgument("标准输入不是有效的 UTF-8 文本")
    }
    let lines = raw
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    guard !lines.isEmpty else {
        throw FlashNoteError.emptyInput("标准输入中未包含任何非空任务行")
    }
    return lines
}

private func runCLI() -> Int32 {
    let rawArgs = Array(CommandLine.arguments.dropFirst())
    let jsonMode = ArgumentParser.wantsJSON(arguments: rawArgs)

    do {
        let parsed = try ArgumentParser.parse(arguments: rawArgs)
        switch parsed.operation {
        case .help:
            OutputFormatter.printSuccess(operation: parsed.operation, data: IPCResponseData(), json: false)
            return 0

        case .version:
            OutputFormatter.printSuccess(
                operation: .version,
                data: IPCResponseData(version: FlashNoteVersion.current),
                json: parsed.jsonOutput
            )
            return 0

        case .taskAdd(let argTexts, let useStdin, let dayKey, let done):
            let finalTexts = useStdin ? try readStdinTaskLines() : argTexts
            // 在线与离线均前置校验，避免无效输入占用 IPC
            var probeBundle = PlainDataBundle()
            _ = try PlainDataEngine.addTasks(to: &probeBundle, texts: finalTexts, dayKey: dayKey, done: done)

            let paths = try FlashNotePaths.resolve()
            let runner = CommandRunner(paths: paths)
            let data = try runner.execute(.taskAdd(texts: finalTexts, dayKey: dayKey, done: done))
            OutputFormatter.printSuccess(operation: parsed.operation, data: data, json: parsed.jsonOutput)
            return 0

        case .taskList(let scope, let doneOnly):
            let paths = try FlashNotePaths.resolve()
            let runner = CommandRunner(paths: paths)
            let data = try runner.execute(.taskList(scope: scope, doneOnly: doneOnly))
            OutputFormatter.printSuccess(operation: parsed.operation, data: data, json: parsed.jsonOutput)
            return 0

        case .taskDone(let idQuery):
            let paths = try FlashNotePaths.resolve()
            let runner = CommandRunner(paths: paths)
            let data = try runner.execute(.taskDone(idQuery: idQuery))
            OutputFormatter.printSuccess(operation: parsed.operation, data: data, json: parsed.jsonOutput)
            return 0

        case .noteAdd(let content, let tag, let pinned):
            let paths = try FlashNotePaths.resolve()
            let runner = CommandRunner(paths: paths)
            let data = try runner.execute(.noteAdd(content: content, tag: tag, pinned: pinned))
            OutputFormatter.printSuccess(operation: parsed.operation, data: data, json: parsed.jsonOutput)
            return 0

        case .noteList(let tag):
            let paths = try FlashNotePaths.resolve()
            let runner = CommandRunner(paths: paths)
            let data = try runner.execute(.noteList(tag: tag))
            OutputFormatter.printSuccess(operation: parsed.operation, data: data, json: parsed.jsonOutput)
            return 0
        }
    } catch let error as FlashNoteError {
        OutputFormatter.printError(error, json: jsonMode)
        return 1
    } catch {
        OutputFormatter.printError(FlashNoteError(code: "INTERNAL_ERROR", message: error.localizedDescription), json: jsonMode)
        return 1
    }
}

exit(runCLI())
