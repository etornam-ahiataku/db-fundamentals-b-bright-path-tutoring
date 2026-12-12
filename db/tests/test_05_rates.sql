\echo '--- Rate history'
BEGIN;
DO $$
DECLARE
    v_kojo     bigint := pg_temp.student('Kojo Mensah');
    v_wrong    bigint;
    v_fixed    bigint;
    v_rate     student_rate;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    PERFORM pg_temp.ok('Kojo''s rate on 2025-02-10 is 60 GHS (question 5)',
        (SELECT hourly_rate_ghs FROM valid_rate_on(v_kojo, '2025-02-10')) = 60);
    PERFORM pg_temp.ok('a new rate applies from its effective date (70 GHS on 2025-02-15)',
        (SELECT hourly_rate_ghs FROM valid_rate_on(v_kojo, '2025-02-15')) = 70);
    PERFORM pg_temp.ok('there is no rate before the earliest evidence (2025-02-01)',
        NOT EXISTS (SELECT 1 FROM valid_rate_on(v_kojo, '2025-01-31')));

    PERFORM pg_temp.expect_error('a second valid rate for the same date is rejected',
        format($q$INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from) VALUES (%s, 75, '2025-02-15')$q$, v_kojo),
        '%student_rate_one_valid_per_date%');
    PERFORM pg_temp.expect_error('a rate entry cannot be inserted already voided (e.g. in someone else''s name)',
        format($q$INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from, voided_by, voided_at, void_reason)
                  VALUES (%s, 99, '2031-01-01', %s, '2020-01-01', 'forged')$q$, v_kojo, pg_temp.staff('Mr Adjei')),
        '%cannot already be voided%');

    -- A wrong entry is voided and re-entered; nothing is overwritten.
    INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from) VALUES (v_kojo, 800, '2027-01-01')
    RETURNING rate_id INTO v_wrong;
    PERFORM pg_temp.expect_error('a rate entry cannot be edited',
        format('UPDATE student_rate SET hourly_rate_ghs = 80 WHERE rate_id = %s', v_wrong), '%cannot be edited%');
    PERFORM pg_temp.expect_error('voiding needs a reason',
        format('UPDATE student_rate SET void_reason = NULL, voided_at = now() WHERE rate_id = %s', v_wrong),
        '%reason is required%');

    UPDATE student_rate SET void_reason = 'Typing error: 800 instead of 80' WHERE rate_id = v_wrong;
    INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from) VALUES (v_kojo, 80, '2027-01-01')
    RETURNING rate_id INTO v_fixed;

    SELECT * INTO v_rate FROM student_rate WHERE rate_id = v_wrong;
    PERFORM pg_temp.ok('the voided entry keeps its value and records who voided it, when and why',
        v_rate.hourly_rate_ghs = 800 AND v_rate.voided_by = pg_temp.staff('Centre manager')
        AND v_rate.voided_at BETWEEN now() AND clock_timestamp() AND v_rate.void_reason LIKE 'Typing error%');
    PERFORM pg_temp.ok('the corrected entry is the one used',
        (SELECT rate_id FROM valid_rate_on(v_kojo, '2027-02-01')) = v_fixed);
    PERFORM pg_temp.expect_error('an entry cannot be voided twice',
        format($q$UPDATE student_rate SET void_reason = 'again' WHERE rate_id = %s$q$, v_wrong), '%already voided%');
    PERFORM pg_temp.expect_error('a rate entry cannot be deleted',
        format('DELETE FROM student_rate WHERE rate_id = %s', v_fixed), '%cannot be deleted%');

    -- recorded_by always comes from the transaction's actor, whatever the caller supplies.
    INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from, recorded_by, recorded_at)
    VALUES (v_kojo, 85, '2027-06-01', pg_temp.staff('Mr Adjei'), '2000-01-01')
    RETURNING * INTO v_rate;
    PERFORM pg_temp.ok('the recorded-by stamp cannot be forged',
        v_rate.recorded_by = pg_temp.staff('Centre manager') AND v_rate.recorded_at BETWEEN now() AND clock_timestamp());
END $$;
ROLLBACK;
