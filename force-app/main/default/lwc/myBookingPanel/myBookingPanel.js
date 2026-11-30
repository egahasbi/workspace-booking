import { LightningElement, api } from 'lwc';
import lookupReservation from '@salesforce/apex/BookSpaceController.lookupReservation';
import cancelReservation from '@salesforce/apex/BookSpaceController.cancelReservation';
import {
    formatCurrencyAmount,
    formatUsdReference,
    formatScheduleRange,
    extractErrorMessage
} from 'c/bookSpaceUtils';

/**
 * Self-service guest reservation lookup and cancellation panel.
 * Requires both Booking Code and Access PIN to view or cancel a booking.
 */
export default class MyBookingPanel extends LightningElement {
    @api selectedCurrency = 'USD';
    @api fxInfo;

    bookingCodeInput = '';
    accessPinInput = '';
    reservation = null;
    lookupError = '';
    isSearching = false;
    confirmingCancel = false;
    isCancelling = false;

    /**
     * Pre-fills credentials and fetches the reservation (used after creating a booking).
     * @param {string} bookingCode Booking code (BK-XXXXXX).
     * @param {string} accessPin Six-digit access PIN.
     */
    @api
    loadReservation(bookingCode, accessPin) {
        this.bookingCodeInput = bookingCode || '';
        this.accessPinInput = accessPin || '';
        this.confirmingCancel = false;
        this.executeLookup();
    }

    get searchButtonLabel() {
        return this.isSearching ? 'Searching...' : 'Find Reservation';
    }

    get cancelButtonLabel() {
        return this.isCancelling ? 'Cancelling...' : 'Confirm Cancellation';
    }

    get statusBadgeClass() {
        const isConfirmed = this.reservation?.status === 'Confirmed';
        return isConfirmed ? 'status-pill status-confirmed' : 'status-pill status-cancelled';
    }

    get canCancel() {
        return this.reservation?.status === 'Confirmed';
    }

    get scheduleLabels() {
        return formatScheduleRange(this.reservation?.startTime, this.reservation?.endTime);
    }

    get hoursLabel() {
        const hrs = Number(this.reservation?.hours) || 0;
        return `${hrs} ${hrs === 1 ? 'hr' : 'hrs'}`;
    }

    get promoDisplayLabel() {
        if (!this.reservation?.promoCode) {
            return 'None';
        }
        const pct = Number(this.reservation?.discountPercent) || 0;
        return pct > 0 ? `${this.reservation.promoCode} (${pct}% off)` : this.reservation.promoCode;
    }

    get formattedTotal() {
        return formatCurrencyAmount(
            this.reservation?.totalUsd || 0,
            this.selectedCurrency,
            this.fxInfo
        );
    }

    get showUsdReference() {
        return this.selectedCurrency !== 'USD';
    }

    get formattedUsdTotal() {
        return formatUsdReference(this.reservation?.totalUsd || 0);
    }

    handleCodeInput(event) {
        this.bookingCodeInput = event.target.value;
        this.lookupError = '';
    }

    handlePinInput(event) {
        this.accessPinInput = event.target.value;
        this.lookupError = '';
    }

    handleLookupSubmit(event) {
        event.preventDefault();
        this.executeLookup();
    }

    async executeLookup() {
        const code = (this.bookingCodeInput || '').trim().toUpperCase();
        const pin = (this.accessPinInput || '').trim();

        if (!code || !pin) {
            this.lookupError = 'Please enter both your Booking Code and 6-digit Access PIN.';
            this.reservation = null;
            return;
        }

        this.isSearching = true;
        this.lookupError = '';
        this.confirmingCancel = false;

        try {
            const result = await lookupReservation({
                bookingCode: code,
                accessPin: pin
            });
            this.reservation = result;
        } catch (error) {
            this.reservation = null;
            this.lookupError = extractErrorMessage(error);
        } finally {
            this.isSearching = false;
        }
    }

    handleRequestCancel() {
        this.confirmingCancel = true;
    }

    handleAbortCancel() {
        this.confirmingCancel = false;
    }

    async handleConfirmCancel() {
        if (!this.reservation) {
            return;
        }
        this.isCancelling = true;

        try {
            const updated = await cancelReservation({
                bookingCode: this.reservation.bookingCode,
                accessPin: this.reservation.accessPin || this.accessPinInput.trim()
            });
            this.reservation = updated;
            this.confirmingCancel = false;
            this.emitToast(
                'success',
                'Reservation Cancelled',
                `Booking ${updated.bookingCode} has been cancelled.`
            );
        } catch (error) {
            const msg = extractErrorMessage(error);
            this.lookupError = msg;
            this.emitToast('error', 'Cancellation Failed', msg);
        } finally {
            this.isCancelling = false;
        }
    }

    emitToast(variant, title, message) {
        this.dispatchEvent(
            new CustomEvent('notify', {
                bubbles: true,
                composed: true,
                detail: { variant, title, message }
            })
        );
    }
}
