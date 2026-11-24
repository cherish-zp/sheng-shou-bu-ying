import AppKit

/// 网格平铺构造器（通用页/快捷键页共用——「多列平铺、右边对齐、排满」统一语言）。
/// 实现：columns 条竖栈轮转分配 + 等宽横排——布局完全可预测
/// （NSGridView 的 yPlacement 行高行为黑盒，真机实证行间异常空隙，弃用）。
enum GridBuilder {
    static func make(views: [NSView], columns: Int) -> NSView {
        let cols = max(columns, 1)
        var columnStacks: [NSStackView] = (0..<cols).map { _ in
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 8
            return stack
        }
        // 轮转分配：第 i 项进第 i%cols 列——各列高度均衡
        for (index, view) in views.enumerated() {
            columnStacks[index % cols].addArrangedSubview(view)
        }
        let holder = NSStackView(views: columnStacks)
        holder.orientation = .horizontal
        holder.distribution = .fillEqually
        holder.alignment = .top
        holder.spacing = 14
        holder.translatesAutoresizingMaskIntoConstraints = false
        return holder
    }
}
