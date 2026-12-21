# Memtree 架构蓝图

> 「在结构中理解，在脉络中记忆，零摩擦制卡，纯本地极速隐私。」

Memtree（代号 MindAnki）是 iOS 17+ / macOS 14+ 的纯本地大纲 + 思维导图 + FSRS 间隔重复应用。
本文档是阶段 0 的架构基线，后续里程碑只追加、不推翻。

## 1. 仓库结构

```
Memtree/
├── project.yml                      # XcodeGen 工程定义（唯一真源，.xcodeproj 不入库）
├── Memtree/                         # App Target（SwiftUI Multiplatform，单 target 双平台）
│   ├── App/                         # @main、AppModel（@Observable，持有 AppDatabase）
│   ├── Navigation/                  # RootView：macOS/iPad = NavigationSplitView，iPhone = TabView
│   ├── Features/
│   │   ├── Library/                 # 文件夹/文档树、FTS5 搜索            (M2)
│   │   ├── Outliner/                # 大纲编辑器、NSTextView/UITextView 桥接 (M2)
│   │   ├── MindMap/                 # Canvas 导图、布局引擎、底部悬浮编辑栏 (M3)
│   │   ├── Cards/                   # 合并卡片页（今日复习 + 三档筛选 + 旗标/收藏/熟悉）
│   │   ├── Review/                  # 三档卡片学习会话、导图脉络抽屉        (M4)
│   │   ├── Settings/                # 外观、导图默认、旗标名称、FSRS 与同步设置
│   │   └── Statistics/              # Swift Charts 统计                    (M4)
│   ├── Platform/
│   │   ├── macOS/                   # Settings、键盘命令、NSTextView 桥接
│   │   └── iOS/                     # KeyboardAccessoryToolbar、触觉反馈、UITextView 桥接
│   ├── DesignSystem/                # 颜色、徽章、挖空胶囊样式等共享组件
│   ├── Resources/Assets.xcassets
│   └── Supporting/                  # entitlements（macOS 沙盒、无网络权限）
├── MemtreeTests/                    # UI 层 / ViewModel 测试
├── Packages/MindAnkiCore/           # ★ 本地 Swift Package：全部领域逻辑，可在 Linux 上 `swift test`
│   ├── Package.swift
│   ├── Sources/
│   │   ├── MindAnkiModels/          # 纯值类型：Folder/Document/OutlineNode/Flashcard/ReviewLog…
│   │   ├── MindAnkiFSRS/            # FSRS-5 参数 + 记忆模型 + 调度器（M1）
│   │   ├── MindAnkiSync/            # 挖空解析/编辑、#标签解析、节点→卡片差分规划器
│   │   ├── MindAnkiDatabase/        # GRDB：迁移、Record 映射、Repository（M1）
│   │   │   └── Resources/SchemaV1.sql
│   │   ├── MindAnkiApkg/            # 全版本 .apkg 读取（2.0/2.1/2.1.50+ zstd）、schema-11 DDL、SHA-1/csum、模板
│   │   │   └── Resources/Templates/ # MindAnki Basic / Cloze HTML+CSS
│   │   └── MindAnkiCore/            # 伞模块：@_exported 全部子模块
│   └── Tests/                       # Swift Testing，每个模块一个测试 target
└── docs/
    ├── ARCHITECTURE.md              # 本文件
    ├── DATABASE.md                  # 本地 SQLite 设计说明
    └── APKG_MAPPING.md              # .apkg ⇄ 本地模型映射
```

## 2. 模块依赖

```mermaid
flowchart TD
    App["Memtree App (SwiftUI)"] --> Core["MindAnkiCore (umbrella)"]
    Core --> Apkg[MindAnkiApkg]
    Core --> DB[MindAnkiDatabase]
    Apkg --> DB
    Apkg --> Sync
    Apkg --> ZIP[(ZIPFoundation)]
    Apkg --> ZSTD[(facebook/zstd)]
    DB --> GRDB[(GRDB.swift 7)]
    DB --> Sync[MindAnkiSync]
    DB --> FSRS[MindAnkiFSRS]
    Sync --> Models[MindAnkiModels]
    FSRS --> Models
```

规则：
- `Models` / `FSRS` / `Sync` 为**纯函数层**，零第三方依赖、零 I/O，测试毫秒级。
- 只有 `Database` 与 `Apkg` 接触 SQLite / 文件系统。
- App Target 不直接写 SQL，只调用 Repository（M1）与 `@Observable` 的 Store。
- 全部模块可在 Linux 编译（`CryptoKit` 不可用 → 内置 SHA-1；正则用手写扫描器）。

## 3. 单一真实数据源（SSOT）数据流

```mermaid
sequenceDiagram
    participant UI as 大纲/导图/复习卡片编辑
    participant Repo as NodeRepository (M1)
    participant Planner as CardPlanner (纯函数)
    participant SQL as SQLite 事务
    UI->>Repo: updateNode(content, note, qaMode)
    Repo->>SQL: BEGIN; UPDATE outline_nodes
    Repo->>SQL: SELECT id, card_type, cloze_index FROM flashcards WHERE node_id=?
    Repo->>Planner: plan(desired: slots(content, qaMode), existing)
    Planner-->>Repo: inserts / retypes / deletes
    Repo->>SQL: 应用差分 + 重建 node_tags
    Repo->>SQL: COMMIT (FTS5 / updated_at 由触发器维护)
    SQL-->>UI: GRDB ValueObservation 推送 → 三个视图同时刷新
```

关键决策：
| 决策 | 理由 |
| --- | --- |
| 卡片表**不存文本**，渲染时投影节点 | 编辑任何视图都天然同步，不存在“卡片副本过期” |
| 卡片槽位 = `(node_id, cloze_index)` 唯一 | 问答卡固定槽 0：`qa_note ⇄ qa_children` 切换只改类型、**保留 FSRS 进度**；挖空 `cN` 占槽 N |
| 差分在 Swift（`CardPlanner`）而非 SQL 触发器 | SQLite 触发器无法可靠做 `{{cN::}}` 解析；放在同一写事务中，原子性等价 |
| 结构性一致性放在 SQL 触发器 | 父子同文档校验、移动节点带走卡片、FTS 同步、`updated_at` 冒泡——任何写路径都无法绕过 |
| `sort_order REAL` 分数索引 | 插入/拖拽只写 1 行；精度耗尽时（M2）对该父节点批量重排 |
| 日期存 REAL unix 秒 | 到期队列范围扫描与 FSRS 天数计算无需解析字符串 |
| `DatabasePool` + WAL | 复习界面读取与大纲自动保存写入并发不阻塞 |

## 4. 并发模型（Swift 6 Strict Concurrency）

- `AppDatabase` 为 `Sendable` final class，内部只持有 GRDB 的 `DatabaseWriter`（线程安全）。
- 所有 Model 为 `Sendable` 值类型；跨 actor 传递无需拷贝保护。
- UI Store 均 `@MainActor @Observable`；写操作 `await writer.write {}` 在 GRDB 串行写队列执行。
- 观察：GRDB `ValueObservation` → `AsyncSequence` → MainActor Store。

## 5. 平台适配策略

| 能力 | macOS | iPadOS | iOS (iPhone) |
| --- | --- | --- | --- |
| 外壳 | `NavigationSplitView` 侧栏 | 同 macOS（regular 宽度） | 底部 `TabView` |
| 大纲输入 | `NSTextView` 桥接，全键盘命令 | `UITextView` + 硬件键盘命令 | `UITextView` + `KeyboardAccessoryToolbar` |
| 大纲+导图分屏 | ✅ | ✅ 横屏 | ❌（一键切换） |
| 导图手势 | 滚轮/触控板缩放、右键菜单 | 捏合、长按菜单 | 捏合、长按菜单 |
| 复习快捷键 | `Space` 翻面、`1-4` 评分、`M` 导图、`E` 编辑 | 硬件键盘同 macOS | `sensoryFeedback` 触觉 |

## 6. 里程碑

| 阶段 | 交付 |
| --- | --- |
| **M0** | 仓库骨架、Schema v1 + 迁移、领域模型、挖空/标签/差分纯函数、FSRS 参数与记忆公式、Anki schema-11 常量与模板，全部带测试；全版本 `.apkg` 读取层（zstd + protobuf + schema 11/18 归一化） |
| M1 | Repository 层（节点 CRUD + 卡片同步 + 标签）、FSRS 完整调度器（短期步进/模糊）、复习队列查询、示例知识库 |
| M2 | 侧栏文档树、大纲编辑器（桥接文本视图、键盘命令、聚焦、挖空渲染、设卡徽章） |
| M3 | 导图布局引擎（Reingold–Tilford/Walker 线性改进）、Canvas 渲染、分屏联动、热力图层、分支复习 |
| M4 | 复习大厅与上下文抽屉、卡片浏览器、Swift Charts 统计、`.apkg` 导入导出闭环 + 集成测试 |

## 7. 构建与测试

```bash
# 核心包（macOS 或 Linux，Swift 6.0+；Linux 需 libsqlite3-dev）
cd Packages/MindAnkiCore && swift test

# App（macOS + Xcode 16+）
brew install xcodegen
xcodegen            # 生成 Memtree.xcodeproj
open Memtree.xcodeproj
```
