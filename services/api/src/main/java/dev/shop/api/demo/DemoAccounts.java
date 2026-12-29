package dev.shop.api.demo;

import dev.shop.api.web.LockFailures;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.UUID;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Creates demo accounts within the limits. Starts run one at a time across replicas, under an advisory lock, so both
 * limits are exact. They are also checked before the lock, so a start that will be refused never queues for it. A
 * refusal writes nothing, so failing one limit never uses up the other.
 */
@Component
public class DemoAccounts {

    static final long LOCK_KEY = 7_340_012L;
    static final Duration ADDRESS_WINDOW = Duration.ofHours(1);

    private record Usage(int count, Instant earliest) {}

    private final JdbcClient jdbc;
    private final TransactionTemplate transaction;
    private final DemoProperties properties;
    private final Clock clock;

    DemoAccounts(JdbcClient jdbc, PlatformTransactionManager transactions, DemoProperties properties, Clock clock) {
        this.jdbc = jdbc;
        this.transaction = new TransactionTemplate(transactions);
        this.properties = properties;
        this.clock = clock;
    }

    public DemoAccount start(String clientAddress) {
        try {
            refuseOverLimit(clientAddress, now());
            return transaction.execute(status -> {
                jdbc.sql("SELECT pg_advisory_xact_lock(:key)")
                        .param("key", LOCK_KEY)
                        .query((row, rowNumber) -> rowNumber)
                        .single();
                Instant now = now();
                refuseOverLimit(clientAddress, now);
                return insert(clientAddress, now);
            });
        } catch (DataAccessException failure) {
            if (LockFailures.isLockTimeout(failure)) {
                throw DemoProblem.notNow();
            }
            throw failure;
        }
    }

    private void refuseOverLimit(String clientAddress, Instant now) {
        Usage active = usage(jdbc.sql("SELECT count(*), min(ends_at) FROM demo_account WHERE ends_at > :now")
                .param("now", utc(now)));
        if (active.count() >= properties.maxActive()) {
            throw DemoProblem.busy(
                    active.earliest() == null ? properties.duration() : Duration.between(now, active.earliest()));
        }
        Usage recent =
                usage(jdbc.sql("""
                        SELECT count(*), min(created_at) FROM demo_account
                        WHERE client_address = :address AND created_at > :since
                        """).param("address", clientAddress).param("since", utc(now.minus(ADDRESS_WINDOW))));
        if (recent.count() >= properties.maxPerAddressPerHour()) {
            throw DemoProblem.limited(Duration.between(now, recent.earliest().plus(ADDRESS_WINDOW)));
        }
    }

    private static Usage usage(JdbcClient.StatementSpec query) {
        return query.query((row, rowNumber) -> {
                    OffsetDateTime earliest = row.getObject(2, OffsetDateTime.class);
                    return new Usage(row.getInt(1), earliest == null ? null : earliest.toInstant());
                })
                .single();
    }

    private DemoAccount insert(String clientAddress, Instant now) {
        DemoAccount account = new DemoAccount("demo-" + UUID.randomUUID(), now, now.plus(properties.duration()));
        jdbc.sql("""
                        INSERT INTO demo_account (subject, client_address, created_at, ends_at)
                        VALUES (:subject, :address, :createdAt, :endsAt)
                        """)
                .param("subject", account.subject())
                .param("address", clientAddress)
                .param("createdAt", utc(account.createdAt()))
                .param("endsAt", utc(account.endsAt()))
                .update();
        return account;
    }

    private Instant now() {
        return clock.instant().truncatedTo(ChronoUnit.MICROS);
    }

    private static OffsetDateTime utc(Instant instant) {
        return instant.atOffset(ZoneOffset.UTC);
    }
}
