package dev.shop.api.notification;

import dev.shop.api.notification.OrderEmails.Claim;
import dev.shop.api.order.ConfirmationDetails;
import dev.shop.api.order.OrderPaid;
import dev.shop.api.order.OrderSummaries;
import dev.shop.api.web.ListenerFailedException;
import dev.shop.api.web.RetryLaterException;
import jakarta.mail.internet.AddressException;
import jakarta.mail.internet.InternetAddress;
import java.util.Optional;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Propagation;

/**
 * Sends the confirmation once per order. The send happens outside any transaction; a claim row says who is sending.
 * At least once: a crash between the send and the claim's completion can send a second copy a minute later.
 */
@Component
class OrderConfirmationMailer {

    private static final Logger LOGGER = LoggerFactory.getLogger(OrderConfirmationMailer.class);
    private static final int MAX_ADDRESS_LENGTH = 254;

    private final OrderSummaries summaries;
    private final OrderEmails emails;
    private final JavaMailSender mailSender;
    private final ConfirmationEmailComposer composer;

    OrderConfirmationMailer(
            OrderSummaries summaries,
            OrderEmails emails,
            JavaMailSender mailSender,
            ConfirmationEmailComposer composer) {
        this.summaries = summaries;
        this.emails = emails;
        this.mailSender = mailSender;
        this.composer = composer;
    }

    @ApplicationModuleListener(id = "notification.order-confirmation", propagation = Propagation.NOT_SUPPORTED)
    void on(OrderPaid event) {
        Optional<ConfirmationDetails> details = summaries.confirmation(event.orderId());
        if (details.isEmpty() || !isSendable(details.get().email())) {
            LOGGER.info("No confirmation email for order {}: no usable address", event.orderId());
            return;
        }
        Claim claim = emails.claim(event.orderId());
        if (claim == Claim.IN_PROGRESS) {
            throw new RetryLaterException("Confirmation for order " + event.orderId() + " is being sent");
        }
        if (claim == Claim.ALREADY_SENT) {
            LOGGER.info("Confirmation for order {} was already sent", event.orderId());
            return;
        }
        send(details.get());
    }

    private void send(ConfirmationDetails details) {
        try {
            mailSender.send(message(details));
        } catch (RuntimeException e) {
            emails.release(details.orderId());
            throw new ListenerFailedException("Confirmation for order " + details.orderId() + " failed with "
                    + e.getClass().getSimpleName());
        }
        emails.markSent(details.orderId());
    }

    private SimpleMailMessage message(ConfirmationDetails details) {
        ConfirmationEmail email = composer.compose(details);
        SimpleMailMessage message = new SimpleMailMessage();
        message.setFrom(email.from());
        message.setTo(email.to());
        message.setSubject(email.subject());
        message.setText(email.text());
        return message;
    }

    /** One address, no line breaks, within the length limit; anything else is not worth risking a header injection. */
    private static boolean isSendable(String email) {
        if (email.length() > MAX_ADDRESS_LENGTH || email.indexOf('\r') >= 0 || email.indexOf('\n') >= 0) {
            return false;
        }
        try {
            new InternetAddress(email, true);
            return true;
        } catch (AddressException e) {
            return false;
        }
    }
}
