package dev.shop.api.web;

import static org.assertj.core.api.Assertions.assertThat;

import io.lettuce.core.RedisException;
import java.net.SocketException;
import java.sql.SQLException;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.beans.TypeMismatchException;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import org.springframework.dao.CannotAcquireLockException;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.DataRetrievalFailureException;
import org.springframework.dao.QueryTimeoutException;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.RedisSystemException;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.UncategorizedSQLException;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.security.authentication.AuthenticationCredentialsNotFoundException;
import org.springframework.validation.BeanPropertyBindingResult;
import org.springframework.validation.FieldError;
import org.springframework.validation.ObjectError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.context.request.ServletWebRequest;
import org.springframework.web.servlet.HandlerMapping;

@ExtendWith(OutputCaptureExtension.class)
class ApiExceptionHandlerTest {

    private final ApiExceptionHandler handler = new ApiExceptionHandler();

    @Test
    void aMissingAuthenticationInsideAControllerIsA401Problem() {
        ProblemDetail problem =
                handler.handleAuthenticationRequired(new AuthenticationCredentialsNotFoundException("none"));

        assertThat(problem.getStatus()).isEqualTo(401);
        assertThat(problem.getDetail()).isEqualTo("Authentication required");
    }

    @Test
    void aLockTimeoutIsA503WithRetryAfterWhetherSpringOrOnlyTheSqlStateSaysSo() {
        ResponseEntity<ProblemDetail> byType = handler.handleDataAccess(new CannotAcquireLockException("busy"));
        ResponseEntity<ProblemDetail> bySqlState = handler.handleDataAccess(
                new UncategorizedSQLException("update", "UPDATE x", new SQLException("busy", "55P03")));

        for (ResponseEntity<ProblemDetail> response : List.of(byType, bySqlState)) {
            assertThat(response.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
            assertThat(response.getHeaders().getFirst(HttpHeaders.RETRY_AFTER)).isEqualTo("3");
        }
    }

    @Test
    void theSqlStateIsFoundAnywhereInTheCauseChain() {
        ResponseEntity<ProblemDetail> response = handler.handleDataAccess(
                new UncategorizedSQLException("update", "UPDATE x", new SQLException("busy", "55P03")) {
                    @Override
                    public synchronized Throwable getCause() {
                        return new RuntimeException("wrapper", new SQLException("busy", "55P03"));
                    }
                });

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
    }

    @Test
    void aStatementTimeoutIsA503WithRetryAfterWhetherTheSqlStateOrSpringsTypeSaysSo(CapturedOutput output) {
        ResponseEntity<ProblemDetail> bySqlState = handler.handleDataAccess(new UncategorizedSQLException(
                "select", "SELECT secret FROM product", new SQLException("canceling statement: secret text", "57014")));
        ResponseEntity<ProblemDetail> byType = handler.handleDataAccess(
                new QueryTimeoutException("slow SELECT secret", new java.sql.SQLTimeoutException("secret text")));

        for (ResponseEntity<ProblemDetail> response : List.of(bySqlState, byType)) {
            assertThat(response.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
            assertThat(response.getHeaders().getFirst(HttpHeaders.RETRY_AFTER)).isEqualTo("5");
            assertThat(response.getBody().getDetail()).isEqualTo("The request took too long; try again shortly");
        }
        assertThat(output.getAll()).contains("57014").doesNotContain("secret");
    }

    @Test
    void aQueryTimeoutThatIsNotTheDatabasesStaysA500() {
        ResponseEntity<ProblemDetail> redis =
                handler.handleDataAccess(new QueryTimeoutException("Redis command timed out"));
        ResponseEntity<ProblemDetail> otherState = handler.handleDataAccess(
                new UncategorizedSQLException("select", "SELECT 1", new SQLException("x", "57P01")));

        assertThat(redis.getStatusCode()).isEqualTo(HttpStatus.INTERNAL_SERVER_ERROR);
        assertThat(otherState.getStatusCode()).isEqualTo(HttpStatus.INTERNAL_SERVER_ERROR);
    }

    @Test
    void aValkeyOutageInsideSpringMvcIsA503LoggedByRootClassOnly(CapturedOutput output) {
        ResponseEntity<ProblemDetail> reset = handler.handleDataAccess(
                new RedisSystemException("Redis exception", new RedisException(new SocketException("secret text"))));
        ResponseEntity<ProblemDetail> refused =
                handler.handleDataAccess(new RedisConnectionFailureException("secret text"));

        for (ResponseEntity<ProblemDetail> response : List.of(reset, refused)) {
            assertThat(response.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
            assertThat(response.getBody().getDetail()).isEqualTo("The session store is temporarily unavailable");
        }
        assertThat(output.getAll())
                .contains("WARN", "The session store is unavailable: SocketException")
                .doesNotContain("secret text");
    }

    @Test
    void databaseFailuresAreLoggedByClassAndSqlStateNeverByMessage(CapturedOutput output) {
        handler.handleDataAccess(new DataIntegrityViolationException(
                "Failing row contains (secret text)", new SQLException("Failing row contains (secret text)", "23505")));
        handler.handleDataAccess(new DataRetrievalFailureException("secret text again"));

        assertThat(output.getAll()).contains("23505").doesNotContain("secret text");
    }

    @Test
    void otherDatabaseFailuresAreAGeneric500() {
        ResponseEntity<ProblemDetail> withSqlState = handler.handleDataAccess(new DataIntegrityViolationException(
                "Failing row contains (secret text)", new SQLException("x", "23505")));
        ResponseEntity<ProblemDetail> withoutSqlException =
                handler.handleDataAccess(new DataRetrievalFailureException("gone"));

        for (ResponseEntity<ProblemDetail> response : List.of(withSqlState, withoutSqlException)) {
            assertThat(response.getStatusCode()).isEqualTo(HttpStatus.INTERNAL_SERVER_ERROR);
            assertThat(response.getBody().getDetail()).isEqualTo("An unexpected error occurred");
        }
    }

    @Test
    void anyOtherFailureIsA500Problem() {
        assertThat(handler.handleUnexpected(new IllegalStateException("boom")).getStatus())
                .isEqualTo(500);
    }

    @Test
    void aBodyValidationErrorNamesTheFieldAndAGlobalErrorNamesTheObject() throws Exception {
        BeanPropertyBindingResult result = new BeanPropertyBindingResult(new Object(), "productInput");
        result.addError(new FieldError("productInput", "name", "must not be blank"));
        result.addError(new ObjectError("productInput", "is inconsistent"));
        MethodArgumentNotValidException exception = new MethodArgumentNotValidException(
                new org.springframework.core.MethodParameter(Object.class.getMethod("toString"), -1), result);

        ResponseEntity<Object> response = handler.handleMethodArgumentNotValid(
                exception,
                new HttpHeaders(),
                HttpStatus.BAD_REQUEST,
                new ServletWebRequest(new MockHttpServletRequest()));

        ProblemDetail problem = (ProblemDetail) response.getBody();
        assertThat(problem.getProperties().get("errors"))
                .isEqualTo(List.of(
                        new Problems.FieldProblem("name", "must not be blank"),
                        new Problems.FieldProblem("productInput", "is inconsistent")));
        assertThat(problem.getType()).hasToString(Problems.VALIDATION);
    }

    @Test
    void aTypeMismatchNamesTheParameterAndNeverTheValue() {
        MockHttpServletRequest servletRequest = new MockHttpServletRequest("GET", "/api/orders/secret-id");
        ServletWebRequest request = new ServletWebRequest(servletRequest);

        for (String name : new String[] {"page", null}) {
            TypeMismatchException exception = new TypeMismatchException("<script>secret", Integer.class);
            exception.initPropertyName(name);

            ResponseEntity<Object> response =
                    handler.handleTypeMismatch(exception, new HttpHeaders(), HttpStatus.BAD_REQUEST, request);

            ProblemDetail problem = (ProblemDetail) response.getBody();
            assertThat(problem.getType()).hasToString(Problems.VALIDATION);
            assertThat(problem.getDetail()).isEqualTo("The request is not valid");
            assertThat(problem.getProperties().get("errors"))
                    .isEqualTo(
                            List.of(new Problems.FieldProblem(name == null ? "request" : name, "has the wrong type")));
            assertThat(problem.toString()).doesNotContain("secret");
        }

        servletRequest.setAttribute(HandlerMapping.BEST_MATCHING_PATTERN_ATTRIBUTE, "/api/orders/{id}");
        TypeMismatchException exception = new TypeMismatchException("secret-id", Integer.class);
        ResponseEntity<Object> routed =
                handler.handleTypeMismatch(exception, new HttpHeaders(), HttpStatus.BAD_REQUEST, request);
        assertThat(((ProblemDetail) routed.getBody()).getInstance()).hasToString("/api/orders/%7Bid%7D");
    }
}
