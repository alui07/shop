package dev.shop.api.support;

import static org.awaitility.Awaitility.await;

import java.time.Duration;
import org.springframework.jdbc.core.simple.JdbcClient;

public final class EventFixtures {

    private EventFixtures() {}

    /** Waits until no publication is pending or running; failed ones stay, since the retry job is off in tests. */
    public static void awaitNoneInFlight(JdbcClient jdbc) {
        await().atMost(Duration.ofSeconds(30))
                .pollInterval(Duration.ofMillis(100))
                .until(() -> jdbc.sql("SELECT count(*) FROM event_publication WHERE status IS DISTINCT FROM 'FAILED'")
                                .query(Integer.class)
                                .single()
                        == 0);
    }

    /** Waits until every event publication has completed (completed ones are deleted). */
    public static void awaitQuiet(JdbcClient jdbc) {
        await().atMost(Duration.ofSeconds(30))
                .pollInterval(Duration.ofMillis(100))
                .until(() -> jdbc.sql("SELECT count(*) FROM event_publication")
                                .query(Integer.class)
                                .single()
                        == 0);
    }
}
