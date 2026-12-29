package dev.shop.api.auth;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.support.AdminClient;
import dev.shop.api.support.Demos;
import dev.shop.api.support.Identity;
import dev.shop.api.support.ShopIT;
import dev.shop.api.support.TestBrowser;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;

class DemoStartIT extends ShopIT {

    @Test
    void aVisitorGetsTheirOwnCustomerAccountForThirtyMinutes() {
        TestBrowser visitor = browser();
        Instant before = clock.instant();

        HttpResponse<String> response = Demos.start(visitor);

        assertThat(response.statusCode()).isEqualTo(201);
        assertThat(response.headers().firstValue("Cache-Control").orElseThrow()).contains("no-store");
        Instant endsAt = Instant.parse(AdminClient.json(response).get("endsAt").asString());
        assertThat(endsAt).isBetween(before.plus(Duration.ofMinutes(29)), before.plus(Duration.ofMinutes(31)));
        JsonNode me = me(visitor);
        String subject = me.get("subject").asString();
        assertThat(subject).startsWith("demo-");
        assertThat(me.get("name").asString()).isEqualTo("Demo customer");
        assertThat(me.get("email").asString()).isEqualTo(subject + "@demo.invalid");
        assertThat(me.get("roles").valueStream().map(JsonNode::asString)).containsExactly("customer");
        assertThat(me.get("demoAvailable").asBoolean()).isTrue();
        assertThat(Instant.parse(me.get("demoEndsAt").asString())).isEqualTo(endsAt);
        assertThat(jdbc.sql("SELECT client_address FROM demo_account WHERE subject = :subject")
                        .param("subject", subject)
                        .query(String.class)
                        .single())
                .isEqualTo("127.0.0.1");
        assertThat(visitor.get("/api/cart").statusCode()).isEqualTo(200);
        assertThat(visitor.get("/api/orders").statusCode()).isEqualTo(200);
    }

    @Test
    void anEarlierSessionIsEndedAndTheCsrfTokenIsReplaced() {
        TestBrowser visitor = browser();
        visitor.startLogin();
        String earlier = sessionIdOf(visitor);
        visitor.get("/api/me");
        String token = visitor.cookie(TestBrowser.CSRF_COOKIE);

        HttpResponse<String> response = visitor.postWithCsrf(Demos.SESSION_PATH, null);

        assertThat(response.statusCode()).isEqualTo(201);
        assertThat(sessionIdOf(visitor)).isNotEqualTo(earlier);
        assertThat(sessions.findById(earlier)).isNull();
        assertThat(response.headers().allValues("Set-Cookie"))
                .anyMatch(header -> header.startsWith("__Host-XSRF-TOKEN=;"));
        visitor.get("/api/me");
        assertThat(visitor.cookie(TestBrowser.CSRF_COOKIE)).isNotNull().isNotEqualTo(token);
    }

    @Test
    void aStartWithoutTheCsrfTokenIsRefusedAndCountsNothing() {
        TestBrowser visitor = browser();
        visitor.get("/api/me");

        HttpResponse<String> response = visitor.post(Demos.SESSION_PATH, null);
        HttpResponse<String> wrongToken = visitor.post(Demos.SESSION_PATH, null, "X-XSRF-TOKEN", "wrong");

        assertThat(response.statusCode()).isEqualTo(403);
        assertThat(wrongToken.statusCode()).isEqualTo(403);
        assertThat(Demos.accounts(jdbc)).isZero();
    }

    @Test
    void aSignedInCallerIsRefusedWithNothingCountedAndTheSessionUntouched() {
        List<TestBrowser> signedIn =
                List.of(signedInAs(Identity.customer()), signedInAs(Identity.admin()), Demos.started(browser()));

        for (TestBrowser browser : signedIn) {
            String session = sessionIdOf(browser);
            String subject = me(browser).get("subject").asString();

            assertThat(Demos.start(browser).statusCode()).isEqualTo(403);

            assertThat(sessionIdOf(browser)).isEqualTo(session);
            assertThat(me(browser).get("subject").asString()).isEqualTo(subject);
        }
        assertThat(Demos.accounts(jdbc)).isEqualTo(1);
    }

    @Test
    void aDemoIsRefusedOnEveryAdminRoute() {
        AdminClient demo = new AdminClient(Demos.started(browser()));

        for (String path : List.of("/api/admin/products", "/api/admin/audit", "/api/admin/products/1")) {
            assertThat(demo.get(path).statusCode()).as(path).isEqualTo(403);
        }
        assertThat(demo.post("/api/admin/products", "{}").statusCode()).isEqualTo(403);
        assertThat(demo.put("/api/admin/products/1", "{}").statusCode()).isEqualTo(403);
        assertThat(demo.put("/api/admin/products/1/stock", "{}").statusCode()).isEqualTo(403);
    }

    private static JsonNode me(TestBrowser browser) {
        return AdminClient.json(browser.get("/api/me"));
    }
}
