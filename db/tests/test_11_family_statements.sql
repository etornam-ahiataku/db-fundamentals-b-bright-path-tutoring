\echo '--- Family statements (improvement beyond the brief)'
BEGIN;
DO $$
BEGIN
    PERFORM pg_temp.ok('every family''s February statement matches the legacy evidence',
        (SELECT string_agg(format('%s %s/%s/%s/%s', billing_guardian, sessions_billed, amount_due_ghs,
                                  missed_sessions, cancelled_sessions), ', ' ORDER BY billing_guardian COLLATE "C")
         FROM family_monthly_statement WHERE statement_month = '2025-02-01')
        = 'Mr Agbeko 5/400.00/2/2, Mr Mensah 5/330.00/1/0, Mr Tetteh 4/240.00/0/0, Mrs Frimpong 4/320.00/0/0, '
          'Mrs Iddrisu 3/180.00/0/0, Mrs Osei 7/390.00/1/0, Mrs Quaye 4/240.00/0/0');

    PERFORM pg_temp.ok('February statements add up to February revenue (2,100.00 GHS)',
        (SELECT sum(amount_due_ghs) FROM family_monthly_statement WHERE statement_month = '2025-02-01') = 2100.00);

    PERFORM pg_temp.ok('the Osei family''s lines show the rate change on 15 February',
        (SELECT string_agg(to_char(starts_at, 'DD Mon') || ' ' || hourly_rate_ghs, ', ' ORDER BY starts_at)
         FROM family_statement_line
         WHERE statement_month = '2025-02-01' AND billing_email = 'osei.g@example.com')
        = '05 Feb 50.00, 10 Feb 50.00, 11 Feb 50.00, 19 Feb 60.00, 19 Feb 60.00, 24 Feb 60.00, 27 Feb 60.00');
END $$;
ROLLBACK;

BEGIN;
DO $$
DECLARE
    v_session bigint := pg_temp.legacy_session('38');
    v_guardian bigint;
    v_student  bigint;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    -- A correction appears on the statement without changing the amount due.
    PERFORM set_config('app.change_reason', 'Recorded against the wrong day', true);
    UPDATE session SET status = 'SCHEDULED' WHERE session_id = v_session;
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_session;
    UPDATE session_participant SET attendance = 'ATTENDED' WHERE session_id = v_session;
    PERFORM pg_temp.ok('a correction is listed but the amount due is unchanged',
        (SELECT format('%s/%s/%s', sessions_billed, amount_due_ghs, corrections)
         FROM family_monthly_statement
         WHERE statement_month = '2025-02-01' AND billing_email = 'osei.g@example.com') = '7/390.00/1'
        AND EXISTS (SELECT 1 FROM family_statement_line
                    WHERE session_id = v_session AND line_type = 'CORRECTION' AND amount_ghs = -60.00));

    -- A family with only an upcoming session has nothing to be billed yet.
    INSERT INTO guardian (full_name, phone, email) VALUES ('Mr Boateng', '0240000004', 'boateng@example.com')
    RETURNING guardian_id INTO v_guardian;
    INSERT INTO student (full_name, billing_guardian_id) VALUES ('Kofi Boateng', v_guardian) RETURNING student_id INTO v_student;
    INSERT INTO student_guardian (student_id, guardian_id, relationship) VALUES (v_student, v_guardian, 'PARENT');
    PERFORM pg_temp.book('Ms Owusu', 'English', '2027-06-01 10:00', ARRAY['Kofi Boateng']);
    PERFORM pg_temp.ok('an upcoming session does not create a statement',
        NOT EXISTS (SELECT 1 FROM family_monthly_statement WHERE billing_guardian_id = v_guardian));
END $$;
ROLLBACK;

-- Statement lines keep what was billed, even if the session or the family's billing
-- contact changes afterwards.
BEGIN;
DO $$
DECLARE
    v_session   bigint := pg_temp.legacy_session('38');  -- Abena, Science, Mr Tetteh, 19 Feb
    v_abena     bigint := pg_temp.student('Abena Osei');
    v_mrs_osei  bigint := (SELECT billing_guardian_id FROM student WHERE full_name = 'Abena Osei');
    v_mr_osei   bigint;
    v_original  bigint;
    v_lines     text;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');
    SELECT charge_id INTO v_original FROM charge WHERE session_id = v_session AND reverses_charge_id IS NULL;

    -- The session is corrected: delivery revoked, moved to 20 Feb as Maths with Mr Adjei,
    -- then delivered again. Abena's billing contact then changes to Mr Osei.
    PERFORM set_config('app.change_reason', 'Recorded against the wrong session', true);
    UPDATE session SET status = 'SCHEDULED' WHERE session_id = v_session;
    UPDATE session SET tutor_id = pg_temp.staff('Mr Adjei'), subject_id = pg_temp.subject('Maths'),
                       starts_at = '2025-02-20 09:00', ends_at = '2025-02-20 10:00'
    WHERE session_id = v_session;
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_session;
    UPDATE session_participant SET attendance = 'ATTENDED' WHERE session_id = v_session;

    INSERT INTO guardian (full_name, phone, email) VALUES ('Mr Osei', '0209990009', 'mr.osei@example.com')
    RETURNING guardian_id INTO v_mr_osei;
    INSERT INTO student_guardian (student_id, guardian_id, relationship) VALUES (v_abena, v_mr_osei, 'PARENT');
    UPDATE student SET billing_guardian_id = v_mr_osei WHERE student_id = v_abena;

    SELECT string_agg(format('%s %s %s %s %s %s', line_type, to_char(starts_at, 'DD Mon HH24:MI'), subject, tutor,
                             billing_guardian, amount_ghs), ' | ' ORDER BY charge_id)
    INTO v_lines
    FROM family_statement_line WHERE session_id = v_session;

    PERFORM pg_temp.ok('old statement lines keep the billed date, subject, tutor and billing contact',
        v_lines = 'CHARGE 19 Feb 18:00 Science Mr Tetteh Mrs Osei 60.00'
               || ' | CORRECTION 19 Feb 18:00 Science Mr Tetteh Mrs Osei -60.00'
               || ' | CHARGE 20 Feb 09:00 Maths Mr Adjei Mrs Osei 60.00');
    PERFORM pg_temp.ok('the original charge line is unchanged after the correction',
        (SELECT format('%s %s', subject, billing_guardian) FROM family_statement_line WHERE charge_id = v_original)
        = 'Science Mrs Osei');
    PERFORM pg_temp.ok('a later billing-contact change does not move past charges to the new contact',
        NOT EXISTS (SELECT 1 FROM family_statement_line WHERE billing_guardian_id = v_mr_osei));
END $$;
ROLLBACK;
