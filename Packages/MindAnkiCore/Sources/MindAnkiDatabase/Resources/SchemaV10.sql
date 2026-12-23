-- =====================================================================
-- MindAnki / Memtree — schema version 10:
-- * documents:
--   - map_rainbow_scheme    : 7-color rainbow branch scheme ('none', 'sunnyRainbow',
--                             'frostSlate', 'softCloud', 'mineralCinnabar',
--                             'celadonGlaze', 'mistyRain')
--   - map_branch_color_mode : 'tinted' (depth-aware fill) or 'line' (lines only)
--   - map_layout_mode       : 'tidy' (compact contour) or 'boundingBox' (outer box)
--   - map_line_finish       : 'none', 'arrow', or 'triangle'
-- =====================================================================

ALTER TABLE documents ADD COLUMN map_rainbow_scheme    TEXT NOT NULL DEFAULT 'none';
ALTER TABLE documents ADD COLUMN map_branch_color_mode TEXT NOT NULL DEFAULT 'tinted';
ALTER TABLE documents ADD COLUMN map_layout_mode       TEXT NOT NULL DEFAULT 'tidy';
ALTER TABLE documents ADD COLUMN map_line_finish       TEXT NOT NULL DEFAULT 'none';

DROP TRIGGER trg_sync_documents_out_upd;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id,
                map_structure, map_theme, map_edge,
                map_relations_json, map_groups_json, is_card_deck,
                map_uniform_width, map_compact,
                map_node_shape, map_background_hex, map_show_notes,
                map_rainbow_scheme, map_branch_color_mode, map_layout_mode, map_line_finish ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
