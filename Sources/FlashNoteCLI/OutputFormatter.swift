import FlashNoteCore
import Foundation

struct CLIJSONSuccess: Encodable {
    let ok: Bool = true
    let data: IPCResponseData
}

struct CLIJSONFailure: Encodable {
    let ok: Bool = false
    let error: IPCErrorPayload
}

enum OutputFormatter {
    static func printSuccess(operation: CLIOperation, data: IPCResponseData, json: Bool) {
        if json {
            writeJSON(CLIJSONSuccess(data: data))
            return
        }

        switch operation {
        case .help(let text):
            print(text)
        case .version:
            print("flashnote \(FlashNoteVersion.current)")
        case .taskAdd:
            let tasks = data.tasks ?? []
            if tasks.count == 1, let first = tasks.first {
                let mark = first.isDone ? "[x]" : "[ ]"
                print("已添加任务 \(shortID(first.id)) \(mark) \(first.text) (\(first.dayKey))")
            } else {
                print("已添加 \(tasks.count) 条任务：")
                for task in tasks {
                    let mark = task.isDone ? "[x]" : "[ ]"
                    print("  \(shortID(task.id))  \(mark)  \(task.text)  (\(task.dayKey))")
                }
            }
        case .taskList:
            let tasks = data.tasks ?? []
            if tasks.isEmpty {
                print("暂无匹配任务")
            } else {
                for task in tasks {
                    let mark = task.isDone ? "[x]" : "[ ]"
                    print("\(shortID(task.id))  \(mark)  \(task.dayKey)  \(task.text)")
                }
            }
        case .taskDone:
            if let task = data.task {
                if data.alreadyDone == true {
                    print("任务已完成（未重复修改） \(shortID(task.id))  \(task.text)")
                } else {
                    print("已完成任务 \(shortID(task.id))  \(task.text)")
                }
            }
        case .noteAdd:
            if let note = data.note {
                let pinMark = note.isPinned ? " [置顶]" : ""
                print("已添加随手记 \(shortID(note.id)) #\(note.tag)\(pinMark)  \(note.content)")
            }
        case .noteList:
            let notes = data.notes ?? []
            if notes.isEmpty {
                print("暂无匹配随手记")
            } else {
                for note in notes {
                    let pinMark = note.isPinned ? "*" : " "
                    let singleLine = note.content.replacingOccurrences(of: "\n", with: " ↵ ")
                    print("\(shortID(note.id)) \(pinMark) #\(note.tag)  \(singleLine)")
                }
            }
        }
    }

    static func printError(_ error: FlashNoteError, json: Bool) {
        if json {
            writeJSON(CLIJSONFailure(error: IPCErrorPayload(error)))
        } else {
            fputs("错误 [\(error.code)]：\(error.message)\n", stderr)
        }
    }

    private static func shortID(_ id: UUID) -> String {
        String(id.uuidString.prefix(8)).lowercased()
    }

    private static func writeJSON<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(value),
           let str = String(data: data, encoding: .utf8) {
            print(str)
        } else {
            print("{\"ok\":false,\"error\":{\"code\":\"JSON_ENCODE_FAILED\",\"message\":\"无法序列化 JSON 输出\"}}")
        }
    }
}
