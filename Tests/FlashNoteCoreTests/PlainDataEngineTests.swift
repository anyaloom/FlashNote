import FlashNoteCore
import Foundation
import XCTest

final class PlainDataEngineTests: XCTestCase {
    func testDateValidation() {
        XCTAssertTrue(DateKeyHelper.isValidDayKey("2026-12-15"))
        XCTAssertTrue(DateKeyHelper.isValidDayKey("2024-02-29")) // 闰年
        XCTAssertFalse(DateKeyHelper.isValidDayKey("2026-02-29")) // 平年无 2/29
        XCTAssertFalse(DateKeyHelper.isValidDayKey("2026-02-30"))
        XCTAssertFalse(DateKeyHelper.isValidDayKey("2026-13-01"))
        XCTAssertFalse(DateKeyHelper.isValidDayKey("2026-1-5"))
        XCTAssertFalse(DateKeyHelper.isValidDayKey("2026/12/15"))
        XCTAssertFalse(DateKeyHelper.isValidDayKey("２０２６-12-15")) // 全角数字
    }

    func testTaskAddValidationAndAtomicity() throws {
        var bundle = PlainDataBundle()
        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-15T10:00:00Z")!

        // 未来日期拒绝
        XCTAssertThrowsError(try PlainDataEngine.addTasks(
            to: &bundle,
            texts: ["明天的事"],
            dayKey: "2026-12-16",
            done: false,
            now: fixedNow
        )) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "FUTURE_DATE_NOT_ALLOWED")
        }
        XCTAssertTrue(bundle.tasks.isEmpty)

        // 批量中含纯空白，整批失败不部分写入
        XCTAssertThrowsError(try PlainDataEngine.addTasks(
            to: &bundle,
            texts: ["有效任务", "   "],
            dayKey: "2026-12-15",
            done: false,
            now: fixedNow
        )) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "EMPTY_INPUT")
        }
        XCTAssertTrue(bundle.tasks.isEmpty)

        // 正常批量添加（含 --done）
        let added = try PlainDataEngine.addTasks(
            to: &bundle,
            texts: ["完成架构评审", "实现 CLI 桥接"],
            dayKey: "2026-12-15",
            done: true,
            now: fixedNow
        )
        XCTAssertEqual(added.count, 2)
        XCTAssertTrue(added.allSatisfy { $0.isDone && $0.completedAt == fixedNow && $0.dayKey == "2026-12-15" })
        XCTAssertEqual(bundle.tasks.map(\.text), ["完成架构评审", "实现 CLI 桥接"])
    }

    func testTaskDoneMatchingAndIdempotency() throws {
        let id1 = UUID(uuidString: "AAAA1111-0000-0000-0000-000000000001")!
        let id2 = UUID(uuidString: "AAAA2222-0000-0000-0000-000000000002")!
        let t1 = ISO8601DateFormatter().date(from: "2026-12-15T09:00:00Z")!
        let t2 = ISO8601DateFormatter().date(from: "2026-12-15T11:00:00Z")!

        var bundle = PlainDataBundle(tasks: [
            TaskItem(id: id1, text: "任务一", isDone: false, dayKey: "2026-12-15", createdAt: t1),
            TaskItem(id: id2, text: "任务二", isDone: false, dayKey: "2026-12-15", createdAt: t1)
        ])

        // 少于 4 位拒绝
        XCTAssertThrowsError(try PlainDataEngine.markTaskDone(in: &bundle, idQuery: "aaa", now: t1)) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "INVALID_TASK_ID")
        }

        // 歧义前缀拒绝
        XCTAssertThrowsError(try PlainDataEngine.markTaskDone(in: &bundle, idQuery: "aaaa", now: t1)) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "TASK_ID_AMBIGUOUS")
        }

        // 唯一前缀命中并更新 completedAt
        let firstOutcome = try PlainDataEngine.markTaskDone(in: &bundle, idQuery: "aaaa1", now: t1)
        XCTAssertFalse(firstOutcome.wasAlreadyDone)
        XCTAssertTrue(firstOutcome.task.isDone)
        XCTAssertEqual(firstOutcome.task.completedAt, t1)

        // 重复 done 幂等且不覆写原 completedAt
        let secondOutcome = try PlainDataEngine.markTaskDone(in: &bundle, idQuery: id1.uuidString.lowercased(), now: t2)
        XCTAssertTrue(secondOutcome.wasAlreadyDone)
        XCTAssertEqual(secondOutcome.task.completedAt, t1)
    }

    func testNoteAddTagBehavior() throws {
        var bundle = PlainDataBundle()
        let now = Date()

        // 自动打标：URL -> 地址
        let n1 = try PlainDataEngine.addNote(to: &bundle, content: "https://example.com/docs", tag: nil, pinned: false, now: now)
        XCTAssertEqual(n1.tag, "地址")

        // 自动打标：命令 -> 命令
        let n2 = try PlainDataEngine.addNote(to: &bundle, content: "git status -sb", tag: nil, pinned: false, now: now)
        XCTAssertEqual(n2.tag, "命令")

        // 自动打标：手动 #标签 内容
        let n3 = try PlainDataEngine.addNote(to: &bundle, content: "#日报 今天完成了 IPC", tag: nil, pinned: true, now: now)
        XCTAssertEqual(n3.tag, "日报")
        XCTAssertEqual(n3.content, "今天完成了 IPC")
        XCTAssertTrue(n3.isPinned)

        // 显式指定 --tag "#工作"：归一化为 "工作" 且保留正文中的 "#"
        let n4 = try PlainDataEngine.addNote(to: &bundle, content: "#保留原样 正文", tag: "#工作", pinned: false, now: now)
        XCTAssertEqual(n4.tag, "工作")
        XCTAssertEqual(n4.content, "#保留原样 正文")

        // 非法标签 "--tag #" 报错
        XCTAssertThrowsError(try PlainDataEngine.addNote(to: &bundle, content: "abc", tag: "#", pinned: false, now: now)) { error in
            XCTAssertEqual((error as? FlashNoteError)?.code, "INVALID_ARGUMENT")
        }

        // note list 筛选与置顶排序
        let workNotes = try PlainDataEngine.listNotes(from: bundle, tag: "#工作")
        XCTAssertEqual(workNotes.count, 1)
        XCTAssertEqual(workNotes.first?.id, n4.id)

        let allNotes = try PlainDataEngine.listNotes(from: bundle, tag: nil)
        XCTAssertEqual(allNotes.first?.id, n3.id) // 置顶排在最前
    }
}
