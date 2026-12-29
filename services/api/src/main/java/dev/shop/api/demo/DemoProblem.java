package dev.shop.api.demo;

import dev.shop.api.web.Problems;
import java.time.Duration;
import java.util.List;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.web.ErrorResponseException;

/** Why a demo was not started, and when to try again. */
final class DemoProblem extends ErrorResponseException {

    private static final Duration LOCK_RETRY_AFTER = Duration.ofSeconds(3);

    private final HttpHeaders headers = new HttpHeaders();

    private DemoProblem(HttpStatus status, ProblemDetail problem, Duration retryAfter) {
        super(status, problem, null);
        headers.set(
                HttpHeaders.RETRY_AFTER,
                Long.toString(retryAfter.plusNanos(999_999_999).toSeconds()));
    }

    @Override
    public HttpHeaders getHeaders() {
        return headers;
    }

    static DemoProblem busy(Duration retryAfter) {
        return tooMany(Problems.DEMO_BUSY, "All demos are in use", retryAfter);
    }

    static DemoProblem limited(Duration retryAfter) {
        return tooMany(Problems.DEMO_LIMIT, "Too many demos were started from this address", retryAfter);
    }

    static DemoProblem notNow() {
        return new DemoProblem(
                HttpStatus.SERVICE_UNAVAILABLE,
                ProblemDetail.forStatusAndDetail(
                        HttpStatus.SERVICE_UNAVAILABLE, "A demo cannot be started right now; try again shortly"),
                LOCK_RETRY_AFTER);
    }

    private static DemoProblem tooMany(String type, String detail, Duration retryAfter) {
        return new DemoProblem(
                HttpStatus.TOO_MANY_REQUESTS,
                Problems.problem(HttpStatus.TOO_MANY_REQUESTS, type, detail, List.of()),
                retryAfter);
    }
}
