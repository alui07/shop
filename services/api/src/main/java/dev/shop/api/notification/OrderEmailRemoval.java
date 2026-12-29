package dev.shop.api.notification;

import java.util.Collection;
import java.util.UUID;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** Deletes what was recorded about the emails of orders that are being removed. */
@Service
public class OrderEmailRemoval {

    private final OrderEmails emails;

    OrderEmailRemoval(OrderEmails emails) {
        this.emails = emails;
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public void delete(Collection<UUID> orderIds) {
        emails.deleteOf(orderIds);
    }
}
