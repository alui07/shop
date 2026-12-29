package dev.shop.api.demo;

import dev.shop.api.cart.CartRemoval;
import dev.shop.api.fakepsp.FakePspRemoval;
import dev.shop.api.idempotency.IdempotencyRemoval;
import dev.shop.api.notification.OrderEmailRemoval;
import dev.shop.api.order.OrderRemoval;
import dev.shop.api.payment.PaymentRemoval;
import java.util.List;
import java.util.UUID;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

/** Everything one demo account left behind, in one transaction. */
@Component
class DemoAccountPurge {

    private final ExpiredDemos demos;
    private final IdempotencyRemoval idempotency;
    private final CartRemoval carts;
    private final OrderRemoval orders;
    private final OrderEmailRemoval emails;
    private final PaymentRemoval payments;
    private final FakePspRemoval fakeProvider;

    DemoAccountPurge(
            ExpiredDemos demos,
            IdempotencyRemoval idempotency,
            CartRemoval carts,
            OrderRemoval orders,
            OrderEmailRemoval emails,
            PaymentRemoval payments,
            FakePspRemoval fakeProvider) {
        this.demos = demos;
        this.idempotency = idempotency;
        this.carts = carts;
        this.orders = orders;
        this.emails = emails;
        this.payments = payments;
        this.fakeProvider = fakeProvider;
    }

    /**
     * The steps follow the lock order of ADR 0008: idempotency rows, the cart, orders, payments, then stock. False when
     * there was nothing to do because the account is gone or another replica has it.
     */
    @Transactional
    public boolean remove(String subject) {
        if (!demos.lock(subject)) {
            return false;
        }
        idempotency.delete(subject);
        carts.delete(subject);
        List<UUID> orderIds = orders.lockOrders(subject);
        if (!orderIds.isEmpty()) {
            emails.delete(orderIds);
            orders.forgetPayments(orderIds);
            fakeProvider.delete(payments.delete(orderIds));
            orders.delete(orderIds);
        }
        demos.delete(subject);
        return true;
    }
}
