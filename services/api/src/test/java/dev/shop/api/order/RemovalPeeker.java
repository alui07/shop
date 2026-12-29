package dev.shop.api.order;

import dev.shop.api.cart.CartRemoval;
import dev.shop.api.inventory.reservations.ReservationRemoval;
import java.util.List;
import java.util.UUID;

/** Deletes things outside the demo module on purpose; only the module rules test looks at this class. */
class RemovalPeeker {

    void peek(CartRemoval carts, ReservationRemoval reservations, UUID id) {
        carts.delete("subject");
        reservations.returnStockAndDelete(List.of(id));
    }
}
