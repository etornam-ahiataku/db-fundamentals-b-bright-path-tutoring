\echo '--- Keys, checks and delete rules'
BEGIN;
DO $$
DECLARE
    v_g1 bigint;
    v_g2 bigint;
    v_student bigint;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    PERFORM pg_temp.expect_error('duplicate subject name is rejected',
        $q$INSERT INTO subject (name) VALUES ('Maths')$q$, '%duplicate key value%');
    PERFORM pg_temp.expect_error('session for a tutor that does not exist is rejected',
        $q$INSERT INTO session (tutor_id, subject_id, starts_at, ends_at)
           VALUES (999999, 1, '2027-01-04 10:00', '2027-01-04 11:00')$q$, '%violates foreign key constraint%');
    PERFORM pg_temp.expect_error('phone number in the wrong format is rejected',
        $q$INSERT INTO guardian (full_name, phone, email) VALUES ('Ms Test', '+233 24 000', 'test@example.com')$q$,
        '%guardian_phone_format%');
    PERFORM pg_temp.expect_error('upper-case email is rejected',
        $q$INSERT INTO guardian (full_name, phone, email) VALUES ('Ms Test', '0240000000', 'Test@Example.com')$q$,
        '%guardian_email_lower_case%');
    PERFORM pg_temp.expect_error('an email already in use is rejected',
        $q$INSERT INTO guardian (full_name, phone, email) VALUES ('Ms Test', '0240000000', 'osei.g@example.com')$q$,
        '%guardian_email_unique%');
    PERFORM pg_temp.expect_error('a session ending before it starts is rejected',
        format($q$INSERT INTO session (tutor_id, subject_id, starts_at, ends_at)
                  VALUES (%s, %s, '2027-01-04 11:00', '2027-01-04 10:00')$q$,
               pg_temp.staff('Ms Owusu'), pg_temp.subject('English')),
        '%session_ends_after_start%');
    PERFORM pg_temp.expect_error('a one-to-one session with capacity 2 is rejected',
        format($q$INSERT INTO session (tutor_id, subject_id, session_format, capacity, starts_at, ends_at)
                  VALUES (%s, %s, 'ONE_TO_ONE', 2, '2027-01-04 10:00', '2027-01-04 11:00')$q$,
               pg_temp.staff('Ms Owusu'), pg_temp.subject('English')),
        '%session_format_capacity%');
    PERFORM pg_temp.expect_error('a negative rate is rejected',
        format($q$INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from) VALUES (%s, -5, '2027-01-01')$q$,
               pg_temp.student('Kojo Mensah')),
        '%student_rate_hourly_rate_ghs_check%');

    -- A tutor is a staff member with the TUTOR role.
    PERFORM pg_temp.expect_error('a manager cannot be registered as a tutor',
        format('INSERT INTO tutor (tutor_id) VALUES (%s)', pg_temp.staff('Centre manager')),
        '%tutor_is_tutor_staff_fk%');
    PERFORM pg_temp.expect_error('a tutor''s staff role cannot be changed while they are a tutor',
        format($q$UPDATE staff_member SET role = 'ADMIN' WHERE staff_id = %s$q$, pg_temp.staff('Mr Adjei')),
        '%tutor_is_tutor_staff_fk%');

    -- Delete rules (RESTRICT): nothing with history can be removed.
    PERFORM pg_temp.expect_error('a guardian with students cannot be deleted',
        $q$DELETE FROM guardian WHERE email = 'osei.g@example.com'$q$, '%violates foreign key constraint%');
    PERFORM pg_temp.expect_error('a subject used by sessions cannot be deleted',
        format('DELETE FROM subject WHERE subject_id = %s', pg_temp.subject('Science')), '%violates foreign key constraint%');
    PERFORM pg_temp.expect_error('a tutor-subject listing used by sessions cannot be deleted',
        format('DELETE FROM tutor_subject WHERE tutor_id = %s AND subject_id = %s',
               pg_temp.staff('Mr Adjei'), pg_temp.subject('Maths')),
        '%session_tutor_subject_fk%');
    PERFORM pg_temp.expect_error('a session cannot be deleted',
        format('DELETE FROM session WHERE session_id = %s', pg_temp.legacy_session('1')), '%cannot be deleted%');

    -- Billing contact (F6, deferred to COMMIT).
    INSERT INTO guardian (full_name, phone, email) VALUES ('Mrs Test', '0240000001', 'mrs.test@example.com')
    RETURNING guardian_id INTO v_g1;
    INSERT INTO guardian (full_name, phone, email) VALUES ('Mr Test', '0240000002', 'mr.test@example.com')
    RETURNING guardian_id INTO v_g2;

    INSERT INTO student (full_name, billing_guardian_id) VALUES ('Ama Test', v_g1) RETURNING student_id INTO v_student;
    INSERT INTO student_guardian (student_id, guardian_id, relationship) VALUES (v_student, v_g1, 'PARENT');
    SET CONSTRAINTS student_billing_contact_fk IMMEDIATE;
    SET CONSTRAINTS student_billing_contact_fk DEFERRED;
    PERFORM pg_temp.ok('a student and their first guardian link can be created in one transaction', true);

    INSERT INTO student_guardian (student_id, guardian_id, relationship) VALUES (v_student, v_g2, 'AUTHORISED_CONTACT');
    PERFORM pg_temp.ok('a student can have several guardians',
        (SELECT count(*) FROM student_guardian WHERE student_id = v_student) = 2);

    DELETE FROM student_guardian WHERE student_id = v_student AND guardian_id = v_g1;
    UPDATE student SET billing_guardian_id = v_g2 WHERE student_id = v_student;
    SET CONSTRAINTS student_billing_contact_fk IMMEDIATE;
    SET CONSTRAINTS student_billing_contact_fk DEFERRED;
    PERFORM pg_temp.ok('the billing contact can be swapped, removing the old link first', true);

    PERFORM pg_temp.expect_error('a billing contact who is not linked to the student is rejected at COMMIT',
        format('UPDATE student SET billing_guardian_id = %s WHERE student_id = %s; SET CONSTRAINTS student_billing_contact_fk IMMEDIATE',
               v_g1, v_student),
        '%student_billing_contact_fk%');
    PERFORM pg_temp.expect_error('a guardian link cannot be created before its student',
        format($q$INSERT INTO student_guardian (student_id, guardian_id, relationship) VALUES (999999, %s, 'PARENT')$q$, v_g1),
        '%student_guardian_student_id_fkey%');
END $$;
ROLLBACK;
