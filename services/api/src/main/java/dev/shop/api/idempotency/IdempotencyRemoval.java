package dev.shop.api.idempotency;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** Deletes every key of one customer. Only for removing a demo account. */
@Service
public class IdempotencyRemoval {

    private final IdempotencyStore store;

    IdempotencyRemoval(IdempotencyStore store) {
        this.store = store;
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public void delete(String subject) {
        store.deleteOf(subject);
    }
}
