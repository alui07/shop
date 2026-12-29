package dev.shop.api.support;

import static org.assertj.core.api.Assertions.assertThat;
import static org.awaitility.Awaitility.await;

import java.net.http.HttpResponse;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.junit.jupiter.api.AfterEach;

/** Demo visitors who shop like customers, and what is left of them in the database. */
public abstract class DemoShopIT extends PaymentShopIT {

    /** Past the end of a demo plus the clean-up delay. */
    protected static final Duration UNTIL_DUE = Duration.ofMinutes(91);

    private static final List<String> DEMO_TABLES = List.of(
            "demo_account",
            "idempotency_key",
            "cart",
            "cart_line",
            "orders",
            "order_line",
            "reservation",
            "payment",
            "fake_psp_payment",
            "order_email");

    protected record Demo(String subject, AdminClient client) {}

    @AfterEach
    void theStockInvariantStillHolds() {
        EventFixtures.awaitNoneInFlight(jdbc);
        assertStockInvariant();
    }

    protected Demo startDemo() {
        TestBrowser browser = Demos.started(browser());
        String email = AdminClient.json(browser.get("/api/me")).get("email").asString();
        return new Demo(email.substring(0, email.indexOf('@')), new AdminClient(browser));
    }

    /** Orders two lamps and a notebook. */
    protected String placeDemoOrder(Demo demo) {
        putLine(demo.client(), LAMP, 2);
        putLine(demo.client(), NOTEBOOK, 1);
        return placeOrder(demo.client()).get("id").asString();
    }

    protected void pay(String orderId) {
        UUID payment = paymentOf(orderId);
        long total = jdbc.sql("SELECT amount_minor FROM payment WHERE id = :id")
                .param("id", payment)
                .query(Long.class)
                .single();
        HttpResponse<String> response = deliver(newEventId(), "payment.succeeded", payment, total, "EUR");
        assertThat(response.statusCode()).as(response.body()).isEqualTo(200);
    }

    protected String paidDemoOrder(Demo demo) {
        String orderId = placeDemoOrder(demo);
        startPayment(demo.client(), orderId);
        pay(orderId);
        EventFixtures.awaitQuiet(jdbc);
        return orderId;
    }

    /** An ended demo account written directly, without a session or anything it bought. */
    protected String insertDemoAccount(Instant endsAt) {
        String subject = "demo-" + UUID.randomUUID();
        jdbc.sql("""
                        INSERT INTO demo_account (subject, client_address, created_at, ends_at)
                        VALUES (:subject, '192.0.2.1', :created, :ends)
                        """)
                .param("subject", subject)
                .param("created", endsAt.minus(Duration.ofMinutes(30)).atOffset(ZoneOffset.UTC))
                .param("ends", endsAt.atOffset(ZoneOffset.UTC))
                .update();
        return subject;
    }

    protected int rows(String table) {
        return jdbc.sql("SELECT count(*) FROM " + table).query(Integer.class).single();
    }

    /** Every row the clean-up may delete, as text, so that "untouched" means every column. */
    protected Map<String, List<String>> snapshot() {
        Map<String, List<String>> tables = new LinkedHashMap<>();
        DEMO_TABLES.forEach(table -> tables.put(
                table,
                jdbc.sql("SELECT t::text FROM " + table + " t ORDER BY 1")
                        .query(String.class)
                        .list()));
        tables.put(
                "stock",
                jdbc.sql("SELECT (product_id, on_hand, reserved)::text FROM stock ORDER BY product_id")
                        .query(String.class)
                        .list());
        return tables;
    }

    protected void assertNothingLeft() {
        assertThat(DEMO_TABLES)
                .allSatisfy(table -> assertThat(rows(table)).as(table).isZero());
    }

    /** Every unit is back on the shelf and none is held. */
    protected void assertStockAsStocked() {
        for (long product : new long[] {lampId, notebookId}) {
            assertThat(onHand(product)).isEqualTo(10);
            assertThat(reserved(product)).isZero();
        }
    }

    protected void awaitFailedListener(String listener) {
        await().atMost(Duration.ofSeconds(20))
                .until(() -> jdbc.sql("SELECT count(*) FROM event_publication"
                                        + " WHERE status = 'FAILED' AND listener_id = :listener")
                                .param("listener", listener)
                                .query(Integer.class)
                                .single()
                        == 1);
    }

    protected static List<Object> race(List<Callable<Object>> tasks) throws Exception {
        CountDownLatch go = new CountDownLatch(1);
        try (ExecutorService pool = Executors.newFixedThreadPool(tasks.size())) {
            List<CompletableFuture<Object>> running = tasks.stream()
                    .map(task -> CompletableFuture.supplyAsync(() -> afterSignal(go, task), pool))
                    .toList();
            go.countDown();
            return running.stream().map(CompletableFuture::join).toList();
        }
    }

    private static Object afterSignal(CountDownLatch go, Callable<Object> task) {
        try {
            go.await();
            return task.call();
        } catch (Exception failure) {
            throw new IllegalStateException(failure);
        }
    }
}
