package dev.shop.api.customer;

import io.swagger.v3.oas.annotations.media.Schema;
import java.time.Instant;
import java.util.List;

record Me(
        boolean authenticated,
        @Schema(nullable = true) String subject,
        @Schema(nullable = true) String name,
        @Schema(nullable = true) String email,
        List<Role> roles,
        boolean demoAvailable,
        @Schema(nullable = true) Instant demoEndsAt) {

    enum Role {
        customer,
        admin
    }

    static Me anonymous(boolean demoAvailable) {
        return new Me(false, null, null, null, List.of(), demoAvailable, null);
    }
}
