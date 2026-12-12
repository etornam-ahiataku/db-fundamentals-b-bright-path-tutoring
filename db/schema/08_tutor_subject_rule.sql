-- F11: a session's tutor must be listed for its subject (tutor_subject).
--
-- NOT VALID means PostgreSQL does not check the rows already in the table when the key is
-- created, so the 18 legacy sessions with unlisted pairings stay as recorded (decision D2).
-- From now on it checks every insert, and every update that changes tutor_id or
-- subject_id. It also stops a listing in use from being deleted. Never run
-- VALIDATE CONSTRAINT on it: that would fail on the legacy rows by design.
ALTER TABLE session
    ADD CONSTRAINT session_tutor_subject_fk
    FOREIGN KEY (tutor_id, subject_id)
    REFERENCES tutor_subject (tutor_id, subject_id)
    ON DELETE RESTRICT
    NOT VALID;
