package dev.shop.api.demo;

import java.time.Instant;

public record DemoAccount(String subject, Instant createdAt, Instant endsAt) {}
