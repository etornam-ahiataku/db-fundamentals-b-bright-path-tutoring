package com.brightpath.db;

import java.io.Serial;

/** The database refused a booking because the tutor is already booked in an overlapping slot. */
public class BookingConflictException extends DataAccessException {

    @Serial
    private static final long serialVersionUID = 1L;

    public BookingConflictException(String message, Throwable cause) {
        super(message, cause);
    }
}
