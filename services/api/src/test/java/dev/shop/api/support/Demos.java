package dev.shop.api.support;

import static org.assertj.core.api.Assertions.assertThat;

import java.net.http.HttpResponse;
import java.time.Instant;
import java.util.List;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.authority.AuthorityUtils;
import org.springframework.security.oauth2.client.authentication.OAuth2AuthenticationToken;
import org.springframework.security.oauth2.core.oidc.OidcIdToken;
import org.springframework.security.oauth2.core.oidc.user.DefaultOidcUser;

/** Starting demos over HTTP, and demo authentications for tests that call filters directly. */
public final class Demos {

    public static final String SESSION_PATH = "/api/demo/session";

    private Demos() {}

    public static HttpResponse<String> start(TestBrowser browser) {
        browser.get("/api/me");
        return browser.postWithCsrf(SESSION_PATH, null);
    }

    public static TestBrowser started(TestBrowser browser) {
        HttpResponse<String> response = start(browser);
        assertThat(response.statusCode()).as(response.body()).isEqualTo(201);
        return browser;
    }

    public static void clear(JdbcClient jdbc) {
        jdbc.sql("TRUNCATE demo_account").update();
    }

    public static int accounts(JdbcClient jdbc) {
        return jdbc.sql("SELECT count(*) FROM demo_account")
                .query(Integer.class)
                .single();
    }

    public static Authentication authentication(Instant endsAt, String... authorities) {
        OidcIdToken token = OidcIdToken.withTokenValue("demo")
                .subject("demo-1")
                .expiresAt(endsAt)
                .build();
        var granted = AuthorityUtils.createAuthorityList(authorities);
        return new OAuth2AuthenticationToken(new DefaultOidcUser(List.copyOf(granted), token), granted, "demo");
    }
}
