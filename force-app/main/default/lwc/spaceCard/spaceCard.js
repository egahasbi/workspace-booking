import { LightningElement, api } from 'lwc';
import { formatCurrencyAmount, formatUsdReference } from 'c/bookSpaceUtils';

/**
 * Displays a single commercial workspace card with category-themed banner,
 * amenities, capacity badge, live FX-converted hourly rate, and booking trigger.
 */
export default class SpaceCard extends LightningElement {
    @api space = {};
    @api selectedCurrency = 'USD';
    @api fxInfo;

    get isMeetingRoom() {
        return this.space?.category === 'Meeting Room';
    }

    get isPrivateOffice() {
        return this.space?.category === 'Private Office';
    }

    get isEventHall() {
        return this.space?.category === 'Event Hall';
    }

    get bannerClass() {
        const base = 'card-banner';
        if (this.isPrivateOffice) {
            return `${base} banner-office`;
        }
        if (this.isEventHall) {
            return `${base} banner-hall`;
        }
        return `${base} banner-meeting`;
    }

    get capacityLabel() {
        const cap = this.space?.capacity || 0;
        return `Up to ${cap} ${cap === 1 ? 'guest' : 'guests'}`;
    }

    get amenityTags() {
        return Array.isArray(this.space?.amenities) ? this.space.amenities : [];
    }

    get formattedHourlyRate() {
        return formatCurrencyAmount(
            this.space?.hourlyRateUsd || 0,
            this.selectedCurrency,
            this.fxInfo
        );
    }

    get showUsdReference() {
        return this.selectedCurrency !== 'USD';
    }

    get formattedUsdReference() {
        return formatUsdReference(this.space?.hourlyRateUsd || 0);
    }

    get bookAriaLabel() {
        return `Check availability and book ${this.space?.name || 'workspace'}`;
    }

    handleBookClick() {
        this.dispatchEvent(
            new CustomEvent('selectspace', {
                detail: { space: this.space }
            })
        );
    }
}
