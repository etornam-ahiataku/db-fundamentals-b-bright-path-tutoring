\echo '--- Acting staff member and audit trail'

-- No actor declared: every change is refused.
BEGIN;
DO $$
BEGIN
    PERFORM pg_temp.expect_error('a change with no acting staff member is rejected',
        $q$UPDATE guardian SET phone = '0200000000' WHERE email = 'osei.g@example.com'$q$,
        '%No acting staff member%');

    PERFORM set_config('app.actor_id', '999999', true);
    PERFORM pg_temp.expect_error('an actor who is not a staff member is rejected',
        $q$UPDATE guardian SET phone = '0200000000' WHERE email = 'osei.g@example.com'$q$,
        '%does not exist or is not active%');
END $$;
ROLLBACK;

-- The audit trail records who changed what, before and after.
BEGIN;
DO $$
DECLARE
    v_before integer;
    v_entry  audit_log;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');
    SELECT count(*) INTO v_before FROM audit_log;

    UPDATE guardian SET phone = '0200000000' WHERE email = 'osei.g@example.com';
    SELECT * INTO v_entry FROM audit_log ORDER BY audit_id DESC LIMIT 1;
    PERFORM pg_temp.ok('an update is audited with the actor, the time, and old and new values',
        v_entry.table_name = 'guardian' AND v_entry.action = 'UPDATE'
        AND v_entry.changed_by = pg_temp.staff('Centre manager') AND v_entry.changed_at BETWEEN now() AND clock_timestamp()
        AND v_entry.old_row ->> 'phone' = '0209990003' AND v_entry.new_row ->> 'phone' = '0200000000'
        AND v_entry.row_key = jsonb_build_object('guardian_id', (v_entry.new_row -> 'guardian_id')));

    UPDATE guardian SET phone = phone WHERE email = 'osei.g@example.com';
    PERFORM pg_temp.ok('an update that changes nothing writes no audit entry',
        (SELECT count(*) FROM audit_log) = v_before + 1);

    -- A change that fails is rolled back together with its audit entry.
    BEGIN
        UPDATE guardian SET phone = '0200000001' WHERE email = 'osei.g@example.com';
        RAISE EXCEPTION 'simulated failure';
    EXCEPTION WHEN raise_exception THEN
        NULL;
    END;
    PERFORM pg_temp.ok('a rolled-back change leaves no audit entry',
        (SELECT count(*) FROM audit_log) = v_before + 1
        AND (SELECT phone FROM guardian WHERE email = 'osei.g@example.com') = '0200000000');

    PERFORM pg_temp.expect_error('audit entries cannot be edited',
        format('UPDATE audit_log SET changed_by = 1 WHERE audit_id = %s', v_entry.audit_id), '%cannot be updated%');
    PERFORM pg_temp.expect_error('audit entries cannot be deleted',
        format('DELETE FROM audit_log WHERE audit_id = %s', v_entry.audit_id), '%cannot be deleted%');
    PERFORM pg_temp.expect_error('an audit entry cannot be inserted directly (e.g. in someone else''s name)',
        format($q$INSERT INTO audit_log (table_name, row_key, action, changed_by)
                  VALUES ('student', '{"student_id": 1}', 'DELETE', %s)$q$, pg_temp.staff('Mr Adjei')),
        '%written by the database itself%');
END $$;
ROLLBACK;

-- The actor is transaction-local: it never survives COMMIT or ROLLBACK, so it cannot leak
-- to the next user of a pooled connection.
BEGIN;
SELECT pg_temp.act_as('Centre manager') \gset ignored_
COMMIT;
DO $$
BEGIN
    PERFORM pg_temp.ok('the actor is cleared at COMMIT', nullif(current_setting('app.actor_id', true), '') IS NULL);
END $$;

BEGIN;
SELECT pg_temp.act_as('Centre manager') \gset ignored_
ROLLBACK;
DO $$
BEGIN
    PERFORM pg_temp.ok('the actor is cleared at ROLLBACK', nullif(current_setting('app.actor_id', true), '') IS NULL);
END $$;
