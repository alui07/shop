/** Demo accounts: how many may exist and be started, how long one lasts, and removing it with all it left behind. */
@ApplicationModule(
        displayName = "demo",
        allowedDependencies = {"cart", "fakepsp", "idempotency", "notification", "order::removal", "payment", "web"})
package dev.shop.api.demo;

import org.springframework.modulith.ApplicationModule;
