package dev.shop.api.web;

import static org.assertj.core.api.Assertions.assertThat;

import io.lettuce.core.RedisBusyException;
import io.lettuce.core.RedisCommandExecutionException;
import io.lettuce.core.RedisCommandTimeoutException;
import io.lettuce.core.RedisException;
import io.lettuce.core.RedisLoadingException;
import io.lettuce.core.RedisReadOnlyException;
import io.lettuce.core.protocol.RedisProtocolException;
import java.net.SocketException;
import java.util.stream.Stream;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;
import org.springframework.data.redis.RedisConnectionFailureException;
import org.springframework.data.redis.RedisSystemException;

class ValkeyFailuresTest {

    @ParameterizedTest
    @MethodSource
    void anOutageIsRecognised(Throwable failure) {
        assertThat(ValkeyFailures.isUnavailable(failure)).isTrue();
    }

    static Stream<Throwable> anOutageIsRecognised() {
        return Stream.of(
                new RedisConnectionFailureException("down"),
                wrapped(new RedisException(new SocketException("Connection reset"))),
                wrapped(new RedisException("Connection closed")),
                wrapped(new RedisCommandTimeoutException("Command timed out")),
                wrapped(new RedisLoadingException("LOADING")),
                wrapped(new RedisBusyException("BUSY")),
                wrapped(new RedisReadOnlyException("READONLY")));
    }

    @ParameterizedTest
    @MethodSource
    void aBugOrAnotherFailureIsNotAnOutage(Throwable failure) {
        assertThat(ValkeyFailures.isUnavailable(failure)).isFalse();
    }

    static Stream<Throwable> aBugOrAnotherFailureIsNotAnOutage() {
        return Stream.of(
                new IllegalStateException("boom"),
                wrapped(new RedisCommandExecutionException("WRONGTYPE Operation against a key")),
                wrapped(new RedisException(new RedisCommandExecutionException("OOM command not allowed"))),
                wrapped(new RedisProtocolException("Unexpected reply")));
    }

    private static RedisSystemException wrapped(RuntimeException cause) {
        return new RedisSystemException("Redis exception", cause);
    }
}
