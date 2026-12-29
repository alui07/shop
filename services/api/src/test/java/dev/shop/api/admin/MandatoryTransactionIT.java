package dev.shop.api.admin;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import dev.shop.api.cart.CartCheckout;
import dev.shop.api.cart.CartRemoval;
import dev.shop.api.catalog.NewProduct;
import dev.shop.api.catalog.ProductAdministration;
import dev.shop.api.catalog.ProductChanges;
import dev.shop.api.catalog.pricing.ProductPricing;
import dev.shop.api.fakepsp.FakePspRemoval;
import dev.shop.api.idempotency.IdempotencyKeys;
import dev.shop.api.idempotency.IdempotencyRemoval;
import dev.shop.api.inventory.StockManagement;
import dev.shop.api.inventory.reservations.ReservationLine;
import dev.shop.api.inventory.reservations.ReservationRemoval;
import dev.shop.api.inventory.reservations.StockReservations;
import dev.shop.api.notification.OrderEmailRemoval;
import dev.shop.api.order.OrderPayments;
import dev.shop.api.order.OrderRemoval;
import dev.shop.api.order.PaymentAmount;
import dev.shop.api.payment.PaymentRemoval;
import dev.shop.api.support.IntegrationTest;
import java.util.List;
import java.util.UUID;
import org.assertj.core.api.ThrowableAssert.ThrowingCallable;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.security.test.context.support.WithMockUser;
import org.springframework.transaction.IllegalTransactionStateException;

/** The write APIs only run inside their caller's transaction: the admin service's audited one, or checkout's. */
@IntegrationTest
@WithMockUser(roles = {"ADMIN", "CUSTOMER"})
class MandatoryTransactionIT {

    @Autowired
    private ProductAdministration products;

    @Autowired
    private StockManagement stock;

    @Autowired
    private StockReservations reservations;

    @Autowired
    private ProductPricing pricing;

    @Autowired
    private CartCheckout carts;

    @Autowired
    private OrderPayments orderPayments;

    @Autowired
    private IdempotencyKeys idempotencyKeys;

    @Test
    void writesWithoutATransactionAreRefused() {
        assertThatThrownBy(() -> products.create(new NewProduct("s", "N", "D", 1, "c", true)))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> products.update(1, 0, new ProductChanges("N", "D", 1, "c", true)))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> stock.setOnHand(1, 0, 1)).isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> stock.createFor(1)).isInstanceOf(IllegalTransactionStateException.class);
    }

    @Test
    void reservationsPricingLocksAndCartLocksNeedTheCallersTransaction() {
        UUID order = UUID.randomUUID();
        assertThatThrownBy(() -> reservations.reserve(order, List.of(new ReservationLine(1, 1))))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> reservations.release(order)).isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> reservations.releaseAll(List.of(order)))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> reservations.consume(order)).isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> reservations.takeLate(order, List.of(new ReservationLine(1, 1))))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> pricing.lockForCheckout(List.of(1L)))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> carts.lockForCheckout("s")).isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> carts.clear(1)).isInstanceOf(IllegalTransactionStateException.class);
    }

    @Test
    void theOrderPaymentsApiNeedsTheCallersTransaction() {
        UUID order = UUID.randomUUID();
        assertThatThrownBy(() -> orderPayments.payable("s", order, null))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> orderPayments.lock(order)).isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> orderPayments.paymentCreated(order))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> orderPayments.paymentSucceeded(order, order, new PaymentAmount(1, "EUR")))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> orderPayments.paymentFailed(order, order))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> orderPayments.refunded(order, order, false))
                .isInstanceOf(IllegalTransactionStateException.class);
    }

    @Autowired
    private CartRemoval cartRemoval;

    @Autowired
    private IdempotencyRemoval idempotencyRemoval;

    @Autowired
    private OrderRemoval orderRemoval;

    @Autowired
    private OrderEmailRemoval emailRemoval;

    @Autowired
    private PaymentRemoval paymentRemoval;

    @Autowired
    private FakePspRemoval fakePspRemoval;

    @Autowired
    private ReservationRemoval reservationRemoval;

    @Test
    void everyRemovalNeedsTheCallersTransaction() {
        List<UUID> orders = List.of(UUID.randomUUID());
        List<ThrowingCallable> removals = List.of(
                () -> cartRemoval.delete("s"),
                () -> idempotencyRemoval.delete("s"),
                () -> orderRemoval.lockOrders("s"),
                () -> orderRemoval.forgetPayments(orders),
                () -> orderRemoval.delete(orders),
                () -> emailRemoval.delete(orders),
                () -> paymentRemoval.delete(orders),
                () -> fakePspRemoval.delete(orders),
                () -> reservationRemoval.returnStockAndDelete(orders),
                () -> orderPayments.exists(orders.getFirst()));

        assertThat(removals)
                .allSatisfy(
                        removal -> assertThatThrownBy(removal).isInstanceOf(IllegalTransactionStateException.class));
    }

    @Test
    void idempotencyKeysNeedTheCallersTransaction() {
        UUID key = UUID.randomUUID();
        assertThatThrownBy(() -> idempotencyKeys.claim("s", key, "h"))
                .isInstanceOf(IllegalTransactionStateException.class);
        assertThatThrownBy(() -> idempotencyKeys.complete("s", key, 200, null))
                .isInstanceOf(IllegalTransactionStateException.class);
    }
}
