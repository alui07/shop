package dev.shop.api.demo;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.support.Demos;
import dev.shop.api.support.ShopIT;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.function.IntFunction;
import java.util.stream.IntStream;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;

class DemoStartRaceIT extends ShopIT {

    private static final int PARALLEL = 10;

    @Autowired
    private DemoAccounts accounts;

    @Test
    void oneFreeSlotIsGivenOnce() throws Exception {
        insertAccounts(99, "198.51.100.");

        assertThat(startsSucceeding(index -> "192.0.2." + index)).isEqualTo(1);
        assertThat(Demos.accounts(jdbc)).isEqualTo(100);
    }

    @Test
    void theLastStartOfAnAddressIsGivenOnce() throws Exception {
        insertAccounts(9, null);

        assertThat(startsSucceeding(index -> "192.0.2.1")).isEqualTo(1);
        assertThat(Demos.accounts(jdbc)).isEqualTo(10);
    }

    /** With no prefix every row belongs to the one address the second test starts from. */
    private void insertAccounts(int count, String prefix) {
        jdbc.sql("""
                        INSERT INTO demo_account (subject, client_address, created_at, ends_at)
                        SELECT 'demo-seed-' || n, coalesce(:prefix || n, '192.0.2.1'),
                               now() - interval '1 minute', now() + interval '29 minutes'
                        FROM generate_series(1, :count) AS n
                        """)
                .param("prefix", prefix, java.sql.Types.VARCHAR)
                .param("count", count)
                .update();
    }

    private long startsSucceeding(IntFunction<String> addressOf) throws Exception {
        CyclicBarrier together = new CyclicBarrier(PARALLEL);
        List<Callable<Boolean>> starts = IntStream.range(0, PARALLEL)
                .<Callable<Boolean>>mapToObj(index -> () -> {
                    together.await(10, TimeUnit.SECONDS);
                    try {
                        accounts.start(addressOf.apply(index));
                        return true;
                    } catch (DemoProblem refused) {
                        assertThat(refused.getStatusCode().value()).isEqualTo(429);
                        return false;
                    }
                })
                .toList();
        try (ExecutorService threads = Executors.newFixedThreadPool(PARALLEL)) {
            List<Boolean> outcomes = new ArrayList<>();
            for (Future<Boolean> outcome : threads.invokeAll(starts, 30, TimeUnit.SECONDS)) {
                outcomes.add(outcome.get());
            }
            return outcomes.stream().filter(Boolean::booleanValue).count();
        }
    }
}
