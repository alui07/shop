package dev.shop.api.demo;

import dev.shop.api.order.OrderRemoval;
import dev.shop.api.payment.PaymentProperties;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.context.annotation.Configuration;

/**
 * Refuses to start when removing a demo could destroy something that is still in use. The clean-up runs whether or not
 * demos are on, so its delay is checked in every stack.
 */
@Configuration(proxyBeanMethods = false)
@EnableConfigurationProperties(DemoProperties.class)
class DemoConfiguration {

    DemoConfiguration(DemoProperties demo, OrderRemoval orders, PaymentProperties payment) {
        require(
                demo.cleanupDelay().compareTo(orders.latestPaymentAfterCheckout()) > 0,
                "shop.demo.cleanup-delay must be longer than the reservation TTL plus the late payment window");
        if (!demo.enabled()) {
            return;
        }
        require(
                demo.duration().plus(demo.cleanupDelay()).compareTo(DemoAccounts.ADDRESS_WINDOW) >= 0,
                "shop.demo.duration plus shop.demo.cleanup-delay must be at least one hour");
        require("fake".equals(payment.provider()), "shop.demo.enabled needs shop.payment.provider=fake");
    }

    private static void require(boolean holds, String message) {
        if (!holds) {
            throw new IllegalStateException(message);
        }
    }
}
