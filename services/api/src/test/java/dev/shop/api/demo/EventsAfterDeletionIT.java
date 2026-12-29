package dev.shop.api.demo;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.doThrow;

import dev.shop.api.order.RefundRequested;
import dev.shop.api.payment.PaymentProvider;
import dev.shop.api.payment.WebhookSigner;
import dev.shop.api.support.DemoShopIT;
import dev.shop.api.support.EventFixtures;
import dev.shop.api.web.EventRetryJob;
import java.security.GeneralSecurityException;
import java.time.Duration;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.mail.MailSendException;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.test.context.bean.override.mockito.MockitoSpyBean;
import org.springframework.transaction.support.TransactionTemplate;

/** Events are retried for about a day, so they can outlive the orders they are about. */
@ExtendWith(OutputCaptureExtension.class)
class EventsAfterDeletionIT extends DemoShopIT {

    @Autowired
    private DemoCleanupJob job;

    @Autowired
    private EventRetryJob retryJob;

    @Autowired
    private ApplicationEventPublisher events;

    @Autowired
    private TransactionTemplate transaction;

    @MockitoSpyBean
    private PaymentProvider provider;

    @MockitoSpyBean
    private JavaMailSender mailSender;

    @MockitoSpyBean
    private WebhookSigner webhookSigner;

    @Test
    void aWebhookStillToBeSentCompletes(CapturedOutput output) throws GeneralSecurityException {
        doThrow(new GeneralSecurityException("cannot sign")).when(webhookSigner).header(any(), any());
        Demo demo = startDemo();
        String orderId = placeDemoOrder(demo);
        String token = tokenOf(startPayment(demo.client(), orderId));
        ok(demo.client().post("/api/fake-psp/payments/" + token + "/complete", "{\"outcome\":\"SUCCEEDED\"}"));
        awaitFailedListener("fakepsp.webhook-sender");

        removeTheDemoAndRetry();

        assertThat(output).contains("No webhook for a payment that has been removed");
    }

    @Test
    void aConfirmationStillToBeSentCompletes(CapturedOutput output) {
        doThrow(new MailSendException("mail server down")).when(mailSender).send(any(SimpleMailMessage.class));
        Demo demo = startDemo();
        String orderId = placeDemoOrder(demo);
        startPayment(demo.client(), orderId);
        pay(orderId);
        awaitFailedListener("notification.order-confirmation");

        removeTheDemoAndRetry();

        assertThat(output).contains("No confirmation email for order " + orderId);
    }

    @Test
    void aRefundStillToBeMadeCompletesWithAWarning(CapturedOutput output) {
        doThrow(new IllegalStateException("provider down")).when(provider).refund(any(), anyLong(), any(), any());
        String orderId = cancelledThenPaid();
        awaitFailedListener("payment.refund");

        removeTheDemoAndRetry();

        assertThat(output).containsPattern("WARN.*No refund for order " + orderId + ": it has been removed");
    }

    @Test
    void aRefundWhoseOrderIsRemovedDuringTheProviderCallFailsOnceThenCompletes() {
        doAnswer(invocation -> {
                    invocation.callRealMethod();
                    clock.advance(UNTIL_DUE);
                    job.runOnce();
                    return null;
                })
                .when(provider)
                .refund(any(), anyLong(), any(), any());
        cancelledThenPaid();
        awaitFailedListener("payment.refund");
        assertNothingLeft();

        retry();

        assertStockAsStocked();
    }

    @Test
    void aPaymentMissingFromAnOrderThatExistsKeepsFailing(CapturedOutput output) {
        UUID orderId = UUID.fromString(placeDemoOrder(startDemo()));

        transaction.executeWithoutResult(
                status -> events.publishEvent(new RefundRequested(UUID.randomUUID(), orderId, UUID.randomUUID())));
        awaitFailedListener("payment.refund");
        clock.advance(Duration.ofMinutes(2));
        retryJob.runOnce();
        EventFixtures.awaitNoneInFlight(jdbc);

        awaitFailedListener("payment.refund");
        assertThat(output).contains("Refund of order " + orderId + " failed: its payment is missing");
        jdbc.sql("DELETE FROM event_publication").update();
    }

    private String cancelledThenPaid() {
        Demo demo = startDemo();
        String orderId = placeDemoOrder(demo);
        startPayment(demo.client(), orderId);
        ok(demo.client().post("/api/orders/" + orderId + "/cancel", ""));
        pay(orderId);
        return orderId;
    }

    private void removeTheDemoAndRetry() {
        clock.advance(UNTIL_DUE);
        assertThat(job.runOnce()).isEqualTo(1);
        assertNothingLeft();
        retry();
        assertStockAsStocked();
    }

    private void retry() {
        clock.advance(Duration.ofMinutes(2));
        retryJob.runOnce();
        EventFixtures.awaitQuiet(jdbc);
        assertThat(rows("event_publication_dead_letter")).isZero();
    }
}
