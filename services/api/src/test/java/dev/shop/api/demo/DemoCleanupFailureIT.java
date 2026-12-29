package dev.shop.api.demo;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.reset;

import dev.shop.api.idempotency.IdempotencyRemoval;
import dev.shop.api.order.OrderRemoval;
import dev.shop.api.support.DemoShopIT;
import dev.shop.api.support.Demos;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.sql.DataSource;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import org.springframework.test.context.bean.override.mockito.MockitoSpyBean;
import org.springframework.transaction.support.TransactionTemplate;

@ExtendWith(OutputCaptureExtension.class)
class DemoCleanupFailureIT extends DemoShopIT {

    @Autowired
    private DemoCleanupJob job;

    @Autowired
    private DataSource dataSource;

    @Autowired
    private TransactionTemplate transaction;

    @MockitoSpyBean
    private OrderRemoval orders;

    @MockitoSpyBean
    private IdempotencyRemoval idempotency;

    /** The job remembers where it was; an empty run sends it back to the oldest account. */
    @AfterEach
    void sendTheJobBackToTheStart() {
        Demos.clear(jdbc);
        job.runOnce();
    }

    @Test
    void aFailureAtALateStepRollsEverythingBackAndTheNextAccountIsStillRemoved(CapturedOutput output) {
        Demo failing = startDemo();
        paidDemoOrder(failing);
        placeDemoOrder(failing);
        addToLine(failing.client(), LAMP, 1, UUID.randomUUID());
        clock.advance(Duration.ofSeconds(1));
        Map<String, List<String>> before = snapshot();
        Demo other = startDemo();
        placeDemoOrder(other);
        AtomicBoolean failed = new AtomicBoolean();
        transaction.executeWithoutResult(status -> doAnswer(invocation -> {
                    invocation.callRealMethod();
                    if (failed.compareAndSet(false, true)) {
                        throw new IllegalStateException("after the stock was returned");
                    }
                    return null;
                })
                .when(orders)
                .delete(any()));
        clock.advance(UNTIL_DUE);

        assertThat(job.runOnce()).isEqualTo(1);

        Map<String, List<String>> after = snapshot();
        assertThat(after.get("demo_account")).singleElement().asString().contains(failing.subject());
        before.keySet().stream()
                .filter(table -> !table.equals("demo_account"))
                .forEach(table -> assertThat(after.get(table)).as(table).isEqualTo(before.get(table)));
        assertThat(output).contains("Demo account " + failing.subject() + " could not be removed");

        assertThat(job.runOnce()).isEqualTo(1);
        assertNothingLeft();
        assertStockAsStocked();
    }

    @Test
    void accountsThatKeepFailingDoNotHoldBackTheOnesAfterThem() {
        List<String> failing = new ArrayList<>();
        for (int i = 0; i < 60; i++) {
            String subject =
                    insertDemoAccount(clock.instant().minus(Duration.ofHours(3)).plusSeconds(i));
            if (i < 50) {
                failing.add(subject);
            }
        }
        transaction.executeWithoutResult(status -> doAnswer(invocation -> {
                    if (failing.contains(invocation.<String>getArgument(0))) {
                        throw new IllegalStateException("broken account");
                    }
                    return invocation.callRealMethod();
                })
                .when(idempotency)
                .delete(anyString()));

        assertThat(job.runOnce()).isZero();
        assertThat(job.runOnce()).isEqualTo(10);
        assertThat(rows("demo_account")).isEqualTo(50);

        reset(idempotency);
        assertThat(job.runOnce()).isEqualTo(50);
        assertNothingLeft();
    }

    @Test
    void aRunStopsWhenItsTimeIsUpAndTheNextGoesOnFromThere() {
        for (int i = 0; i < 3; i++) {
            insertDemoAccount(clock.instant().minus(Duration.ofHours(3)).plusSeconds(i));
        }
        transaction.executeWithoutResult(status -> doAnswer(invocation -> {
                    clock.advance(DemoCleanupJob.TIME_BUDGET);
                    return invocation.callRealMethod();
                })
                .when(idempotency)
                .delete(anyString()));

        assertThat(job.runOnce()).isEqualTo(1);
        assertThat(job.runOnce()).isEqualTo(1);
        assertThat(job.runOnce()).isEqualTo(1);

        assertNothingLeft();
    }

    @Test
    void anAccountAnotherReplicaHoldsIsSkippedWithoutWaiting() throws Exception {
        String held = insertDemoAccount(clock.instant().minus(Duration.ofHours(3)));
        insertDemoAccount(clock.instant().minus(Duration.ofHours(2)));
        try (Connection other = dataSource.getConnection()) {
            other.setAutoCommit(false);
            try (PreparedStatement lock =
                    other.prepareStatement("SELECT 1 FROM demo_account WHERE subject = ? FOR UPDATE")) {
                lock.setString(1, held);
                lock.execute();
            }

            assertThat(job.runOnce()).isEqualTo(1);
            assertThat(rows("demo_account")).isEqualTo(1);
            other.rollback();
        }

        assertThat(job.runOnce()).isEqualTo(1);
        assertNothingLeft();
    }
}
