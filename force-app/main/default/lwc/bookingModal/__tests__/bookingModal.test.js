import { createElement } from '@lwc/engine-dom';
import BookingModal from 'c/bookingModal';
import getBookedSlots from '@salesforce/apex/BookSpaceController.getBookedSlots';
import validatePromoCode from '@salesforce/apex/BookSpaceController.validatePromoCode';
import createReservation from '@salesforce/apex/BookSpaceController.createReservation';

jest.mock(
    '@salesforce/apex/BookSpaceController.getBookedSlots',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/BookSpaceController.validatePromoCode',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/BookSpaceController.createReservation',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

const SAMPLE_SPACE = {
    id: 'a01000000000001AAA',
    name: 'Orion Boardroom',
    spaceCode: 'WS-MR-01',
    category: 'Meeting Room',
    capacity: 12,
    hourlyRateUsd: 65,
    floorLabel: 'Level 14 • North Wing',
    amenities: ['4K Display', 'Fiber Wi-Fi']
};

describe('c-booking-modal', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('renders booked slots as disabled, applies promo, and confirms reservation', async () => {
        const tomorrow = new Date();
        tomorrow.setDate(tomorrow.getDate() + 1);
        const yyyy = tomorrow.getFullYear();
        const mm = String(tomorrow.getMonth() + 1).padStart(2, '0');
        const dd = String(tomorrow.getDate()).padStart(2, '0');
        const tomorrowIsoDate = `${yyyy}-${mm}-${dd}`;

        const bookedStart = new Date(yyyy, tomorrow.getMonth(), tomorrow.getDate(), 10, 0, 0, 0);
        const bookedEnd = new Date(yyyy, tomorrow.getMonth(), tomorrow.getDate(), 11, 0, 0, 0);

        getBookedSlots.mockResolvedValue([
            { startTime: bookedStart.toISOString(), endTime: bookedEnd.toISOString() }
        ]);
        validatePromoCode.mockResolvedValue({
            isValid: true,
            code: 'LAUNCH20',
            discountPercent: 20,
            message: 'LAUNCH20 applied (20% off).'
        });
        createReservation.mockResolvedValue({
            id: 'a02000000000001AAA',
            reservationNumber: 'RES-0005',
            bookingCode: 'BK-9F3K2P',
            accessPin: '619402',
            spaceName: 'Orion Boardroom',
            floorLabel: 'Level 14 • North Wing',
            guestName: 'Elena Vance',
            guestEmail: 'elena@example.com',
            startTime: new Date(yyyy, tomorrow.getMonth(), tomorrow.getDate(), 8, 0, 0, 0).toISOString(),
            endTime: new Date(yyyy, tomorrow.getMonth(), tomorrow.getDate(), 10, 0, 0, 0).toISOString(),
            totalUsd: 104,
            status: 'Confirmed'
        });

        const element = createElement('c-booking-modal', { is: BookingModal });
        element.space = SAMPLE_SPACE;
        element.selectedCurrency = 'USD';
        element.fxInfo = { usdRate: 1, idrRate: 16000, sgdRate: 1.35, isLive: true };
        document.body.appendChild(element);

        await flushPromises();

        // Switch to tomorrow so 08:00 and 09:00 are guaranteed in the future.
        const dateInput = element.shadowRoot.querySelector('.date-input');
        dateInput.value = tomorrowIsoDate;
        dateInput.dispatchEvent(new CustomEvent('change'));
        await flushPromises();

        const bookedSlotBtn = element.shadowRoot.querySelector('button[data-hour="10"]');
        expect(bookedSlotBtn.disabled).toBe(true);

        // Select 08:00 and 09:00 (2 contiguous hours).
        element.shadowRoot.querySelector('button[data-hour="8"]').click();
        element.shadowRoot.querySelector('button[data-hour="9"]').click();
        await Promise.resolve();

        expect(element.shadowRoot.querySelector('.total-amount').textContent).toBe('$130.00');

        // Apply LAUNCH20 promo hint badge.
        element.shadowRoot.querySelector('.promo-hint-badge').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.total-amount').textContent).toBe('$104.00');

        // Fill guest info and submit.
        const nameInput = element.shadowRoot.querySelector('input[data-field="guest-name"]');
        nameInput.value = 'Elena Vance';
        nameInput.dispatchEvent(new CustomEvent('input'));

        const emailInput = element.shadowRoot.querySelector('input[data-field="guest-email"]');
        emailInput.value = 'elena@example.com';
        emailInput.dispatchEvent(new CustomEvent('input'));

        element.shadowRoot.querySelector('.primary-submit-btn').click();
        await flushPromises();

        expect(createReservation).toHaveBeenCalledTimes(1);
        const credentialValues = Array.from(
            element.shadowRoot.querySelectorAll('.credential-value')
        ).map((el) => el.textContent);
        expect(credentialValues).toEqual(['BK-9F3K2P', '619402']);
    });
});
