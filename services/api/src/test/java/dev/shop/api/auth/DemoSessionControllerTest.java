package dev.shop.api.auth;

import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import dev.shop.api.demo.DemoAccounts;
import dev.shop.api.demo.DemoProperties;
import java.time.Duration;
import org.junit.jupiter.api.Test;
import org.springframework.data.redis.core.StringRedisTemplate;

class DemoSessionControllerTest {

    @Test
    void aDemoLongerThanTheAbsoluteSessionTimeoutStopsTheStart() {
        ShopAuthProperties auth = mock(ShopAuthProperties.class);
        when(auth.absoluteSessionTimeout()).thenReturn(Duration.ofHours(8));
        DemoProperties demo =
                new DemoProperties(true, Duration.ofHours(9), 100, 10, Duration.ofHours(1), Duration.ofMinutes(1));

        assertThatThrownBy(() -> new DemoSessionController(
                        mock(DemoAccounts.class), demo, auth, mock(StringRedisTemplate.class)))
                .isInstanceOf(IllegalStateException.class)
                .hasMessageContaining("shop.demo.duration");
    }
}
