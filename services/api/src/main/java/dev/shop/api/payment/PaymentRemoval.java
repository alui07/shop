package dev.shop.api.payment;

import java.util.Collection;
import java.util.List;
import java.util.UUID;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** Deletes the payments of orders that are being removed. */
@Service
public class PaymentRemoval {

    private final PaymentRepository payments;

    PaymentRemoval(PaymentRepository payments) {
        this.payments = payments;
    }

    /** Returns the deleted payments' ids, which are the provider's merchant references. */
    @Transactional(propagation = Propagation.MANDATORY)
    public List<UUID> delete(Collection<UUID> orderIds) {
        return payments.deleteByOrders(orderIds);
    }
}
