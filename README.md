# Memtree

> 在结构中理解，在脉络中记忆，零摩擦制卡，纯本地极速隐私。

纯本地离线的知识管理与记忆应用（iOS 17+ / iPadOS / macOS 14+）：
**幕布式树状大纲 + 一键思维导图 + FSRS 间隔重复闪卡**，原生读写 Anki `.apkg`。

- 无账号、无服务器、无网络权限——全部数据位于设备沙盒的 SQLite。
- 大纲节点是唯一真实数据源：卡片只是节点的动态投影，任何视图中编辑都实时同步。
- 题型：结构化问答卡（`qa_note` / `qa_children`）与 Anki 兼容的行内挖空 `{{c1::答案::提示}}`。

## 文档

- [架构蓝图](docs/ARCHITECTURE.md)
- [数据库设计](docs/DATABASE.md) · [完整 DDL](Packages/MindAnkiCore/Sources/MindAnkiDatabase/Resources/SchemaV1.sql)
- [.apkg 映射设计](docs/APKG_MAPPING.md)

## 构建

```bash
# 领域核心包（全部业务逻辑与测试）
cd Packages/MindAnkiCore && swift test          # macOS
scripts/linux-test.sh                            # Linux / CI

# App（Xcode 16+）
brew install xcodegen && xcodegen && open Memtree.xcodeproj
```

## 进度

| 里程碑 | 状态 |
| --- | --- |
| M0 架构蓝图与仓库初始化 | ✅ |
| M1 数据层、节点-闪卡同步引擎、FSRS 调度器 | ⏳ |
| M2 幕布式大纲编辑器 | ⏳ |
| M3 思维导图与记忆热力图层 | ⏳ |
| M4 复习大厅、统计、`.apkg` 导入导出 | ⏳ |
