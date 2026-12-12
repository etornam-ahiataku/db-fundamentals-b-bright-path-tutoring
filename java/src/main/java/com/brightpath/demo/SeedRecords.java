package com.brightpath.demo;

/**
 * Names of records created by the legacy import (db/build.sql). The demo and the tests look
 * up their IDs by these names, kept in one place.
 */
public final class SeedRecords {

    public static final String MANAGER = "Centre manager";
    /** Listed for English and French, with no legacy sessions, so new bookings never clash. */
    public static final String TUTOR_WITHOUT_SESSIONS = "Ms Owusu";
    public static final String SUBJECT_FRENCH = "French";
    /** Not listed for {@link #TUTOR_WITHOUT_SESSIONS}. */
    public static final String SUBJECT_MATHS = "Maths";
    public static final String STUDENT_ABENA = "Abena Osei";
    public static final String STUDENT_KOJO = "Kojo Mensah";
    public static final String STUDENT_ESI = "Esi Quaye";

    private SeedRecords() {
    }
}
