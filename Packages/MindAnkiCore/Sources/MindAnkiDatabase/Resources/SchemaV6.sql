-- =====================================================================
-- MindAnki / Memtree — schema version 6: Folder colors & Writing stats
--
-- * folders:
--   - color : optional NodeColor rawValue ('red','orange','yellow','green',
--             'teal','blue','purple','gray') for user-customized folder tint
-- * writing_stats:
--   - daily typed/edited character counter per study day and document_id
--     (excludes large pasted blocks and imported files)
-- =====================================================================

ALTER TABLE folders ADD COLUMN color TEXT;

CREATE TABLE IF NOT EXISTS writing_stats (
    day_start   REAL    NOT NULL,
    document_id INTEGER NOT NULL DEFAULT 0,
    typed_chars INTEGER NOT NULL DEFAULT 0 CHECK (typed_chars >= 0),
    updated_at  REAL    NOT NULL,
    PRIMARY KEY (day_start, document_id)
) WITHOUT ROWID;

CREATE INDEX IF NOT EXISTS idx_writing_stats_doc ON writing_stats(document_id, day_start);
