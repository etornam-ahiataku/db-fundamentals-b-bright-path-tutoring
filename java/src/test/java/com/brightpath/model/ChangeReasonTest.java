package com.brightpath.model;

import com.brightpath.model.ChangeReason.Initiator;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertThrows;

class ChangeReasonTest {

    @Test
    void aReasonUpToTheLimitIsAccepted() {
        assertDoesNotThrow(() -> new ChangeReason("x".repeat(ChangeReason.MAX_REASON_LENGTH), Initiator.CENTRE));
        assertDoesNotThrow(() -> new ChangeReason(null, null));
    }

    @Test
    void aReasonOverTheLimitIsRefusedBeforeReachingTheDatabase() {
        String tooLong = "x".repeat(ChangeReason.MAX_REASON_LENGTH + 1);

        assertThrows(IllegalArgumentException.class, () -> new ChangeReason(tooLong, Initiator.STUDENT));
    }
}
