-- Session lifecycle. Every change to a session writes one session_event row holding the
-- session as it stands afterwards.
--
--   new        -> SCHEDULED   BOOKED
--   SCHEDULED  -> SCHEDULED   RESCHEDULED       (new time or tutor)
--   any        -> same        DETAILS_CHANGED   (new subject, format or capacity only)
--   SCHEDULED  -> CANCELLED   CANCELLED
--   CANCELLED  -> SCHEDULED   REINSTATED        (same or new slot)
--   SCHEDULED  -> DELIVERED   DELIVERED         (only once the session has started)
--   DELIVERED  -> SCHEDULED   DELIVERY_REVOKED  (manager only, reason required)
-- Anything else is rejected. A delivered session cannot be changed until its delivery is
-- revoked, because charges depend on it.

CREATE FUNCTION write_session_event(p_session session, p_event_type text) RETURNS void
LANGUAGE sql AS $$
    INSERT INTO session_event (session_id, event_type, tutor_id, subject_id, session_format, capacity,
                               starts_at, ends_at, initiated_by, reason)
    VALUES (p_session.session_id, p_event_type, p_session.tutor_id, p_session.subject_id,
            p_session.session_format, p_session.capacity, p_session.starts_at, p_session.ends_at,
            app_initiated_by(), app_change_reason());
$$;

CREATE FUNCTION session_before_insert() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status <> 'SCHEDULED' THEN
        RAISE EXCEPTION 'A new session must start as SCHEDULED, not %', NEW.status;
    END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION session_after_insert() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM write_session_event(NEW, 'BOOKED');
    RETURN NULL;
END $$;

CREATE FUNCTION session_after_update() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_slot_changed    boolean := (NEW.tutor_id, NEW.starts_at, NEW.ends_at)
                                 IS DISTINCT FROM (OLD.tutor_id, OLD.starts_at, OLD.ends_at);
    v_session_changed boolean := (NEW.tutor_id, NEW.subject_id, NEW.session_format, NEW.capacity, NEW.starts_at, NEW.ends_at)
                                 IS DISTINCT FROM (OLD.tutor_id, OLD.subject_id, OLD.session_format, OLD.capacity, OLD.starts_at, OLD.ends_at);
    v_event  text;
    v_active integer;
BEGIN
    IF OLD.status = 'DELIVERED' THEN
        IF NEW.status = 'DELIVERED' THEN
            IF v_session_changed THEN
                RAISE EXCEPTION 'Session % is delivered: revoke the delivery before changing it', NEW.session_id;
            END IF;
        ELSIF NEW.status = 'SCHEDULED' THEN
            IF v_session_changed THEN
                RAISE EXCEPTION 'Revoke the delivery of session % before changing anything else', NEW.session_id;
            END IF;
            IF (SELECT role FROM staff_member WHERE staff_id = app_current_actor()) <> 'MANAGER' THEN
                RAISE EXCEPTION 'Only a manager can revoke the delivery of session %', NEW.session_id;
            END IF;
            IF app_change_reason() IS NULL THEN
                RAISE EXCEPTION 'A reason (app.change_reason) is required to revoke the delivery of session %', NEW.session_id;
            END IF;
            v_event := 'DELIVERY_REVOKED';
        ELSE
            RAISE EXCEPTION 'Session % is delivered and cannot be cancelled: revoke the delivery first', NEW.session_id;
        END IF;

    ELSIF OLD.status = 'SCHEDULED' THEN
        IF NEW.status = 'SCHEDULED' THEN
            IF v_slot_changed THEN
                v_event := 'RESCHEDULED';
            END IF;
        ELSIF NEW.status = 'CANCELLED' THEN
            IF v_slot_changed THEN
                RAISE EXCEPTION 'Cancel and reschedule session % in separate steps', NEW.session_id;
            END IF;
            v_event := 'CANCELLED';
        ELSE  -- DELIVERED
            IF v_slot_changed THEN
                RAISE EXCEPTION 'Deliver and reschedule session % in separate steps', NEW.session_id;
            END IF;
            IF NEW.starts_at > now() THEN
                RAISE EXCEPTION 'Session % has not started yet, so it cannot be delivered', NEW.session_id;
            END IF;
            v_event := 'DELIVERED';
        END IF;

    ELSE  -- OLD.status = 'CANCELLED'
        IF NEW.status = 'SCHEDULED' THEN
            v_event := 'REINSTATED';
        ELSIF NEW.status = 'CANCELLED' THEN
            IF v_slot_changed THEN
                RAISE EXCEPTION 'Session % is cancelled: reinstate it before moving it', NEW.session_id;
            END IF;
        ELSE
            RAISE EXCEPTION 'Session % is cancelled and cannot be delivered: reinstate it first', NEW.session_id;
        END IF;
    END IF;

    IF NEW.capacity < OLD.capacity THEN
        SELECT count(*) INTO v_active
        FROM session_participant
        WHERE session_id = NEW.session_id AND attendance IS DISTINCT FROM 'WITHDRAWN';
        IF v_active > NEW.capacity THEN
            RAISE EXCEPTION 'Session % has % active participants, more than the new capacity %',
                NEW.session_id, v_active, NEW.capacity;
        END IF;
    END IF;

    -- A change of subject, format or capacity alone is still part of the session's history.
    IF v_event IS NULL AND v_session_changed THEN
        v_event := 'DETAILS_CHANGED';
    END IF;

    IF v_event IS NOT NULL THEN
        PERFORM write_session_event(NEW, v_event);
    END IF;

    -- Revoking a delivery clears attendance. The participant trigger then reverses every
    -- charge, so reversals are created in one place only.
    IF v_event = 'DELIVERY_REVOKED' THEN
        UPDATE session_participant
        SET attendance = NULL
        WHERE session_id = NEW.session_id AND attendance IN ('ATTENDED', 'NO_SHOW');
    END IF;

    RETURN NULL;
END $$;

-- A session must have at least one participant. Checked at COMMIT, because the session is
-- inserted before its first participant.
CREATE FUNCTION session_has_participant() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM session_participant WHERE session_id = NEW.session_id) THEN
        RAISE EXCEPTION 'Session % has no participants: add at least one student in the same transaction', NEW.session_id;
    END IF;
    RETURN NULL;
END $$;

CREATE TRIGGER session_check_new         BEFORE INSERT ON session FOR EACH ROW EXECUTE FUNCTION session_before_insert();
CREATE TRIGGER session_record_booking    AFTER INSERT ON session  FOR EACH ROW EXECUTE FUNCTION session_after_insert();
CREATE TRIGGER session_lifecycle         AFTER UPDATE ON session  FOR EACH ROW EXECUTE FUNCTION session_after_update();
CREATE CONSTRAINT TRIGGER session_needs_participant
    AFTER INSERT ON session DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION session_has_participant();
