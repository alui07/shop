package dev.shop.api.cart;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** Deletes a customer's cart. Only for removing a demo account, so there is no user to check. */
@Service
public class CartRemoval {

    private final CartRepository repository;

    CartRemoval(CartRepository repository) {
        this.repository = repository;
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public void delete(String subject) {
        repository.delete(subject);
    }
}
