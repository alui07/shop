package dev.shop.api.notification;

import static org.assertj.core.api.Assertions.assertThat;
import static org.awaitility.Awaitility.await;

import dev.shop.api.support.AdminClient;
import dev.shop.api.support.Demos;
import dev.shop.api.support.Identity;
import dev.shop.api.support.PaymentShopIT;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.JsonNode;

/** The preview of the confirmation email a demo visitor cannot receive. */
class ConfirmationEmailIT extends PaymentShopIT {

    private static final String MARKUP = "<img src=x onerror=alert(1)> Lamp";

    @Test
    void thePreviewIsTheMailThatIsSent() {
        jdbc.sql("UPDATE product SET name = :name WHERE id = :id")
                .param("name", MARKUP)
                .param("id", lampId)
                .update();
        AdminClient demo = new AdminClient(Demos.started(browser()));
        String address = AdminClient.json(demo.get("/api/me")).get("email").asString();
        String orderId = paidOrderFor(demo, LAMP, 2);

        HttpResponse<String> response = demo.get(path(orderId));

        assertThat(response.headers().firstValue("Cache-Control").orElseThrow()).contains("no-store");
        JsonNode preview = ok(response);
        await().atMost(Duration.ofSeconds(40))
                .until(() -> mailpit.messagesTo(address).size() == 1);
        String messageId = mailpit.messagesTo(address).get(0).get("ID").asString();
        JsonNode sent = AdminClient.json(mailpit.message(messageId));
        assertThat(preview.get("text").asString())
                .contains("2 x " + MARKUP + " at 15.00 EUR")
                .isEqualToNormalizingNewlines(sent.get("Text").asString());
        assertThat(preview.get("subject").asString())
                .isEqualTo(sent.get("Subject").asString());
        assertThat(preview.get("to").asString()).isEqualTo(address);
        assertThat(preview.get("from").asString())
                .isEqualTo(sent.get("From").get("Address").asString());
    }

    @Test
    void anOrderThatIsUnpaidOrSomeoneElsesIsNotFound() {
        AdminClient owner = customerWithEmail("owner", "owner@example.test");
        String unpaid = placeOrderFor(owner, NOTEBOOK, 1).get("id").asString();
        String paid = paidOrderFor(owner, LAMP, 1);
        AdminClient other = new AdminClient(Demos.started(browser()));

        assertThat(owner.get(path(paid)).statusCode()).isEqualTo(200);
        assertProblem(owner.get(path(unpaid)), 404, "about:blank");
        assertProblem(other.get(path(paid)), 404, "about:blank");
        assertProblem(owner.get(path(UUID.randomUUID().toString())), 404, "about:blank");
    }

    @Test
    void onlyACustomerSeesAPreview() {
        String path = path(UUID.randomUUID().toString());

        assertThat(browser().get(path).statusCode()).isEqualTo(401);
        assertThat(signedInAs(Identity.customer().withRoles(List.of()))
                        .get(path)
                        .statusCode())
                .isEqualTo(403);
    }

    private static String path(String orderId) {
        return "/api/orders/" + orderId + "/confirmation-email";
    }
}
