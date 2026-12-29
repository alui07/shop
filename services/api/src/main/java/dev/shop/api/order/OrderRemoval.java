package dev.shop.api.order;

import dev.shop.api.inventory.reservations.ReservationRemoval;
import java.time.Duration;
import java.util.Collection;
import java.util.List;
import java.util.UUID;
import org.springframework.modulith.NamedInterface;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/**
 * How the demo module removes a demo account's orders. The caller locks them first, then removes what other modules
 * hold about them, then calls {@link #forgetPayments} and {@link #delete}, all in one transaction.
 */
@Service
@NamedInterface("removal")
public class OrderRemoval {

    private final OrderRepository orders;
    private final ReservationRemoval reservations;
    private final CheckoutProperties properties;

    OrderRemoval(OrderRepository orders, ReservationRemoval reservations, CheckoutProperties properties) {
        this.orders = orders;
        this.reservations = reservations;
        this.properties = properties;
    }

    /** How long after checkout a payment can still change an order. */
    public Duration latestPaymentAfterCheckout() {
        return properties.reservationTtl().plus(properties.latePaymentWindow());
    }

    /** Locks every order of the customer, in ascending id, and returns the ids. */
    @Transactional(propagation = Propagation.MANDATORY)
    public List<UUID> lockOrders(String subject) {
        return orders.lockAllOf(subject);
    }

    /** Orders and payments reference each other; this is what lets the payments be deleted. */
    @Transactional(propagation = Propagation.MANDATORY)
    public void forgetPayments(Collection<UUID> orderIds) {
        orders.clearSettlingPayments(orderIds);
    }

    /** Returns the orders' stock and deletes them. */
    @Transactional(propagation = Propagation.MANDATORY)
    public void delete(Collection<UUID> orderIds) {
        reservations.returnStockAndDelete(orderIds);
        orders.delete(orderIds);
    }
}
