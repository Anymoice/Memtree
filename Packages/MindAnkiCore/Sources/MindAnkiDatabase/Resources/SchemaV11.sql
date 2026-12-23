-- =====================================================================
-- MindAnki / Memtree — schema version 11:
-- * 30-day Trash ("最近删除") soft-delete timestamps on folders & documents:
--   - folders.deleted_at   : REAL unix seconds (NULL = active)
--   - documents.deleted_at : REAL unix seconds (NULL = active)
-- =====================================================================

ALTER TABLE folders   ADD COLUMN deleted_at REAL;
ALTER TABLE documents ADD COLUMN deleted_at REAL;

CREATE INDEX IF NOT EXISTS idx_folders_deleted_at   ON folders(deleted_at);
CREATE INDEX IF NOT EXISTS idx_documents_deleted_at ON documents(deleted_at);

DROP TRIGGER trg_sync_documents_out_upd;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id,
                map_structure, map_theme, map_edge,
                map_relations_json, map_groups_json, is_card_deck,
                map_uniform_width, map_compact,
                map_node_shape, map_background_hex, map_show_notes,
                map_rainbow_scheme, map_branch_color_mode, map_layout_mode, map_line_finish,
                deleted_at ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
