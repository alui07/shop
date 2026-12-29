package dev.shop.api.notification;

import dev.shop.api.order.ConfirmationDetails;
import java.util.UUID;
import java.util.stream.Collectors;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/** The one source of the confirmation email, so that the preview shows the text that is really sent. */
@Component
class ConfirmationEmailComposer {

    private final String from;
    private final String publicOrigin;

    ConfirmationEmailComposer(
            @Value("${shop.mail.from}") String from, @Value("${shop.auth.public-origin}") String publicOrigin) {
        this.from = from;
        this.publicOrigin = publicOrigin;
    }

    ConfirmationEmail compose(ConfirmationDetails details) {
        String text = "Thank you for your order.\n\n"
                + details.lines().stream()
                        .map(line -> line.quantity() + " x " + line.name() + " at "
                                + money(line.unitPriceMinor(), details.currency()))
                        .collect(Collectors.joining("\n"))
                + "\n\nTotal: " + money(details.totalMinor(), details.currency())
                + "\n\nYour order: " + publicOrigin + "/orders/" + details.orderId() + "\n";
        return new ConfirmationEmail(
                from, details.email(), "Your order " + shortId(details.orderId()) + " is confirmed", text);
    }

    private static String shortId(UUID orderId) {
        return orderId.toString().substring(0, 8);
    }

    private static String money(long minor, String currency) {
        return "%d.%02d %s".formatted(minor / 100, minor % 100, currency);
    }
}
