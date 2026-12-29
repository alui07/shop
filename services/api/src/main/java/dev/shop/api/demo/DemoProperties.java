package dev.shop.api.demo;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotNull;
import java.time.Duration;
import org.hibernate.validator.constraints.time.DurationMin;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.bind.DefaultValue;
import org.springframework.validation.annotation.Validated;

/**
 * Whether visitors may start a demo, how long it lasts and how many there may be. The clean-up settings apply even
 * while demos are off, so that accounts left behind are still removed.
 */
@Validated
@ConfigurationProperties("shop.demo")
public record DemoProperties(
        @DefaultValue("false") boolean enabled,

        @NotNull @DurationMin(nanos = 1) @DefaultValue("30m")
        Duration duration,

        @Min(0) @DefaultValue("100") int maxActive,
        @Min(1) @DefaultValue("10") int maxPerAddressPerHour,

        @NotNull @DurationMin(nanos = 1) @DefaultValue("60m")
        Duration cleanupDelay,

        @NotNull @DurationMin(nanos = 1) @DefaultValue("60s")
        Duration cleanupInterval) {}
