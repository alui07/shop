package dev.shop.api.auth;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.demo.DemoCleanupJob;
import dev.shop.api.support.AdminClient;
import dev.shop.api.support.Demos;
import dev.shop.api.support.Identity;
import dev.shop.api.support.ShopIT;
import dev.shop.api.support.TestBrowser;
import java.time.Duration;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import tools.jackson.databind.JsonNode;

/** Demos are off unless a deployment turns them on. */
@SpringBootTest(
        webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
        properties = {
            "management.server.port=0",
            "shop.jobs.enabled=false",
            "spring.cache.type=none",
            "shop.rate-limit.enabled=false"
        })
class DemoDisabledIT extends ShopIT {

    @Autowired
    private DemoCleanupJob cleanup;

    @Test
    void thereIsNoEndpointToStartOne() {
        assertThat(Demos.start(browser()).statusCode()).isEqualTo(401);
        assertThat(Demos.start(signedInAs(Identity.customer())).statusCode()).isEqualTo(403);
        assertThat(Demos.accounts(jdbc)).isZero();
    }

    @Test
    void meSaysDemosAreNotAvailable() {
        for (TestBrowser browser : new TestBrowser[] {browser(), signedInAs(Identity.customer())}) {
            JsonNode me = AdminClient.json(browser.get("/api/me"));

            assertThat(me.get("demoAvailable").asBoolean()).isFalse();
            assertThat(me.get("demoEndsAt").isNull()).isTrue();
        }
    }

    @Test
    void accountsLeftFromWhenDemosWereOnAreStillRemoved() {
        jdbc.sql("""
                        INSERT INTO demo_account (subject, client_address, created_at, ends_at)
                        VALUES ('demo-left-behind', '192.0.2.1', now() - interval '3 hours', now() - interval '2 hours')
                        """).update();
        insertPendingOrder("demo-left-behind", clock.instant().minus(Duration.ofHours(2)), new long[] {lampId, 2});

        assertThat(cleanup.runOnce()).isEqualTo(1);

        assertThat(Demos.accounts(jdbc)).isZero();
        assertThat(jdbc.sql("SELECT count(*) FROM orders").query(Integer.class).single())
                .isZero();
        assertThat(reserved(lampId)).isZero();
        assertStockInvariant();
    }

    @Test
    void thereIsNoEmailPreview() {
        TestBrowser customer = signedInAs(Identity.customer());

        assertThat(customer.get("/api/orders/" + UUID.randomUUID() + "/confirmation-email")
                        .statusCode())
                .isEqualTo(404);
    }
}
