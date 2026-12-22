-- =====================================================================
-- MindAnki / Memtree — schema version 9:
-- * documents:
--   - map_node_shape     : 'roundedRect' (default) or 'capsule'
--   - map_background_hex : optional '#RRGGBB' custom canvas background override
--   - map_show_notes     : 1 when note body text is visible on mind map & outline;
--                          0 when collapsed to compact yellow note icon badge
-- * outline_nodes:
--   - card_template_json : structured JSON payload for standalone preset card types
--                          (QA, Cloze, Multiple Choice, Single-Sided, Vocabulary)
-- =====================================================================

ALTER TABLE documents ADD COLUMN map_node_shape     TEXT NOT NULL DEFAULT 'roundedRect';
ALTER TABLE documents ADD COLUMN map_background_hex TEXT;
ALTER TABLE documents ADD COLUMN map_show_notes     INTEGER NOT NULL DEFAULT 1 CHECK (map_show_notes IN (0, 1));

ALTER TABLE outline_nodes ADD COLUMN card_template_json TEXT;

DROP TRIGGER trg_sync_documents_out_upd;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id,
                map_structure, map_theme, map_edge,
                map_relations_json, map_groups_json, is_card_deck,
                map_uniform_width, map_compact,
                map_node_shape, map_background_hex, map_show_notes ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;

