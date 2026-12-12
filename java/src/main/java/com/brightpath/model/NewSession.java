package com.brightpath.model;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.Objects;

/** What is needed to book a session. One student makes it one-to-one; more make it a group. */
public record NewSession(
        long tutorId,
        long subjectId,
        OffsetDateTime startsAt,
        OffsetDateTime endsAt,
        int capacity,
        List<Long> studentIds) {

    public NewSession {
        Objects.requireNonNull(startsAt, "startsAt");
        Objects.requireNonNull(endsAt, "endsAt");
        if (studentIds == null || studentIds.isEmpty()) {
            throw new IllegalArgumentException("A session needs at least one student");
        }
        studentIds = List.copyOf(studentIds);
    }

    /** A one-to-one session for a single student. */
    public static NewSession oneToOne(long tutorId, long subjectId, OffsetDateTime startsAt,
                                      OffsetDateTime endsAt, long studentId) {
        return new NewSession(tutorId, subjectId, startsAt, endsAt, 1, List.of(studentId));
    }

    public SessionFormat format() {
        return capacity == 1 ? SessionFormat.ONE_TO_ONE : SessionFormat.GROUP;
    }
}
