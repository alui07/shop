package dev.shop.api.customer;

import java.time.Instant;
import java.util.Optional;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.client.authentication.OAuth2AuthenticationToken;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;

/**
 * Tells a demo apart from a login. The mark is the client registration id of the authentication itself, never a
 * session attribute: a real login in the same browser keeps the attributes but replaces the authentication.
 */
public final class DemoCustomer {

    public static final String REGISTRATION_ID = "demo";

    private DemoCustomer() {}

    /** Empty for anything but a demo. A demo without an end time counts as already over. */
    public static Optional<Instant> endsAt(Authentication authentication) {
        if (!(authentication instanceof OAuth2AuthenticationToken token
                && REGISTRATION_ID.equals(token.getAuthorizedClientRegistrationId()))) {
            return Optional.empty();
        }
        Instant end = ((OidcUser) token.getPrincipal()).getIdToken().getExpiresAt();
        return Optional.of(end == null ? Instant.MIN : end);
    }

    public static boolean isDemo(Authentication authentication) {
        return endsAt(authentication).isPresent();
    }
}
