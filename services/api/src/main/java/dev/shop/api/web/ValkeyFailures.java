package dev.shop.api.web;

import io.lettuce.core.RedisBusyException;
import io.lettuce.core.RedisCommandExecutionException;
import io.lettuce.core.RedisException;
import io.lettuce.core.RedisLoadingException;
import io.lettuce.core.RedisReadOnlyException;
import io.lettuce.core.protocol.RedisProtocolException;
import org.springframework.data.redis.RedisConnectionFailureException;

/** Recognises a Valkey outage, and holds what a caller is told about one. */
public final class ValkeyFailures {

    public static final String DETAIL = "The session store is temporarily unavailable";

    private ValkeyFailures() {}

    /**
     * True when a command or its answer could not get through, or Valkey replied that it cannot serve it for now
     * (LOADING, BUSY, READONLY). Any other error reply and a protocol error are bugs, wherever they sit in the cause
     * chain. Matching every other Lettuce exception is safe because {@code auth.RateLimiter} handles its own.
     */
    public static boolean isUnavailable(Throwable failure) {
        boolean unavailable = false;
        for (Throwable cause = failure; cause != null; cause = cause.getCause()) {
            if (isBug(cause)) {
                return false;
            }
            unavailable |= cause instanceof RedisException || cause instanceof RedisConnectionFailureException;
        }
        return unavailable;
    }

    /** The class only: a failure's message can carry data. */
    public static String rootCauseName(Throwable failure) {
        Throwable root = failure;
        while (root.getCause() != null) {
            root = root.getCause();
        }
        return root.getClass().getSimpleName();
    }

    private static boolean isBug(Throwable cause) {
        if (cause instanceof RedisProtocolException) {
            return true;
        }
        return cause instanceof RedisCommandExecutionException
                && !(cause instanceof RedisLoadingException
                        || cause instanceof RedisBusyException
                        || cause instanceof RedisReadOnlyException);
    }
}
