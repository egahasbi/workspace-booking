import { LightningElement, track } from 'lwc';
import getCatalogAndRates from '@salesforce/apex/BookSpaceController.getCatalogAndRates';
import { SUPPORTED_CURRENCIES, extractErrorMessage } from 'c/bookSpaceUtils';

const CATEGORIES = [
    { value: 'All', label: 'All Spaces' },
    { value: 'Meeting Room', label: 'Meeting Room' },
    { value: 'Private Office', label: 'Private Office' },
    { value: 'Event Hall', label: 'Event Hall' }
];

const CAPACITY_STEPS = [
    { value: 0, label: 'Any capacity' },
    { value: 4, label: '4+ guests' },
    { value: 6, label: '6+ guests' },
    { value: 10, label: '10+ guests' },
    { value: 30, label: '30+ guests' }
];

/**
 * Root Experience Cloud application shell for BookSpace — Workspace Booking & Live FX Portal.
 * Coordinates live FX currency switching, catalog filtering, reservation modal flow,
 * guest self-service lookup, and non-blocking toast notifications.
 */
export default class BookSpaceApp extends LightningElement {
    @track spaces = [];
    @track toasts = [];

    fxInfo = null;
    activeTab = 'browse';
    selectedCurrency = 'USD';
    selectedCategory = 'All';
    minCapacity = 0;

    isLoadingCatalog = true;
    catalogError = '';
    selectedSpace = null;

    _toastCounter = 0;
    _catalogRequestSeq = 0;
    _skeletonItems = [1, 2, 3, 4, 5, 6];

    connectedCallback() {
        this.loadCatalog();
    }

    get isBrowseView() {
        return this.activeTab === 'browse';
    }

    get isMyBookingView() {
        return this.activeTab === 'myBooking';
    }

    get browseTabClass() {
        return this.isBrowseView ? 'nav-tab active' : 'nav-tab';
    }

    get myBookingTabClass() {
        return this.isMyBookingView ? 'nav-tab active' : 'nav-tab';
    }

    get browseAriaCurrent() {
        return this.isBrowseView ? 'page' : null;
    }

    get myBookingAriaCurrent() {
        return this.isMyBookingView ? 'page' : null;
    }

    get currencyOptions() {
        return SUPPORTED_CURRENCIES.map((code) => ({
            code,
            isSelected: this.selectedCurrency === code,
            cssClass: this.selectedCurrency === code ? 'currency-pill active' : 'currency-pill'
        }));
    }

    get categoryOptions() {
        return CATEGORIES.map((cat) => ({
            ...cat,
            isActive: this.selectedCategory === cat.value,
            cssClass: this.selectedCategory === cat.value ? 'category-pill active' : 'category-pill'
        }));
    }

    get capacityOptions() {
        return CAPACITY_STEPS.map((step) => ({
            ...step,
            isSelected: Number(this.minCapacity) === step.value
        }));
    }

    get fxBadgeClass() {
        return this.fxInfo?.isLive ? 'fx-badge fx-live' : 'fx-badge fx-fallback';
    }

    get fxDotClass() {
        return this.fxInfo?.isLive ? 'fx-dot live' : 'fx-dot fallback';
    }

    get fxBadgeLabel() {
        if (!this.fxInfo) {
            return 'Loading live FX...';
        }
        const idrFormatted = new Intl.NumberFormat('en-US', {
            maximumFractionDigits: 0
        }).format(Math.round(Number(this.fxInfo.idrRate) || 15850));
        const sgdFormatted = (Number(this.fxInfo.sgdRate) || 1.34).toFixed(2);
        const prefix = this.fxInfo.isLive ? 'Live FX' : 'Reference FX';
        return `${prefix} • 1 USD = ${idrFormatted} IDR / ${sgdFormatted} SGD`;
    }

    get fxTooltip() {
        if (!this.fxInfo) {
            return 'Fetching live exchange rates from Frankfurter API';
        }
        return `${this.fxInfo.sourceLabel} (${this.fxInfo.rateDate || 'today'})`;
    }

    get skeletonPlaceholders() {
        return this._skeletonItems;
    }

    get hasSpaces() {
        return !this.isLoadingCatalog && !this.catalogError && this.spaces.length > 0;
    }

    get showEmptyState() {
        return !this.isLoadingCatalog && !this.catalogError && this.spaces.length === 0;
    }

    get hasActiveFilters() {
        return this.selectedCategory !== 'All' || Number(this.minCapacity) > 0;
    }

    get resultsSummaryLabel() {
        const count = this.spaces.length;
        const noun = count === 1 ? 'workspace' : 'workspaces';
        return `Showing ${count} ${noun} available for instant reservation`;
    }

    get hasToasts() {
        return this.toasts.length > 0;
    }

    async loadCatalog() {
        this._catalogRequestSeq += 1;
        const requestSeq = this._catalogRequestSeq;
        this.isLoadingCatalog = true;
        this.catalogError = '';

        try {
            const response = await getCatalogAndRates({
                category: this.selectedCategory,
                minCapacity: Number(this.minCapacity) || 0
            });
            if (requestSeq !== this._catalogRequestSeq) {
                return;
            }
            this.spaces = response?.spaces || [];
            this.fxInfo = response?.fxInfo || null;
        } catch (error) {
            if (requestSeq !== this._catalogRequestSeq) {
                return;
            }
            this.spaces = [];
            this.catalogError = extractErrorMessage(error);
        } finally {
            if (requestSeq === this._catalogRequestSeq) {
                this.isLoadingCatalog = false;
            }
        }
    }

    handleCurrencyChange(event) {
        const nextCurrency = event.currentTarget.dataset.currency;
        if (nextCurrency && SUPPORTED_CURRENCIES.includes(nextCurrency)) {
            this.selectedCurrency = nextCurrency;
        }
    }

    handleShowBrowse() {
        this.activeTab = 'browse';
        this.scrollToTop();
    }

    handleShowMyBooking() {
        this.activeTab = 'myBooking';
        this.scrollToTop();
    }

    scrollToTop() {
        if (typeof window !== 'undefined' && typeof window.scrollTo === 'function') {
            window.scrollTo({ top: 0, behavior: 'smooth' });
        }
    }

    handleCategorySelect(event) {
        const nextCategory = event.currentTarget.dataset.category;
        if (nextCategory && nextCategory !== this.selectedCategory) {
            this.selectedCategory = nextCategory;
            this.loadCatalog();
        }
    }

    handleCapacityChange(event) {
        const nextCapacity = Number(event.target.value) || 0;
        if (nextCapacity !== this.minCapacity) {
            this.minCapacity = nextCapacity;
            this.loadCatalog();
        }
    }

    handleResetFilters() {
        this.selectedCategory = 'All';
        this.minCapacity = 0;
        this.loadCatalog();
    }

    handleRetryLoad() {
        this.loadCatalog();
    }

    handleSelectSpace(event) {
        this.selectedSpace = event.detail?.space || null;
    }

    handleCloseModal() {
        this.selectedSpace = null;
    }

    handleViewBookingFromModal(event) {
        const { bookingCode, accessPin } = event.detail || {};
        this.selectedSpace = null;
        this.activeTab = 'myBooking';
        this.scrollToTop();

        // Wait one microtask so <c-my-booking-panel> mounts before calling its @api method.
        Promise.resolve().then(() => {
            const panel = this.template.querySelector('c-my-booking-panel');
            if (panel && bookingCode && accessPin) {
                panel.loadReservation(bookingCode, accessPin);
            }
        });
    }

    handleNotify(event) {
        const { variant = 'info', title = 'Notice', message = '' } = event.detail || {};
        this.pushToast(variant, title, message);
    }

    pushToast(variant, title, message) {
        this._toastCounter += 1;
        const id = String(this._toastCounter);
        const cssClass = `toast-item toast-${variant}`;
        this.toasts = [...this.toasts, { id, title, message, cssClass }];

        // Auto-dismiss non-blocking toast after 4.5 seconds.
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => {
            this.removeToast(id);
        }, 4500);
    }

    handleDismissToast(event) {
        const id = event.currentTarget.dataset.id;
        this.removeToast(id);
    }

    removeToast(id) {
        this.toasts = this.toasts.filter((item) => item.id !== id);
    }
}
