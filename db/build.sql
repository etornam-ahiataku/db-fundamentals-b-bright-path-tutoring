-- Builds the bright_path database from scratch: schema, rules, legacy import and
-- reconciliation. It is repeatable: every run drops and recreates the database.
--
-- Run from the repository root (the CSV paths are relative to it):
--   psql -U postgres -d postgres -f db/build.sql

\set ON_ERROR_STOP on
\set QUIET on
SET client_min_messages = warning;

DROP DATABASE IF EXISTS bright_path WITH (FORCE);
CREATE DATABASE bright_path;
ALTER DATABASE bright_path SET timezone TO 'Africa/Accra';
\connect bright_path

\echo 'Creating schema...'
\ir schema/01_extensions_and_schemas.sql
\ir schema/02_tables.sql
\ir schema/03_system_account.sql
\ir schema/04_actor_and_audit.sql
\ir schema/05_history_protection.sql
\ir schema/06_session_rules.sql
\ir schema/07_participant_and_billing_rules.sql
\ir schema/09_family_statements.sql

\echo 'Importing legacy data...'
\ir seed/01_load_legacy_csv.sql
\ir seed/02_import_legacy.sql

-- Added only after the import, so the 18 legacy exceptions are kept (decision D2).
\ir schema/08_tutor_subject_rule.sql

\echo 'Reconciling the import...'
\ir seed/03_reconcile.sql

\echo 'Build complete.'
