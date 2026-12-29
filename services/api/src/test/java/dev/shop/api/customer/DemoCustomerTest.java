package dev.shop.api.customer;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.support.Demos;
import dev.shop.api.support.Principals;
import java.time.Instant;
import org.junit.jupiter.api.Test;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;

class DemoCustomerTest {

    private static final Instant END = Instant.parse("2026-01-01T12:30:00Z");

    @Test
    void onlyADemoAuthenticationHasAnEnd() {
        assertThat(DemoCustomer.endsAt(Demos.authentication(END))).contains(END);
        assertThat(DemoCustomer.isDemo(Principals.customer("demo-1"))).isFalse();
        assertThat(DemoCustomer.isDemo(new UsernamePasswordAuthenticationToken("demo-1", "n/a")))
                .isFalse();
        assertThat(DemoCustomer.isDemo(null)).isFalse();
    }

    @Test
    void aDemoWithoutAnEndCountsAsOver() {
        assertThat(DemoCustomer.endsAt(Demos.authentication(null))).contains(Instant.MIN);
    }
}
