import { createElement } from '@lwc/engine-dom';
import BookSpaceApp from 'c/bookSpaceApp';
import getCatalogAndRates from '@salesforce/apex/BookSpaceController.getCatalogAndRates';

jest.mock(
    '@salesforce/apex/BookSpaceController.getCatalogAndRates',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

const MOCK_CATALOG = {
    spaces: [
        {
            id: 'a01000000000001AAA',
            name: 'Orion Boardroom',
            spaceCode: 'WS-MR-01',
            category: 'Meeting Room',
            capacity: 12,
            hourlyRateUsd: 65,
            floorLabel: 'Level 14 • North Wing',
            amenities: ['4K Display', 'Fiber Wi-Fi']
        }
    ],
    fxInfo: {
        baseCurrency: 'USD',
        usdRate: 1,
        idrRate: 15850,
        sgdRate: 1.34,
        isLive: true,
        sourceLabel: 'Frankfurter Live FX',
        rateDate: '2026-11-30'
    }
};

describe('c-book-space-app', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('loads catalog with live FX badge, switches currencies, and renders empty state with reset', async () => {
        getCatalogAndRates.mockResolvedValueOnce(MOCK_CATALOG);
        getCatalogAndRates.mockResolvedValueOnce({ ...MOCK_CATALOG, spaces: [] });
        getCatalogAndRates.mockResolvedValueOnce(MOCK_CATALOG);

        const element = createElement('c-book-space-app', { is: BookSpaceApp });
        document.body.appendChild(element);

        await flushPromises();

        expect(element.shadowRoot.querySelector('.fx-text').textContent).toContain('Live FX');
        expect(element.shadowRoot.querySelectorAll('c-space-card').length).toBe(1);

        // Toggle currency to IDR.
        element.shadowRoot.querySelector('button[data-currency="IDR"]').click();
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('c-space-card').selectedCurrency).toBe('IDR');

        // Filter to Event Hall which returns 0 spaces -> empty state + Reset Filters.
        element.shadowRoot.querySelector('button[data-category="Event Hall"]').click();
        await flushPromises();

        expect(element.shadowRoot.querySelector('.empty-state')).not.toBeNull();
        element.shadowRoot.querySelector('.empty-state .primary-action-btn').click();
        await flushPromises();

        expect(element.shadowRoot.querySelectorAll('c-space-card').length).toBe(1);
    });
});
