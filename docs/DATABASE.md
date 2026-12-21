# 本地 SQLite 数据库设计（Schema v1）

完整 DDL：[`SchemaV1.sql`](../Packages/MindAnkiCore/Sources/MindAnkiDatabase/Resources/SchemaV1.sql)
（作为 Bundle 资源由 `AppDatabase.migrator` 的 `v1_initial_schema` 迁移执行；已发布的迁移永不修改，只追加）。

## 1. ER 图

```mermaid
erDiagram
    folders ||--o{ folders : "parent_id"
    folders ||--o{ documents : "folder_id"
    documents ||--o{ outline_nodes : "document_id"
    outline_nodes ||--o{ outline_nodes : "parent_id"
    outline_nodes ||--o{ flashcards : "node_id"
    documents ||--o{ flashcards : "document_id (冗余)"
    flashcards ||--o{ review_logs : "card_id (SET NULL)"
    outline_nodes ||--o{ node_tags : "node_id"
    outline_nodes ||--o| anki_note_links : "node_id"
    outline_nodes ||--|| outline_nodes_fts : "rowid (FTS5 外部内容)"
```

## 2. 表一览

| 表 | 作用 | 备注 |
| --- | --- | --- |
| `folders` | 多级文件夹 | 自引用级联删除 |
| `documents` | 大纲文档 = 牌组 | `folder_id NULL` 表示库根；`daily_new_limit` 每日新卡上限 |
| `outline_nodes` | **唯一真实数据源** | `content` 含 `{{cN::答案::提示}}` 与 `#标签`；`qa_card_mode ∈ none/note/children` |
| `flashcards` | 调度投影（不存文本） | 槽位唯一 `(node_id, cloze_index)`；FSRS 字段 + `learning_steps` |
| `review_logs` | 复习流水 | 卡片删除后 `card_id → NULL`，统计热力图不丢历史 |
| `node_tags` | `#标签` 倒排 | `COLLATE NOCASE`，`WITHOUT ROWID`；由 Repository 用 `TagParser` 维护 |
| `media_assets` | 媒体文件登记 | `.apkg` 导入的图片；`sha1` 去重 |
| `anki_note_links` | Anki 来源 GUID | 重复导入幂等、导出时复用 GUID 以便 Anki 端“更新”而非重复 |
| `app_settings` | KV（JSON） | FSRS 权重、目标保留率、UI 偏好 |
| `outline_nodes_fts` | FTS5 全文索引 | `trigram` 分词器 → 中文子串检索；<3 字符查询回退 `LIKE` |

> 相对需求新增的列：`documents.sort_order`（侧栏排序）、`flashcards.learning_steps`（FSRS-5 短期步进所需）、
> `flashcards.created_at`。新增的表均为支撑功能的辅助表，不改变核心模型语义。

## 3. 约束与触发器（任何写路径都无法绕过的不变量）

| 名称 | 类型 | 保证 |
| --- | --- | --- |
| `CHECK ((card_type='cloze') = (cloze_index>0))` | CHECK | 问答卡必为槽 0，挖空卡必为 N≥1 |
| `idx_cards_slot` | UNIQUE | 每节点每槽仅一张卡 |
| `trg_nodes_parent_same_doc_ins/upd` | BEFORE | 子节点必须与父节点同文档 |
| `trg_cards_doc_consistency` | BEFORE INSERT | 卡片 `document_id` 必须等于节点所属文档 |
| `trg_nodes_move_document` | AFTER UPDATE | 节点跨文档移动时卡片随行 |
| `trg_nodes_touch_doc_ins/upd` | AFTER | 节点改动冒泡到 `documents.updated_at` |
| `trg_nodes_fts_ins/del/upd` | AFTER | FTS5 外部内容索引同步（级联删除同样触发） |

## 4. 节点 → 闪卡同步（Repository 层，M1）

在**同一个写事务**里：
1. 写入 `outline_nodes`。
2. `CardPlanner.desiredSlots(content, qaMode)`：`qaMode≠none → 槽0(qa_note|qa_children)`；`ClozeParser.indices(content) → 槽N(cloze)`。
3. `CardPlanner.plan(desired, existing)` 产出：
   - `inserts`：新槽位 → 插入 `state=new, due_at=now` 卡片；
   - `retypes`：槽 0 类型变化 → 原地 `UPDATE card_type`，**保留 FSRS 进度**；
   - `deletes`：被删除的挖空序号 / 关闭问答 / 重复行 → 删除（复习流水保留）。
4. 用 `TagParser.tags(content:note:)` 重建该节点 `node_tags`。

`qa_children` 卡的背面依赖子节点，子节点增删无需改卡片行（渲染时实时投影）。

## 5. 关键查询与索引

| 场景 | SQL 轮廓 | 索引 |
| --- | --- | --- |
| 今日到期 | `WHERE is_suspended=0 AND state IN ('learning','review','relearning') AND due_at<=?` | `idx_cards_queue` |
| 今日新卡 | `WHERE is_suspended=0 AND state='new' AND document_id=? ORDER BY created_at LIMIT ?`（减去今日已学新卡数） | `idx_cards_document` |
| 子树刷题 | 递归 CTE 自 `outline_nodes` 收集后 `JOIN flashcards` | `idx_nodes_parent`, `idx_cards_slot` |
| 标签刷题 | `node_tags JOIN flashcards` | `idx_tags_tag` |
| 错题本 | `WHERE lapses>=2` | 部分索引 `idx_cards_lapses` |
| 打卡热力图 | `GROUP BY date(reviewed_at,'unixepoch','localtime')` | `idx_logs_time` |
| 侧栏到期角标 | `GROUP BY document_id` | `idx_cards_document` |

## 6. 连接配置

`foreign_keys=ON`（GRDB 默认）、`DatabasePool` 自动 WAL、`synchronous=NORMAL`。
数据库位于 `Application Support/MindAnki/Database/MindAnki.sqlite`，媒体位于 `…/MindAnki/Media/`。
