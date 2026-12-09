package dev.shop.api.support;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;

/**
 * The application clock in tests: the system clock plus an offset the tests can move forward and reset. Frozen, it stops
 * at the instant of the call, so tests that count refilled tokens do not depend on how long their requests take.
 */
public final class MutableClock extends Clock {

    private volatile Duration offset = Duration.ZERO;
    private volatile Instant frozenAt;

    public void advance(Duration amount) {
        offset = offset.plus(amount);
    }

    public void freeze() {
        frozenAt = Instant.now();
    }

    public void reset() {
        offset = Duration.ZERO;
        frozenAt = null;
    }

    @Override
    public ZoneId getZone() {
        return ZoneOffset.UTC;
    }

    @Override
    public Clock withZone(ZoneId zone) {
        return this;
    }

    @Override
    public Instant instant() {
        Instant base = frozenAt;
        return (base == null ? Instant.now() : base).plus(offset);
    }
}
