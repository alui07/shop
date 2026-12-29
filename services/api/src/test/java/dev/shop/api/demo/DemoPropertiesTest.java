package dev.shop.api.demo;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import dev.shop.api.order.OrderRemoval;
import dev.shop.api.payment.PaymentProperties;
import java.time.Duration;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;
import org.springframework.context.annotation.Configuration;

class DemoPropertiesTest {

    private static final Duration LATEST_PAYMENT = Duration.ofMinutes(45);

    @Test
    void theDefaultsAreOffAndSafeToTurnOn() {
        runner().run(context -> {
            DemoProperties demo = context.getBean(DemoProperties.class);
            assertThat(demo)
                    .isEqualTo(new DemoProperties(
                            false, Duration.ofMinutes(30), 100, 10, Duration.ofMinutes(60), Duration.ofSeconds(60)));
        });
    }

    @ParameterizedTest
    @ValueSource(
            strings = {
                "shop.demo.duration=0s",
                "shop.demo.duration=-1m",
                "shop.demo.cleanup-delay=0s",
                "shop.demo.cleanup-interval=0s",
                "shop.demo.max-active=-1",
                "shop.demo.max-per-address-per-hour=0"
            })
    void aValueOutOfRangeStopsTheStart(String property) {
        runner().withPropertyValues(property).run(context -> assertThat(context).hasFailed());
    }

    @Test
    void noDemoAllowedIsAValidSetting() {
        runner().withPropertyValues("shop.demo.max-active=0")
                .run(context -> assertThat(context).hasNotFailed());
    }

    @Test
    void demosThatWouldBeRemovedWhileAPaymentCanStillArriveStopTheStart() {
        assertThatThrownBy(() -> start(true, 30, 45, "fake")).hasMessageContaining("shop.demo.cleanup-delay must");
        start(true, 30, 46, "fake");
    }

    @Test
    void anAccountGoneWithinTheHourItIsCountedInStopsTheStart() {
        assertThatThrownBy(() -> start(true, 10, 49, "fake")).hasMessageContaining("at least one hour");
        start(true, 10, 50, "fake");
    }

    @Test
    void demosNeedTheFakePaymentProvider() {
        assertThatThrownBy(() -> start(true, 30, 60, "other")).hasMessageContaining("shop.payment.provider");
    }

    @Test
    void theCleanUpDelayIsCheckedEvenWhileDemosAreOffBecauseTheJobStillRuns() {
        assertThatThrownBy(() -> start(false, 30, 45, "fake")).hasMessageContaining("shop.demo.cleanup-delay must");
        start(false, 30, 46, "fake");
    }

    @Test
    void nothingElseIsCheckedWhileDemosAreOff() {
        start(false, 1, 46, "other");
    }

    private static void start(boolean enabled, int durationMinutes, int delayMinutes, String provider) {
        OrderRemoval orders = mock(OrderRemoval.class);
        when(orders.latestPaymentAfterCheckout()).thenReturn(LATEST_PAYMENT);
        DemoProperties demo = new DemoProperties(
                enabled,
                Duration.ofMinutes(durationMinutes),
                100,
                10,
                Duration.ofMinutes(delayMinutes),
                Duration.ofSeconds(60));
        new DemoConfiguration(demo, orders, new PaymentProperties(provider, "s".repeat(32)));
    }

    private static ApplicationContextRunner runner() {
        return new ApplicationContextRunner().withUserConfiguration(BindingOnly.class);
    }

    @Configuration(proxyBeanMethods = false)
    @EnableConfigurationProperties(DemoProperties.class)
    static class BindingOnly {}
}
