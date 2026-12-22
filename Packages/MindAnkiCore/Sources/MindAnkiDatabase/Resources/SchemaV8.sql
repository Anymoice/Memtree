-- =====================================================================
-- MindAnki / Memtree — schema version 8: Uniform Sibling Width & Compact Map Layout
--
-- * documents:
--   - map_uniform_width : 1 when sibling nodes under the same parent share equal
--                         unified horizontal box/underline width; 0 for natural fit.
--   - map_compact       : 1 when the mind map uses tight level & sibling spacing;
--                         0 for airy standard spacing.
-- =====================================================================

ALTER TABLE documents ADD COLUMN map_uniform_width INTEGER NOT NULL DEFAULT 0 CHECK (map_uniform_width IN (0, 1));
ALTER TABLE documents ADD COLUMN map_compact       INTEGER NOT NULL DEFAULT 0 CHECK (map_compact IN (0, 1));

DROP TRIGGER trg_sync_documents_out_upd;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id,
                map_structure, map_theme, map_edge,
                map_relations_json, map_groups_json, is_card_deck,
                map_uniform_width, map_compact ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
