package dev.shop.api.auth;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import java.time.Duration;
import java.time.Instant;
import org.springframework.security.core.context.SecurityContext;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.oauth2.client.authentication.OAuth2AuthenticationToken;
import org.springframework.security.oauth2.core.oidc.OidcIdToken;
import org.springframework.security.oauth2.core.oidc.user.DefaultOidcUser;
import org.springframework.security.web.context.HttpSessionSecurityContextRepository;

/** Signs a session in without Keycloak, the way a login would leave it; no authorized client is stored. */
final class SessionStarter {

    private SessionStarter() {}

    /** Any earlier session is invalidated, so the session id is always new. */
    static void startSession(
            HttpServletRequest request, OidcIdToken idToken, String registrationId, Duration idleTimeout) {
        HttpSession previous = request.getSession(false);
        if (previous != null) {
            previous.invalidate();
        }
        Instant now = idToken.getIssuedAt();
        var authorities = ShopAuthorities.from(idToken);
        var authentication = new OAuth2AuthenticationToken(
                new DefaultOidcUser(authorities, idToken, "sub"), authorities, registrationId);
        SecurityContext context = SecurityContextHolder.createEmptyContext();
        context.setAuthentication(authentication);
        HttpSession session = request.getSession(true);
        session.setAttribute(SessionAttributes.AUTHENTICATED_AT, now);
        session.setAttribute(SessionAttributes.LAST_REVALIDATION_ATTEMPT, now);
        session.setAttribute(SessionAttributes.LAST_REVALIDATION_SUCCESS, now);
        session.setAttribute(HttpSessionSecurityContextRepository.SPRING_SECURITY_CONTEXT_KEY, context);
        session.setMaxInactiveInterval((int) idleTimeout.toSeconds());
    }
}
