package com.brightpath.db;

import java.io.Serial;

/**
 * The database refused a change that breaks a business rule: a key, a check constraint or a
 * rule enforced by a trigger. The message is the database's explanation.
 */
public class RuleViolationException extends DataAccessException {

    @Serial
    private static final long serialVersionUID = 1L;

    public RuleViolationException(String message, Throwable cause) {
        super(message, cause);
    }
}
