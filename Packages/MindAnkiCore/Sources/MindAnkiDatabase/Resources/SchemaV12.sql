-- =====================================================================
-- Memtree — schema version 12:
--   * documents.is_locked  : read-only lock mode for mind map & outline
--   * outline_nodes.is_todo: node todo checkbox synced to Home Todo list
--   * outline_nodes.link_url / link_title: node hyperlink attachment
--   * outline_nodes.table_json: inline node table grid JSON
-- =====================================================================

ALTER TABLE documents ADD COLUMN is_locked INTEGER NOT NULL DEFAULT 0;

ALTER TABLE outline_nodes ADD COLUMN is_todo INTEGER NOT NULL DEFAULT 0;
ALTER TABLE outline_nodes ADD COLUMN link_url TEXT;
ALTER TABLE outline_nodes ADD COLUMN link_title TEXT;
ALTER TABLE outline_nodes ADD COLUMN table_json TEXT;
