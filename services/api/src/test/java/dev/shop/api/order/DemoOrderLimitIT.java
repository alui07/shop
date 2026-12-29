package dev.shop.api.order;

import static org.assertj.core.api.Assertions.assertThat;

import dev.shop.api.support.AdminClient;
import dev.shop.api.support.Demos;
import dev.shop.api.support.ShopIT;
import java.net.http.HttpResponse;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;

class DemoOrderLimitIT extends ShopIT {

    @Test
    void aDemoPlacesThreeOrdersInAnyStateAndNoFourth() {
        AdminClient demo = new AdminClient(Demos.started(browser()));
        for (int i = 0; i < 3; i++) {
            placeAndCancel(demo);
        }
        putLine(demo, NOTEBOOK, 1);

        HttpResponse<String> fourth = checkoutCurrentCart(demo, UUID.randomUUID());

        assertProblem(fourth, 409, type("order-limit"));
        assertThat(orders()).isEqualTo(3);
        assertThat(cart(demo).get("lines")).hasSize(1);
        assertStockInvariant();
    }

    @Test
    void aDemoWithThreeUnpaidOrdersIsToldAboutThoseBeforeTheOrderLimit() {
        AdminClient demo = new AdminClient(Demos.started(browser()));
        for (int i = 0; i < 3; i++) {
            placeOrderFor(demo, NOTEBOOK, 1);
        }
        putLine(demo, NOTEBOOK, 1);

        HttpResponse<String> fourth = checkoutCurrentCart(demo, UUID.randomUUID());

        assertProblem(fourth, 409, type("too-many-pending-orders"));
        assertThat(orders()).isEqualTo(3);
    }

    @Test
    void aLoginHasNoSuchLimit() {
        AdminClient customer = customer("regular");
        for (int i = 0; i < 4; i++) {
            placeAndCancel(customer);
        }

        assertThat(orders()).isEqualTo(4);
    }

    @Test
    void twoCheckoutsAtOnceNeverMakeAFourthOrder() {
        AdminClient demo = new AdminClient(Demos.started(browser()));
        placeAndCancel(demo);
        placeAndCancel(demo);
        JsonNode cart = putLine(demo, NOTEBOOK, 1);
        long version = cart.get("version").asLong();
        long total = cart.get("total").get("amountMinor").asLong();

        List<CompletableFuture<HttpResponse<String>>> attempts = List.of(
                CompletableFuture.supplyAsync(() -> checkout(demo, UUID.randomUUID(), version, total)),
                CompletableFuture.supplyAsync(() -> checkout(demo, UUID.randomUUID(), version, total)));
        List<Integer> statuses =
                attempts.stream().map(attempt -> attempt.join().statusCode()).toList();

        assertThat(statuses).containsExactlyInAnyOrder(201, 409);
        assertThat(orders()).isEqualTo(3);
        assertStockInvariant();
    }

    private void placeAndCancel(AdminClient client) {
        String id = placeOrderFor(client, NOTEBOOK, 1).get("id").asString();
        ok(client.post("/api/orders/" + id + "/cancel", ""));
    }

    private int orders() {
        return jdbc.sql("SELECT count(*) FROM orders").query(Integer.class).single();
    }
}
