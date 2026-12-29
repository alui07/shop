package dev.shop.api.auth;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.support.AdminClient;
import dev.shop.api.support.Demos;
import dev.shop.api.support.Identity;
import dev.shop.api.support.ShopIT;
import dev.shop.api.support.TestBrowser;
import java.net.URLEncoder;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import org.junit.jupiter.api.Test;

class DemoLogoutIT extends ShopIT {

    @Test
    void signingOutGoesHomeWithoutKeycloakAndFreesNoSlot() {
        TestBrowser demo = Demos.started(browser());
        demo.get("/api/me");
        String sessionId = sessionIdOf(demo);

        HttpResponse<String> response = demo.postWithCsrf("/logout", null);

        assertThat(response.statusCode()).isEqualTo(200);
        assertThat(AdminClient.json(response).get("redirectUrl").asString()).isEqualTo(PUBLIC_ORIGIN + "/");
        assertThat(sessions.findById(sessionId)).isNull();
        assertThat(Demos.accounts(jdbc)).isEqualTo(1);
    }

    @Test
    void aBackChannelLogoutLeavesDemosAlone() {
        TestBrowser demo = Demos.started(browser());
        String subject = AdminClient.json(demo.get("/api/me")).get("subject").asString();
        Identity customer = Identity.customer();
        TestBrowser login = signedInAs(customer);

        assertThat(backChannelLogout(subject).statusCode()).isEqualTo(200);
        assertThat(backChannelLogout(customer.subject()).statusCode()).isEqualTo(200);

        assertThat(demo.get("/api/orders").statusCode()).isEqualTo(200);
        assertThat(login.get("/api/orders").statusCode()).isEqualTo(401);
    }

    private HttpResponse<String> backChannelLogout(String subject) {
        String token = idp.logoutToken(claims -> claims.subject(subject));
        return browser()
                .post(
                        "/logout/connect/back-channel/keycloak",
                        "logout_token=" + URLEncoder.encode(token, StandardCharsets.UTF_8),
                        "Content-Type",
                        "application/x-www-form-urlencoded");
    }
}
