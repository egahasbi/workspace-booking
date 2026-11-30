import { LightningElement, api, track } from 'lwc';
import getBookedSlots from '@salesforce/apex/BookSpaceController.getBookedSlots';
import validatePromoCode from '@salesforce/apex/BookSpaceController.validatePromoCode';
import createReservation from '@salesforce/apex/BookSpaceController.createReservation';
import {
    formatCurrencyAmount,
    formatUsdReference,
    getTodayLocalDateIso,
    formatScheduleRange,
    extractErrorMessage,
    copyTextToClipboard
} from 'c/bookSpaceUtils';

const OPERATING_HOURS = [8, 9, 10, 11, 12, 13, 14, 15, 16, 17];
const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/**
 * Interactive booking modal with date picker, hourly slot availability matrix,
 * server-verified promo code support, live FX price breakdown, and confirmation receipt.
 */
export default class BookingModal extends LightningElement {
    @api space = {};
    @api selectedCurrency = 'USD';
    @api fxInfo;

    @track bookedRanges = [];
    @track selectedHours = [];

    selectedDate = getTodayLocalDateIso();
    todayDate = getTodayLocalDateIso();
    isLoadingSlots = false;
    isValidatingPromo = false;
    isSubmitting = false;

    guestName = '';
    guestEmail = '';
    promoCodeInput = '';
    appliedPromoCode = '';
    discountPercent = 0;
    promoFeedback = '';
    promoIsValid = false;

    nameError = '';
    emailError = '';
    slotError = '';
    formError = '';

    confirmedBooking = null;
    copiedField = '';

    _boundKeyHandler;

    connectedCallback() {
        this._boundKeyHandler = (event) => {
            if (event.key === 'Escape') {
                this.handleClose();
            }
        };
        window.addEventListener('keydown', this._boundKeyHandler);
        this.loadBookedSlots();
    }

    disconnectedCallback() {
        if (this._boundKeyHandler) {
            window.removeEventListener('keydown', this._boundKeyHandler);
        }
    }

    get tomorrowDate() {
        const [y, m, d] = this.todayDate.split('-').map(Number);
        const dt = new Date(y, m - 1, d + 1);
        return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, '0')}-${String(dt.getDate()).padStart(2, '0')}`;
    }

    get todayPillClass() {
        return this.selectedDate === this.todayDate ? 'quick-pill active' : 'quick-pill';
    }

    get tomorrowPillClass() {
        return this.selectedDate === this.tomorrowDate ? 'quick-pill active' : 'quick-pill';
    }

    get modalHeading() {
        return this.confirmedBooking ? 'Booking Confirmation' : `Book ${this.space?.name || 'Workspace'}`;
    }

    get guestNameInputClass() {
        return this.nameError ? 'text-input input-invalid' : 'text-input';
    }

    get guestEmailInputClass() {
        return this.emailError ? 'text-input input-invalid' : 'text-input';
    }

    get promoFeedbackClass() {
        return this.promoIsValid ? 'promo-feedback valid' : 'promo-feedback invalid';
    }

    get promoButtonLabel() {
        return this.isValidatingPromo ? 'Checking...' : 'Apply';
    }

    get submitButtonLabel() {
        return this.isSubmitting ? 'Confirming Reservation...' : 'Confirm Reservation';
    }

    get hasSelectedSlots() {
        return this.selectedHours.length > 0;
    }

    get hasActiveDiscount() {
        return this.discountPercent > 0 && Boolean(this.appliedPromoCode);
    }

    get showUsdTotalReference() {
        return this.selectedCurrency !== 'USD';
    }

    get timeSlots() {
        const [year, month, day] = this.selectedDate.split('-').map(Number);
        const nowMs = Date.now();

        return OPERATING_HOURS.map((hour) => {
            const slotStart = new Date(year, month - 1, day, hour, 0, 0, 0);
            const slotEnd = new Date(year, month - 1, day, hour + 1, 0, 0, 0);
            const startMs = slotStart.getTime();
            const endMs = slotEnd.getTime();

            const isBooked = this.bookedRanges.some(
                (range) => startMs < range.endMs && endMs > range.startMs
            );
            const isPast = !isBooked && startMs <= nowMs;
            const isSelected = this.selectedHours.includes(hour);
            const isDisabled = isBooked || isPast;

            const label = `${String(hour).padStart(2, '0')}:00`;
            const endLabel = `${String(hour + 1).padStart(2, '0')}:00`;

            let statusText = 'Available';
            let cssClass = 'slot-pill slot-available';
            if (isBooked) {
                statusText = 'Booked';
                cssClass = 'slot-pill slot-booked';
            } else if (isPast) {
                statusText = 'Past';
                cssClass = 'slot-pill slot-past';
            } else if (isSelected) {
                statusText = 'Selected';
                cssClass = 'slot-pill slot-selected';
            }

            return {
                hour,
                label,
                statusText,
                isBooked,
                isPast,
                isSelected,
                isDisabled,
                cssClass,
                ariaLabel: `${label} to ${endLabel}, ${statusText}`
            };
        });
    }

    get selectedRangeTimestamps() {
        if (this.selectedHours.length === 0) {
            return null;
        }
        const sorted = [...this.selectedHours].sort((a, b) => a - b);
        const startHour = sorted[0];
        const endHour = sorted[sorted.length - 1] + 1;
        const [year, month, day] = this.selectedDate.split('-').map(Number);

        return {
            startHour,
            endHour,
            hoursCount: endHour - startHour,
            startDateObj: new Date(year, month - 1, day, startHour, 0, 0, 0),
            endDateObj: new Date(year, month - 1, day, endHour, 0, 0, 0)
        };
    }

    get formattedSelectedDate() {
        if (!this.selectedDate) {
            return '—';
        }
        const [year, month, day] = this.selectedDate.split('-').map(Number);
        const dt = new Date(year, month - 1, day);
        return new Intl.DateTimeFormat('en-US', {
            weekday: 'short',
            month: 'short',
            day: 'numeric',
            year: 'numeric'
        }).format(dt);
    }

    get selectedWindowLabel() {
        const range = this.selectedRangeTimestamps;
        if (!range) {
            return 'Select time slots';
        }
        return `${String(range.startHour).padStart(2, '0')}:00 – ${String(range.endHour).padStart(2, '0')}:00`;
    }

    get selectedHoursLabel() {
        const range = this.selectedRangeTimestamps;
        if (!range) {
            return '0 hrs';
        }
        return `${range.hoursCount} ${range.hoursCount === 1 ? 'hr' : 'hrs'}`;
    }

    get pricingBreakdown() {
        const hourlyRateUsd = Number(this.space?.hourlyRateUsd) || 0;
        const hoursCount = this.selectedRangeTimestamps ? this.selectedRangeTimestamps.hoursCount : 0;
        const subtotalUsd = Number((hourlyRateUsd * hoursCount).toFixed(2));
        const discountUsd = Number(((subtotalUsd * this.discountPercent) / 100).toFixed(2));
        const totalUsd = Math.max(0, Number((subtotalUsd - discountUsd).toFixed(2)));
        return { hourlyRateUsd, subtotalUsd, discountUsd, totalUsd };
    }

    get formattedHourlyRate() {
        return formatCurrencyAmount(this.pricingBreakdown.hourlyRateUsd, this.selectedCurrency, this.fxInfo);
    }

    get formattedSubtotal() {
        return formatCurrencyAmount(this.pricingBreakdown.subtotalUsd, this.selectedCurrency, this.fxInfo);
    }

    get formattedDiscount() {
        return formatCurrencyAmount(this.pricingBreakdown.discountUsd, this.selectedCurrency, this.fxInfo);
    }

    get formattedTotal() {
        return formatCurrencyAmount(this.pricingBreakdown.totalUsd, this.selectedCurrency, this.fxInfo);
    }

    get formattedUsdTotal() {
        return formatUsdReference(this.pricingBreakdown.totalUsd);
    }

    get confirmedScheduleLabel() {
        if (!this.confirmedBooking) {
            return '';
        }
        const { dateLabel, timeRangeLabel } = formatScheduleRange(
            this.confirmedBooking.startTime,
            this.confirmedBooking.endTime
        );
        return `${dateLabel} • ${timeRangeLabel}`;
    }

    get formattedConfirmedTotal() {
        if (!this.confirmedBooking) {
            return '';
        }
        return formatCurrencyAmount(
            this.confirmedBooking.totalUsd,
            this.selectedCurrency,
            this.fxInfo
        );
    }

    get copyCodeLabel() {
        return this.copiedField === 'code' ? 'Copied!' : 'Copy Code';
    }

    get copyPinLabel() {
        return this.copiedField === 'pin' ? 'Copied!' : 'Copy PIN';
    }

    async loadBookedSlots() {
        if (!this.space?.id || !this.selectedDate) {
            return;
        }
        this.isLoadingSlots = true;
        this.slotError = '';
        this.selectedHours = [];

        try {
            const rawSlots = await getBookedSlots({
                spaceId: this.space.id,
                bookingDateIso: this.selectedDate
            });
            this.bookedRanges = (rawSlots || []).map((slot) => ({
                startMs: new Date(slot.startTime).getTime(),
                endMs: new Date(slot.endTime).getTime()
            }));
        } catch (error) {
            this.bookedRanges = [];
            this.slotError = extractErrorMessage(error);
        } finally {
            this.isLoadingSlots = false;
        }
    }

    handleDateChange(event) {
        const nextDate = event.target.value;
        if (!nextDate) {
            return;
        }
        this.selectedDate = nextDate < this.todayDate ? this.todayDate : nextDate;
        this.loadBookedSlots();
    }

    handleSelectToday() {
        if (this.selectedDate !== this.todayDate) {
            this.selectedDate = this.todayDate;
            this.loadBookedSlots();
        }
    }

    handleSelectTomorrow() {
        if (this.selectedDate !== this.tomorrowDate) {
            this.selectedDate = this.tomorrowDate;
            this.loadBookedSlots();
        }
    }

    handleClearSlots() {
        this.selectedHours = [];
        this.slotError = '';
    }

    handleSlotClick(event) {
        const clickedHour = Number(event.currentTarget.dataset.hour);
        const slotMap = new Map(this.timeSlots.map((slot) => [slot.hour, slot]));
        const targetSlot = slotMap.get(clickedHour);

        if (!targetSlot || targetSlot.isDisabled) {
            return;
        }

        this.slotError = '';
        this.formError = '';

        if (this.selectedHours.length === 0) {
            this.selectedHours = [clickedHour];
            return;
        }

        if (this.selectedHours.length === 1) {
            const anchor = this.selectedHours[0];
            if (clickedHour === anchor) {
                this.selectedHours = [];
                return;
            }
            const low = Math.min(anchor, clickedHour);
            const high = Math.max(anchor, clickedHour);
            const range = [];
            let blockedInRange = false;

            for (let h = low; h <= high; h += 1) {
                const slot = slotMap.get(h);
                if (!slot || slot.isDisabled) {
                    blockedInRange = true;
                    break;
                }
                range.push(h);
            }

            if (blockedInRange) {
                this.slotError = 'Selected range includes unavailable hours. Starting a new selection from the clicked slot.';
                this.selectedHours = [clickedHour];
                return;
            }
            this.selectedHours = range;
            return;
        }

        // Start a fresh selection when clicking after a multi-hour range is active.
        this.selectedHours = [clickedHour];
    }

    handleGuestNameInput(event) {
        this.guestName = event.target.value;
        this.nameError = '';
        this.formError = '';
    }

    handleGuestEmailInput(event) {
        this.guestEmail = event.target.value;
        this.emailError = '';
        this.formError = '';
    }

    handlePromoInput(event) {
        this.promoCodeInput = event.target.value;
        if (!this.promoCodeInput.trim()) {
            this.appliedPromoCode = '';
            this.discountPercent = 0;
            this.promoFeedback = '';
            this.promoIsValid = false;
        }
    }

    handleApplyLaunchPromo() {
        this.promoCodeInput = 'LAUNCH20';
        this.verifyPromoOnServer('LAUNCH20');
    }

    handleApplyPromoClick() {
        this.verifyPromoOnServer(this.promoCodeInput);
    }

    async verifyPromoOnServer(candidateCode) {
        const trimmed = (candidateCode || '').trim();
        if (!trimmed) {
            this.appliedPromoCode = '';
            this.discountPercent = 0;
            this.promoIsValid = false;
            this.promoFeedback = 'Enter a promo code to apply a discount.';
            return;
        }

        this.isValidatingPromo = true;
        this.promoFeedback = '';

        try {
            const result = await validatePromoCode({ promoCode: trimmed });
            if (result && result.isValid) {
                this.appliedPromoCode = result.code;
                this.discountPercent = Number(result.discountPercent) || 0;
                this.promoIsValid = true;
                this.promoFeedback = result.message;
                this.emitToast('success', 'Promo Applied', result.message);
            } else {
                this.appliedPromoCode = '';
                this.discountPercent = 0;
                this.promoIsValid = false;
                this.promoFeedback = result?.message || 'Promo code is invalid or inactive.';
            }
        } catch (error) {
            this.appliedPromoCode = '';
            this.discountPercent = 0;
            this.promoIsValid = false;
            this.promoFeedback = extractErrorMessage(error);
        } finally {
            this.isValidatingPromo = false;
        }
    }

    validateFormInputs() {
        let isValid = true;
        this.slotError = '';
        this.nameError = '';
        this.emailError = '';
        this.formError = '';

        if (this.selectedHours.length === 0) {
            this.slotError = 'Please select at least 1 available hour.';
            isValid = false;
        }

        if (!this.guestName || !this.guestName.trim()) {
            this.nameError = 'Please enter your full name.';
            isValid = false;
        }

        const trimmedEmail = (this.guestEmail || '').trim();
        if (!trimmedEmail || !EMAIL_REGEX.test(trimmedEmail)) {
            this.emailError = 'Please enter a valid work or personal email.';
            isValid = false;
        }

        return isValid;
    }

    async handleSubmitReservation() {
        if (!this.validateFormInputs()) {
            return;
        }

        const range = this.selectedRangeTimestamps;
        if (!range) {
            return;
        }

        const promoToSend = this.promoCodeInput.trim()
            ? (this.appliedPromoCode || this.promoCodeInput.trim())
            : '';

        this.isSubmitting = true;
        this.formError = '';

        try {
            const created = await createReservation({
                input: {
                    spaceId: this.space.id,
                    guestName: this.guestName.trim(),
                    guestEmail: this.guestEmail.trim(),
                    startTime: range.startDateObj.toISOString(),
                    endTime: range.endDateObj.toISOString(),
                    promoCode: promoToSend,
                    currencyUsed: this.selectedCurrency
                }
            });

            this.confirmedBooking = created;
            this.emitToast(
                'success',
                'Reservation Confirmed',
                `Booking ${created.bookingCode} is confirmed.`
            );
            this.dispatchEvent(new CustomEvent('bookingcreated', { detail: created }));
        } catch (error) {
            const message = extractErrorMessage(error);
            this.formError = message;
            this.emitToast('error', 'Unable to Confirm Booking', message);
            // Refresh slots in case another visitor booked the window milliseconds earlier.
            this.loadBookedSlots();
        } finally {
            this.isSubmitting = false;
        }
    }

    async handleCopyCode() {
        if (!this.confirmedBooking?.bookingCode) {
            return;
        }
        const ok = await copyTextToClipboard(this.confirmedBooking.bookingCode);
        if (ok) {
            this.copiedField = 'code';
            this.emitToast('info', 'Copied', 'Booking Code copied to clipboard.');
        }
    }

    async handleCopyPin() {
        if (!this.confirmedBooking?.accessPin) {
            return;
        }
        const ok = await copyTextToClipboard(this.confirmedBooking.accessPin);
        if (ok) {
            this.copiedField = 'pin';
            this.emitToast('info', 'Copied', 'Access PIN copied to clipboard.');
        }
    }

    handleViewMyBooking() {
        if (!this.confirmedBooking) {
            return;
        }
        this.dispatchEvent(
            new CustomEvent('viewbooking', {
                detail: {
                    bookingCode: this.confirmedBooking.bookingCode,
                    accessPin: this.confirmedBooking.accessPin
                }
            })
        );
    }

    handleBackdropClick() {
        this.handleClose();
    }

    stopPropagation(event) {
        event.stopPropagation();
    }

    handleClose() {
        this.dispatchEvent(new CustomEvent('close'));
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
