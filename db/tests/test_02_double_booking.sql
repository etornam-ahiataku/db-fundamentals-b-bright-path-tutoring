\echo '--- Double-booking (the rule that must never break)'
BEGIN;
DO $$
DECLARE
    v_a bigint;
    v_b bigint;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    -- Legacy row 39 holds Mr Adjei on 2025-02-25 13:00-14:00 (row 40 was quarantined).
    PERFORM pg_temp.expect_error('the legacy double-booking slot cannot be booked again',
        $q$SELECT pg_temp.book('Mr Adjei', 'Maths', '2025-02-25 13:00', ARRAY['Kojo Mensah'])$q$,
        '%session_no_tutor_overlap%');
    PERFORM pg_temp.expect_error('a partly overlapping booking is rejected',
        $q$SELECT pg_temp.book('Mr Adjei', 'Maths', '2025-02-25 13:30', ARRAY['Esi Quaye'])$q$,
        '%session_no_tutor_overlap%');
    PERFORM pg_temp.expect_error('a group session overlapping a one-to-one is rejected',
        $q$SELECT pg_temp.book('Mr Adjei', 'Maths', '2025-02-25 12:30', ARRAY['Esi Quaye', 'Fiifi Tetteh'])$q$,
        '%session_no_tutor_overlap%');

    PERFORM pg_temp.book('Mr Adjei', 'Maths', '2025-02-25 14:00', ARRAY['Esi Quaye']);
    PERFORM pg_temp.ok('a back-to-back booking (14:00 after 13:00-14:00) is allowed', true);

    PERFORM pg_temp.book('Mr Tetteh', 'Maths', '2025-02-25 13:00', ARRAY['Esi Quaye']);
    PERFORM pg_temp.ok('another tutor can be booked in the same slot', true);

    -- Cancelling frees the slot; reinstating needs the slot to be free again.
    v_a := pg_temp.book('Ms Owusu', 'English', '2027-03-01 10:00', ARRAY['Abena Osei']);
    UPDATE session SET status = 'CANCELLED' WHERE session_id = v_a;
    v_b := pg_temp.book('Ms Owusu', 'English', '2027-03-01 10:00', ARRAY['Kojo Mensah']);
    PERFORM pg_temp.ok('a cancelled session frees its slot', v_b IS NOT NULL);
    PERFORM pg_temp.expect_error('reinstating into a slot taken since is rejected',
        format($q$UPDATE session SET status = 'SCHEDULED' WHERE session_id = %s$q$, v_a),
        '%session_no_tutor_overlap%');

    -- Rescheduling moves the booking: the old slot is freed, an occupied slot is refused.
    v_a := pg_temp.book('Ms Owusu', 'French', '2027-03-02 10:00', ARRAY['Abena Osei']);
    PERFORM pg_temp.expect_error('rescheduling into an occupied slot is rejected',
        format($q$UPDATE session SET starts_at = '2027-03-01 10:30', ends_at = '2027-03-01 11:30' WHERE session_id = %s$q$, v_a),
        '%session_no_tutor_overlap%');
    UPDATE session SET starts_at = '2027-03-02 12:00', ends_at = '2027-03-02 13:00' WHERE session_id = v_a;
    PERFORM pg_temp.book('Ms Owusu', 'French', '2027-03-02 10:00', ARRAY['Kojo Mensah']);
    PERFORM pg_temp.ok('rescheduling frees the old slot', true);
END $$;
ROLLBACK;
