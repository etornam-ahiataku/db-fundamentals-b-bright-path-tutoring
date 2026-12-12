package com.brightpath.db;

import java.io.Serial;

/** An update or delete named a row that does not exist. */
public class EntityNotFoundException extends RuntimeException {

    @Serial
    private static final long serialVersionUID = 1L;

    public EntityNotFoundException(String entity, long id) {
        super(entity + " " + id + " does not exist");
    }
}
