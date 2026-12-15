import Foundation

package struct FlashNoteError: Error, Sendable, Equatable, LocalizedError {
    package let code: String
    package let message: String

    package init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    package var errorDescription: String? {
        message
    }

    package static func invalidArgument(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "INVALID_ARGUMENT", message: message)
    }

    package static func conflictingOptions(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "CONFLICTING_OPTIONS", message: message)
    }

    package static func emptyInput(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "EMPTY_INPUT", message: message)
    }

    package static func invalidDate(_ value: String) -> FlashNoteError {
        FlashNoteError(code: "INVALID_DATE", message: "无效日期格式：\(value)，请使用合法的 YYYY-MM-DD")
    }

    package static func futureDateNotAllowed(_ value: String) -> FlashNoteError {
        FlashNoteError(code: "FUTURE_DATE_NOT_ALLOWED", message: "暂不支持写入未来日期任务：\(value)（仅允许今天及历史日期）")
    }

    package static func invalidTaskID(_ value: String) -> FlashNoteError {
        FlashNoteError(code: "INVALID_TASK_ID", message: "无效的任务 ID：\(value)（请提供完整 UUID 或至少 4 位十六进制前缀）")
    }

    package static func taskNotFound(_ value: String) -> FlashNoteError {
        FlashNoteError(code: "TASK_NOT_FOUND", message: "未找到匹配的任务：\(value)")
    }

    package static func taskIDAmbiguous(_ value: String, candidates: [String]) -> FlashNoteError {
        let preview = candidates.prefix(5).joined(separator: ", ")
        return FlashNoteError(
            code: "TASK_ID_AMBIGUOUS",
            message: "存在多个匹配的任务（\(preview)），请提供更长的 ID 前缀（输入：\(value)）"
        )
    }

    package static func corruptedData(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "CORRUPTED_DATA", message: message)
    }

    package static func storageReadFailed(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "STORAGE_READ_FAILED", message: message)
    }

    package static func storageWriteFailed(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "STORAGE_WRITE_FAILED", message: message)
    }

    package static func socketPathTooLong(_ path: String, byteCount: Int, maxBytes: Int) -> FlashNoteError {
        FlashNoteError(
            code: "SOCKET_PATH_TOO_LONG",
            message: "Unix Socket 路径超过 macOS 上限（\(byteCount) > \(maxBytes) 字节）：\(path)，请缩短 FLASHNOTE_DATA_DIR 路径"
        )
    }

    package static func unsafePath(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "UNSAFE_PATH", message: message)
    }

    package static func ipcPermissionDenied(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "IPC_PERMISSION_DENIED", message: message)
    }

    package static func ipcProtocolError(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "IPC_PROTOCOL_ERROR", message: message)
    }

    package static func ipcTimeout(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "IPC_TIMEOUT", message: message)
    }

    package static func outcomeUnknown(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "OUTCOME_UNKNOWN", message: message)
    }

    package static func appBusy(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "APP_BUSY", message: message)
    }

    package static func requestTooLarge(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "REQUEST_TOO_LARGE", message: message)
    }

    package static func responseTooLarge(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "RESPONSE_TOO_LARGE", message: message)
    }

    package static func instanceAlreadyRunning(_ message: String) -> FlashNoteError {
        FlashNoteError(code: "INSTANCE_ALREADY_RUNNING", message: message)
    }

    package static func headlessRequiresIsolatedDataDir() -> FlashNoteError {
        FlashNoteError(
            code: "HEADLESS_REQUIRES_ISOLATED_DATA_DIR",
            message: "启用 FLASHNOTE_HEADLESS=1 时必须同时指定独立且不同于正式目录的 FLASHNOTE_DATA_DIR"
        )
    }
}
