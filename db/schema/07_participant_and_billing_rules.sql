-- Participants, attendance and the charge ledger.

CREATE FUNCTION participant_before_change() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_status   text;
    v_capacity smallint;
    v_active   integer;
BEGIN
    IF TG_OP = 'UPDATE' AND (NEW.session_id, NEW.student_id) IS DISTINCT FROM (OLD.session_id, OLD.student_id) THEN
        RAISE EXCEPTION 'A participant cannot be moved to another session or student';
    END IF;

    -- Locking the session row makes concurrent bookings for the same session wait, so two
    -- people cannot both take the last place.
    SELECT status, capacity INTO v_status, v_capacity
    FROM session WHERE session_id = NEW.session_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN NEW;  -- the foreign key reports the missing session
    END IF;

    IF TG_OP = 'INSERT' THEN
        IF v_status <> 'SCHEDULED' THEN
            RAISE EXCEPTION 'Students can only be added to a scheduled session (session % is %)', NEW.session_id, v_status;
        END IF;
        IF NEW.attendance IS NOT NULL THEN
            RAISE EXCEPTION 'Attendance is recorded after the session is delivered';
        END IF;
    ELSIF NEW.attendance IS DISTINCT FROM OLD.attendance THEN
        IF NEW.attendance IN ('ATTENDED', 'NO_SHOW') AND v_status <> 'DELIVERED' THEN
            RAISE EXCEPTION 'Attendance can only be recorded on a delivered session (session % is %)', NEW.session_id, v_status;
        END IF;
        IF (NEW.attendance = 'WITHDRAWN' OR OLD.attendance = 'WITHDRAWN') AND v_status <> 'SCHEDULED' THEN
            RAISE EXCEPTION 'A student can only withdraw from, or rejoin, a scheduled session';
        END IF;
    END IF;

    -- Capacity counts students who have not withdrawn.
    IF NEW.attendance IS DISTINCT FROM 'WITHDRAWN' AND (TG_OP = 'INSERT' OR OLD.attendance = 'WITHDRAWN') THEN
        SELECT count(*) INTO v_active
        FROM session_participant
        WHERE session_id = NEW.session_id
          AND student_id <> NEW.student_id
          AND attendance IS DISTINCT FROM 'WITHDRAWN';
        IF v_active + 1 > v_capacity THEN
            RAISE EXCEPTION 'Session % is full (capacity %)', NEW.session_id, v_capacity;
        END IF;
    END IF;

    RETURN NEW;
END $$;

-- Billing follows attendance:
--   becomes ATTENDED       -> add a charge at the rate valid on the session's date
--   stops being ATTENDED   -> add a reversal of the open charge
CREATE FUNCTION participant_after_attendance() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_session session;
    v_rate    record;
    v_minutes integer;
BEGIN
    IF OLD.attendance = 'ATTENDED' AND NEW.attendance IS DISTINCT FROM 'ATTENDED' THEN
        INSERT INTO charge (session_id, student_id, rate_id, hourly_rate_ghs, duration_minutes, amount_ghs,
                            billed_guardian_id, session_starts_at, subject_id, tutor_id, reverses_charge_id)
        SELECT c.session_id, c.student_id, c.rate_id, c.hourly_rate_ghs, c.duration_minutes, -c.amount_ghs,
               c.billed_guardian_id, c.session_starts_at, c.subject_id, c.tutor_id, c.charge_id
        FROM charge c
        WHERE c.session_id = NEW.session_id
          AND c.student_id = NEW.student_id
          AND c.reverses_charge_id IS NULL
          AND NOT EXISTS (SELECT 1 FROM charge r WHERE r.reverses_charge_id = c.charge_id);
    END IF;

    IF NEW.attendance = 'ATTENDED' AND OLD.attendance IS DISTINCT FROM 'ATTENDED' THEN
        SELECT * INTO v_session FROM session WHERE session_id = NEW.session_id;
        SELECT * INTO v_rate
        FROM valid_rate_on(NEW.student_id, centre_date(v_session.starts_at));
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Student % has no valid rate on %, so attendance cannot be charged',
                NEW.student_id, centre_date(v_session.starts_at);
        END IF;

        v_minutes := round(extract(epoch FROM v_session.ends_at - v_session.starts_at) / 60);
        INSERT INTO charge (session_id, student_id, rate_id, hourly_rate_ghs, duration_minutes, amount_ghs,
                            billed_guardian_id, session_starts_at, subject_id, tutor_id)
        VALUES (NEW.session_id, NEW.student_id, v_rate.rate_id, v_rate.hourly_rate_ghs, v_minutes,
                round(v_rate.hourly_rate_ghs * v_minutes / 60.0, 2),
                (SELECT billing_guardian_id FROM student WHERE student_id = NEW.student_id),
                v_session.starts_at, v_session.subject_id, v_session.tutor_id);
    END IF;

    RETURN NULL;
END $$;

-- A reversal must exactly mirror the charge it reverses, and cannot itself be reversed.
CREATE FUNCTION charge_check_reversal() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_original charge;
BEGIN
    IF NEW.reverses_charge_id IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT * INTO v_original FROM charge WHERE charge_id = NEW.reverses_charge_id;
    IF NOT FOUND THEN
        RETURN NEW;  -- the foreign key reports the missing charge
    END IF;
    IF v_original.reverses_charge_id IS NOT NULL THEN
        RAISE EXCEPTION 'Charge % is a reversal and cannot itself be reversed', v_original.charge_id;
    END IF;
    IF (NEW.session_id, NEW.student_id, NEW.rate_id, NEW.hourly_rate_ghs, NEW.duration_minutes, NEW.amount_ghs,
        NEW.billed_guardian_id, NEW.session_starts_at, NEW.subject_id, NEW.tutor_id)
       IS DISTINCT FROM (v_original.session_id, v_original.student_id, v_original.rate_id,
                         v_original.hourly_rate_ghs, v_original.duration_minutes, -v_original.amount_ghs,
                         v_original.billed_guardian_id, v_original.session_starts_at, v_original.subject_id,
                         v_original.tutor_id) THEN
        RAISE EXCEPTION 'A reversal must mirror charge % exactly', v_original.charge_id;
    END IF;
    RETURN NEW;
END $$;

-- A progress note is written by the tutor who taught the session, after it was delivered.
CREATE FUNCTION progress_note_rules() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_tutor_id bigint;
    v_status   text;
BEGIN
    -- FOR SHARE stops the session's tutor or status changing until this note is saved.
    SELECT tutor_id, status INTO v_tutor_id, v_status
    FROM session WHERE session_id = NEW.session_id
    FOR SHARE;
    IF NOT FOUND THEN
        RETURN NEW;  -- the foreign key reports the missing session
    END IF;
    IF v_status <> 'DELIVERED' THEN
        RAISE EXCEPTION 'Notes can only be written for a delivered session (session % is %)', NEW.session_id, v_status;
    END IF;
    IF NEW.author_id IS DISTINCT FROM v_tutor_id THEN
        RAISE EXCEPTION 'Only the tutor who taught session % can write its notes', NEW.session_id;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER progress_note_author_and_session BEFORE INSERT ON progress_note
    FOR EACH ROW EXECUTE FUNCTION progress_note_rules();
CREATE TRIGGER session_participant_rules BEFORE INSERT OR UPDATE ON session_participant
    FOR EACH ROW EXECUTE FUNCTION participant_before_change();
CREATE TRIGGER session_participant_billing AFTER UPDATE OF attendance ON session_participant
    FOR EACH ROW EXECUTE FUNCTION participant_after_attendance();
CREATE TRIGGER charge_reversal_check BEFORE INSERT ON charge
    FOR EACH ROW EXECUTE FUNCTION charge_check_reversal();
