package dev.shop.api.notification;

import dev.shop.api.customer.CurrentUser;
import dev.shop.api.order.OrderSummaries;
import io.swagger.v3.oas.annotations.media.Content;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.responses.ApiResponse;
import io.swagger.v3.oas.annotations.security.SecurityRequirement;
import java.util.UUID;
import org.springframework.boot.autoconfigure.condition.ConditionalOnBooleanProperty;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.Authentication;
import org.springframework.web.ErrorResponseException;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RestController;

/** Where demos are on, a visitor has no mailbox to look in, so the confirmation email of a paid order is shown. */
@RestController
@ConditionalOnBooleanProperty("shop.demo.enabled")
@PreAuthorize("hasRole('CUSTOMER')")
@SecurityRequirement(name = "sessionCookie")
class ConfirmationEmailController {

    private final OrderSummaries summaries;
    private final ConfirmationEmailComposer composer;

    ConfirmationEmailController(OrderSummaries summaries, ConfirmationEmailComposer composer) {
        this.summaries = summaries;
        this.composer = composer;
    }

    @GetMapping(path = "/api/orders/{id}/confirmation-email", produces = MediaType.APPLICATION_JSON_VALUE)
    @ApiResponse(
            responseCode = "200",
            description = "OK",
            content = @Content(schema = @Schema(implementation = ConfirmationEmail.class)))
    @ApiResponse(
            responseCode = "404",
            description = "Not Found, also for another customer's order and for an order that is not paid",
            content =
                    @Content(
                            mediaType = MediaType.APPLICATION_PROBLEM_JSON_VALUE,
                            schema = @Schema(implementation = ProblemDetail.class)))
    ResponseEntity<ConfirmationEmail> confirmationEmail(@PathVariable UUID id, Authentication authentication) {
        ConfirmationEmail email = summaries
                .paidConfirmation(id, CurrentUser.of(authentication).subject())
                .map(composer::compose)
                .orElseThrow(() -> new ErrorResponseException(
                        HttpStatus.NOT_FOUND,
                        ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND, "Order not found"),
                        null));
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(email);
    }
}
