-- Runs every database test against a freshly built bright_path database.
-- Each test file works inside a transaction and rolls it back, so the data is unchanged.
--
-- Run from the repository root:
--   psql -U postgres -d bright_path -f db/tests/run_tests.sql
-- The run stops at the first failure, with a message starting "FAIL".

\set ON_ERROR_STOP on
\set QUIET on
\set VERBOSITY terse
SET client_min_messages = notice;

\ir test_helpers.sql

-- Tests ------------------------------------------------------------------------------------

\ir test_01_keys_and_constraints.sql
\ir test_02_double_booking.sql
\ir test_03_session_lifecycle.sql
\ir test_04_participants_and_capacity.sql
\ir test_05_rates.sql
\ir test_06_billing.sql
\ir test_07_actor_and_audit.sql
\ir test_08_notes.sql
\ir test_09_group_sessions.sql
\ir test_10_business_questions.sql
\ir test_11_family_statements.sql

SELECT currval('passed') AS checks_passed \gset
\echo
\echo 'All tests passed:' :checks_passed 'checks.'
