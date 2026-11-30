/**
 * @description Lightning Web Component controller for BookSpace Experience Cloud portal.
 *              Delegates domain validation, live FX retrieval, and persistence to BookSpaceService.
 */
public with sharing class BookSpaceController {
    /**
     * @description Client payload passed from the booking modal when submitting a reservation.
     */
    public class ReservationInput {
        @AuraEnabled public Id spaceId { get; set; }
        @AuraEnabled public String guestName { get; set; }
        @AuraEnabled public String guestEmail { get; set; }
        @AuraEnabled public String startTime { get; set; }
        @AuraEnabled public String endTime { get; set; }
        @AuraEnabled public String promoCode { get; set; }
        @AuraEnabled public String currencyUsed { get; set; }
    }

    /**
     * @description Loads active workspaces matching optional filters alongside live USD/IDR/SGD FX rates.
     *              Automatically seeds starter spaces, LAUNCH20 promo rule, and sample bookings on first run.
     * @param category Category filter ('All' or blank for all categories).
     * @param minCapacity Minimum capacity threshold.
     * @return CatalogResponse with filtered spaces and live/fallback FX metadata.
     */
    @AuraEnabled
    public static BookSpaceService.CatalogResponse getCatalogAndRates(String category, Integer minCapacity) {
        return BookSpaceService.getCatalogAndRates(category, minCapacity);
    }

    /**
     * @description Returns occupied Confirmed time intervals for a workspace on a target date.
     *              Exposes timestamps only with zero guest PII.
     * @param spaceId Target Booking_Space__c record Id.
     * @param bookingDateIso Date string in YYYY-MM-DD format.
     * @return List of occupied time windows.
     */
    @AuraEnabled
    public static List<BookSpaceService.BookedSlotDTO> getBookedSlots(Id spaceId, String bookingDateIso) {
        return BookSpaceService.getBookedSlots(spaceId, bookingDateIso);
    }

    /**
     * @description Validates a promo code server-side for live UI pricing previews.
     * @param promoCode Candidate promo code string.
     * @return PromoValidationResult indicating validity and discount percentage.
     */
    @AuraEnabled
    public static BookSpaceService.PromoValidationResult validatePromoCode(String promoCode) {
        return BookSpaceService.validatePromoCode(promoCode);
    }

    /**
     * @description Validates inputs, checks slot availability atomically, computes pricing server-side,
     *              and persists a new Space_Reservation__c record.
     * @param input ReservationInput payload from the booking modal.
     * @return Confirmation DTO including generated Booking Code and Access PIN.
     */
    @AuraEnabled
    public static BookSpaceService.ReservationDTO createReservation(ReservationInput input) {
        if (input == null) {
            AuraHandledException ex = new AuraHandledException('Reservation details are required.');
            ex.setMessage('Reservation details are required.');
            throw ex;
        }
        BookSpaceService.CreateReservationRequest request = new BookSpaceService.CreateReservationRequest();
        request.spaceId = input.spaceId;
        request.guestName = input.guestName;
        request.guestEmail = input.guestEmail;
        request.startTime = input.startTime;
        request.endTime = input.endTime;
        request.promoCode = input.promoCode;
        request.currencyUsed = input.currencyUsed;
        return BookSpaceService.createReservation(request);
    }

    /**
     * @description Looks up a reservation when both Booking Code and Access PIN match.
     * @param bookingCode Reservation Booking Code (BK-XXXXXX).
     * @param accessPin Six-digit Access PIN.
     * @return ReservationDTO summary.
     */
    @AuraEnabled
    public static BookSpaceService.ReservationDTO lookupReservation(String bookingCode, String accessPin) {
        return BookSpaceService.lookupReservation(bookingCode, accessPin);
    }

    /**
     * @description Cancels a confirmed reservation after verifying both Booking Code and Access PIN.
     * @param bookingCode Reservation Booking Code (BK-XXXXXX).
     * @param accessPin Six-digit Access PIN.
     * @return Updated ReservationDTO with Cancelled status.
     */
    @AuraEnabled
    public static BookSpaceService.ReservationDTO cancelReservation(String bookingCode, String accessPin) {
        return BookSpaceService.cancelReservation(bookingCode, accessPin);
    }
}
