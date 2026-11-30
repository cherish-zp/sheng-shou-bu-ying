import Foundation

/// 诊断日志工具：写入 ~/Library/Application Support/圣手捕影/diag.log。
/// 非沙盒 App 可写任意位置，便于调试热键/截图等问题。
/// 性能：串行队列 + 常驻 FileHandle + 缓存 formatter（此前每条日志新建
/// ISO8601DateFormatter 并 open/seek/write/close 一次，调用点多在主线程热路径）。
/// 保留策略：默认只保留最近 1 天（用户定案；此前无限积累——2.0MB/2.7 万行、
/// 最早 30 天前）。启动后首次写入触发清理，此后每小时至多重写一次。
enum DiagLog {
    static let logURL: URL = {
        let dir = AppSupportDirectory.url
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("diag.log")
    }()

    /// 日志保留窗口：1 天。
    static let maxAge: TimeInterval = 24 * 3600
    /// 清理节流：两次清理至少间隔 1 小时（清理 = 全文件重写，不能每条日志都做）。
    private static let purgeInterval: TimeInterval = 3600

    /// 串行写队列：保证行序，同时把 ISO8601DateFormatter（线程限定）约束到单线程。
    private static let queue = DispatchQueue(label: "com.zp.shengshoubuying.diag")
    private static let formatter = ISO8601DateFormatter()
    /// 常驻追加句柄（队列内独占使用）。
    private static var handle: FileHandle?
    /// 上次清理时刻（distantPast 保证启动后首次写入即触发清理）。
    private static var lastPurge = Date.distantPast

    static func write(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        queue.sync {
            purgeIfNeededLocked()
            if handle == nil {
                handle = try? FileHandle(forWritingTo: logURL)
                handle?.seekToEndOfFile()
            }
            if let handle = handle {
                handle.write(data)
            } else {
                // 首次创建（文件不存在时 forWritingTo 失败）
                try? data.write(to: logURL)
                handle = try? FileHandle(forWritingTo: logURL)
                handle?.seekToEndOfFile()
            }
        }
    }

    // MARK: - 保留 1 天（滚动清理）

    /// 过滤保留窗口内的日志行（纯函数，便于单测）。无 [时间戳] 前缀的行视为
    /// 前一条日志的延续（如堆栈行），跟随父行去留——不把一条日志拆成残体。
    static func retainedLines(_ lines: [String], now: Date, maxAge: TimeInterval) -> [String] {
        let cutoff = now.addingTimeInterval(-maxAge)
        var kept: [String] = []
        var parentKept = false
        for line in lines {
            if let timestamp = timestamp(of: line) {
                parentKept = timestamp >= cutoff
                if parentKept { kept.append(line) }
            } else if parentKept {
                kept.append(line)
            }
            // 父行被丢 → 延续行一并丢；首行即延续且无父 → 丢
        }
        return kept
    }

    /// 清理超龄日志：读全文件 → 过滤 → 重写。注入 url 供测试使用。
    static func purge(url: URL = logURL, now: Date = Date(), maxAge: TimeInterval = maxAge) {
        queue.sync {
            purgeLocked(url: url, now: now, maxAge: maxAge)
        }
    }

    /// 节流入口：启动后首次写入 + 每小时至多一次重写。
    private static func purgeIfNeededLocked() {
        guard Date().timeIntervalSince(lastPurge) >= purgeInterval else { return }
        lastPurge = Date()
        purgeLocked(url: logURL, now: Date(), maxAge: maxAge)
    }

    /// 队列内清理：重写前必须关闭常驻句柄（truncate 后句柄偏移失效），
    /// 重写后重新打开并定位到末尾；注入文件（测试）不触碰全局句柄。
    private static func purgeLocked(url: URL, now: Date, maxAge: TimeInterval) {
        guard let raw = try? String(contentsOf: url, encoding: .utf8), !raw.isEmpty else { return }
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let kept = retainedLines(lines, now: now, maxAge: maxAge)
        guard kept.count != lines.count else { return }
        let isGlobal = url == logURL
        if isGlobal {
            try? handle?.close()
            handle = nil
        }
        let data = kept.joined(separator: "\n")
            .appending(kept.isEmpty ? "" : "\n")
            .data(using: .utf8) ?? Data()
        try? data.write(to: url)
        if isGlobal {
            handle = try? FileHandle(forWritingTo: url)
            handle?.seekToEndOfFile()
        }
    }

    /// 解析行首 `[ISO8601]` 时间戳；无前缀的行返回 nil（延续行）。
    private static func timestamp(of line: String) -> Date? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
        return ISO8601DateFormatter().date(from: String(line[line.index(after: line.startIndex)..<end]))
    }
}
