package dev.shop.api.demo;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.assertj.core.api.Assertions.catchThrowableOfType;
import static org.awaitility.Awaitility.await;

import dev.shop.api.support.Demos;
import dev.shop.api.support.ShopIT;
import java.net.http.HttpResponse;
import java.sql.Connection;
import java.sql.SQLException;
import java.sql.Statement;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.concurrent.CompletableFuture;
import javax.sql.DataSource;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.dao.DataAccessException;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpHeaders;
import org.springframework.transaction.PlatformTransactionManager;

class DemoLimitsIT extends ShopIT {

    private static final String ADDRESS = "192.0.2.1";
    private static final String OTHER_ADDRESS = "192.0.2.2";

    @Autowired
    private DemoAccounts accounts;

    @Autowired
    private PlatformTransactionManager transactions;

    @Autowired
    private DataSource dataSource;

    @BeforeEach
    void freezeTheClock() {
        clock.freeze();
    }

    @Test
    void theEleventhStartOfAnHourFromOneAddressIsRefusedUntilTheOldestLeavesTheWindow() {
        Demos.started(browser());
        clock.advance(Duration.ofMinutes(10));
        for (int i = 0; i < 9; i++) {
            Demos.started(browser());
        }

        HttpResponse<String> refused = Demos.start(browser());

        assertProblem(refused, 429, type("demo-limit"));
        assertThat(refused.headers().firstValue("Retry-After")).contains("3000");
        assertThat(Demos.accounts(jdbc)).isEqualTo(10);
        clock.advance(Duration.ofSeconds(3000));
        assertThat(Demos.start(browser()).statusCode()).isEqualTo(201);
        assertThat(Demos.start(browser()).statusCode()).isEqualTo(429);
    }

    @Test
    void whenAllDemosAreInUseTheAnswerNamesTheEarliestEnd() {
        DemoAccounts two = limitedTo(2, 10);
        two.start(ADDRESS);
        clock.advance(Duration.ofMinutes(10));
        two.start(OTHER_ADDRESS);

        DemoProblem refused = refusalOf(two, "192.0.2.3");

        assertThat(refused.getStatusCode().value()).isEqualTo(429);
        assertThat(refused.getBody().getType()).hasToString(type("demo-busy"));
        assertThat(retryAfter(refused)).isEqualTo("1200");
        clock.advance(Duration.ofMinutes(20));
        assertThat(two.start("192.0.2.3").subject()).startsWith("demo-");
    }

    @Test
    void aBusyRefusalUsesUpNoneOfTheAddressLimitAndBusyIsAnsweredFirst() {
        refusalOf(limitedTo(0, 1), ADDRESS);
        limitedTo(100, 1).start(ADDRESS);

        assertThat(refusalOf(limitedTo(1, 1), ADDRESS).getBody().getType()).hasToString(type("demo-busy"));
        assertThat(refusalOf(limitedTo(100, 1), ADDRESS).getBody().getType()).hasToString(type("demo-limit"));
        assertThat(limitedTo(2, 1).start(OTHER_ADDRESS)).isNotNull();
    }

    @Test
    void withNoDemoAllowedAndNoneActiveTheAnswerNamesTheDemoDuration() {
        DemoProblem refused = refusalOf(limitedTo(0, 10), ADDRESS);

        assertThat(retryAfter(refused)).isEqualTo("1800");
        assertThat(Demos.accounts(jdbc)).isZero();
    }

    @Test
    void aStartThatCannotTakeTheLockInTimeIsA503AndARefusedOneNeverQueues() throws SQLException {
        try (Connection holder = dataSource.getConnection();
                Statement statement = holder.createStatement()) {
            holder.setAutoCommit(false);
            statement.execute("SELECT pg_advisory_xact_lock(" + DemoAccounts.LOCK_KEY + ")");

            assertThat(refusalOf(limitedTo(0, 10), ADDRESS).getStatusCode().value())
                    .isEqualTo(429);
            DemoProblem blocked = refusalOf(accounts, ADDRESS);

            assertThat(blocked.getStatusCode().value()).isEqualTo(503);
            assertThat(blocked.getBody().getDetail())
                    .isEqualTo("A demo cannot be started right now; try again shortly");
            assertThat(retryAfter(blocked)).isEqualTo("3");
            holder.rollback();
        }
        assertThat(Demos.accounts(jdbc)).isZero();
    }

    @Test
    void aStartThatWaitedForTheLockIsDatedFromWhenItGotIt() throws Exception {
        clock.reset();
        try (Connection holder = dataSource.getConnection();
                Statement statement = holder.createStatement()) {
            holder.setAutoCommit(false);
            statement.execute("SELECT pg_advisory_xact_lock(" + DemoAccounts.LOCK_KEY + ")");
            CompletableFuture<DemoAccount> waiting = CompletableFuture.supplyAsync(() -> accounts.start(ADDRESS));
            await().atMost(Duration.ofSeconds(2))
                    .pollInterval(Duration.ofMillis(20))
                    .until(this::aStartIsWaitingForTheLock);
            Instant whileWaiting = clock.instant().plus(Duration.ofMinutes(5));
            clock.advance(Duration.ofMinutes(5));
            holder.rollback();

            assertThat(waiting.join().createdAt()).isAfterOrEqualTo(whileWaiting.truncatedTo(ChronoUnit.MICROS));
        }
    }

    private boolean aStartIsWaitingForTheLock() {
        return jdbc.sql("SELECT EXISTS (SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND NOT granted)")
                .query(Boolean.class)
                .single();
    }

    @Test
    void anyOtherDatabaseFailureIsNotAnsweredAsARefusal() {
        assertThatThrownBy(() -> accounts.start("\u0000")).isInstanceOf(DataAccessException.class);
    }

    @Test
    void theTableTakesOnlyDemoSubjects() {
        assertThatThrownBy(() -> jdbc.sql("""
                                INSERT INTO demo_account (subject, created_at, ends_at)
                                VALUES ('customer-1', now(), now() + interval '1 minute')
                                """).update()).isInstanceOf(DataIntegrityViolationException.class);
    }

    private DemoAccounts limitedTo(int maxActive, int maxPerAddress) {
        return new DemoAccounts(
                jdbc,
                transactions,
                new DemoProperties(
                        true,
                        Duration.ofMinutes(30),
                        maxActive,
                        maxPerAddress,
                        Duration.ofMinutes(60),
                        Duration.ofSeconds(60)),
                clock);
    }

    private static DemoProblem refusalOf(DemoAccounts accounts, String address) {
        return catchThrowableOfType(DemoProblem.class, () -> accounts.start(address));
    }

    private static String retryAfter(DemoProblem problem) {
        return problem.getHeaders().getFirst(HttpHeaders.RETRY_AFTER);
    }
}
