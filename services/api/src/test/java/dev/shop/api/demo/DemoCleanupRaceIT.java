package dev.shop.api.demo;

import static org.assertj.core.api.Assertions.assertThat;
import static org.awaitility.Awaitility.await;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.Mockito.doThrow;

import dev.shop.api.payment.PaymentProvider;
import dev.shop.api.support.AdminClient;
import dev.shop.api.support.DemoShopIT;
import dev.shop.api.support.EventFixtures;
import dev.shop.api.web.EventRetryJob;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.CompletableFuture;
import org.junit.jupiter.api.RepeatedTest;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.context.ApplicationContext;
import org.springframework.mail.MailSendException;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.test.context.bean.override.mockito.MockitoSpyBean;
import org.springframework.test.util.ReflectionTestUtils;
import org.springframework.transaction.support.TransactionTemplate;

/** The clean-up racing everything else that can touch a demo's orders or the same stock. */
class DemoCleanupRaceIT extends DemoShopIT {

    @Autowired
    private DemoCleanupJob job;

    @Autowired
    private ExpiredDemos accounts;

    @Autowired
    private DemoAccountPurge purge;

    @Autowired
    private DemoProperties properties;

    @Autowired
    private EventRetryJob retryJob;

    @Autowired
    private ApplicationContext context;

    @Autowired
    private TransactionTemplate transaction;

    @MockitoSpyBean
    private PaymentProvider provider;

    @MockitoSpyBean
    private JavaMailSender mailSender;

    /*
     * Another customer holds units of the same products wherever a hold could be given back twice: with the demo's
     * hold alone, a second release would break a CHECK and roll back instead of freeing someone else's units. And the
     * first clean-up run must do the removal, so that a later run cannot hide its failure.
     */

    @RepeatedTest(5)
    void theCleanUpWaitsForAnExpiryThatIsStillOpenAndReleasesNothingTwice() {
        placeDemoOrder(startDemo());
        clock.advance(UNTIL_DUE);
        holdUnitsForAnotherCustomer();

        CompletableFuture<Integer> cleanUp = transaction.execute(status -> {
            expireOverdueOrders();
            CompletableFuture<Integer> running = CompletableFuture.supplyAsync(job::runOnce);
            await().atMost(Duration.ofSeconds(2))
                    .pollInterval(Duration.ofMillis(20))
                    .until(this::aTransactionIsWaitingForALock);
            return running;
        });

        assertThat(cleanUp.join()).isEqualTo(1);
        assertOnlyTheOtherCustomerIsLeft();
    }

    @RepeatedTest(5)
    void theExpiryJobAndTheCleanUpReleaseAHoldOnce() throws Exception {
        placeDemoOrder(startDemo());
        clock.advance(UNTIL_DUE);
        holdUnitsForAnotherCustomer();

        List<Object> results = race(List.of(job::runOnce, this::expireOverdueOrders));

        assertThat(results.get(0)).isEqualTo(1);
        assertOnlyTheOtherCustomerIsLeft();
    }

    @RepeatedTest(5)
    void aWebhookArrivingDuringTheCleanUpLeavesNothingBehind() throws Exception {
        Demo demo = startDemo();
        String orderId = placeDemoOrder(demo);
        startPayment(demo.client(), orderId);
        UUID payment = paymentOf(orderId);
        String providerPayment = providerPaymentOf(payment);
        clock.advance(UNTIL_DUE);
        holdUnitsForAnotherCustomer();

        List<Object> results = race(List.of(
                job::runOnce, () -> deliver(newEventId(), "payment.succeeded", providerPayment, payment, 3400, "EUR")));

        assertThat(results.get(0)).isEqualTo(1);
        assertThat(((HttpResponse<?>) results.get(1)).statusCode()).isIn(200, 404, 500);
        letListenersFinish();
        assertOnlyTheOtherCustomerIsLeft();
    }

    @RepeatedTest(5)
    void aRefundRunningDuringTheCleanUpCompletes() throws Exception {
        doThrow(new IllegalStateException("provider down"))
                .doCallRealMethod()
                .when(provider)
                .refund(any(), anyLong(), any(), any());
        Demo demo = startDemo();
        String orderId = placeDemoOrder(demo);
        startPayment(demo.client(), orderId);
        ok(demo.client().post("/api/orders/" + orderId + "/cancel", ""));
        pay(orderId);
        awaitFailedListener("payment.refund");
        clock.advance(UNTIL_DUE);

        List<Object> results = race(List.of(job::runOnce, this::retry));

        assertThat(results.get(0)).isEqualTo(1);
        letListenersFinish();
        assertNothingLeft();
        assertStockAsStocked();
    }

    @RepeatedTest(5)
    void anEmailBeingClaimedDuringTheCleanUpCompletes() throws Exception {
        doThrow(new MailSendException("mail server down"))
                .doCallRealMethod()
                .when(mailSender)
                .send(any(SimpleMailMessage.class));
        Demo demo = startDemo();
        String orderId = placeDemoOrder(demo);
        startPayment(demo.client(), orderId);
        pay(orderId);
        awaitFailedListener("notification.order-confirmation");
        clock.advance(UNTIL_DUE);

        List<Object> results = race(List.of(job::runOnce, this::retry));

        assertThat(results.get(0)).isEqualTo(1);
        letListenersFinish();
        assertNothingLeft();
        assertStockAsStocked();
    }

    @RepeatedTest(5)
    void twoReplicasRemoveEachAccountOnce() throws Exception {
        for (int i = 0; i < 2; i++) {
            paidDemoOrder(startDemo());
            placeDemoOrder(startDemo());
        }
        clock.advance(UNTIL_DUE);
        DemoCleanupJob other = new DemoCleanupJob(accounts, purge, properties, clock);

        List<Object> removed = race(List.of(job::runOnce, other::runOnce));

        assertThat(removed.stream().mapToInt(count -> (int) count).sum()).isEqualTo(4);
        assertNothingLeft();
        assertStockAsStocked();
    }

    @RepeatedTest(5)
    void checkoutsOfTheSameProductsInAnyOrderGoThroughDuringTheCleanUp() throws Exception {
        jdbc.sql("UPDATE stock SET on_hand = 100").update();
        for (int i = 0; i < 4; i++) {
            Demo demo = startDemo();
            paidDemoOrder(demo);
            placeDemoOrder(demo);
        }
        clock.advance(UNTIL_DUE);
        AdminClient lampFirst = customer("lamp-first");
        putLine(lampFirst, LAMP, 1);
        putLine(lampFirst, NOTEBOOK, 1);
        AdminClient notebookFirst = customer("notebook-first");
        putLine(notebookFirst, NOTEBOOK, 1);
        putLine(notebookFirst, LAMP, 1);
        Callable<Object> first = () -> checkoutCurrentCart(lampFirst, UUID.randomUUID());
        Callable<Object> second = () -> checkoutCurrentCart(notebookFirst, UUID.randomUUID());

        List<Object> results = race(List.of(job::runOnce, first, second));

        assertThat(results.get(0)).isEqualTo(4);
        assertThat(results.subList(1, 3))
                .allSatisfy(result ->
                        assertThat(((HttpResponse<?>) result).statusCode()).isEqualTo(201));
        assertThat(rows("orders")).isEqualTo(2);
        for (long product : new long[] {lampId, notebookId}) {
            assertThat(onHand(product)).isEqualTo(100);
            assertThat(reserved(product)).isEqualTo(2);
        }
    }

    /** Placed after the clock moved, so these holds are still running. */
    private void holdUnitsForAnotherCustomer() {
        AdminClient other = customer("another-customer");
        placeOrderFor(other, LAMP, 3);
        placeOrderFor(other, NOTEBOOK, 3);
    }

    private void assertOnlyTheOtherCustomerIsLeft() {
        assertThat(rows("demo_account")).isZero();
        assertThat(rows("orders")).isEqualTo(2);
        assertThat(rows("reservation")).isEqualTo(2);
        assertThat(rows("payment")).isZero();
        for (long product : new long[] {lampId, notebookId}) {
            assertThat(onHand(product)).isEqualTo(10);
            assertThat(reserved(product)).isEqualTo(3);
        }
    }

    private Object expireOverdueOrders() {
        return ReflectionTestUtils.invokeMethod(context.getBean("reservationExpiryJob"), "runOnce");
    }

    private boolean aTransactionIsWaitingForALock() {
        return jdbc.sql("SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE wait_event_type = 'Lock')")
                .query(Boolean.class)
                .single();
    }

    private Object retry() {
        retryJob.runOnce();
        return null;
    }

    /** Whatever failed against a removed order must go through on its next attempt. */
    private void letListenersFinish() {
        EventFixtures.awaitNoneInFlight(jdbc);
        clock.advance(Duration.ofMinutes(31));
        retryJob.runOnce();
        EventFixtures.awaitQuiet(jdbc);
        assertThat(rows("event_publication_dead_letter")).isZero();
    }
}
