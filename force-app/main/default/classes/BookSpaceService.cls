/**
 * @description Domain service for BookSpace workspace catalog, live foreign exchange rates,
 *              slot availability queries, server-side reservation pricing, and guest self-service.
 */
public with sharing class BookSpaceService {
    private static final String FRANKFURTER_ENDPOINT = 'https://api.frankfurter.app/latest?from=USD&to=IDR,SGD';
    private static final Integer HTTP_TIMEOUT_MS = 10000;
    private static final Decimal FALLBACK_IDR_RATE = 15850.00;
    private static final Decimal FALLBACK_SGD_RATE = 1.34;
    private static final Long ONE_HOUR_MS = 3600000L;
    private static final Integer MAX_BOOKING_HOURS = 24;
    private static final String BOOKING_CODE_CHARSET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    private static final Pattern EMAIL_PATTERN = Pattern.compile(
        '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$'
    );
    private static final Set<String> SUPPORTED_CURRENCIES = new Set<String>{ 'USD', 'IDR', 'SGD' };

    /**
     * @description Aggregated catalog and live FX payload returned to the LWC storefront.
     */
    public class CatalogResponse {
        @AuraEnabled public List<SpaceDTO> spaces { get; set; }
        @AuraEnabled public FxRateInfo fxInfo { get; set; }
        @AuraEnabled public List<String> availableCategories { get; set; }
    }

    /**
     * @description Sanitized workspace catalog item DTO.
     */
    public class SpaceDTO {
        @AuraEnabled public Id id { get; set; }
        @AuraEnabled public String name { get; set; }
        @AuraEnabled public String spaceCode { get; set; }
        @AuraEnabled public String category { get; set; }
        @AuraEnabled public Integer capacity { get; set; }
        @AuraEnabled public Decimal hourlyRateUsd { get; set; }
        @AuraEnabled public List<String> amenities { get; set; }
        @AuraEnabled public String floorLabel { get; set; }
    }

    /**
     * @description Live or fallback foreign exchange rate bundle anchored in USD.
     */
    public class FxRateInfo {
        @AuraEnabled public String baseCurrency { get; set; }
        @AuraEnabled public Decimal usdRate { get; set; }
        @AuraEnabled public Decimal idrRate { get; set; }
        @AuraEnabled public Decimal sgdRate { get; set; }
        @AuraEnabled public Boolean isLive { get; set; }
        @AuraEnabled public String sourceLabel { get; set; }
        @AuraEnabled public String rateDate { get; set; }
        @AuraEnabled public String fetchedAtIso { get; set; }
    }

    /**
     * @description Anonymized occupied time window containing zero guest PII.
     */
    public class BookedSlotDTO {
        @AuraEnabled public String startTime { get; set; }
        @AuraEnabled public String endTime { get; set; }
    }

    /**
     * @description Result returned when validating a promo code on the server.
     */
    public class PromoValidationResult {
        @AuraEnabled public Boolean isValid { get; set; }
        @AuraEnabled public String code { get; set; }
        @AuraEnabled public Decimal discountPercent { get; set; }
        @AuraEnabled public String message { get; set; }
    }

    /**
     * @description Service request payload for creating a reservation.
     */
    public class CreateReservationRequest {
        public Id spaceId { get; set; }
        public String guestName { get; set; }
        public String guestEmail { get; set; }
        public String startTime { get; set; }
        public String endTime { get; set; }
        public String promoCode { get; set; }
        public String currencyUsed { get; set; }
    }

    /**
     * @description Confirmation and lookup DTO for a reservation record.
     */
    public class ReservationDTO {
        @AuraEnabled public Id id { get; set; }
        @AuraEnabled public String reservationNumber { get; set; }
        @AuraEnabled public String bookingCode { get; set; }
        @AuraEnabled public String accessPin { get; set; }
        @AuraEnabled public Id spaceId { get; set; }
        @AuraEnabled public String spaceName { get; set; }
        @AuraEnabled public String spaceCategory { get; set; }
        @AuraEnabled public String floorLabel { get; set; }
        @AuraEnabled public String guestName { get; set; }
        @AuraEnabled public String guestEmail { get; set; }
        @AuraEnabled public String startTime { get; set; }
        @AuraEnabled public String endTime { get; set; }
        @AuraEnabled public Decimal hours { get; set; }
        @AuraEnabled public Decimal hourlyRateUsd { get; set; }
        @AuraEnabled public Decimal subtotalUsd { get; set; }
        @AuraEnabled public Decimal discountPercent { get; set; }
        @AuraEnabled public Decimal discountUsd { get; set; }
        @AuraEnabled public Decimal totalUsd { get; set; }
        @AuraEnabled public String promoCode { get; set; }
        @AuraEnabled public String currencyUsed { get; set; }
        @AuraEnabled public String status { get; set; }
    }

    /**
     * @description Fetches live FX rates (with fallback), auto-seeds initial data if empty,
     *              and returns filtered active workspaces.
     *              Note: The HTTP callout runs strictly before any seeding DML to comply with
     *              Salesforce transaction callout ordering rules.
     * @param category Optional workspace category filter ('All' or blank returns all).
     * @param minCapacity Optional minimum seating capacity filter.
     * @return CatalogResponse containing workspaces and FX metadata.
     */
    public static CatalogResponse getCatalogAndRates(String category, Integer minCapacity) {
        FxRateInfo fxInfo = fetchExchangeRates();

        SystemDataAccess dataAccess = new SystemDataAccess();
        dataAccess.ensureSeedData();

        assertReadable(Booking_Space__c.SObjectType, 'Booking spaces are not accessible.');

        String normalizedCategory = String.isBlank(category) ? null : category.trim();
        Integer capacityThreshold = (minCapacity != null && minCapacity > 0) ? minCapacity : 0;

        List<Booking_Space__c> spaces = dataAccess.queryActiveSpaces(normalizedCategory, capacityThreshold);
        List<SObject> sanitizedSpaces = Security.stripInaccessible(AccessType.READABLE, spaces).getRecords();

        List<SpaceDTO> spaceDtos = new List<SpaceDTO>();
        for (SObject record : sanitizedSpaces) {
            Booking_Space__c space = (Booking_Space__c) record;
            spaceDtos.add(toSpaceDTO(space));
        }

        CatalogResponse response = new CatalogResponse();
        response.spaces = spaceDtos;
        response.fxInfo = fxInfo;
        response.availableCategories = new List<String>{ 'Meeting Room', 'Private Office', 'Event Hall' };
        return response;
    }

    /**
     * @description Returns only occupied start/end timestamps for Confirmed reservations
     *              overlapping the requested calendar date window. Never exposes guest PII.
     * @param spaceId Target Booking_Space__c record Id.
     * @param bookingDateIso Date string in YYYY-MM-DD (or ISO-8601) format.
     * @return List of anonymized BookedSlotDTO windows.
     */
    public static List<BookedSlotDTO> getBookedSlots(Id spaceId, String bookingDateIso) {
        if (spaceId == null) {
            throw buildAuraException('Workspace ID is required to check availability.');
        }
        Date targetDate = parseBookingDate(bookingDateIso);

        assertReadable(Space_Reservation__c.SObjectType, 'Reservation schedule is not accessible.');

        // Widen the UTC query window by +/- 1 day so all client timezone offsets on targetDate are covered.
        Datetime windowStart = Datetime.newInstanceGmt(targetDate.addDays(-1), Time.newInstance(0, 0, 0, 0));
        Datetime windowEnd = Datetime.newInstanceGmt(targetDate.addDays(2), Time.newInstance(0, 0, 0, 0));

        SystemDataAccess dataAccess = new SystemDataAccess();
        List<Space_Reservation__c> overlapping = dataAccess.queryConfirmedSlotTimes(spaceId, windowStart, windowEnd);

        List<BookedSlotDTO> slots = new List<BookedSlotDTO>();
        for (Space_Reservation__c res : overlapping) {
            BookedSlotDTO dto = new BookedSlotDTO();
            dto.startTime = formatIsoUtc(res.Start_Time__c);
            dto.endTime = formatIsoUtc(res.End_Time__c);
            slots.add(dto);
        }
        return slots;
    }

    /**
     * @description Validates a promotional code against active Promo_Rule__c records.
     * @param promoCode Candidate promo code entered by the guest.
     * @return PromoValidationResult with discount percent when valid.
     */
    public static PromoValidationResult validatePromoCode(String promoCode) {
        PromoValidationResult result = new PromoValidationResult();
        String normalized = promoCode == null ? '' : promoCode.trim().toUpperCase();
        result.code = normalized;

        if (String.isBlank(normalized)) {
            result.isValid = false;
            result.discountPercent = 0;
            result.message = 'Enter a promo code to apply a discount.';
            return result;
        }

        assertReadable(Promo_Rule__c.SObjectType, 'Promotional rules are not accessible.');

        SystemDataAccess dataAccess = new SystemDataAccess();
        Promo_Rule__c rule = dataAccess.findActivePromoRule(normalized);
        if (rule == null || rule.Discount_Percent__c == null || rule.Discount_Percent__c <= 0) {
            result.isValid = false;
            result.discountPercent = 0;
            result.message = 'Promo code "' + normalized + '" is invalid or inactive.';
            return result;
        }

        result.isValid = true;
        result.code = rule.Code__c;
        result.discountPercent = rule.Discount_Percent__c.setScale(2, RoundingMode.HALF_UP);
        result.message = result.code + ' applied (' + result.discountPercent.stripTrailingZeros().toPlainString() + '% off).';
        return result;
    }

    /**
     * @description Validates inputs, checks for overlapping confirmed bookings atomically,
     *              computes pricing exclusively on the server, and persists the reservation.
     * @param req Validated creation request parameters.
     * @return ReservationDTO with generated Booking Code and Access PIN.
     */
    public static ReservationDTO createReservation(CreateReservationRequest req) {
        if (req == null) {
            throw buildAuraException('Reservation details are required.');
        }

        assertReadable(Booking_Space__c.SObjectType, 'Booking spaces are not accessible.');
        assertReadable(Promo_Rule__c.SObjectType, 'Promotional rules are not accessible.');
        assertCreateable(Space_Reservation__c.SObjectType, 'You do not have permission to create reservations.');

        if (req.spaceId == null) {
            throw buildAuraException('Please select a workspace before booking.');
        }

        String guestName = req.guestName == null ? '' : req.guestName.trim();
        if (String.isBlank(guestName)) {
            throw buildAuraException('Guest full name is required.');
        }
        if (guestName.length() > 100) {
            throw buildAuraException('Guest name cannot exceed 100 characters.');
        }

        String guestEmail = req.guestEmail == null ? '' : req.guestEmail.trim();
        if (String.isBlank(guestEmail) || !EMAIL_PATTERN.matcher(guestEmail).matches()) {
            throw buildAuraException('Please provide a valid email address.');
        }

        Datetime startDt = parseIsoDatetime(req.startTime, 'Start time');
        Datetime endDt = parseIsoDatetime(req.endTime, 'End time');

        if (endDt <= startDt) {
            throw buildAuraException('End time must be after start time.');
        }

        Long durationMs = endDt.getTime() - startDt.getTime();
        if (durationMs < ONE_HOUR_MS) {
            throw buildAuraException('Minimum reservation duration is 1 hour.');
        }

        Decimal hours = Decimal.valueOf(durationMs).divide(Decimal.valueOf(ONE_HOUR_MS), 2, RoundingMode.HALF_UP);
        if (hours > MAX_BOOKING_HOURS) {
            throw buildAuraException('Reservations cannot exceed 24 hours in a single booking.');
        }

        if (startDt < System.now()) {
            throw buildAuraException('Reservations cannot be scheduled in the past.');
        }

        String currencyCode = String.isBlank(req.currencyUsed) ? 'USD' : req.currencyUsed.trim().toUpperCase();
        if (!SUPPORTED_CURRENCIES.contains(currencyCode)) {
            currencyCode = 'USD';
        }

        SystemDataAccess dataAccess = new SystemDataAccess();
        // Lock the workspace row so concurrent booking attempts serialize cleanly.
        Booking_Space__c space = dataAccess.lockActiveSpace(req.spaceId);
        if (space == null) {
            throw buildAuraException('The selected workspace is unavailable or inactive.');
        }

        Boolean hasConflict = dataAccess.hasOverlappingConfirmedReservation(space.Id, startDt, endDt);
        if (hasConflict) {
            throw buildAuraException('This workspace is already booked for part or all of the selected time window.');
        }

        Decimal hourlyRateUsd = space.Hourly_Rate_USD__c == null ? 0 : space.Hourly_Rate_USD__c;
        Decimal subtotalUsd = (hourlyRateUsd * hours).setScale(2, RoundingMode.HALF_UP);
        Decimal discountPercent = 0;
        String appliedPromoCode = null;

        if (!String.isBlank(req.promoCode)) {
            String normalizedPromo = req.promoCode.trim().toUpperCase();
            Promo_Rule__c promoRule = dataAccess.findActivePromoRule(normalizedPromo);
            if (promoRule == null || promoRule.Discount_Percent__c == null || promoRule.Discount_Percent__c <= 0) {
                throw buildAuraException('Promo code "' + normalizedPromo + '" is invalid or inactive.');
            }
            discountPercent = promoRule.Discount_Percent__c;
            appliedPromoCode = promoRule.Code__c;
        }

        Decimal discountUsd = (subtotalUsd * discountPercent).divide(100, 2, RoundingMode.HALF_UP);
        Decimal totalUsd = (subtotalUsd - discountUsd).setScale(2, RoundingMode.HALF_UP);
        if (totalUsd < 0) {
            totalUsd = 0;
        }

        String bookingCode = dataAccess.generateUniqueBookingCode();
        String accessPin = generateSixDigitPin();

        Space_Reservation__c reservation = new Space_Reservation__c(
            Space__c = space.Id,
            Booking_Code__c = bookingCode,
            Access_Pin__c = accessPin,
            Guest_Name__c = guestName,
            Guest_Email__c = guestEmail,
            Start_Time__c = startDt,
            End_Time__c = endDt,
            Promo_Code__c = appliedPromoCode,
            Total_USD__c = totalUsd,
            Currency_Used__c = currencyCode,
            Status__c = 'Confirmed'
        );

        SObjectAccessDecision decision = Security.stripInaccessible(
            AccessType.CREATABLE,
            new List<Space_Reservation__c>{ reservation }
        );
        Space_Reservation__c sanitizedInsert = (Space_Reservation__c) decision.getRecords()[0];
        Space_Reservation__c created = dataAccess.insertAndFetchReservation(sanitizedInsert);
        return toReservationDTO(created, hours, hourlyRateUsd, subtotalUsd, discountPercent, discountUsd);
    }

    /**
     * @description Retrieves a reservation only when both Booking Code and Access PIN match.
     * @param bookingCode Unique booking code (BK-XXXXXX).
     * @param accessPin Six-digit numeric access PIN.
     * @return ReservationDTO with full reservation summary.
     */
    public static ReservationDTO lookupReservation(String bookingCode, String accessPin) {
        Space_Reservation__c reservation = findVerifiedReservation(bookingCode, accessPin);
        return toReservationDTOFromRecord(reservation);
    }

    /**
     * @description Cancels a confirmed reservation after verifying both Booking Code and Access PIN.
     * @param bookingCode Unique booking code (BK-XXXXXX).
     * @param accessPin Six-digit numeric access PIN.
     * @return Updated ReservationDTO reflecting Cancelled status.
     */
    public static ReservationDTO cancelReservation(String bookingCode, String accessPin) {
        Space_Reservation__c reservation = findVerifiedReservation(bookingCode, accessPin);
        if (reservation.Status__c == 'Cancelled') {
            throw buildAuraException('This reservation has already been cancelled.');
        }

        SystemDataAccess dataAccess = new SystemDataAccess();
        Space_Reservation__c updated = dataAccess.markReservationCancelled(reservation.Id);
        return toReservationDTOFromRecord(updated);
    }

    private static Space_Reservation__c findVerifiedReservation(String bookingCode, String accessPin) {
        assertReadable(Space_Reservation__c.SObjectType, 'Reservations are not accessible.');

        String normalizedCode = bookingCode == null ? '' : bookingCode.trim().toUpperCase();
        String trimmedPin = accessPin == null ? '' : accessPin.trim();

        if (String.isBlank(normalizedCode) || String.isBlank(trimmedPin)) {
            throw buildAuraException('Both Booking Code and Access PIN are required.');
        }

        SystemDataAccess dataAccess = new SystemDataAccess();
        Space_Reservation__c reservation = dataAccess.queryReservationByCredentials(normalizedCode, trimmedPin);
        if (reservation == null) {
            throw buildAuraException('No reservation found matching that Booking Code and Access PIN.');
        }
        return reservation;
    }

    private static FxRateInfo fetchExchangeRates() {
        FxRateInfo info = new FxRateInfo();
        info.baseCurrency = 'USD';
        info.usdRate = 1.00;
        info.idrRate = FALLBACK_IDR_RATE;
        info.sgdRate = FALLBACK_SGD_RATE;
        info.isLive = false;
        info.sourceLabel = 'Fallback Reference Rates';
        info.rateDate = String.valueOf(Date.today());
        info.fetchedAtIso = formatIsoUtc(System.now());

        try {
            HttpResponse response = sendGetWithRedirects(FRANKFURTER_ENDPOINT, 2);

            if (response != null && response.getStatusCode() == 200 && !String.isBlank(response.getBody())) {
                Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(response.getBody());
                if (payload != null && payload.containsKey('rates')) {
                    Map<String, Object> rates = (Map<String, Object>) payload.get('rates');
                    Decimal parsedIdr = parsePositiveDecimal(rates != null ? rates.get('IDR') : null);
                    Decimal parsedSgd = parsePositiveDecimal(rates != null ? rates.get('SGD') : null);
                    if (parsedIdr != null && parsedSgd != null) {
                        info.idrRate = parsedIdr;
                        info.sgdRate = parsedSgd;
                        info.isLive = true;
                        info.sourceLabel = 'Frankfurter Live FX';
                        if (payload.get('date') != null) {
                            info.rateDate = String.valueOf(payload.get('date'));
                        }
                    }
                }
            }
        } catch (Exception ex) {
            // Fall back silently to reference rates so public catalog browsing remains uninterrupted.
            info.isLive = false;
        }

        return info;
    }

    private static HttpResponse sendGetWithRedirects(String endpoint, Integer maxRedirects) {
        String currentUrl = endpoint;
        Http http = new Http();
        for (Integer hop = 0; hop <= maxRedirects; hop++) {
            HttpRequest request = new HttpRequest();
            request.setEndpoint(currentUrl);
            request.setMethod('GET');
            request.setTimeout(HTTP_TIMEOUT_MS);

            HttpResponse response = http.send(request);
            if (response == null) {
                return null;
            }
            Integer status = response.getStatusCode();
            if (status == 301 || status == 302 || status == 307 || status == 308) {
                String location = response.getHeader('Location');
                if (String.isBlank(location) || hop == maxRedirects) {
                    return response;
                }
                currentUrl = location.trim();
                continue;
            }
            return response;
        }
        return null;
    }

    private static Decimal parsePositiveDecimal(Object rawValue) {
        if (rawValue == null) {
            return null;
        }
        Decimal parsed = Decimal.valueOf(String.valueOf(rawValue));
        return parsed > 0 ? parsed : null;
    }

    private static Date parseBookingDate(String bookingDateIso) {
        if (String.isBlank(bookingDateIso)) {
            throw buildAuraException('Booking date is required.');
        }
        String trimmed = bookingDateIso.trim();
        String datePart = trimmed.length() >= 10 ? trimmed.substring(0, 10) : trimmed;
        try {
            return Date.valueOf(datePart);
        } catch (Exception ex) {
            throw buildAuraException('Invalid booking date format. Expected YYYY-MM-DD.');
        }
    }

    private static Datetime parseIsoDatetime(String isoValue, String fieldLabel) {
        if (String.isBlank(isoValue)) {
            throw buildAuraException(fieldLabel + ' is required.');
        }
        try {
            return (Datetime) JSON.deserialize('"' + isoValue.trim() + '"', Datetime.class);
        } catch (Exception ex) {
            throw buildAuraException(fieldLabel + ' must be a valid ISO-8601 timestamp.');
        }
    }

    private static String formatIsoUtc(Datetime dt) {
        return dt == null ? null : dt.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
    }

    private static String generateSixDigitPin() {
        Integer raw = Math.abs(Crypto.getRandomInteger());
        Integer pinValue = Math.mod(raw, 900000) + 100000;
        return String.valueOf(pinValue);
    }

    private static SpaceDTO toSpaceDTO(Booking_Space__c space) {
        SpaceDTO dto = new SpaceDTO();
        dto.id = space.Id;
        dto.name = space.Name;
        dto.spaceCode = space.Space_Code__c;
        dto.category = space.Category__c;
        dto.capacity = space.Capacity__c == null ? 0 : Integer.valueOf(space.Capacity__c);
        dto.hourlyRateUsd = space.Hourly_Rate_USD__c == null ? 0 : space.Hourly_Rate_USD__c;
        dto.floorLabel = space.Floor_Label__c;
        dto.amenities = parseAmenities(space.Amenities__c);
        return dto;
    }

    private static List<String> parseAmenities(String amenitiesCsv) {
        List<String> tags = new List<String>();
        if (String.isBlank(amenitiesCsv)) {
            return tags;
        }
        for (String item : amenitiesCsv.split(',')) {
            String trimmed = item.trim();
            if (!String.isBlank(trimmed)) {
                tags.add(trimmed);
            }
        }
        return tags;
    }

    private static ReservationDTO toReservationDTOFromRecord(Space_Reservation__c res) {
        Decimal hours = 0;
        if (res.Start_Time__c != null && res.End_Time__c != null) {
            Long ms = res.End_Time__c.getTime() - res.Start_Time__c.getTime();
            hours = Decimal.valueOf(ms).divide(Decimal.valueOf(ONE_HOUR_MS), 2, RoundingMode.HALF_UP);
        }
        Decimal rateUsd = (res.Space__r != null && res.Space__r.Hourly_Rate_USD__c != null)
            ? res.Space__r.Hourly_Rate_USD__c
            : 0;
        Decimal subtotalUsd = (rateUsd * hours).setScale(2, RoundingMode.HALF_UP);
        Decimal totalUsd = res.Total_USD__c == null ? subtotalUsd : res.Total_USD__c.setScale(2, RoundingMode.HALF_UP);
        Decimal discountUsd = subtotalUsd > totalUsd
            ? (subtotalUsd - totalUsd).setScale(2, RoundingMode.HALF_UP)
            : 0;
        Decimal discountPercent = (subtotalUsd > 0 && discountUsd > 0)
            ? (discountUsd * 100).divide(subtotalUsd, 2, RoundingMode.HALF_UP)
            : 0;
        return toReservationDTO(res, hours, rateUsd, subtotalUsd, discountPercent, discountUsd);
    }

    private static ReservationDTO toReservationDTO(
        Space_Reservation__c res,
        Decimal hours,
        Decimal hourlyRateUsd,
        Decimal subtotalUsd,
        Decimal discountPercent,
        Decimal discountUsd
    ) {
        ReservationDTO dto = new ReservationDTO();
        dto.id = res.Id;
        dto.reservationNumber = res.Name;
        dto.bookingCode = res.Booking_Code__c;
        dto.accessPin = res.Access_Pin__c;
        dto.spaceId = res.Space__c;
        dto.spaceName = res.Space__r != null ? res.Space__r.Name : null;
        dto.spaceCategory = res.Space__r != null ? res.Space__r.Category__c : null;
        dto.floorLabel = res.Space__r != null ? res.Space__r.Floor_Label__c : null;
        dto.guestName = res.Guest_Name__c;
        dto.guestEmail = res.Guest_Email__c;
        dto.startTime = formatIsoUtc(res.Start_Time__c);
        dto.endTime = formatIsoUtc(res.End_Time__c);
        dto.hours = hours;
        dto.hourlyRateUsd = hourlyRateUsd;
        dto.subtotalUsd = subtotalUsd;
        dto.discountPercent = discountPercent;
        dto.discountUsd = discountUsd;
        dto.totalUsd = res.Total_USD__c;
        dto.promoCode = res.Promo_Code__c;
        dto.currencyUsed = res.Currency_Used__c;
        dto.status = res.Status__c;
        return dto;
    }

    private static void assertReadable(Schema.SObjectType sObjectType, String errorMessage) {
        if (!sObjectType.getDescribe().isAccessible()) {
            throw buildAuraException(errorMessage);
        }
    }

    private static void assertCreateable(Schema.SObjectType sObjectType, String errorMessage) {
        if (!sObjectType.getDescribe().isCreateable()) {
            throw buildAuraException(errorMessage);
        }
    }

    private static AuraHandledException buildAuraException(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }

    /**
     * @description Controlled system-mode data access layer for Experience Cloud Guest User flows
     *              (initial demo seeding, zero-PII slot availability checks, atomic room locking,
     *              and PIN-verified lookup/cancellation where Guest Users lack Edit permissions).
     */
    private without sharing class SystemDataAccess {
        public void ensureSeedData() {
            if ([SELECT COUNT() FROM Booking_Space__c] > 0) {
                return;
            }

            List<Booking_Space__c> seedSpaces = new List<Booking_Space__c>{
                new Booking_Space__c(
                    Name = 'Orion Boardroom',
                    Space_Code__c = 'WS-MR-01',
                    Category__c = 'Meeting Room',
                    Capacity__c = 12,
                    Hourly_Rate_USD__c = 65.00,
                    Floor_Label__c = 'Level 14 • North Wing',
                    Amenities__c = '4K Display, Fiber Wi-Fi, Whiteboard, Espresso, Video Bar',
                    Is_Active__c = true
                ),
                new Booking_Space__c(
                    Name = 'Kestrel Studio',
                    Space_Code__c = 'WS-MR-02',
                    Category__c = 'Meeting Room',
                    Capacity__c = 6,
                    Hourly_Rate_USD__c = 42.00,
                    Floor_Label__c = 'Level 08 • East Wing',
                    Amenities__c = '4K Display, Fiber Wi-Fi, Acoustic Glass, Whiteboard',
                    Is_Active__c = true
                ),
                new Booking_Space__c(
                    Name = 'Atelier Focus Suite',
                    Space_Code__c = 'WS-PO-01',
                    Category__c = 'Private Office',
                    Capacity__c = 4,
                    Hourly_Rate_USD__c = 35.00,
                    Floor_Label__c = 'Level 11 • West Wing',
                    Amenities__c = 'Fiber Wi-Fi, Dual Monitors, Standing Desk, Espresso',
                    Is_Active__c = true
                ),
                new Booking_Space__c(
                    Name = 'Solstice Executive Suite',
                    Space_Code__c = 'WS-PO-02',
                    Category__c = 'Private Office',
                    Capacity__c = 8,
                    Hourly_Rate_USD__c = 58.00,
                    Floor_Label__c = 'Level 16 • Sky Atrium',
                    Amenities__c = 'Fiber Wi-Fi, Private Lounge, 4K Display, Espresso',
                    Is_Active__c = true
                ),
                new Booking_Space__c(
                    Name = 'Meridian Townhall',
                    Space_Code__c = 'WS-EH-01',
                    Category__c = 'Event Hall',
                    Capacity__c = 60,
                    Hourly_Rate_USD__c = 240.00,
                    Floor_Label__c = 'Level 02 • Mezzanine',
                    Amenities__c = 'Stage Audio, Dual Projectors, Fiber Wi-Fi, Catering Prep',
                    Is_Active__c = true
                ),
                new Booking_Space__c(
                    Name = 'Harbor Innovation Loft',
                    Space_Code__c = 'WS-EH-02',
                    Category__c = 'Event Hall',
                    Capacity__c = 32,
                    Hourly_Rate_USD__c = 155.00,
                    Floor_Label__c = 'Level 05 • South Terrace',
                    Amenities__c = '4K Video Wall, Fiber Wi-Fi, Wireless Mics, Espresso',
                    Is_Active__c = true
                )
            };
            insert seedSpaces;

            if ([SELECT COUNT() FROM Promo_Rule__c WHERE Code__c = 'LAUNCH20'] == 0) {
                insert new Promo_Rule__c(
                    Name = 'Launch Promotion 20%',
                    Code__c = 'LAUNCH20',
                    Discount_Percent__c = 20.00,
                    Is_Active__c = true
                );
            }

            Datetime nowUtc = System.now();
            Datetime slotOneStart = Datetime.newInstanceGmt(
                nowUtc.dateGmt(),
                Time.newInstance(10, 0, 0, 0)
            );
            Datetime slotOneEnd = slotOneStart.addHours(2);

            Datetime roundedCurrentHour = Datetime.newInstanceGmt(
                nowUtc.dateGmt(),
                Time.newInstance(nowUtc.hourGmt(), 0, 0, 0)
            );
            Datetime slotTwoStart = roundedCurrentHour.addHours(2);
            Datetime slotTwoEnd = slotTwoStart.addHours(2);

            List<Space_Reservation__c> sampleReservations = new List<Space_Reservation__c>{
                new Space_Reservation__c(
                    Space__c = seedSpaces[0].Id,
                    Booking_Code__c = 'BK-DEMO01',
                    Access_Pin__c = '482910',
                    Guest_Name__c = 'Sample Team Standup',
                    Guest_Email__c = 'bookings-demo@example.com',
                    Start_Time__c = slotOneStart,
                    End_Time__c = slotOneEnd,
                    Total_USD__c = 130.00,
                    Currency_Used__c = 'USD',
                    Status__c = 'Confirmed'
                ),
                new Space_Reservation__c(
                    Space__c = seedSpaces[1].Id,
                    Booking_Code__c = 'BK-DEMO02',
                    Access_Pin__c = '739204',
                    Guest_Name__c = 'Sample Design Review',
                    Guest_Email__c = 'design-demo@example.com',
                    Start_Time__c = slotTwoStart,
                    End_Time__c = slotTwoEnd,
                    Total_USD__c = 84.00,
                    Currency_Used__c = 'USD',
                    Status__c = 'Confirmed'
                )
            };
            insert sampleReservations;
        }

        public List<Booking_Space__c> queryActiveSpaces(String category, Integer minCapacity) {
            if (!String.isBlank(category) && category != 'All') {
                return [
                    SELECT
                        Id,
                        Name,
                        Space_Code__c,
                        Category__c,
                        Capacity__c,
                        Hourly_Rate_USD__c,
                        Amenities__c,
                        Floor_Label__c
                    FROM Booking_Space__c
                    WHERE Is_Active__c = true AND Category__c = :category AND Capacity__c >= :minCapacity
                    ORDER BY Hourly_Rate_USD__c ASC, Name ASC
                ];
            }
            return [
                SELECT
                    Id,
                    Name,
                    Space_Code__c,
                    Category__c,
                    Capacity__c,
                    Hourly_Rate_USD__c,
                    Amenities__c,
                    Floor_Label__c
                FROM Booking_Space__c
                WHERE Is_Active__c = true AND Capacity__c >= :minCapacity
                ORDER BY Hourly_Rate_USD__c ASC, Name ASC
            ];
        }

        public List<Space_Reservation__c> queryConfirmedSlotTimes(
            Id spaceId,
            Datetime windowStart,
            Datetime windowEnd
        ) {
            return [
                SELECT Start_Time__c, End_Time__c
                FROM Space_Reservation__c
                WHERE
                    Space__c = :spaceId
                    AND Status__c = 'Confirmed'
                    AND Start_Time__c < :windowEnd
                    AND End_Time__c > :windowStart
                ORDER BY Start_Time__c ASC
            ];
        }

        public Promo_Rule__c findActivePromoRule(String codeUpper) {
            List<Promo_Rule__c> rules = [
                SELECT Id, Code__c, Discount_Percent__c
                FROM Promo_Rule__c
                WHERE Code__c = :codeUpper AND Is_Active__c = true
                LIMIT 1
            ];
            return rules.isEmpty() ? null : rules[0];
        }

        public Booking_Space__c lockActiveSpace(Id spaceId) {
            List<Booking_Space__c> locked = [
                SELECT Id, Name, Category__c, Floor_Label__c, Hourly_Rate_USD__c
                FROM Booking_Space__c
                WHERE Id = :spaceId AND Is_Active__c = true
                LIMIT 1
                FOR UPDATE
            ];
            return locked.isEmpty() ? null : locked[0];
        }

        public Boolean hasOverlappingConfirmedReservation(Id spaceId, Datetime startDt, Datetime endDt) {
            List<Space_Reservation__c> conflicts = [
                SELECT Id
                FROM Space_Reservation__c
                WHERE
                    Space__c = :spaceId
                    AND Status__c = 'Confirmed'
                    AND Start_Time__c < :endDt
                    AND End_Time__c > :startDt
                LIMIT 1
            ];
            return !conflicts.isEmpty();
        }

        public String generateUniqueBookingCode() {
            for (Integer attempt = 0; attempt < 5; attempt++) {
                String candidate = 'BK-' + randomCodeSegment(6);
                Integer existingCount = [
                    SELECT COUNT()
                    FROM Space_Reservation__c
                    WHERE Booking_Code__c = :candidate
                ];
                if (existingCount == 0) {
                    return candidate;
                }
            }
            return 'BK-' + randomCodeSegment(8);
        }

        public Space_Reservation__c queryReservationById(Id reservationId) {
            return [
                SELECT
                    Id,
                    Name,
                    Booking_Code__c,
                    Access_Pin__c,
                    Space__c,
                    Space__r.Name,
                    Space__r.Category__c,
                    Space__r.Floor_Label__c,
                    Space__r.Hourly_Rate_USD__c,
                    Guest_Name__c,
                    Guest_Email__c,
                    Start_Time__c,
                    End_Time__c,
                    Promo_Code__c,
                    Total_USD__c,
                    Currency_Used__c,
                    Status__c
                FROM Space_Reservation__c
                WHERE Id = :reservationId
                LIMIT 1
            ];
        }

        public Space_Reservation__c queryReservationByCredentials(String bookingCode, String accessPin) {
            List<Space_Reservation__c> matches = [
                SELECT
                    Id,
                    Name,
                    Booking_Code__c,
                    Access_Pin__c,
                    Space__c,
                    Space__r.Name,
                    Space__r.Category__c,
                    Space__r.Floor_Label__c,
                    Space__r.Hourly_Rate_USD__c,
                    Guest_Name__c,
                    Guest_Email__c,
                    Start_Time__c,
                    End_Time__c,
                    Promo_Code__c,
                    Total_USD__c,
                    Currency_Used__c,
                    Status__c
                FROM Space_Reservation__c
                WHERE Booking_Code__c = :bookingCode AND Access_Pin__c = :accessPin
                LIMIT 1
            ];
            return matches.isEmpty() ? null : matches[0];
        }

        public Space_Reservation__c insertAndFetchReservation(Space_Reservation__c reservation) {
            insert reservation;
            return queryReservationById(reservation.Id);
        }

        public Space_Reservation__c markReservationCancelled(Id reservationId) {
            Space_Reservation__c recordToUpdate = new Space_Reservation__c(
                Id = reservationId,
                Status__c = 'Cancelled'
            );
            update recordToUpdate;
            return queryReservationById(reservationId);
        }

        private String randomCodeSegment(Integer length) {
            Integer charsetLen = BOOKING_CODE_CHARSET.length();
            String output = '';
            for (Integer i = 0; i < length; i++) {
                Integer index = Math.mod(Math.abs(Crypto.getRandomInteger()), charsetLen);
                output += BOOKING_CODE_CHARSET.substring(index, index + 1);
            }
            return output;
        }
    }
}
