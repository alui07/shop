package dev.shop.api.auth;

import dev.shop.api.web.ValkeyFailures;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.web.filter.OncePerRequestFilter;

/**
 * Runs before the session filter. A request without a session cookie never touches Valkey, so the public catalog keeps
 * serving; a request that needs the session store while it is down gets a 503 instead of a 500.
 */
final class ValkeyFailureFilter extends OncePerRequestFilter {

    private static final Logger LOGGER = LoggerFactory.getLogger(ValkeyFailureFilter.class);

    private final ProblemResponses problems;

    ValkeyFailureFilter(ProblemResponses problems) {
        this.problems = problems;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        try {
            chain.doFilter(request, response);
        } catch (ServletException | RuntimeException e) {
            if (response.isCommitted() || !ValkeyFailures.isUnavailable(e)) {
                throw e;
            }
            LOGGER.warn("The session store is unavailable: {}", ValkeyFailures.rootCauseName(e));
            response.reset();
            problems.write(response, HttpStatus.SERVICE_UNAVAILABLE, ValkeyFailures.DETAIL);
        }
    }
}
