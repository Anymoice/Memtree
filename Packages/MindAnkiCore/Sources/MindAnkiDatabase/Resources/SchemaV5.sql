-- =====================================================================
-- MindAnki / Memtree — schema version 5: XMind-style annotations & width
--
-- * outline_nodes:
--   - custom_width : optional user-resized node width (pt)
--   - numbering    : automatic child numbering ('none', 'numeric',
--                    'hierarchical', 'circled', 'alpha', 'roman')
--   - markers      : comma-separated NodeMarker ids (priority, progress, icons)
-- * documents:
--   - map_relations_json : JSON array of MindMapRelation (arrow references)
--   - map_groups_json    : JSON array of MindMapGroup (boundary callout boxes)
-- =====================================================================

ALTER TABLE outline_nodes ADD COLUMN custom_width INTEGER CHECK (custom_width IS NULL OR custom_width BETWEEN 60 AND 800);
ALTER TABLE outline_nodes ADD COLUMN numbering    TEXT NOT NULL DEFAULT 'none';
ALTER TABLE outline_nodes ADD COLUMN markers      TEXT NOT NULL DEFAULT '';

ALTER TABLE documents ADD COLUMN map_relations_json TEXT NOT NULL DEFAULT '[]';
ALTER TABLE documents ADD COLUMN map_groups_json    TEXT NOT NULL DEFAULT '[]';

DROP TRIGGER trg_sync_documents_out_upd;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id,
                map_structure, map_theme, map_edge,
                map_relations_json, map_groups_json ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
