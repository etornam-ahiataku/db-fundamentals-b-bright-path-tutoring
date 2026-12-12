-- Extensions, schemas and centre-time helpers used by everything that follows.

-- btree_gist lets one exclusion constraint compare tutor_id with "=" and time ranges
-- with "&&" (overlaps). It ships with PostgreSQL.
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Operational tables live in "public". The untouched legacy exports, the import mapping
-- and the data-quality issues live in their own schema, apart from the clean model.
CREATE SCHEMA legacy;
COMMENT ON SCHEMA legacy IS 'Verbatim legacy CSV exports, the import mapping and the data-quality issues found.';

-- Centre time. The centre works in Africa/Accra time (UTC+0, no daylight saving). Every
-- conversion between a stored instant and the centre's calendar goes through these, so the
-- zone is named in one place. They are IMMUTABLE, so they can be used in indexes and are
-- folded to constants when called with constants.
CREATE FUNCTION centre_instant(p_local timestamp) RETURNS timestamptz
LANGUAGE sql IMMUTABLE AS $$ SELECT p_local AT TIME ZONE 'Africa/Accra' $$;

CREATE FUNCTION centre_date(p_instant timestamptz) RETURNS date
LANGUAGE sql IMMUTABLE AS $$ SELECT (p_instant AT TIME ZONE 'Africa/Accra')::date $$;

CREATE FUNCTION centre_month_start(p_instant timestamptz) RETURNS date
LANGUAGE sql IMMUTABLE AS $$ SELECT date_trunc('month', p_instant AT TIME ZONE 'Africa/Accra')::date $$;
