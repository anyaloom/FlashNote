import Darwin
import FlashNoteCore
import Foundation
import XCTest

final class StorageAndIPCTests: XCTestCase {
    private func makeSandboxDir(prefix: String = "fn") throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/\(prefix)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    func testCorruptedDataProtection() throws {
        let dir = try makeSandboxDir(prefix: "fn-corrupt")
        defer { try? FileManager.default.removeItem(at: dir) }

        let paths = FlashNotePaths(baseDir: dir, isCustomDataDir: true)
        let storage = PlainStorageService(paths: paths)
        let brokenBytes = Data("{ broken json ".utf8)
        try brokenBytes.write(to: paths.plainFileURL)

        XCTAssertThrowsError(try storage.loadPlainData()) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "CORRUPTED_DATA")
        }

        XCTAssertThrowsError(try storage.mutatePlainData { bundle in
            _ = try PlainDataEngine.addTasks(to: &bundle, texts: ["不应覆盖坏文件"])
        }) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "CORRUPTED_DATA")
        }

        let afterBytes = try Data(contentsOf: paths.plainFileURL)
        XCTAssertEqual(afterBytes, brokenBytes)
    }

    func testConcurrentFileLockWrites() async throws {
        let dir = try makeSandboxDir(prefix: "fn-lock")
        defer { try? FileManager.default.removeItem(at: dir) }

        let paths = FlashNotePaths(baseDir: dir, isCustomDataDir: true)
        let storage = PlainStorageService(paths: paths)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for idx in 0..<24 {
                group.addTask {
                    _ = try storage.mutatePlainData { bundle in
                        _ = try PlainDataEngine.addTasks(to: &bundle, texts: ["并发任务-\(idx)"])
                    }
                }
            }
            try await group.waitForAll()
        }

        let finalBundle = try storage.loadPlainData()
        XCTAssertEqual(finalBundle.tasks.count, 24)
        XCTAssertEqual(Set(finalBundle.tasks.map(\.text)).count, 24)
    }

    func testInstanceLockExclusion() throws {
        let dir = try makeSandboxDir(prefix: "fn-inst")
        defer { try? FileManager.default.removeItem(at: dir) }
        let paths = FlashNotePaths(baseDir: dir, isCustomDataDir: true)

        // App 持有 LOCK_EX 期间，CLI 拿不到 LOCK_SH，第二个 App 也拿不到 LOCK_EX
        let appLock = try InstanceLock.acquireAppExclusive(paths: paths, timeoutSeconds: 0.3)
        let cliAttempt = try InstanceLock.tryAcquireCLIShared(paths: paths)
        XCTAssertNil(cliAttempt)

        XCTAssertThrowsError(try InstanceLock.acquireAppExclusive(paths: paths, timeoutSeconds: 0.15)) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "INSTANCE_ALREADY_RUNNING")
        }

        appLock.release()

        // App 释放后，多个 CLI 可并发持有 LOCK_SH；此时 App 无法抢占直至全部释放
        let cliLock1 = try InstanceLock.tryAcquireCLIShared(paths: paths)
        let cliLock2 = try InstanceLock.tryAcquireCLIShared(paths: paths)
        XCTAssertNotNil(cliLock1)
        XCTAssertNotNil(cliLock2)

        XCTAssertThrowsError(try InstanceLock.acquireAppExclusive(paths: paths, timeoutSeconds: 0.15)) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "INSTANCE_ALREADY_RUNNING")
        }

        cliLock1?.release()
        cliLock2?.release()

        // 释放后 App 可重新获得 LOCK_EX
        let appLock2 = try InstanceLock.acquireAppExclusive(paths: paths, timeoutSeconds: 0.3)
        appLock2.release()
    }

    func testSunPathByteBoundary() throws {
        let prefix = "/tmp/"
        let suffix = "/ipc.sock"

        let needed103 = 103 - prefix.utf8.count - suffix.utf8.count
        let dir103 = URL(fileURLWithPath: prefix + String(repeating: "a", count: needed103), isDirectory: true)
        let paths103 = FlashNotePaths(baseDir: dir103, isCustomDataDir: true)
        let bytes103 = try paths103.validatedSocketPathBytes()
        XCTAssertEqual(bytes103.count, 104) // 103 bytes + NUL

        let needed104 = 104 - prefix.utf8.count - suffix.utf8.count
        let dir104 = URL(fileURLWithPath: prefix + String(repeating: "a", count: needed104), isDirectory: true)
        let paths104 = FlashNotePaths(baseDir: dir104, isCustomDataDir: true)
        XCTAssertThrowsError(try paths104.validatedSocketPathBytes()) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "SOCKET_PATH_TOO_LONG")
        }

        // 中文字符按 UTF-8 3 字节计算（34 个中文字符 = 102 字节 + /tmp/ 5 + /ipc.sock 9 = 116 字节 > 103）
        let chineseDir = URL(fileURLWithPath: "/tmp/" + String(repeating: "闪", count: 34), isDirectory: true)
        let chinesePaths = FlashNotePaths(baseDir: chineseDir, isCustomDataDir: true)
        XCTAssertThrowsError(try chinesePaths.validatedSocketPathBytes()) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "SOCKET_PATH_TOO_LONG")
        }
    }

    func testDefaultDirComparison() throws {
        let defaultPath = FlashNotePaths.defaultBaseDir().path
        let resolved = try FlashNotePaths.resolve(environment: [FlashNotePaths.dataDirEnvKey: defaultPath + "/"])
        XCTAssertFalse(resolved.isCustomDataDir)

        let isolated = try FlashNotePaths.resolve(environment: [FlashNotePaths.dataDirEnvKey: "/tmp/fn-isolated-test"])
        XCTAssertTrue(isolated.isCustomDataDir)
    }

    func testIPCFrameLimits() throws {
        let smallReq = IPCRequest(command: .noteAdd(content: "第一行\n第二行", tag: "备忘", pinned: false))
        let encoded = try IPCProtocol.encodeLine(smallReq)
        XCTAssertEqual(encoded.last, 0x0A)
        let body = encoded.dropLast()
        XCTAssertFalse(body.contains(0x0A))

        let hugeText = String(repeating: "A", count: IPCProtocol.maxFrameBytes + 100)
        let hugeReq = IPCRequest(command: .noteAdd(content: hugeText, tag: nil, pinned: false))
        XCTAssertThrowsError(try IPCProtocol.encodeLine(hugeReq, limitCode: "REQUEST_TOO_LARGE")) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "REQUEST_TOO_LARGE")
        }

        // 500 条 × 2000 字节：请求体 < 1 MiB 但带 UUID/时间戳的响应体 > 1 MiB，提交前预检必须拦截
        var probeBundle = PlainDataBundle()
        let bulkTexts = Array(repeating: String(repeating: "x", count: 2000), count: 500)
        let bulkTasks = try PlainDataEngine.addTasks(to: &probeBundle, texts: bulkTexts)
        XCTAssertThrowsError(try IPCProtocol.validateResponseFits(IPCResponseData(count: bulkTasks.count, tasks: bulkTasks))) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "RESPONSE_TOO_LARGE")
        }
    }
}
