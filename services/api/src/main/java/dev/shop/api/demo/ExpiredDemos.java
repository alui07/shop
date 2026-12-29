package dev.shop.api.demo;

import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.List;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** What the clean-up reads and changes in {@code demo_account}, the only source of the subjects it removes. */
@Component
class ExpiredDemos {

    record Due(String subject, Instant endsAt) {}

    private final JdbcClient jdbc;

    ExpiredDemos(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    /** Skips rows another replica holds, so that this never waits for a removal. */
    void forgetAddresses(Instant createdBy) {
        jdbc.sql("""
                        UPDATE demo_account SET client_address = NULL WHERE subject IN (
                            SELECT subject FROM demo_account
                            WHERE client_address IS NOT NULL AND created_at <= :createdBy
                            FOR UPDATE SKIP LOCKED)
                        """).param("createdBy", utc(createdBy)).update();
    }

    /** Accounts that ended by then and come after the given one, oldest first. */
    List<Due> due(Instant endedBy, Due after, int limit) {
        return jdbc.sql("""
                        SELECT subject, ends_at FROM demo_account
                        WHERE ends_at <= :endedBy AND (ends_at, subject) > (:afterEnd, :afterSubject)
                        ORDER BY ends_at, subject LIMIT :limit
                        """)
                .param("endedBy", utc(endedBy))
                .param("afterEnd", utc(after.endsAt()))
                .param("afterSubject", after.subject())
                .param("limit", limit)
                .query((row, rowNumber) -> new Due(
                        row.getString("subject"),
                        row.getObject("ends_at", OffsetDateTime.class).toInstant()))
                .list();
    }

    /** False when the account is gone or another replica is removing it. */
    @Transactional(propagation = Propagation.MANDATORY)
    public boolean lock(String subject) {
        return jdbc.sql("SELECT subject FROM demo_account WHERE subject = :subject FOR UPDATE SKIP LOCKED")
                .param("subject", subject)
                .query(String.class)
                .optional()
                .isPresent();
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public void delete(String subject) {
        jdbc.sql("DELETE FROM demo_account WHERE subject = :subject")
                .param("subject", subject)
                .update();
    }

    private static OffsetDateTime utc(Instant instant) {
        return instant.atOffset(ZoneOffset.UTC);
    }
}
