import Foundation
import GRDB
import MindAnkiModels

/// Built-in starter content installed on first launch: a user guide and a
/// sample knowledge base demonstrating Q&A (note / children) and cloze cards.
public enum SampleLibrary {
    /// Lightweight declarative outline used to seed documents.
    public struct Item: Sendable {
        public var content: String
        public var note: String?
        public var qa: QACardMode
        public var collapsed: Bool
        public var children: [Item]

        public init(_ content: String, note: String? = nil, qa: QACardMode = .none, collapsed: Bool = false, _ children: [Item] = []) {
            self.content = content
            self.note = note
            self.qa = qa
            self.collapsed = collapsed
            self.children = children
        }
    }

    /// Installs the sample library once (tracked in `app_settings`). Returns true if installed now.
    @discardableResult
    public static func installIfNeeded(_ database: AppDatabase, now: Date = .now) throws -> Bool {
        try database.writer.write { db in
            if try SettingsRepository.value(db, Bool.self, for: .sampleInstalled) == true { return false }
            let hasDocs = try Document.fetchCount(db) > 0
            if !hasDocs { try install(db, now: now) }
            try SettingsRepository.set(db, true, for: .sampleInstalled)
            return !hasDocs
        }
    }

    public static func install(_ db: Database, now: Date = .now) throws {
        var folder = Folder(name: "示例", sortOrder: 1, createdAt: now)
        try folder.insert(db)
        try insertDocument(db, title: "Memtree 使用指南", folderID: folder.id, order: 1, items: guide, now: now)
        try insertDocument(db, title: "数据结构 · 树与二叉树", folderID: folder.id, order: 2, items: dataStructures, now: now)
    }

    @discardableResult
    public static func insertDocument(_ db: Database, title: String, folderID: RowID?, order: Double, items: [Item], now: Date) throws -> Document {
        var doc = Document(folderID: folderID, title: title, sortOrder: order, createdAt: now, updatedAt: now)
        try doc.insert(db)
        func add(_ item: Item, parent: RowID?, order: Double) throws {
            var node = OutlineNode(
                documentID: doc.id!, parentID: parent, sortOrder: order,
                content: item.content, note: item.note, isCollapsed: item.collapsed, qaCardMode: item.qa,
                createdAt: now, updatedAt: now
            )
            try node.insert(db)
            try CardSync.afterEdit(db, node: node, now: now)
            for (i, child) in item.children.enumerated() {
                try add(child, parent: node.id, order: Double(i + 1))
            }
        }
        for (i, item) in items.enumerated() { try add(item, parent: nil, order: Double(i + 1)) }
        return doc
    }

    // MARK: Content

    static let guide: [Item] = [
        Item("欢迎使用 Memtree：在结构中理解，在脉络中记忆", [
            Item("大纲即笔记：每一行是一个节点，可无限层级嵌套"),
            Item("点击节点前的圆点可以「聚焦」进入该子树，顶部面包屑可返回"),
            Item("打开文档默认显示思维导图，右上角可切换「导图 / 大纲 / 分屏」"),
            Item("导图工具栏「外观」可换结构（双向 / 逻辑图 / 组织架构 / 目录树）、配色与连线"),
        ]),
        Item("键盘操作（Mac）", collapsed: false, [
            Item("Return 新建同级，Tab / Shift+Tab 缩进 / 反缩进"),
            Item("Shift+Return 编辑备注；空节点按 Backspace 删除"),
            Item("⌘⌥↑ / ⌘⌥↓ 上下移动节点"),
            Item("⌘K 制卡（本节点 + 整个分支 = 一张卡）；选中文字按 ⌘⇧C 挖空"),
            Item("⌘B / ⌘I / ⌘U 加粗、斜体、下划线；⌘↩ 标记完成"),
        ]),
        Item("零摩擦制卡 #入门", [
            Item("问答卡（备注作答案）：Memtree 的核心原则是什么？", note: "大纲节点是唯一真实数据源，卡片只是节点的投影。", qa: .note),
            Item("分支卡：在导图中选中节点点「制卡」，答案包含什么？", qa: .children, [
                Item("本节点下的整个分支", [
                    Item("直接子节点"),
                    Item("以及更深层的所有子孙节点"),
                ]),
                Item("每个子节点的备注也会一起显示"),
            ]),
            Item("挖空卡：Memtree 使用 {{c1::FSRS}} 算法安排复习，挖空语法兼容 {{c2::Anki::软件名}}"),
        ]),
        Item("复习", [
            Item("「今日复习」汇总所有到期卡片与每日新卡"),
            Item("复习时：Space 翻面，1/2/3/4 评分，M 打开导图定位，E 原地编辑"),
            Item("在导图上右键 / 长按父节点，可「复习此分支下的所有卡片」"),
        ]),
    ]

    static let dataStructures: [Item] = [
        Item("二叉树基础 #数据结构", [
            Item("二叉树第 i 层最多有多少个结点？", note: "2^(i-1) 个（i ≥ 1）", qa: .note),
            Item("深度为 k 的二叉树最多有 {{c1::2^k − 1}} 个结点"),
            Item("对任意二叉树，若叶子数为 n0、度为 2 的结点数为 n2，则 {{c1::n0 = n2 + 1}}"),
            Item("二叉树的遍历方式", qa: .children, [
                Item("先序：根 → 左 → 右"),
                Item("中序：左 → 根 → 右"),
                Item("后序：左 → 右 → 根"),
                Item("层序：按层从上到下、从左到右"),
            ]),
        ]),
        Item("二叉搜索树 BST #数据结构", [
            Item("BST 的中序遍历结果是 {{c1::有序序列::顺序特征}}"),
            Item("BST 查找的平均时间复杂度为 {{c1::O(log n)}}，最坏为 {{c2::O(n)}}"),
        ]),
        Item("红黑树 #数据结构 #面试", [
            Item("红黑树的五条性质", qa: .children, [
                Item("每个结点是红色或黑色"),
                Item("根结点是黑色"),
                Item("叶子（NIL）结点是黑色"),
                Item("红色结点的两个子结点都是黑色"),
                Item("任一结点到其每个叶子的路径包含相同数目的黑色结点"),
            ]),
            Item("红黑树的高度上界是多少？", note: "2·log₂(n + 1)，因此查找、插入、删除均为 O(log n)。", qa: .note),
            Item("插入后修复时，叔叔结点为红色需要 {{c1::变色}}，为黑色需要 {{c2::旋转}}"),
        ]),
        Item("堆 #数据结构", collapsed: true, [
            Item("大顶堆：每个结点的值都 {{c1::大于等于}} 其子结点的值"),
            Item("建堆的时间复杂度是多少？", note: "O(n)（自底向上下沉）", qa: .note),
        ]),
    ]
}
