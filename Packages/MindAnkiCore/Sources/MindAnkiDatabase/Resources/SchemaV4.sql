-- =====================================================================
-- MindAnki / Memtree — schema version 4: card organisation & 3-tier grading
--
-- * flashcards:
--   - is_starred  : favourite / bookmarked card
--   - flag        : category flag (0 = none, 1..7 = Anki-compatible flags)
--   - is_familiar : card marked permanently familiar (excluded from future
--                   scheduled reviews until unmarked)
--   - last_grade  : latest 3-tier user grade ('hard' | 'normal' | 'easy')
-- =====================================================================

ALTER TABLE flashcards ADD COLUMN is_starred  INTEGER NOT NULL DEFAULT 0 CHECK (is_starred IN (0, 1));
ALTER TABLE flashcards ADD COLUMN flag        INTEGER NOT NULL DEFAULT 0 CHECK (flag BETWEEN 0 AND 7);
ALTER TABLE flashcards ADD COLUMN is_familiar INTEGER NOT NULL DEFAULT 0 CHECK (is_familiar IN (0, 1));
ALTER TABLE flashcards ADD COLUMN last_grade  TEXT CHECK (last_grade IN ('hard', 'normal', 'easy'));

CREATE INDEX idx_flashcards_starred  ON flashcards(is_starred)  WHERE is_starred = 1;
CREATE INDEX idx_flashcards_flag     ON flashcards(flag)        WHERE flag > 0;
CREATE INDEX idx_flashcards_familiar ON flashcards(is_familiar) WHERE is_familiar = 1;
