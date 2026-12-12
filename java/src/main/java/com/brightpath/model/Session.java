package com.brightpath.model;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.Objects;

/** A booked slot for one tutor, with the students taking part. */
public record Session(
        long id,
        long tutorId,
        long subjectId,
        SessionFormat format,
        int capacity,
        OffsetDateTime startsAt,
        OffsetDateTime endsAt,
        SessionStatus status,
        List<Long> studentIds) {

    public Session {
        Objects.requireNonNull(format, "format");
        Objects.requireNonNull(startsAt, "startsAt");
        Objects.requireNonNull(endsAt, "endsAt");
        Objects.requireNonNull(status, "status");
        studentIds = List.copyOf(studentIds);
    }
}
