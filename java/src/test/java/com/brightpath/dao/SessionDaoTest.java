package com.brightpath.dao;

import com.brightpath.TestDatabase;
import com.brightpath.db.BookingConflictException;
import com.brightpath.db.EntityNotFoundException;
import com.brightpath.db.RuleViolationException;
import com.brightpath.db.Transactions;
import com.brightpath.demo.SeedRecords;
import com.brightpath.model.ChangeReason.Initiator;
import com.brightpath.model.ChangeReason;
import com.brightpath.model.NewSession;
import com.brightpath.model.Session;
import com.brightpath.model.SessionFormat;
import com.brightpath.model.SessionStatus;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.time.OffsetDateTime;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class SessionDaoTest {

    private static SessionDao sessions;
    private static long manager;
    private static long tutor;
    private static long french;
    private static long abena;
    private static long kojo;
    private static long esi;

    private OffsetDateTime slot;

    @BeforeAll
    static void connect() {
        sessions = new SessionDao(new Transactions(TestDatabase.dataSource()));
        manager = TestDatabase.staffId(SeedRecords.MANAGER);
        tutor = TestDatabase.staffId(SeedRecords.TUTOR_WITHOUT_SESSIONS);
        french = TestDatabase.subjectId(SeedRecords.SUBJECT_FRENCH);
        abena = TestDatabase.studentId(SeedRecords.STUDENT_ABENA);
        kojo = TestDatabase.studentId(SeedRecords.STUDENT_KOJO);
        esi = TestDatabase.studentId(SeedRecords.STUDENT_ESI);
    }

    @BeforeEach
    void pickAFreeDay() {
        slot = TestDatabase.freeSlotFor(tutor);
    }

    private Session bookOneToOne(OffsetDateTime start, long studentId) {
        return sessions.book(manager, NewSession.oneToOne(tutor, french, start, start.plusHours(1), studentId),
                ChangeReason.NONE);
    }

    private List<Session> sessionsThatDay() {
        return sessions.findForTutor(tutor, slot.minusHours(16), slot.plusHours(8));
    }

    @Test
    void bookedSessionCanBeReadBack() {
        Session booked = sessions.book(manager,
                NewSession.oneToOne(tutor, french, slot, slot.plusHours(1), abena),
                new ChangeReason("Exam preparation", Initiator.GUARDIAN));

        Session read = sessions.findById(booked.id()).orElseThrow();

        assertEquals(booked, read);
        assertEquals(SessionStatus.SCHEDULED, read.status());
        assertEquals(SessionFormat.ONE_TO_ONE, read.format());
        assertEquals(List.of(abena), read.studentIds());
        assertTrue(read.startsAt().isEqual(slot));
    }

    @Test
    void findByIdOfUnknownSessionIsEmpty() {
        assertTrue(sessions.findById(-1).isEmpty());
    }

    @Test
    void overlappingBookingIsRefusedAndTheFirstIsKept() {
        Session first = bookOneToOne(slot, abena);

        assertThrows(BookingConflictException.class, () -> bookOneToOne(slot.plusMinutes(30), kojo));

        assertEquals(List.of(first), sessionsThatDay());
    }

    @Test
    void findForTutorIncludesASessionRunningIntoTheWindow() {
        Session booked = bookOneToOne(slot, abena);  // 16:00 to 17:00

        assertEquals(List.of(booked), sessions.findForTutor(tutor, slot.plusMinutes(30), slot.plusHours(2)));
        assertTrue(sessions.findForTutor(tutor, slot.plusHours(1), slot.plusHours(2)).isEmpty(),
                "a session ending exactly when the window starts does not overlap it");
    }

    @Test
    void backToBackBookingsAreAllowed() {
        bookOneToOne(slot, abena);
        bookOneToOne(slot.plusHours(1), kojo);

        assertEquals(2, sessionsThatDay().size());
    }

    @Test
    void aFailedBookingLeavesNothingBehind() {
        NewSession twoInOneToOne = new NewSession(tutor, french, slot, slot.plusHours(1), 1, List.of(abena, kojo));

        RuleViolationException refused = assertThrows(RuleViolationException.class,
                () -> sessions.book(manager, twoInOneToOne, ChangeReason.NONE));

        assertTrue(refused.getMessage().contains("is full"), refused.getMessage());
        assertTrue(sessionsThatDay().isEmpty(), "the session insert was rolled back with the failed participant");
    }

    @Test
    void groupSessionHoldsSeveralStudents() {
        Session group = sessions.book(manager,
                new NewSession(tutor, french, slot, slot.plusHours(1), 3, List.of(abena, kojo, esi)), ChangeReason.NONE);

        assertEquals(SessionFormat.GROUP, group.format());
        assertEquals(3, group.studentIds().size());
    }

    @Test
    void rescheduleMovesTheSession() {
        Session booked = bookOneToOne(slot, abena);

        Session moved = sessions.reschedule(manager, booked.id(), tutor, slot.plusHours(2), slot.plusHours(3),
                new ChangeReason("Clash with a school event", Initiator.STUDENT));

        assertTrue(moved.startsAt().isEqual(slot.plusHours(2)));
        assertEquals(moved, sessions.findById(booked.id()).orElseThrow());
    }

    @Test
    void reschedulingIntoATakenSlotIsRefusedAndNothingChanges() {
        Session first = bookOneToOne(slot, abena);
        Session second = bookOneToOne(slot.plusHours(2), kojo);

        assertThrows(BookingConflictException.class,
                () -> sessions.reschedule(manager, second.id(), tutor, slot, slot.plusHours(1), ChangeReason.NONE));

        assertEquals(List.of(first, second), sessionsThatDay());
    }

    @Test
    void deleteCancelsTheSessionAndFreesTheSlot() {
        Session booked = bookOneToOne(slot, abena);

        Session cancelled = sessions.cancel(manager, booked.id(), new ChangeReason("Family travelling", Initiator.GUARDIAN));
        Session rebooked = bookOneToOne(slot, kojo);

        assertEquals(SessionStatus.CANCELLED, cancelled.status());
        assertEquals(SessionStatus.CANCELLED, sessions.findById(booked.id()).orElseThrow().status());
        assertEquals(SessionStatus.SCHEDULED, rebooked.status());
    }

    @Test
    void cancellingAnUnknownSessionThrowsNotFound() {
        assertThrows(EntityNotFoundException.class, () -> sessions.cancel(manager, -1, ChangeReason.NONE));
    }

    @Test
    void bookingASubjectTheTutorIsNotListedForIsRefused() {
        long maths = TestDatabase.subjectId(SeedRecords.SUBJECT_MATHS);

        RuleViolationException refused = assertThrows(RuleViolationException.class, () -> sessions.book(manager,
                NewSession.oneToOne(tutor, maths, slot, slot.plusHours(1), abena), ChangeReason.NONE));

        assertTrue(refused.getMessage().contains("session_tutor_subject_fk"), refused.getMessage());
    }
}
