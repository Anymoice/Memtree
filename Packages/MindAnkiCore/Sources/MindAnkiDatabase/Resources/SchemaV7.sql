-- =====================================================================
-- MindAnki / Memtree — schema version 7: External Card Decks, Rich Anki HTML/CSS & H4 Headings
--
-- * documents:
--   - is_card_deck  : 1 for external imported flashcard decks (pure card study mode,
--                     never renders a mind map); 0 for mind-map / outline documents.
-- * outline_nodes:
--   - heading_level : extended heading level 0..4 (0 = T body, 1..4 = H1..H4),
--                     complementing v3's `heading` (0..3) without dropping tables.
--   - rich_front_html, rich_back_html, rich_css :
--                     full rendered Anki card HTML & CSS (supporting `<details><summary>`,
--                     `{{hint:...}}` collapsible drawers, colored highlights, tables,
--                     custom classes, and multi-cloze markers).
-- =====================================================================

ALTER TABLE documents ADD COLUMN is_card_deck INTEGER NOT NULL DEFAULT 0 CHECK (is_card_deck IN (0, 1));

ALTER TABLE outline_nodes ADD COLUMN heading_level   INTEGER CHECK (heading_level IS NULL OR heading_level BETWEEN 0 AND 4);
ALTER TABLE outline_nodes ADD COLUMN rich_front_html TEXT;
ALTER TABLE outline_nodes ADD COLUMN rich_back_html  TEXT;
ALTER TABLE outline_nodes ADD COLUMN rich_css        TEXT;

DROP TRIGGER trg_sync_documents_out_upd;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id,
                map_structure, map_theme, map_edge,
                map_relations_json, map_groups_json, is_card_deck ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
