# `.apkg` ⇄ Memtree 映射设计

实现位于 `MindAnkiApkg` 模块。阶段 0 已落地：schema-11 DDL（[`AnkiSchema.swift`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/AnkiSchema.swift)）、
`csum` 校验（纯 Swift SHA-1）、两套卡片模板（[`Templates/`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/Resources/Templates)）。
导入/导出引擎已完成：[`ApkgImporter`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/ApkgImporter.swift)、
[`ApkgExporter`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/ApkgExporter.swift)，
HTML ⇄ Markdown / 标签 / 媒体引用工具见 [`AnkiHTML`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/AnkiHTML.swift)，
GUID 约定与 SM-2 ⇄ FSRS 换算见 [`ApkgSupport.swift`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/ApkgSupport.swift)。

```swift
let report = try ApkgImporter(database: db, mediaDirectory: try AppPaths.mediaDirectory())
    .importPackage(at: url, into: folderID, options: .init(duplicatePolicy: .update, resetScheduling: false))
try ApkgExporter(database: db, mediaDirectory: try AppPaths.mediaDirectory())
    .export(documentIDs: ids, to: outURL, options: .init(includeScheduling: true, includeMedia: true))
```

## 1. 容器格式

`.apkg` = ZIP（`ZIPFoundation` 读写）：

| 条目 | 内容 | 导入 | 导出 |
| --- | --- | --- | --- |
| `collection.anki21` | SQLite，schema 11（Anki 2.1 旧版格式） | **优先读取** | **写入** |
| `collection.anki2` | SQLite，schema 11（Anki 2.0） | 回退读取 | 写入同内容（兼容老客户端） |
| `collection.anki21b` | zstd 压缩 SQLite，schema 18（Anki ≥2.1.50 默认） | 见 §5 | 不写 |
| `media` | JSON `{"0":"img.png",…}` | 解析并复制到沙盒 `Media/` | 写入 |
| `0`,`1`,… | 媒体文件本体 | 复制 + `sha1` 去重登记 `media_assets` | 写入 |

## 2. Anki schema 11 要点

- `col` 单行：`crt`(创建日 0 点，秒)、`mod`/`scm`(毫秒)、`ver=11`、JSON 列 `conf` `models` `decks` `dconf` `tags`。
- `notes`：`id`(毫秒时间戳)、`guid`、`mid`(模型 id)、`flds`(字段以 `\u{1F}` 分隔)、`sfld`(排序字段纯文本)、`csum`(= SHA-1(去 HTML 的排序字段) 前 8 位十六进制转整数)。
- `cards`：`nid`、`did`、`ord`（标准模板序号 / 挖空 `cN` 的 `N-1`）、`type`/`queue`/`due`/`ivl`/`factor`/`reps`/`lapses`/`left`。
- `revlog`、`graves`：导出时 `revlog` 可选写入复习历史；`graves` 为空表。

## 3. 导入映射

```mermaid
flowchart LR
    D["牌组名 考研政治::马原::唯物论"] --> F["文件夹 考研政治"]
    F --> Doc["文档 马原"]
    Doc --> N1["章节节点 唯物论"]
    N1 --> Q["笔记节点"]
```

| Anki | Memtree |
| --- | --- |
| 牌组名 `A::B::C::…` | 默认（`groupSubdecksAsChapters = true`）：第 1 段 → 文件夹；第 2 段 → 文档；第 3 段起 → 文档内章节父节点链（同名复用）。仅 1 段时 → 文档。`false` 时：除最后一段外均为嵌套文件夹，最后一段为文档。顶层位于 `into folderID`（缺省为库根目录）。同名文件夹 / 文档复用（追加），便于重复导入 |
| 笔记所属牌组 | 该笔记 `ord` 最小的卡片所在的 **原牌组**（筛选牌组中的卡片按 `odid` 归位）；无卡片的笔记归入 `Default` |
| 模型 `type=1`（Cloze） | 节点 `content` = 首个含挖空的字段（通常为 Text，`{{cN::}}` 原样保留），`note` = 其余非空字段以空行合并（Extra / Back Extra）；`qa_card_mode=none`，挖空卡由同步引擎自动生成 |
| 模型 `type=0`（标准） | `content` = 排序字段（为空时取首个非空字段），`note` = 其余非空字段以空行合并，`qa_card_mode=note`。多模板模型（如「正反向」）只导入 `ord=0` 卡片的进度，并给出警告 |
| `MindAnki Basic` / `MindAnki Cloze`（Memtree 自己导出的） | 由 `Breadcrumb` 字段（`A › B › C`）重建祖先节点链（按规范化文本查找/新建）；`Back` 以 `<ul class="ma-children">` 开头时 → `qa_card_mode=children`，列表项重建为子节点，列表后的内容为 `note`；GUID 为 `X:cloze` 的挖空笔记与 GUID 为 `X` 的问答笔记合并为同一节点（`content` 取挖空笔记的 Text） |
| `notes.tags`（空格分隔） | 追加为 `content` 末尾的 ` #tag`（`::` 层级转为 `/`，TagParser 不接受的字符替换为 `_`，纯数字标签加前缀 `_`）；已存在的同名标签不重复追加 |
| `notes.guid` | `anki_note_links.anki_guid`。重复导入同 GUID：`duplicatePolicy = .update`（默认）原地更新文本 / 备注 / 问答模式，位置不变；`.skip` 跳过。本库导出的派生 GUID（`mt.<salt>.<nodeID>`）在导入同一个库时直接定位原节点 |
| HTML | `<br>`/`<div>`/`<p>`/标题 → 换行；`<li>` → `- ` / `1. `；`<b>`/`<strong>` → `**x**`；`<i>`/`<em>` → `*x*`；`<img src="x">` → `![](x)`；`[sound:x]` 原样保留；`<style>`/`<script>`/注释丢弃；其余标签剥离（链接只保留文字）；实体解码；源码中的裸换行按 HTML 语义视为空格 |
| 媒体 | 只复制被笔记引用（`<img src>` / `[sound:]`）的文件；按 `sha1` 去重（库中已有相同内容 → 复用已有文件名）；文件名冲突 → `name-1.ext`、`name-2.ext`…，并改写节点中的引用；登记 `media_assets`。远程 URL / `data:` 不处理 |
| 事务 | 整个导入在一个写事务中完成；失败时回滚并删除本次已写入的媒体文件；`ApkgPackage` 的临时目录总会被清理 |

**可选导入复习进度**（`cards` → `flashcards`）：

| Anki `type` | FSRS `state` | 转换 |
| --- | --- | --- |
| 0 new | `new` | `due_at = now` |
| 1 learning / 3 relearning | `learning` / `relearning` | `due` 为秒时间戳 → `due_at` |
| 2 review | `review` | `due_at = crt + due·86400`；`scheduled_days = ivl`；`last_review_at = due_at − ivl`；`stability ≈ ivl`（`R(ivl)=0.9` 定义下的一阶近似）；`difficulty` 由 `factor` 线性映射：1300‰ → 10，3500‰ → 1（默认 2500‰ ≈ 5.1） |
| 1 learning / 3 relearning（无记忆数据） | — | learning：`stability` = FSRS-5 默认首评 Good 稳定性 3.173；relearning：`stability ≈ ivl`；`difficulty` 由 `factor` 映射（`factor=0` 时取 5.28） |
| `queue = -1` | `is_suspended = 1` | — |
| `reps` / `lapses` | 原样 | — |

若卡片含 FSRS 记忆数据（`cards.data` 中的 `s`/`d` 字段，Anki ≥23.10），优先直接采用。
卡片槽位：Cloze 模型 `ord` → `cloze_index = ord + 1`；标准模型 `ord = 0` → 槽位 0（其余模板忽略）。
`resetScheduling = true` 时全部作为新卡（且不暂停）导入。重复导入更新已有节点时，**只对本地仍是新卡（`state = new` 且 `reps = 0`）的卡片**套用包内进度，绝不覆盖本地复习记录。

## 4. 导出映射

| Memtree | Anki |
| --- | --- |
| 范围 | 文件夹 / 文档 / 导图分支（递归 CTE 收集子树） |
| 牌组 | `文件夹路径::文档标题`，写入 `col.decks`（含默认牌组 id=1） |
| `qa_note` / `qa_children` 卡 | `MindAnki Basic` 笔记：`Front`=content，`Back`=note 或 `<ul><li>` 子节点列表(+备注)，`Breadcrumb`=祖先路径 `A › B › C` |
| 含挖空的节点 | `MindAnki Cloze` 笔记：`Text`=content，`Extra`=note，`Breadcrumb`；每个 `cN` 生成 `ord=N-1` 的卡片 |
| 同一节点既是问答又含挖空 | 拆成两条笔记（Basic + Cloze），GUID 分别派生 |
| `#标签` | `notes.tags`（`/` → `::`，节点 content + note 中的标签），并从 Front/Back/Text/Extra 字段中移除；`Breadcrumb` 与子节点列表项保留原文（含标签），供导入时精确重建 |
| Markdown | `AnkiHTML.fromMarkdown`：转义 `& < > "`；`**x**` → `<b>`；`*x*` → `<i>`；`![](x)` → `<img src="x">`；`[t](u)` → `<a href>`；换行 → `<br>`。问答笔记的 Front 中挖空显示为答案原文 |
| 无卡片的节点 | 不单独成为笔记；作为后代笔记的 `Breadcrumb` 段、或 `qa_children` 答案的列表项保留，导入时据此重建层级（无卡片且无带卡后代的叶子节点不会导出） |
| GUID | 有 `anki_note_links` 则复用，否则为 `mt.<salt>.<nodeID>`（`salt` 每个库生成一次，存于 `app_settings['apkg.guidSalt']`），稳定且可逆；同时是问答又含挖空的节点：Basic 用 `guid`，Cloze 用 `guid:cloze` |
| ID | `notes.id` / `cards.id` / 牌组 id = 导出时刻毫秒时间戳递增，保证唯一；两个模型使用固定 id（`1717171717001/002`），重复导出时 Anki 识别为同一笔记类型 |
| `col.crt` | `min(now, 最早复习到期日)` 当天本地 0 点，保证所有复习卡 `due ≥ 0` |
| 进度（`includeScheduling`） | `new` → `type=0 queue=0 due=序号`；`learning` → `type=1 queue=1 due=秒时间戳 left=1001`；`relearning` → `type=3 queue=1 due=秒 ivl=scheduled_days`；`review` → `type=2 queue=2 due=距 crt 天数 ivl=scheduled_days`；`factor` 由 difficulty 反向映射；暂停 → `queue=-1`；`cards.data = {"s":稳定性,"d":难度}`（Anki ≥23.10 FSRS 直接读取）。关闭时全部导出为新卡 |
| 媒体（`includeMedia`） | 扫描字段中的 `<img src>` / `[sound:]`，从媒体目录按 `0,1,…` 编号写入 ZIP，`media` = `{"0":"a.png"}`；缺失文件列于 `report.missingMedia` |
| 模板 | 两套模型 JSON 写入 `col.models`（`css`、`tmpls`、`flds`、`sortf`、`req`、`latexPre/Post`）；`col.decks` 含 `Default`(id=1) 与所有父牌组；`col.dconf` 为默认选项组 |

## 5. 全版本兼容矩阵（已实现读取层）

| Anki 客户端 | 包内容 | `ApkgFormat` | 读取方式 |
| --- | --- | --- | --- |
| Anki 2.0 | `collection.anki2`（schema 11）+ JSON `media` + 原始媒体 | `.legacy1` | 直接读取 |
| Anki 2.1.0 – 2.1.49 / 新版勾选「支持旧版」 | `collection.anki21`（schema 11）+ JSON `media` | `.legacy2` | 直接读取 |
| Anki ≥ 2.1.50 默认 / AnkiMobile / AnkiDroid 2.16+ | `meta`(protobuf v3) + zstd `collection.anki21b`（schema 18）+ 占位 `collection.anki2` + zstd/protobuf `media` + zstd 媒体 | `.latest` | `Zstd` 流式解压 → `ProtobufReader` 解析配置 |

实现要点（`MindAnkiApkg`）：
- [`ApkgPackage`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/ApkgPackage.swift)：按 `meta` → `anki21b` → `anki21` → `anki2` 顺序判定格式，**绝不误读新版包里的“请升级 Anki”占位库**；媒体按需解压，拒绝含路径分隔符的文件名（zip-slip 防护）。
- [`Zstd`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/Zstd.swift)：基于官方 `facebook/zstd` SwiftPM 包的流式解码（Anki 写入的帧不带内容长度），支持多帧拼接与解压炸弹上限。
- [`ProtobufReader`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/ProtobufReader.swift)：零依赖 wire-format 解析，只解 `PackageMetadata`、`MediaEntries`、`Notetype.Config`(kind/sort_field_idx/css)、`CardTemplate.Config`(q/a_format)、`DeckKind`(normal/filtered)。
- [`AnkiCollectionReader`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/AnkiCollectionReader.swift)：schema 11（`col` JSON）与 schema 15–18（独立表 + protobuf）统一归一化为 [`AnkiCollection`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/AnkiCollection.swift)；注册 Anki 自定义 `unicase` 排序规则；牌组名分隔符 `::` / `\u{1F}` 均支持；筛选牌组中的卡片解析回原牌组（`odid`/`odue`）；读取 Anki ≥ 23.10 写入 `cards.data` 的 FSRS 记忆状态 `{"s","d"}`，导入时**直接沿用稳定性与难度**而非近似换算。

导出始终写 schema 11 的 `collection.anki21` + `collection.anki2`（所有 Anki 客户端均可导入）。
