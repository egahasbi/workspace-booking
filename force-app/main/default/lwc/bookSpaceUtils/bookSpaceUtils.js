/**
 * Shared formatting, currency conversion, date/time, and error helpers for BookSpace LWCs.
 */

export const SUPPORTED_CURRENCIES = ['USD', 'IDR', 'SGD'];

/**
 * Returns the exchange rate multiplier relative to 1 USD.
 * @param {string} currencyCode Target currency code (USD, IDR, SGD).
 * @param {object} fxInfo FX rate bundle from Apex.
 * @returns {number} Exchange rate multiplier.
 */
export function getFxMultiplier(currencyCode, fxInfo) {
    if (!fxInfo) {
        return 1;
    }
    switch (currencyCode) {
        case 'IDR':
            return Number(fxInfo.idrRate) || 15850;
        case 'SGD':
            return Number(fxInfo.sgdRate) || 1.34;
        case 'USD':
        default:
            return 1;
    }
}

/**
 * Converts a USD amount to the selected currency and formats it for display.
 * @param {number} usdAmount Base amount in USD.
 * @param {string} currencyCode Target display currency (USD, IDR, SGD).
 * @param {object} fxInfo FX rate bundle from Apex.
 * @returns {string} Formatted currency string.
 */
export function formatCurrencyAmount(usdAmount, currencyCode, fxInfo) {
    const safeUsd = Number(usdAmount) || 0;
    const multiplier = getFxMultiplier(currencyCode, fxInfo);
    const converted = safeUsd * multiplier;

    if (currencyCode === 'IDR') {
        const rounded = Math.round(converted);
        return `Rp ${new Intl.NumberFormat('en-US', {
            maximumFractionDigits: 0
        }).format(rounded)}`;
    }

    if (currencyCode === 'SGD') {
        return `S$${new Intl.NumberFormat('en-US', {
            minimumFractionDigits: 2,
            maximumFractionDigits: 2
        }).format(converted)}`;
    }

    return new Intl.NumberFormat('en-US', {
        style: 'currency',
        currency: 'USD',
        minimumFractionDigits: 2,
        maximumFractionDigits: 2
    }).format(converted);
}

/**
 * Formats a USD rate reference badge when viewing a non-USD currency.
 * @param {number} usdAmount Base USD amount.
 * @returns {string} Formatted USD string.
 */
export function formatUsdReference(usdAmount) {
    const safeUsd = Number(usdAmount) || 0;
    return new Intl.NumberFormat('en-US', {
        style: 'currency',
        currency: 'USD',
        minimumFractionDigits: 2,
        maximumFractionDigits: 2
    }).format(safeUsd);
}

/**
 * Returns today's calendar date in local YYYY-MM-DD format.
 * @returns {string} Date string formatted as YYYY-MM-DD.
 */
export function getTodayLocalDateIso() {
    const now = new Date();
    const year = now.getFullYear();
    const month = String(now.getMonth() + 1).padStart(2, '0');
    const day = String(now.getDate()).padStart(2, '0');
    return `${year}-${month}-${day}`;
}

/**
 * Formats an ISO start and end timestamp pair for display in the guest's local timezone.
 * @param {string} startIso Start ISO-8601 UTC string.
 * @param {string} endIso End ISO-8601 UTC string.
 * @returns {{ dateLabel: string, timeRangeLabel: string }} Human-readable schedule labels.
 */
export function formatScheduleRange(startIso, endIso) {
    if (!startIso || !endIso) {
        return { dateLabel: '—', timeRangeLabel: '—' };
    }
    const start = new Date(startIso);
    const end = new Date(endIso);
    if (Number.isNaN(start.getTime()) || Number.isNaN(end.getTime())) {
        return { dateLabel: '—', timeRangeLabel: '—' };
    }

    const dateLabel = new Intl.DateTimeFormat('en-US', {
        weekday: 'short',
        month: 'short',
        day: 'numeric',
        year: 'numeric'
    }).format(start);

    const timeFormatter = new Intl.DateTimeFormat('en-US', {
        hour: '2-digit',
        minute: '2-digit',
        hour12: false
    });

    const startLabel = timeFormatter.format(start);
    const endLabel = timeFormatter.format(end);
    return {
        dateLabel,
        timeRangeLabel: `${startLabel} – ${endLabel}`
    };
}

/**
 * Extracts a clean, user-friendly error message from an Apex/LWC error payload.
 * @param {unknown} error Caught error object from imperative Apex call.
 * @returns {string} Readable error message.
 */
export function extractErrorMessage(error) {
    if (!error) {
        return 'An unexpected error occurred. Please try again.';
    }
    if (typeof error === 'string') {
        return error;
    }
    if (error.body) {
        if (typeof error.body.message === 'string' && error.body.message.trim()) {
            return error.body.message;
        }
        if (Array.isArray(error.body.pageErrors) && error.body.pageErrors.length > 0) {
            return error.body.pageErrors[0].message;
        }
    }
    if (typeof error.message === 'string' && error.message.trim()) {
        return error.message;
    }
    return 'An unexpected error occurred. Please try again.';
}

/**
 * Copies text to the browser clipboard with a fallback textarea mechanism.
 * @param {string} text Value to copy.
 * @returns {Promise<boolean>} True if copy succeeded.
 */
export async function copyTextToClipboard(text) {
    if (!text) {
        return false;
    }
    try {
        if (typeof navigator !== 'undefined' && navigator.clipboard && navigator.clipboard.writeText) {
            await navigator.clipboard.writeText(text);
            return true;
        }
    } catch {
        // Fallback below if Clipboard API is restricted.
    }

    try {
        const textarea = document.createElement('textarea');
        textarea.value = text;
        textarea.setAttribute('readonly', '');
        textarea.style.position = 'fixed';
        textarea.style.opacity = '0';
        document.body.appendChild(textarea);
        textarea.select();
        const copied = document.execCommand('copy');
        document.body.removeChild(textarea);
        return copied;
    } catch {
        return false;
    }
}
