package com.brightpath.model;

/**
 * Why a session is changed and who asked for it. Recorded on the session's history event.
 *
 * @param reason      free text of at most {@value #MAX_REASON_LENGTH} characters, may be null
 * @param initiatedBy who asked for the change, may be null
 */
public record ChangeReason(String reason, Initiator initiatedBy) {

    /** The same limit the database enforces on session_event.reason. */
    public static final int MAX_REASON_LENGTH = 500;

    public static final ChangeReason NONE = new ChangeReason(null, null);

    public ChangeReason {
        if (reason != null && reason.codePointCount(0, reason.length()) > MAX_REASON_LENGTH) {
            throw new IllegalArgumentException("A change reason is limited to " + MAX_REASON_LENGTH + " characters");
        }
    }

    public enum Initiator {
        STUDENT,
        GUARDIAN,
        TUTOR,
        CENTRE
    }
}
