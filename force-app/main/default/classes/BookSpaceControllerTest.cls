/**
 * @description Comprehensive unit and integration tests for BookSpaceController and BookSpaceService.
 */
@IsTest
private class BookSpaceControllerTest {
    /**
     * @description Mock HTTP callout returning a valid Frankfurter FX JSON response.
     */
    private class FrankfurterSuccessMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            Assert.isTrue(
                req.getEndpoint().contains('api.frankfurter.app/latest'),
                'Expected callout to Frankfurter FX endpoint.'
            );
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setHeader('Content-Type', 'application/json');
            res.setBody('{"amount":1.0,"base":"USD","date":"2026-11-30","rates":{"IDR":16125.5,"SGD":1.352}}');
            return res;
        }
    }

    /**
     * @description Mock HTTP callout simulating an HTTP 301 redirect followed by HTTP 200.
     */
    private class FrankfurterRedirectMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            if (req.getEndpoint().contains('api.frankfurter.app')) {
                res.setStatusCode(301);
                res.setHeader('Location', 'https://api.frankfurter.dev/v1/latest?from=USD&to=IDR,SGD');
                return res;
            }
            Assert.isTrue(
                req.getEndpoint().contains('api.frankfurter.dev'),
                'Expected redirected callout to Frankfurter v1 endpoint.'
            );
            res.setStatusCode(200);
            res.setHeader('Content-Type', 'application/json');
            res.setBody('{"amount":1.0,"base":"USD","date":"2026-12-01","rates":{"IDR":16200.0,"SGD":1.36}}');
            return res;
        }
    }

    /**
     * @description Mock HTTP callout simulating an upstream HTTP 503 failure.
     */
    private class FrankfurterErrorMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(503);
            res.setBody('Service Unavailable');
            return res;
        }
    }

    /**
     * @description Mock HTTP callout throwing a CalloutException to test network fallback.
     */
    private class FrankfurterExceptionMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            throw new CalloutException('Simulated network timeout');
        }
    }

    @IsTest
    static void testGetCatalogAndRatesAutoSeedsAndUsesLiveFx() {
        Test.setMock(HttpCalloutMock.class, new FrankfurterSuccessMock());

        Test.startTest();
        BookSpaceService.CatalogResponse catalog = BookSpaceController.getCatalogAndRates('All', 0);
        // Second call verifies auto-seeding is idempotent.
        BookSpaceService.CatalogResponse filtered = BookSpaceController.getCatalogAndRates('Meeting Room', 10);
        Test.stopTest();

        Assert.isNotNull(catalog, 'Catalog response should not be null.');
        Assert.areEqual(6, catalog.spaces.size(), 'Expected 6 auto-seeded workspaces.');
        Assert.isTrue(catalog.fxInfo.isLive, 'FX indicator should be live on HTTP 200.');
        Assert.areEqual(16125.5, catalog.fxInfo.idrRate, 'Expected mocked IDR rate.');
        Assert.areEqual(1.352, catalog.fxInfo.sgdRate, 'Expected mocked SGD rate.');
        Assert.areEqual('2026-11-30', catalog.fxInfo.rateDate, 'Expected mocked FX date.');

        Assert.areEqual(1, filtered.spaces.size(), 'Only Orion Boardroom has capacity >= 10 in Meeting Room.');
        Assert.areEqual('Orion Boardroom', filtered.spaces[0].name, 'Expected Orion Boardroom.');
        Assert.areEqual(1, [SELECT COUNT() FROM Promo_Rule__c WHERE Code__c = 'LAUNCH20'], 'Expected LAUNCH20 promo.');
        Assert.areEqual(2, [SELECT COUNT() FROM Space_Reservation__c], 'Expected 2 seeded sample reservations.');
    }

    @IsTest
    static void testGetCatalogAndRatesUsesFallbackWhenFxUnreachable() {
        Test.setMock(HttpCalloutMock.class, new FrankfurterErrorMock());

        Test.startTest();
        BookSpaceService.CatalogResponse errorCatalog = BookSpaceController.getCatalogAndRates(null, null);
        Test.setMock(HttpCalloutMock.class, new FrankfurterExceptionMock());
        BookSpaceService.CatalogResponse exceptionCatalog = BookSpaceController.getCatalogAndRates(null, null);
        Test.stopTest();

        Assert.isFalse(errorCatalog.fxInfo.isLive, 'FX indicator should fall back on HTTP 503.');
        Assert.isTrue(errorCatalog.fxInfo.idrRate > 0, 'Fallback IDR rate should be positive.');
        Assert.isTrue(errorCatalog.fxInfo.sgdRate > 0, 'Fallback SGD rate should be positive.');
        Assert.areEqual(6, errorCatalog.spaces.size(), 'Catalog should still return spaces during FX outage.');

        Assert.isFalse(exceptionCatalog.fxInfo.isLive, 'FX indicator should fall back on CalloutException.');
        Assert.areEqual('Fallback Reference Rates', exceptionCatalog.fxInfo.sourceLabel);
    }

    @IsTest
    static void testGetCatalogAndRatesFollowsRedirect() {
        Test.setMock(HttpCalloutMock.class, new FrankfurterRedirectMock());

        Test.startTest();
        BookSpaceService.CatalogResponse catalog = BookSpaceController.getCatalogAndRates('All', 0);
        Test.stopTest();

        Assert.isTrue(catalog.fxInfo.isLive, 'FX indicator should be live after following 301 redirect.');
        Assert.areEqual(16200.0, catalog.fxInfo.idrRate, 'Expected redirected IDR rate.');
        Assert.areEqual(1.36, catalog.fxInfo.sgdRate, 'Expected redirected SGD rate.');
    }

    @IsTest
    static void testGetBookedSlotsExposesNoGuestPii() {
        Test.setMock(HttpCalloutMock.class, new FrankfurterSuccessMock());
        BookSpaceService.CatalogResponse catalog = BookSpaceController.getCatalogAndRates('Meeting Room', 10);
        Id orionId = catalog.spaces[0].id;
        String todayIso = String.valueOf(Date.today());

        Test.startTest();
        List<BookSpaceService.BookedSlotDTO> slots = BookSpaceController.getBookedSlots(orionId, todayIso);
        Test.stopTest();

        Assert.isTrue(!slots.isEmpty(), 'Seeded sample reservation should produce at least one occupied slot.');
        String serialized = JSON.serialize(slots);
        Assert.isFalse(serialized.contains('Sample Team Standup'), 'Booked slots must not expose guest names.');
        Assert.isFalse(serialized.contains('bookings-demo@example.com'), 'Booked slots must not expose emails.');
        Assert.isFalse(serialized.contains('482910'), 'Booked slots must not expose Access PINs.');
        Assert.isFalse(serialized.contains('BK-DEMO01'), 'Booked slots must not expose Booking Codes.');
        Assert.isNotNull(slots[0].startTime, 'Booked slot startTime should be populated.');
        Assert.isNotNull(slots[0].endTime, 'Booked slot endTime should be populated.');
    }

    @IsTest
    static void testCreateReservationWithServerSidePromoAndOverlapRejection() {
        Test.setMock(HttpCalloutMock.class, new FrankfurterSuccessMock());
        BookSpaceService.CatalogResponse catalog = BookSpaceController.getCatalogAndRates('Meeting Room', 10);
        BookSpaceService.SpaceDTO orion = catalog.spaces[0];

        Datetime baseDay = Datetime.newInstanceGmt(Date.today().addDays(2), Time.newInstance(9, 0, 0, 0));
        String startIso = baseDay.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        String endIso = baseDay.addHours(3).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');

        BookSpaceController.ReservationInput input = new BookSpaceController.ReservationInput();
        input.spaceId = orion.id;
        input.guestName = '  Elena Vance  ';
        input.guestEmail = 'elena.vance@example.com';
        input.startTime = startIso;
        input.endTime = endIso;
        input.promoCode = 'launch20';
        input.currencyUsed = 'IDR';

        Test.startTest();
        BookSpaceService.PromoValidationResult promoOk = BookSpaceController.validatePromoCode('launch20');
        BookSpaceService.PromoValidationResult promoBad = BookSpaceController.validatePromoCode('NOPE99');
        BookSpaceService.ReservationDTO created = BookSpaceController.createReservation(input);

        // Attempt overlapping booking (10:00Z - 12:00Z overlaps 09:00Z - 12:00Z).
        BookSpaceController.ReservationInput overlapInput = new BookSpaceController.ReservationInput();
        overlapInput.spaceId = orion.id;
        overlapInput.guestName = 'Marcus Chen';
        overlapInput.guestEmail = 'marcus.chen@example.com';
        overlapInput.startTime = baseDay.addHours(1).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        overlapInput.endTime = baseDay.addHours(4).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        overlapInput.currencyUsed = 'USD';

        Boolean overlapRejected = false;
        try {
            BookSpaceController.createReservation(overlapInput);
            Assert.fail('Expected overlapping reservation to be rejected.');
        } catch (AuraHandledException ex) {
            overlapRejected = ex.getMessage().contains('already booked');
        }

        // Adjacent back-to-back slot (12:00Z - 14:00Z) should succeed cleanly.
        overlapInput.startTime = endIso;
        overlapInput.endTime = baseDay.addHours(5).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        BookSpaceService.ReservationDTO adjacent = BookSpaceController.createReservation(overlapInput);
        Test.stopTest();

        Assert.isTrue(promoOk.isValid, 'LAUNCH20 should validate as active.');
        Assert.areEqual(20.00, promoOk.discountPercent, 'LAUNCH20 should apply 20% discount.');
        Assert.isFalse(promoBad.isValid, 'Unknown promo code should fail validation.');

        // 3 hours * $65 = $195 subtotal; 20% off = $39 discount; total = $156.00.
        Assert.areEqual(3.00, created.hours, 'Expected 3 hours duration.');
        Assert.areEqual(195.00, created.subtotalUsd, 'Expected $195.00 subtotal.');
        Assert.areEqual(39.00, created.discountUsd, 'Expected $39.00 discount.');
        Assert.areEqual(156.00, created.totalUsd, 'Expected $156.00 server-computed total.');
        Assert.areEqual('LAUNCH20', created.promoCode, 'Expected normalized promo code.');
        Assert.areEqual('Confirmed', created.status, 'Expected Confirmed status.');
        Assert.isTrue(created.bookingCode.startsWith('BK-'), 'Expected BK- booking code prefix.');
        Assert.areEqual(6, created.accessPin.length(), 'Expected 6-digit Access PIN.');
        Assert.areEqual('Elena Vance', created.guestName, 'Expected trimmed guest name.');

        Assert.isTrue(overlapRejected, 'Double-booking should throw descriptive AuraHandledException.');
        Assert.areEqual('Confirmed', adjacent.status, 'Back-to-back adjacent booking should succeed.');
    }

    @IsTest
    static void testCreateReservationValidationGuards() {
        Test.setMock(HttpCalloutMock.class, new FrankfurterSuccessMock());
        BookSpaceService.CatalogResponse catalog = BookSpaceController.getCatalogAndRates('Private Office', 1);
        Id spaceId = catalog.spaces[0].id;
        Datetime futureStart = Datetime.now().addDays(3);

        Test.startTest();
        // 1. Invalid email
        BookSpaceController.ReservationInput badEmail = new BookSpaceController.ReservationInput();
        badEmail.spaceId = spaceId;
        badEmail.guestName = 'Alex Rivera';
        badEmail.guestEmail = 'not-an-email';
        badEmail.startTime = futureStart.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        badEmail.endTime = futureStart.addHours(1).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        assertThrowsReservationError(badEmail, 'valid email');

        // 2. Past booking time
        BookSpaceController.ReservationInput pastBooking = new BookSpaceController.ReservationInput();
        pastBooking.spaceId = spaceId;
        pastBooking.guestName = 'Alex Rivera';
        pastBooking.guestEmail = 'alex@example.com';
        pastBooking.startTime = Datetime.now().addHours(-3).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        pastBooking.endTime = Datetime.now().addHours(-1).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        assertThrowsReservationError(pastBooking, 'in the past');

        // 3. Less than 1 hour window
        BookSpaceController.ReservationInput shortBooking = new BookSpaceController.ReservationInput();
        shortBooking.spaceId = spaceId;
        shortBooking.guestName = 'Alex Rivera';
        shortBooking.guestEmail = 'alex@example.com';
        shortBooking.startTime = futureStart.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        shortBooking.endTime = futureStart.addMinutes(30).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        assertThrowsReservationError(shortBooking, 'Minimum reservation duration');

        // 4. Invalid promo code
        BookSpaceController.ReservationInput badPromo = new BookSpaceController.ReservationInput();
        badPromo.spaceId = spaceId;
        badPromo.guestName = 'Alex Rivera';
        badPromo.guestEmail = 'alex@example.com';
        badPromo.startTime = futureStart.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        badPromo.endTime = futureStart.addHours(2).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        badPromo.promoCode = 'INVALIDCODE';
        assertThrowsReservationError(badPromo, 'invalid or inactive');
        Test.stopTest();
    }

    @IsTest
    static void testLookupAndCancelReservationRequireMatchingCodeAndPin() {
        Test.setMock(HttpCalloutMock.class, new FrankfurterSuccessMock());
        BookSpaceService.CatalogResponse catalog = BookSpaceController.getCatalogAndRates('Event Hall', 20);
        Id hallId = catalog.spaces[0].id;

        Datetime startDt = Datetime.newInstanceGmt(Date.today().addDays(4), Time.newInstance(13, 0, 0, 0));
        BookSpaceController.ReservationInput input = new BookSpaceController.ReservationInput();
        input.spaceId = hallId;
        input.guestName = 'Priya Nair';
        input.guestEmail = 'priya.nair@example.com';
        input.startTime = startDt.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        input.endTime = startDt.addHours(2).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        input.currencyUsed = 'SGD';

        BookSpaceService.ReservationDTO created = BookSpaceController.createReservation(input);

        Test.startTest();
        // Wrong PIN should be denied.
        Boolean wrongPinDenied = false;
        try {
            BookSpaceController.lookupReservation(created.bookingCode, '000000');
            Assert.fail('Expected invalid PIN lookup to fail.');
        } catch (AuraHandledException ex) {
            wrongPinDenied = ex.getMessage().contains('No reservation found');
        }

        // Valid Code + PIN lookup should succeed.
        BookSpaceService.ReservationDTO found = BookSpaceController.lookupReservation(
            created.bookingCode.toLowerCase(),
            created.accessPin
        );

        // Wrong PIN cancel should be denied.
        Boolean wrongPinCancelDenied = false;
        try {
            BookSpaceController.cancelReservation(created.bookingCode, '999999');
            Assert.fail('Expected invalid PIN cancel to fail.');
        } catch (AuraHandledException ex) {
            wrongPinCancelDenied = ex.getMessage().contains('No reservation found');
        }

        // Valid Code + PIN cancel should mark Cancelled.
        BookSpaceService.ReservationDTO cancelled = BookSpaceController.cancelReservation(
            created.bookingCode,
            created.accessPin
        );

        // Cancelled slot should be bookable again.
        input.guestName = 'Jordan Blake';
        input.guestEmail = 'jordan.blake@example.com';
        BookSpaceService.ReservationDTO rebooked = BookSpaceController.createReservation(input);
        Test.stopTest();

        Assert.isTrue(wrongPinDenied, 'Lookup with wrong PIN must be rejected.');
        Assert.isTrue(wrongPinCancelDenied, 'Cancellation with wrong PIN must be rejected.');
        Assert.areEqual(created.bookingCode, found.bookingCode, 'Expected matching reservation on lookup.');
        Assert.areEqual('Confirmed', found.status, 'Expected Confirmed before cancellation.');
        Assert.areEqual('Cancelled', cancelled.status, 'Expected Cancelled status after cancelReservation.');
        Assert.areEqual('Confirmed', rebooked.status, 'Rebooking a cancelled slot should succeed.');
    }

    @IsTest
    static void testGuestUserCanBrowseBookLookupAndCancel() {
        List<PermissionSetAssignment> guestAssignments = [
            SELECT AssigneeId
            FROM PermissionSetAssignment
            WHERE
                PermissionSet.Name = 'BookSpace_Guest_Access'
                AND Assignee.UserType = 'Guest'
                AND Assignee.IsActive = true
            LIMIT 1
        ];
        if (guestAssignments.isEmpty()) {
            return;
        }

        User guestUser = new User(Id = guestAssignments[0].AssigneeId);
        Test.setMock(HttpCalloutMock.class, new FrankfurterSuccessMock());

        System.runAs(guestUser) {
            Test.startTest();
            BookSpaceService.CatalogResponse catalog = BookSpaceController.getCatalogAndRates('All', 0);
            Assert.isTrue(!catalog.spaces.isEmpty(), 'Guest user should see seeded workspaces.');

            Id targetSpaceId = catalog.spaces[0].id;
            List<BookSpaceService.BookedSlotDTO> slots = BookSpaceController.getBookedSlots(
                targetSpaceId,
                String.valueOf(Date.today())
            );
            Assert.isNotNull(slots, 'Guest user should be able to query anonymized booked slots.');

            Datetime startDt = Datetime.newInstanceGmt(Date.today().addDays(5), Time.newInstance(10, 0, 0, 0));
            BookSpaceController.ReservationInput input = new BookSpaceController.ReservationInput();
            input.spaceId = targetSpaceId;
            input.guestName = 'Guest Visitor';
            input.guestEmail = 'guest.visitor@example.com';
            input.startTime = startDt.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            input.endTime = startDt.addHours(2).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            input.promoCode = 'LAUNCH20';
            input.currencyUsed = 'USD';

            BookSpaceService.ReservationDTO created = BookSpaceController.createReservation(input);
            BookSpaceService.ReservationDTO lookedUp = BookSpaceController.lookupReservation(
                created.bookingCode,
                created.accessPin
            );
            BookSpaceService.ReservationDTO cancelled = BookSpaceController.cancelReservation(
                created.bookingCode,
                created.accessPin
            );
            Test.stopTest();

            Assert.areEqual('Confirmed', created.status, 'Guest user booking should succeed.');
            Assert.areEqual(created.bookingCode, lookedUp.bookingCode, 'Guest lookup should return booking.');
            Assert.areEqual('Cancelled', cancelled.status, 'Guest cancel should mark reservation Cancelled.');
        }
    }

    private static void assertThrowsReservationError(
        BookSpaceController.ReservationInput input,
        String expectedMessagePart
    ) {
        try {
            BookSpaceController.createReservation(input);
            Assert.fail('Expected AuraHandledException containing "' + expectedMessagePart + '".');
        } catch (AuraHandledException ex) {
            Assert.isTrue(
                ex.getMessage().contains(expectedMessagePart),
                'Unexpected error message: ' + ex.getMessage()
            );
        }
    }
}
