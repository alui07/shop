package dev.shop.api.auth;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.support.AdminClient;
import dev.shop.api.support.Demos;
import dev.shop.api.support.ShopIT;
import dev.shop.api.support.TestBrowser;
import dev.shop.api.web.ValkeyFailures;
import java.net.http.HttpResponse;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.test.annotation.DirtiesContext;
import org.testcontainers.containers.GenericContainer;

@DirtiesContext
class DemoValkeyOutageIT extends ShopIT {

    @Autowired
    private GenericContainer<?> valkey;

    @Test
    void withoutTheSessionStoreAStartIsA503AndUsesUpNoSlot() {
        TestBrowser visitor = browser();
        visitor.get("/api/me");
        valkey.stop();

        HttpResponse<String> response = visitor.postWithCsrf(Demos.SESSION_PATH, null);

        assertThat(response.statusCode()).isEqualTo(503);
        assertThat(AdminClient.json(response).get("detail").asString()).isEqualTo(ValkeyFailures.DETAIL);
        assertThat(Demos.accounts(jdbc)).isZero();
    }
}
