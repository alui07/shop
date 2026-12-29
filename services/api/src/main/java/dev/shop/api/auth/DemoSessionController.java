package dev.shop.api.auth;

import dev.shop.api.customer.DemoCustomer;
import dev.shop.api.customer.ShopRoles;
import dev.shop.api.demo.DemoAccount;
import dev.shop.api.demo.DemoAccounts;
import dev.shop.api.demo.DemoProperties;
import io.swagger.v3.oas.annotations.headers.Header;
import io.swagger.v3.oas.annotations.media.Content;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.responses.ApiResponse;
import io.swagger.v3.oas.annotations.security.SecurityRequirement;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.util.List;
import java.util.Map;
import org.springframework.boot.autoconfigure.condition.ConditionalOnBooleanProperty;
import org.springframework.data.redis.connection.RedisConnection;
import org.springframework.data.redis.core.RedisCallback;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.security.oauth2.core.oidc.OidcIdToken;
import org.springframework.security.web.csrf.CsrfTokenRepository;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Gives an anonymous visitor a customer account of their own for a short while. Nothing in the request chooses
 * anything about it: the role is always customer. The security chain admits only anonymous callers, with a CSRF token.
 */
@RestController
@ConditionalOnBooleanProperty("shop.demo.enabled")
class DemoSessionController {

    static final String PATH = "/api/demo/session";

    private final DemoAccounts accounts;
    private final DemoProperties properties;
    private final StringRedisTemplate redis;
    private final CsrfTokenRepository csrfTokens = SecurityConfiguration.csrfTokenRepository();

    DemoSessionController(
            DemoAccounts accounts,
            DemoProperties properties,
            ShopAuthProperties authProperties,
            StringRedisTemplate redis) {
        if (properties.duration().compareTo(authProperties.absoluteSessionTimeout()) > 0) {
            throw new IllegalStateException("shop.demo.duration must not exceed shop.auth.absolute-session-timeout");
        }
        this.accounts = accounts;
        this.properties = properties;
        this.redis = redis;
    }

    @PostMapping(path = PATH, produces = MediaType.APPLICATION_JSON_VALUE)
    @SecurityRequirement(name = "csrfHeader")
    @ApiResponse(
            responseCode = "201",
            description = "Created: the caller is signed in as a new demo customer",
            content = @Content(schema = @Schema(implementation = DemoSession.class)))
    @ApiResponse(
            responseCode = "401",
            description = "Demos are off",
            content =
                    @Content(
                            mediaType = MediaType.APPLICATION_PROBLEM_JSON_VALUE,
                            schema = @Schema(implementation = ProblemDetail.class)))
    @ApiResponse(
            responseCode = "403",
            description = "CSRF token missing or invalid, or already signed in",
            content =
                    @Content(
                            mediaType = MediaType.APPLICATION_PROBLEM_JSON_VALUE,
                            schema = @Schema(implementation = ProblemDetail.class)))
    @ApiResponse(
            responseCode = "429",
            description = "Too Many Requests: demo-busy or demo-limit",
            headers =
                    @Header(name = "Retry-After", description = "Seconds to wait", schema = @Schema(type = "integer")),
            content =
                    @Content(
                            mediaType = MediaType.APPLICATION_PROBLEM_JSON_VALUE,
                            schema = @Schema(implementation = ProblemDetail.class)))
    ResponseEntity<DemoSession> startDemo(HttpServletRequest request, HttpServletResponse response) {
        // A visitor without a session cookie has not touched Valkey yet, and no slot may be used up if it is down.
        redis.execute((RedisCallback<String>) RedisConnection::ping);
        DemoAccount account = accounts.start(request.getRemoteAddr());
        SessionStarter.startSession(request, idToken(account), DemoCustomer.REGISTRATION_ID, properties.duration());
        csrfTokens.saveToken(null, request, response);
        return ResponseEntity.status(HttpStatus.CREATED)
                .cacheControl(CacheControl.noStore())
                .body(new DemoSession(account.endsAt()));
    }

    private static OidcIdToken idToken(DemoAccount account) {
        return new OidcIdToken(
                DemoCustomer.REGISTRATION_ID,
                account.createdAt(),
                account.endsAt(),
                Map.of(
                        "sub",
                        account.subject(),
                        "roles",
                        List.of(ShopRoles.CUSTOMER),
                        "name",
                        "Demo customer",
                        "email",
                        account.subject() + "@demo.invalid",
                        "email_verified",
                        true));
    }
}
