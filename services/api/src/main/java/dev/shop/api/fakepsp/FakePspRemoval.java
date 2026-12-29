package dev.shop.api.fakepsp;

import java.util.Collection;
import java.util.UUID;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

/** Deletes the fake provider's sessions for payments that are being removed, whichever provider is in use. */
@Service
public class FakePspRemoval {

    private final FakePspRepository repository;

    FakePspRemoval(FakePspRepository repository) {
        this.repository = repository;
    }

    @Transactional(propagation = Propagation.MANDATORY)
    public void delete(Collection<UUID> merchantReferences) {
        merchantReferences.forEach(repository::delete);
    }
}
