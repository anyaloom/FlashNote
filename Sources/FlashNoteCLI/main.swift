import FlashNoteCore
import Foundation

private func readStdinTaskLines() throws -> [String] {
    let limit = IPCProtocol.maxFrameBytes
    let chunkSize = 65_536
    var data = Data()
    while true {
        let remaining = (limit + 1) - data.count
        guard remaining > 0 else {
            throw FlashNoteError.requestTooLarge("标准输入超过 \(limit) 字节上限")
        }
        let chunk = try FileHandle.standardInput.read(upToCount: min(chunkSize, remaining)) ?? Data()
        if chunk.isEmpty { break }
        data.append(chunk)
        if data.count > limit {
            throw FlashNoteError.requestTooLarge("标准输入超过 \(limit) 字节上限")
        }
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
        case .help(let text):
            OutputFormatter.printSuccess(
                operation: parsed.operation,
                data: IPCResponseData(help: text),
                json: parsed.jsonOutput
            )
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
            // 在线与离线均前置校验，并在提交前验证响应体积不超限
            var probeBundle = PlainDataBundle()
            let probeCreated = try PlainDataEngine.addTasks(to: &probeBundle, texts: finalTexts, dayKey: dayKey, done: done)
            try IPCProtocol.validateResponseFits(IPCResponseData(count: probeCreated.count, tasks: probeCreated))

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
