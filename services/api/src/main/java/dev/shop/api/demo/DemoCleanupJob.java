package dev.shop.api.demo;

import dev.shop.api.demo.ExpiredDemos.Due;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Removes demo accounts and what they left behind, once the clean-up delay after their end has passed. It runs whether
 * or not demos are on, so that switching them off leaves nothing behind. A run is kept short because the scheduler
 * thread is shared with stock expiry and event retries.
 */
@Component
public class DemoCleanupJob {

    static final int MAX_PER_RUN = 50;
    static final Duration TIME_BUDGET = Duration.ofSeconds(20);

    private static final Logger LOGGER = LoggerFactory.getLogger(DemoCleanupJob.class);
    private static final Due OLDEST = new Due("", Instant.EPOCH);

    private final ExpiredDemos demos;
    private final DemoAccountPurge purge;
    private final DemoProperties properties;
    private final Clock clock;

    /** Where the next run goes on, so that accounts that keep failing cannot hold back the ones after them. */
    private Due resumeAfter = OLDEST;

    DemoCleanupJob(ExpiredDemos demos, DemoAccountPurge purge, DemoProperties properties, Clock clock) {
        this.demos = demos;
        this.purge = purge;
        this.properties = properties;
        this.clock = clock;
    }

    /** Returns how many accounts were removed. */
    @Scheduled(fixedDelayString = "${shop.demo.cleanup-interval}")
    public int runOnce() {
        Instant started = clock.instant();
        demos.forgetAddresses(started.minus(DemoAccounts.ADDRESS_WINDOW));
        List<Due> due = demos.due(started.minus(properties.cleanupDelay()), resumeAfter, MAX_PER_RUN);
        Instant deadline = started.plus(TIME_BUDGET);
        int attempted = 0;
        int removed = 0;
        while (attempted < due.size() && clock.instant().isBefore(deadline)) {
            Due account = due.get(attempted++);
            resumeAfter = account;
            removed += remove(account.subject()) ? 1 : 0;
        }
        if (attempted == due.size() && due.size() < MAX_PER_RUN) {
            resumeAfter = OLDEST;
        }
        if (removed > 0) {
            LOGGER.info("Removed {} ended demo accounts", removed);
        }
        return removed;
    }

    private boolean remove(String subject) {
        try {
            return purge.remove(subject);
        } catch (RuntimeException failure) {
            LOGGER.warn("Demo account {} could not be removed and stays for a later run", subject, failure);
            return false;
        }
    }
}
