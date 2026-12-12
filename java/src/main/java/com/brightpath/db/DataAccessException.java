package com.brightpath.db;

import java.io.Serial;

/** A database operation failed. Unchecked, so callers handle only the cases they care about. */
public class DataAccessException extends RuntimeException {

    @Serial
    private static final long serialVersionUID = 1L;

    public DataAccessException(String message, Throwable cause) {
        super(message, cause);
    }
}
