import XCTest
import Foundation

/// TDD: diag.log 默认只保留最近 1 天（用户定案）。现状实证：日志无限积累
/// 2.0MB / 2.7 万行、最早 30 天前——需要滚动清理超龄行。
final class DiagLogRetentionTests: XCTestCase {

    private let fmt = ISO8601DateFormatter()

    private func line(_ iso: String, _ msg: String) -> String {
        "[\(iso)] \(msg)"
    }

    private func date(_ iso: String) -> Date {
        fmt.date(from: iso)!
    }

    /// 超龄行（>24h）丢弃、窗口内行保留（边界差 1 分钟两侧行为不同）。
    /// now=11-30T12:00 → cutoff=11-29T12:00。
    func test_retainedLines_dropsOlderThanOneDay() {
        let now = date("2026-11-30T12:00:00Z")
        let lines = [
            line("2026-11-29T13:00:00Z", "23h 前——保留"),
            line("2026-11-29T12:00:01Z", "距超龄还差 1 分钟——保留"),
            line("2026-11-29T11:59:00Z", "超龄 1 分钟——丢弃"),
            line("2026-11-01T13:55:04Z", "30 天前——丢弃"),
        ]
        let kept = DiagLog.retainedLines(lines, now: now, maxAge: 86400)
        guard kept.count == 2 else {
            return XCTFail("只保留窗口内 2 行（实际 \(kept.count)：\(kept)）")
        }
        XCTAssertTrue(kept[0].contains("23h 前"))
        XCTAssertTrue(kept[1].contains("还差 1 分钟"))
    }

    /// 多行日志的延续行（无 [时间戳] 前缀，如堆栈行）跟随其父行去留——
    /// 保证不把一条日志拆成残体。
    func test_retainedLines_continuationLineFollowsParent() {
        let now = date("2026-11-30T12:00:00Z")
        let lines = [
            line("2026-11-30T11:00:00Z", "新日志"),
            "    at Foo.bar(Foo.swift:1)",
            line("2026-11-01T13:55:04Z", "旧日志"),
            "    at Old.baz(Old.swift:2)",
        ]
        let kept = DiagLog.retainedLines(lines, now: now, maxAge: 86400)
        guard kept.count == 2 else {
            return XCTFail("应保留新日志及其延续行（实际 \(kept.count)：\(kept)）")
        }
        XCTAssertTrue(kept[0].contains("新日志"))
        XCTAssertTrue(kept[1].contains("Foo.bar"), "新日志的堆栈延续行必须保留")
    }

    /// purge 重写注入文件：超龄行清除、当日行保留，且之后全局写入通道不受影响。
    func test_purge_rewritesFileKeepingLastDayOnly() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("diagpurge-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("diag.log")
        let old = "[\(fmt.string(from: Date().addingTimeInterval(-30 * 86400)))] ancient\n"
        let fresh = "[\(fmt.string(from: Date()))] fresh\n"
        try? (old + fresh).data(using: .utf8)!.write(to: url)

        DiagLog.purge(url: url, now: Date(), maxAge: 86400)

        let content = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        XCTAssertFalse(content.contains("ancient"), "超龄日志必须清除")
        XCTAssertTrue(content.contains("fresh"), "当日日志必须保留")

        // 清理后全局写入通道不失效（write 重开句柄正常落盘）
        DiagLog.write("after-purge-marker")
        XCTAssertTrue(FileManager.default.fileExists(atPath: DiagLog.logURL.path))
    }
}
