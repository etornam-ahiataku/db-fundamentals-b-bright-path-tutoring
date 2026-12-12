package com.brightpath.model;

/**
 * Why a session is changed and who asked for it. Recorded on the session's history event.
 *
 * @param reason      free text, may be null
 * @param initiatedBy who asked for the change, may be null
 */
public record ChangeReason(String reason, Initiator initiatedBy) {

    public static final ChangeReason NONE = new ChangeReason(null, null);

    public enum Initiator {
        STUDENT,
        GUARDIAN,
        TUTOR,
        CENTRE
    }
}
