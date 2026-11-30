import { createElement } from '@lwc/engine-dom';
import MyBookingPanel from 'c/myBookingPanel';
import lookupReservation from '@salesforce/apex/BookSpaceController.lookupReservation';
import cancelReservation from '@salesforce/apex/BookSpaceController.cancelReservation';

jest.mock(
    '@salesforce/apex/BookSpaceController.lookupReservation',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/BookSpaceController.cancelReservation',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

describe('c-my-booking-panel', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('validates credentials and supports lookup and two-step cancellation', async () => {
        const mockReservation = {
            id: 'a02000000000001AAA',
            reservationNumber: 'RES-0001',
            bookingCode: 'BK-77AA22',
            accessPin: '551199',
            spaceName: 'Orion Boardroom',
            spaceCategory: 'Meeting Room',
            floorLabel: 'Level 14 • North Wing',
            guestName: 'Priya Nair',
            guestEmail: 'priya@example.com',
            startTime: '2026-12-02T09:00:00Z',
            endTime: '2026-12-02T11:00:00Z',
            hours: 2,
            totalUsd: 130,
            status: 'Confirmed'
        };

        lookupReservation.mockResolvedValue(mockReservation);
        cancelReservation.mockResolvedValue({ ...mockReservation, status: 'Cancelled' });

        const element = createElement('c-my-booking-panel', { is: MyBookingPanel });
        element.selectedCurrency = 'USD';
        document.body.appendChild(element);

        // Submit empty form shows validation error.
        element.shadowRoot.querySelector('.lookup-form').dispatchEvent(new CustomEvent('submit'));
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.error-banner').textContent).toContain('Booking Code');

        // Enter credentials and submit.
        const codeInput = element.shadowRoot.querySelector('.code-input');
        codeInput.value = 'BK-77AA22';
        codeInput.dispatchEvent(new CustomEvent('input'));

        const pinInput = element.shadowRoot.querySelector('.pin-input');
        pinInput.value = '551199';
        pinInput.dispatchEvent(new CustomEvent('input'));

        element.shadowRoot.querySelector('.lookup-form').dispatchEvent(new CustomEvent('submit'));
        await flushPromises();

        expect(lookupReservation).toHaveBeenCalledWith({
            bookingCode: 'BK-77AA22',
            accessPin: '551199'
        });
        expect(element.shadowRoot.querySelector('.status-pill').textContent).toBe('Confirmed');

        // Trigger two-step cancellation.
        element.shadowRoot.querySelector('.cancel-outline-btn').click();
        await Promise.resolve();
        element.shadowRoot.querySelector('.confirm-danger-btn').click();
        await flushPromises();

        expect(cancelReservation).toHaveBeenCalledWith({
            bookingCode: 'BK-77AA22',
            accessPin: '551199'
        });
        expect(element.shadowRoot.querySelector('.status-pill').textContent).toBe('Cancelled');
    });
});
