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

## 5. 现代格式 `collection.anki21b`（需决策）

Anki 2.1.50+ 默认导出 `anki21b`（zstd 压缩、schema 18：`notetypes`/`decks`/`fields`/`templates` 独立表，`meta` 为 protobuf，`media` 为 zstd+protobuf），
此时包内的 `collection.anki21`/`anki2` 只是一张“请升级 Anki”的占位卡。

- iOS/macOS 系统不自带 zstd 解码。方案：引入 `facebook/zstd` 官方 SwiftPM C 目标（BSD 许可，纯本地，体积约 300 KB），在 M4 实现 schema 18 读取器。
- 若不引入：检测到 `anki21b` 时提示用户在 Anki 导出时勾选「支持旧版 Anki（Support older Anki versions）」。

导出始终使用 schema 11（所有 Anki 客户端均可导入），不受此影响。
