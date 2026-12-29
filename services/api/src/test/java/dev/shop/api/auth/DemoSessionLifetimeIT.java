package dev.shop.api.auth;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.support.AdminClient;
import dev.shop.api.support.Demos;
import dev.shop.api.support.Identity;
import dev.shop.api.support.ShopIT;
import dev.shop.api.support.TestBrowser;
import java.time.Duration;
import org.junit.jupiter.api.Test;

class DemoSessionLifetimeIT extends ShopIT {

    @Test
    void aDemoOutlivesTheRevalidationIntervalAndEndsAtThirtyMinutesDespiteActivity() {
        TestBrowser demo = Demos.started(browser());
        String sessionId = sessionIdOf(demo);
        assertThat(redis.getExpire("spring:session:sessions:" + sessionId)).isBetween(1790L, 1800L);

        clock.advance(Duration.ofMinutes(6));
        assertThat(demo.get("/api/orders").statusCode()).isEqualTo(200);
        clock.advance(Duration.ofMinutes(23));
        assertThat(demo.get("/api/orders").statusCode()).isEqualTo(200);
        clock.advance(Duration.ofMinutes(2));

        assertThat(demo.get("/api/orders").statusCode()).isEqualTo(401);
        assertThat(sessions.findById(sessionId)).isNull();
        assertThat(AdminClient.json(demo.get("/api/me")).get("authenticated").asBoolean())
                .isFalse();
        assertThat(idp.refreshCount()).isZero();
    }

    @Test
    void aStartOnTheRequestThatExpiresTheDemoNeedsANewCsrfToken() {
        TestBrowser demo = Demos.started(browser());
        demo.get("/api/me");
        clock.advance(Duration.ofMinutes(31));

        assertThat(demo.postWithCsrf(Demos.SESSION_PATH, null).statusCode()).isEqualTo(403);
        assertThat(Demos.accounts(jdbc)).isEqualTo(1);
        assertThat(Demos.start(demo).statusCode()).isEqualTo(201);
    }

    @Test
    void aLoginInABrowserThatHadADemoKeepsEveryRuleOfALogin() {
        TestBrowser browser = Demos.started(browser());

        browser.login(Identity.customer());

        assertThat(AdminClient.json(browser.get("/api/me")).get("demoEndsAt").isNull())
                .isTrue();
        clock.advance(Duration.ofMinutes(6));
        assertThat(browser.get("/api/orders").statusCode()).isEqualTo(200);
        assertThat(idp.refreshCount()).isEqualTo(1);
        clock.advance(Duration.ofMinutes(25));
        assertThat(browser.get("/api/orders").statusCode()).isEqualTo(200);
        assertThat(redis.getExpire("spring:session:sessions:" + sessionIdOf(browser)))
                .isBetween(1790L, 1800L);
    }
}
