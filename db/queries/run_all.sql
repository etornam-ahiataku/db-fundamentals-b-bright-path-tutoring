-- Runs the five business-question queries against bright_path.
-- Run from the repository root:
--   psql -U postgres -d bright_path -f db/queries/run_all.sql

\set ON_ERROR_STOP on

\echo
\echo 'Q1. How many sessions did each tutor deliver last month?'
\ir q1_completed_sessions_per_tutor.sql

\echo 'Q2. Which subjects bring in the most revenue?'
\ir q2_revenue_by_subject.sql

\echo 'Q3. Which students are slipping on attendance?'
\ir q3_students_slipping_on_attendance.sql

\echo 'Q4. A session''s full history, for a disputed bill'
\ir q4_disputed_session_history.sql

\echo 'Q5. What was a student''s rate on a given date?'
\ir q5_student_rate_on_date.sql
