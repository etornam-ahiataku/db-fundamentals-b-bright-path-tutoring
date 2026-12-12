package com.brightpath.db;

import java.sql.Connection;
import java.sql.SQLException;

/** A unit of database work that runs on a connection supplied by {@link Transactions}. */
@FunctionalInterface
public interface SqlWork<T> {

    T execute(Connection connection) throws SQLException;
}
