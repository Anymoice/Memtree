# Memtree

> 在结构中理解，在脉络中记忆，零摩擦制卡，纯本地极速隐私。

纯本地离线的知识管理与记忆应用（iOS 17+ / iPadOS / macOS 14+）：
**以思维导图为核心的知识树 + 依附导图节点制卡 + FSRS 间隔重复**，原生读写 Anki `.apkg`。

- 无账号、无服务器——全部数据位于本地 SQLite；仅「检查更新」访问 GitHub，iCloud 同步为可选项。
- 大纲节点是唯一真实数据源：卡片只是节点的动态投影，任何视图中编辑都实时同步。
- 题型：**分支卡**（选中导图节点 →「制卡」，本节点为问题、整个分支为答案）、问答卡（答案为备注）与 Anki 兼容的行内挖空 `{{c1::答案::提示}}`。

## 思维导图

打开文档默认进入导图（可在设置中改为大纲），导图与大纲是同一棵树的两种视图：

- **五种结构**：双向导图、向右 / 向左逻辑图、组织架构、目录树（二维空间包络算法确保分支连线自动避让不等宽节点框）。
- **十套协调配色（带直观色卡预览）**：晴空、薄荷、晨雾、竹青、柠光、晴紫、樱粉、暖砂、墨夜、星夜；画布、节点块与分支线条协调统一。
- **四种连线**：柔和曲线、圆角折线、直线、渐细枝干。
- **大规模节点虚拟化引擎**：单 `Canvas` 视口裁剪渲染 + 记忆化 `O(N)` 布局，数千节点依旧流畅丝滑；单击零延迟精准选中并支持 iOS 触感反馈。
- **一级文字样式、节点调宽与原地行内备注**：悬浮底栏前置标题层级（H1–H3）、加粗、斜体、下划线、删除线、颜色高亮与节点宽度；点击「备注」直接在导图节点内部原地编辑，无需跳转新页面。
- **XMind 风格标注与大括号概要套件**：跨分支曲线箭头引用、拖拽框选打组、分支虚线外框与**大括号概要总结（Summary Brace）**、多级自动序号（`1.` / `1.1` / `①` / `A.` / `Ⅰ.`）以及优先级、进度扇形与彩色图标标记。
- **高阶生产力与多格式无损导出**：45 步事务级撤销/重做（`⌘Z` / `⇧⌘Z`，无损恢复已删分支及 FSRS 排期）、导图内实时搜索定位（`⌘F`）、鸟瞰小地图、背诵自测遮罩模式、节点图片附件与行内 LaTeX 公式排版，支持导出**矢量 PDF**、PNG、**Markdown (`.md`)**、**OPML (`.opml`)** 与 `.apkg`。
- **智能批量制卡、渐进揭晓复习与离线朗读**：一键批量智能制卡、卡片多选批量操作栏与顽固难点（Leech）诊断；复习支持分支卡**逐条渐进揭晓**、**左/上/右滑手势秒评**、纯本地离线 TTS 朗读（`V`）以及**默写逐字比对校验**。
- **365 天双维度热力矩阵与系统级能力**：统计面板包含 365 天复习/手打编辑字数热力图、Swift Charts 按住滑动探针、各导图掌握度榜、FSRS 记忆半衰期阶梯与 24 小时黄金学习时段；内置**面容/触控 ID 隐私锁**、**每日智能本地复习提醒**、**本地自动滚动快照保险箱**以及 **Spotlight 聚焦搜索与苹果「快捷指令」**。

## 下载安装

到 [Releases](https://github.com/Anymoice/Memtree/releases/latest) 下载最新版本：

| 平台 | 文件 | 安装方式 |
| --- | --- | --- |
| macOS 14+（Apple 芯片 / Intel 通用） | `Memtree-x.y.z-macOS.dmg` | 打开 DMG，把 Memtree 拖进「应用程序」。首次启动：在「应用程序」里**右键 Memtree →「打开」→「打开」**（未经 Apple 公证的应用需要这一步；macOS 15 也可在「系统设置 → 隐私与安全性」中点「仍要打开」）。 |
| iOS / iPadOS 17+ | `Memtree-x.y.z-iOS.ipa` | 未签名 IPA，用 [AltStore](https://altstore.io) / [SideStore](https://sidestore.io) / [Sideloadly](https://sideloadly.io) 以自己的 Apple ID 签名安装。免费 Apple ID 签名 7 天有效，AltStore 会自动续签。 |

### 更新

- **macOS**：设置 →「检查软件更新」，发现新版本后点「下载并安装」，应用会自动替换并重启（若位于只读目录则自动下载打开 `.dmg`；若仓库为私有，可自动复用本机 `gh` 登录凭证或在设置中填入只读 GitHub 访问令牌）。
- **iOS**：设置 →「检查软件更新」可直接**在应用内下载最新 `.ipa` 安装包**（兼容公开与私有仓库），下载完成后通过系统原生分享面板交由 AltStore / SideStore 签名覆盖安装；若仓库为公开，也可在 AltStore / SideStore 中添加源 `https://github.com/Anymoice/Memtree/releases/latest/download/altstore-source.json`。

### 云同步（iCloud 与百度网盘）

- **百度网盘无后端双向同步（免费构建开箱可用）**：设置 →「百度网盘同步」，填入在 `pan.baidu.com/union` 创建的个人应用 `AppKey` 与网盘应用目录名，浏览器一键授权后即可通过 `SyncSnapshot`（最后写入者优先 + 删除墓碑）在 Mac、iPhone 与 iPad 间双向合并同步，凭证仅加密保存在本机钥匙串。
- **iCloud 同步**：基于 `CKSyncEngine`（CloudKit 私有数据库，记录级增量同步、最后写入者优先、离线队列）。CloudKit 只对**付费 Apple Developer 账号签名**的构建开放，拥有开发者账号时这样构建即可启用：

```bash
xcodegen
xcodebuild -scheme Memtree -configuration Release \
  DEVELOPMENT_TEAM=<你的 Team ID> \
  MEMTREE_CLOUDKIT=YES \
  CODE_SIGN_ENTITLEMENTS=Memtree/Supporting/Memtree-CloudKit.entitlements
```

（需要在开发者后台创建 iCloud 容器 `iCloud.com.anymoice.memtree`，或把代码与 entitlements 中的容器 ID 改成你自己的。）

## 功能

- **大纲**：Return 新建、Tab / ⇧Tab 缩进、⇧Return 备注、⌘⌥↑↓ 移动、空节点 ⌫ 删除、圆点聚焦（Hoist）+ 面包屑、拖拽排序；iOS 键盘上方快捷工具栏。
- **制卡**：⌘K 设为问答卡（有备注 → 备注作答案；有子节点 → 子节点列表作答案），⌘⇧C 把选中文字变成挖空（自动编号），`#标签`。
- **思维导图**：一键切换 / 左右分屏联动，缩放平移、折叠、导图内直接编辑（Tab / Return / ⌘K），记忆热力图层，右键「复习此分支」。
- **复习**：FSRS-5，四档评分显示预估间隔，Space 翻面、1–4 评分、M 导图定位、E 原地编辑、⌘Z 撤销；每日队列 + 文档 / 分支 / 标签 / 错题本专项突击（可选不计入排期）。
- **Anki 互通**：导入 Anki 2.0 / 2.1 / 2.1.50+（zstd + protobuf）全部 `.apkg` 格式（含媒体与复习进度），导出标准 `.apkg`（Anki 桌面 / AnkiMobile / AnkiDroid 可直接打开，重复导出会更新而非重复）。
- **卡片浏览器** 与 **学习统计**（每日复习、正确率、30 天预测、状态分布、连续天数）。

## 文档

- [架构蓝图](docs/ARCHITECTURE.md)
- [数据库设计](docs/DATABASE.md) · [DDL v1](Packages/MindAnkiCore/Sources/MindAnkiDatabase/Resources/SchemaV1.sql) · [v2 同步迁移](Packages/MindAnkiCore/Sources/MindAnkiDatabase/Resources/SchemaV2.sql)
- [.apkg 映射设计](docs/APKG_MAPPING.md)

## 从源码构建

```bash
# 领域核心包（全部业务逻辑与测试）
cd Packages/MindAnkiCore && swift test          # macOS
scripts/linux-test.sh                            # Linux / CI

# App（Xcode 16+）
brew install xcodegen && xcodegen && open Memtree.xcodeproj
```

发布：推送 `v*` 标签（或手动运行 Release 工作流），GitHub Actions 会构建 macOS DMG / ZIP、iOS IPA 与 AltStore 源并发布到 Releases。

## 进度

| 里程碑 | 状态 |
| --- | --- |
| M0 架构蓝图与仓库初始化 | ✅ |
| M1 数据层、节点-闪卡同步引擎、FSRS 调度器 | ✅ |
| M2 大纲编辑器 | ✅ |
| M3 思维导图与记忆热力图层 | ✅ |
| M4 复习大厅、统计、`.apkg` 导入导出 | ✅ |
| M5 安装包、应用内更新、iCloud 同步 | ✅（iCloud 需开发者签名） |
