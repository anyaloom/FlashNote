import Foundation

package enum IPCProtocol {
    package static let currentVersion = 1
    /// 请求与响应单帧上限（含结尾 LF）：1 MiB
    package static let maxFrameBytes = 1_048_576

    package static func encodeLine<T: Encodable>(_ value: T, limitCode: String = "REQUEST_TOO_LARGE") throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys] // 严格单行 JSON，禁止 prettyPrinted
        var data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw FlashNoteError.ipcProtocolError("IPC 消息编码失败：\(error.localizedDescription)")
        }
        data.append(0x0A) // '\n'
        guard data.count <= maxFrameBytes else {
            if limitCode == "RESPONSE_TOO_LARGE" {
                throw FlashNoteError.responseTooLarge("响应体积超过 \(maxFrameBytes) 字节上限")
            }
            throw FlashNoteError.requestTooLarge("请求体积超过 \(maxFrameBytes) 字节上限")
        }
        return data
    }

    package static func validateResponseFits(_ data: IPCResponseData) throws {
        _ = try encodeLine(IPCResponse(data: data), limitCode: "RESPONSE_TOO_LARGE")
    }

    package static func decodeLine<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw FlashNoteError.ipcProtocolError("IPC 消息解析失败：\(error.localizedDescription)")
        }
    }
}

/// 官方 IPC 请求协议：仅开放任务与随手记读写，绝不包含任何私密区命令
package enum IPCCommand: Codable, Equatable, Sendable {
    case ping
    case taskAdd(texts: [String], dayKey: String?, done: Bool)
    case taskList(scope: TaskListScope, doneOnly: Bool)
    case taskDone(idQuery: String)
    case noteAdd(content: String, tag: String?, pinned: Bool)
    case noteList(tag: String?)

    package var isMutating: Bool {
        switch self {
        case .taskAdd, .taskDone, .noteAdd:
            return true
        case .ping, .taskList, .noteList:
            return false
        }
    }
}

package struct IPCRequest: Codable, Equatable, Sendable {
    package let version: Int
    package let command: IPCCommand

    package init(version: Int = IPCProtocol.currentVersion, command: IPCCommand) {
        self.version = version
        self.command = command
    }
}

package struct IPCErrorPayload: Codable, Equatable, Sendable {
    package let code: String
    package let message: String

    package init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    package init(_ error: FlashNoteError) {
        self.code = error.code
        self.message = error.message
    }
}

package struct IPCResponseData: Codable, Equatable, Sendable {
    package var pong: Bool?
    package var version: String?
    package var help: String?
    package var count: Int?
    package var tasks: [TaskItem]?
    package var task: TaskItem?
    package var alreadyDone: Bool?
    package var notes: [NoteItem]?
    package var note: NoteItem?

    package init(
        pong: Bool? = nil,
        version: String? = nil,
        help: String? = nil,
        count: Int? = nil,
        tasks: [TaskItem]? = nil,
        task: TaskItem? = nil,
        alreadyDone: Bool? = nil,
        notes: [NoteItem]? = nil,
        note: NoteItem? = nil
    ) {
        self.pong = pong
        self.version = version
        self.help = help
        self.count = count
        self.tasks = tasks
        self.task = task
        self.alreadyDone = alreadyDone
        self.notes = notes
        self.note = note
    }
}

package struct IPCResponse: Codable, Equatable, Sendable {
    package let version: Int
    package let ok: Bool
    package let data: IPCResponseData?
    package let error: IPCErrorPayload?

    package init(version: Int = IPCProtocol.currentVersion, data: IPCResponseData) {
        self.version = version
        self.ok = true
        self.data = data
        self.error = nil
    }

    package init(version: Int = IPCProtocol.currentVersion, error: IPCErrorPayload) {
        self.version = version
        self.ok = false
        self.data = nil
        self.error = error
    }

    package static func failure(_ error: FlashNoteError) -> IPCResponse {
        IPCResponse(error: IPCErrorPayload(error))
    }
}
