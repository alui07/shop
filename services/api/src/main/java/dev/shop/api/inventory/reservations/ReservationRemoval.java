package dev.shop.api.inventory.reservations;

import java.util.Collection;
import java.util.UUID;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** Undoes what orders that are being removed did to stock, holds and sales alike, and deletes their rows. */
@Service
public class ReservationRemoval {

    private final ReservationRepository repository;

    ReservationRemoval(ReservationRepository repository) {
        this.repository = repository;
    }

    /**
     * Goes by the reservation rows, not the order status: an active hold is given back, consumed units return to the
     * shelf, a released hold changes nothing. One update per product, in ascending id like every other stock change.
     */
    @Transactional(propagation = Propagation.MANDATORY)
    public void returnStockAndDelete(Collection<UUID> orderIds) {
        repository.returnsByProduct(orderIds).forEach(repository::returnStock);
        repository.delete(orderIds);
    }
}
