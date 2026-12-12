-- btree_gist lets one exclusion constraint compare tutor_id with "=" and time ranges
-- with "&&" (overlaps). It ships with PostgreSQL.
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Operational tables live in "public". The untouched legacy exports, the import mapping
-- and the data-quality issues live in their own schema, apart from the clean model.
CREATE SCHEMA legacy;
COMMENT ON SCHEMA legacy IS 'Verbatim legacy CSV exports, the import mapping and the data-quality issues found.';
