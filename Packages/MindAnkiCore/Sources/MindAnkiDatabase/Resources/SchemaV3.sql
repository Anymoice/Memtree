-- =====================================================================
-- MindAnki / Memtree — schema version 3: mind-map-first formatting
--
-- * outline_nodes: node-level formatting (heading level, bold / italic /
--   underline / strikethrough bit mask, named text colour & highlight,
--   task completion).
-- * documents: per-document mind map presentation (structure, colour theme,
--   connector style).
-- * qa_card_mode 'children' is re-interpreted as a *branch card* (the back
--   shows the whole subtree). Stored values are unchanged.
-- =====================================================================

ALTER TABLE outline_nodes ADD COLUMN heading    INTEGER NOT NULL DEFAULT 0 CHECK (heading BETWEEN 0 AND 3);
ALTER TABLE outline_nodes ADD COLUMN text_style INTEGER NOT NULL DEFAULT 0 CHECK (text_style BETWEEN 0 AND 15);
ALTER TABLE outline_nodes ADD COLUMN text_color TEXT;
ALTER TABLE outline_nodes ADD COLUMN highlight  TEXT;
ALTER TABLE outline_nodes ADD COLUMN is_done    INTEGER NOT NULL DEFAULT 0 CHECK (is_done IN (0, 1));

ALTER TABLE documents ADD COLUMN map_structure TEXT NOT NULL DEFAULT 'balanced';
ALTER TABLE documents ADD COLUMN map_theme     TEXT NOT NULL DEFAULT 'mist';
ALTER TABLE documents ADD COLUMN map_edge      TEXT NOT NULL DEFAULT 'curve';

-- Presentation changes are document changes worth syncing.
DROP TRIGGER trg_sync_documents_out_upd;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id,
                map_structure, map_theme, map_edge ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
