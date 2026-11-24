import AppKit

/// 网格平铺构造器（通用页/快捷键页共用——「多列平铺、右边对齐、排满」统一语言）。
/// NSGridView 按 columns 切行，xPlacement .fill 列宽均匀铺满；尺寸完全由
/// 内容驱动（box 内容四边恒等约束 + 外部 arranged 拉宽循环决定）。
enum GridBuilder {
    static func make(views: [NSView], columns: Int) -> NSView {
        let cols = max(columns, 1)
        var rows: [[NSView]] = []
        for chunk in stride(from: 0, to: views.count, by: cols) {
            rows.append(Array(views[chunk..<min(chunk + cols, views.count)]))
        }
        let grid = NSGridView(views: rows)
        grid.xPlacement = .fill
        grid.rowSpacing = 8
        grid.columnSpacing = 14
        grid.translatesAutoresizingMaskIntoConstraints = false
        return grid
    }
}
