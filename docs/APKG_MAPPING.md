# `.apkg` ⇄ Memtree 映射设计

实现位于 `MindAnkiApkg` 模块。阶段 0 已落地：schema-11 DDL（[`AnkiSchema.swift`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/AnkiSchema.swift)）、
`csum` 校验（纯 Swift SHA-1）、两套卡片模板（[`Templates/`](../Packages/MindAnkiCore/Sources/MindAnkiApkg/Resources/Templates)）。导入/导出引擎在 M4 完成。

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
| 牌组名 `A::B::C::…` | 第 1 段 → 文件夹；第 2 段 → 文档；第 3 段起 → 文档内章节父节点链（同名复用）。仅 1 段时 → 根目录文档 |
| 模型 `type=1`（Cloze） | 节点 `content` = 第 1 字段（`{{cN::}}` 原样保留，清洗 HTML），`note` = 其余非空字段合并；`qa_card_mode=none`，挖空卡由同步引擎自动生成 |
| 模型 `type=0`（标准） | `content` = 第 1 字段，`note` = 其余非空字段以换行合并，`qa_card_mode=note` |
| `notes.tags`（空格分隔） | 追加为 `content` 末尾的 `#tag`（`::` 层级转为 `/`） |
| `notes.guid` | `anki_note_links.anki_guid`（重复导入同 GUID → 更新节点而非新建） |
| HTML | `<br>`/`<div>`/`<p>` → 换行；`<b>`/`<i>` → Markdown；`<img src="x">` → `![](x)`；其余标签剥离；实体解码 |
| 媒体 | `media` 映射复制至沙盒并登记 `media_assets` |

**可选导入复习进度**（`cards` → `flashcards`）：

| Anki `type` | FSRS `state` | 转换 |
| --- | --- | --- |
| 0 new | `new` | `due_at = now` |
| 1 learning / 3 relearning | `learning` / `relearning` | `due` 为秒时间戳 → `due_at` |
| 2 review | `review` | `due_at = crt + due·86400`；`scheduled_days = ivl`；`stability ≈ ivl`（`R(ivl)=0.9` 定义下的一阶近似）；`difficulty` 由 `factor` 线性映射：`D = clamp(11 − factor/250, 1, 10)` |
| `queue = -1` | `is_suspended = 1` | — |
| `reps` / `lapses` | 原样 | — |

若卡片含 FSRS 记忆数据（`cards.data` 中的 `s`/`d` 字段，Anki ≥23.10），优先直接采用。

## 4. 导出映射

| Memtree | Anki |
| --- | --- |
| 范围 | 文件夹 / 文档 / 导图分支（递归 CTE 收集子树） |
| 牌组 | `文件夹路径::文档标题`，写入 `col.decks`（含默认牌组 id=1） |
| `qa_note` / `qa_children` 卡 | `MindAnki Basic` 笔记：`Front`=content，`Back`=note 或 `<ul><li>` 子节点列表(+备注)，`Breadcrumb`=祖先路径 `A › B › C` |
| 含挖空的节点 | `MindAnki Cloze` 笔记：`Text`=content，`Extra`=note，`Breadcrumb`；每个 `cN` 生成 `ord=N-1` 的卡片 |
| 同一节点既是问答又含挖空 | 拆成两条笔记（Basic + Cloze），GUID 分别派生 |
| `#标签` | `notes.tags`（`/` → `::`），并从字段文本中移除 |
| GUID | 有 `anki_note_links` 则复用，否则由 `node_id + 笔记类型` 稳定派生（Anki base91 风格） |
| ID | `notes.id` / `cards.id` = 导出时刻毫秒时间戳递增，保证唯一 |
| 进度（可选） | FSRS → `type/queue/due/ivl/factor`；或全部导出为新卡 |
| 模板 | 两套模型 JSON 写入 `col.models`（`css`、`tmpls`、`flds`、`sortf`、`req`） |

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
