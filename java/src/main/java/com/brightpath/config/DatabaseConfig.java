package com.brightpath.config;

import org.postgresql.ds.PGSimpleDataSource;

import javax.sql.DataSource;

/**
 * Builds the {@link DataSource} from environment variables, so no credentials live in the
 * code or the repository:
 * <ul>
 *   <li>{@code BP_DB_URL}, for example {@code jdbc:postgresql://localhost:5432/bright_path}</li>
 *   <li>{@code BP_DB_USER}</li>
 *   <li>{@code BP_DB_PASSWORD}</li>
 * </ul>
 */
public final class DatabaseConfig {

    public static final String APPLICATION_NAME = "bright-path-dal";

    private DatabaseConfig() {
    }

    public static DataSource fromEnvironment() {
        PGSimpleDataSource dataSource = new PGSimpleDataSource();
        dataSource.setURL(requireEnv("BP_DB_URL"));
        dataSource.setUser(requireEnv("BP_DB_USER"));
        dataSource.setPassword(requireEnv("BP_DB_PASSWORD"));
        dataSource.setApplicationName(APPLICATION_NAME);
        return dataSource;
    }

    private static String requireEnv(String name) {
        String value = System.getenv(name);
        if (value == null || value.isBlank()) {
            throw new IllegalStateException("Environment variable " + name + " is not set (see README: Java configuration)");
        }
        return value;
    }
}
