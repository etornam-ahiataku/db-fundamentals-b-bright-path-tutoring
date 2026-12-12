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
