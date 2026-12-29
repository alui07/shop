package dev.shop.api.demo;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.awaitility.Awaitility.await;

import dev.shop.api.support.DemoShopIT;
import dev.shop.api.support.EventFixtures;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.EnumSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.context.ApplicationContext;
import org.springframework.test.util.ReflectionTestUtils;
import org.springframework.transaction.IllegalTransactionStateException;

class DemoCleanupIT extends DemoShopIT {

    enum Fate {
        PENDING_PAYMENT(false),
        PAID(true),
        PAID_AFTER_EXPIRY(true),
        CANCELLED(false),
        EXPIRED(false),
        REFUND_PENDING(false),
        REFUNDED(false);

        final boolean sold;

        Fate(boolean sold) {
            this.sold = sold;
        }
    }

    @Autowired
    private DemoCleanupJob job;

    @Autowired
    private ExpiredDemos accounts;

    @Autowired
    private ApplicationContext context;

    @ParameterizedTest
    @EnumSource(Fate.class)
    void anOrderOfAnyStatusIsRemovedAndItsStockReturnedOnce(Fate fate) {
        Demo demo = startDemo();
        String orderId = placeDemoOrder(demo);
        settle(demo, orderId, fate);
        assertThat(orderStatusInDatabase(orderId)).isEqualTo(fate == Fate.PAID_AFTER_EXPIRY ? "PAID" : fate.name());
        long lampVersion = stockVersion(lampId);
        long notebookVersion = stockVersion(notebookId);
        clock.advance(UNTIL_DUE);

        assertThat(job.runOnce()).isEqualTo(1);

        assertNothingLeft();
        assertStockAsStocked();
        assertThat(stockVersion(lampId)).isEqualTo(fate.sold ? lampVersion + 1 : lampVersion);
        assertThat(stockVersion(notebookId)).isEqualTo(fate.sold ? notebookVersion + 1 : notebookVersion);
    }

    @Test
    void heldAndSoldUnitsOfOneProductAreReturnedTogether() {
        Demo demo = startDemo();
        paidDemoOrder(demo);
        placeDemoOrder(demo);
        assertThat(onHand(lampId)).isEqualTo(8);
        assertThat(reserved(lampId)).isEqualTo(2);
        long version = stockVersion(lampId);
        clock.advance(UNTIL_DUE);

        job.runOnce();

        assertNothingLeft();
        assertStockAsStocked();
        assertThat(stockVersion(lampId)).isEqualTo(version + 1);
    }

    @Test
    void anAbandonedCartAndItsKeysAreRemoved() {
        Demo demo = startDemo();
        addToLine(demo.client(), LAMP, 2, UUID.randomUUID());
        assertThat(rows("cart_line")).isEqualTo(1);
        assertThat(rows("idempotency_key")).isEqualTo(1);
        clock.advance(UNTIL_DUE);

        job.runOnce();

        assertNothingLeft();
        assertStockAsStocked();
    }

    @Test
    void aSecondRunChangesNothing() {
        paidDemoOrder(startDemo());
        clock.advance(UNTIL_DUE);
        job.runOnce();
        Map<String, List<String>> after = snapshot();
        long version = stockVersion(lampId);

        assertThat(job.runOnce()).isZero();

        assertThat(snapshot()).isEqualTo(after);
        assertThat(stockVersion(lampId)).isEqualTo(version);
    }

    @Test
    void anAccountIsDueExactlyTheDelayAfterItsEnd() {
        Demo demo = startDemo();
        placeDemoOrder(demo);
        clock.freeze();
        Map<String, List<String>> before = snapshot();
        clock.advance(Duration.ofMinutes(89));

        assertThat(job.runOnce()).isZero();
        assertThat(snapshot().get("orders")).isEqualTo(before.get("orders"));
        assertThat(rows("demo_account")).isEqualTo(1);
        assertThat(reserved(lampId)).isEqualTo(2);

        clock.advance(Duration.ofMinutes(1));
        assertThat(job.runOnce()).isEqualTo(1);
        assertNothingLeft();
    }

    @Test
    void aRealCustomersRowsAndStockAreUntouched() {
        var customer = customerWithEmail("real-customer", "real@example.test");
        String paid = placeOrderFor(customer, LAMP, 1).get("id").asString();
        startPayment(customer, paid);
        pay(paid);
        placeOrderFor(customer, NOTEBOOK, 2);
        addToLine(customer, LAMP, 1, UUID.randomUUID());
        EventFixtures.awaitQuiet(jdbc);
        Map<String, List<String>> before = snapshot();
        Demo demo = startDemo();
        paidDemoOrder(demo);
        placeDemoOrder(demo);
        addToLine(demo.client(), LAMP, 1, UUID.randomUUID());
        clock.advance(UNTIL_DUE);

        assertThat(job.runOnce()).isEqualTo(1);

        assertThat(snapshot()).isEqualTo(before);
    }

    @Test
    void theAddressIsForgottenAfterAnHourWhileTheAccountStays() {
        Demo older = startDemo();
        clock.advance(Duration.ofMinutes(40));
        Demo younger = startDemo();
        clock.advance(Duration.ofMinutes(21));

        assertThat(job.runOnce()).isZero();

        assertThat(address(older)).isNull();
        assertThat(address(younger)).isNotNull();
        assertThat(rows("demo_account")).isEqualTo(2);
    }

    @Test
    void aRunTakesTheFiftyOldestAndTheNextRunTheRest() {
        for (int i = 0; i < 60; i++) {
            insertDemoAccount(clock.instant().minus(Duration.ofHours(3)).plusSeconds(i));
        }
        List<String> youngest = jdbc.sql("SELECT subject FROM demo_account ORDER BY ends_at DESC LIMIT 10")
                .query(String.class)
                .list();

        assertThat(job.runOnce()).isEqualTo(50);

        assertThat(jdbc.sql("SELECT subject FROM demo_account")
                        .query(String.class)
                        .list())
                .containsExactlyInAnyOrderElementsOf(youngest);
        assertThat(job.runOnce()).isEqualTo(10);
        assertNothingLeft();
    }

    @Test
    void theAccountItselfCannotBeChangedOutsideATransaction() {
        assertThatThrownBy(() -> accounts.lock("demo-x")).isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> accounts.delete("demo-x")).isInstanceOf(IllegalTransactionStateException.class);
    }

    private void settle(Demo demo, String orderId, Fate fate) {
        switch (fate) {
            case PENDING_PAYMENT -> {}
            case PAID -> {
                startPayment(demo.client(), orderId);
                pay(orderId);
            }
            case PAID_AFTER_EXPIRY -> {
                startPayment(demo.client(), orderId);
                expireOverdueOrders();
                pay(orderId);
            }
            case CANCELLED -> cancel(demo, orderId);
            case EXPIRED -> expireOverdueOrders();
            case REFUND_PENDING -> {
                cancel(demo, orderId);
                jdbc.sql("UPDATE orders SET status = 'REFUND_PENDING' WHERE id = :id")
                        .param("id", UUID.fromString(orderId))
                        .update();
            }
            case REFUNDED -> {
                startPayment(demo.client(), orderId);
                cancel(demo, orderId);
                pay(orderId);
                await().atMost(Duration.ofSeconds(20)).until(() -> "REFUNDED".equals(orderStatusInDatabase(orderId)));
            }
        }
        EventFixtures.awaitQuiet(jdbc);
    }

    private void cancel(Demo demo, String orderId) {
        ok(demo.client().post("/api/orders/" + orderId + "/cancel", ""));
    }

    private void expireOverdueOrders() {
        clock.advance(Duration.ofMinutes(16));
        ReflectionTestUtils.invokeMethod(context.getBean("reservationExpiryJob"), "runOnce");
    }

    private String address(Demo demo) {
        return jdbc.sql("SELECT client_address FROM demo_account WHERE subject = :subject")
                .param("subject", demo.subject())
                .query((row, rowNumber) -> row.getString(1))
                .list()
                .getFirst();
    }
}
