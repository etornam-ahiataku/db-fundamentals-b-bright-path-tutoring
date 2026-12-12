package com.brightpath.config;

import java.time.ZoneId;

/** The centre's time zone, the same one the database uses (db/schema/01_setup.sql). */
public final class CentreTime {

    public static final ZoneId ZONE = ZoneId.of("Africa/Accra");

    private CentreTime() {
    }
}
