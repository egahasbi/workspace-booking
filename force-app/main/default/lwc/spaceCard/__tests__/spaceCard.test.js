import { createElement } from '@lwc/engine-dom';
import SpaceCard from 'c/spaceCard';

const SAMPLE_SPACE = {
    id: 'a01000000000001AAA',
    name: 'Orion Boardroom',
    spaceCode: 'WS-MR-01',
    category: 'Meeting Room',
    capacity: 12,
    hourlyRateUsd: 65,
    floorLabel: 'Level 14 • North Wing',
    amenities: ['4K Display', 'Fiber Wi-Fi', 'Whiteboard']
};

const SAMPLE_FX = {
    baseCurrency: 'USD',
    usdRate: 1,
    idrRate: 16000,
    sgdRate: 1.35,
    isLive: true
};

describe('c-space-card', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('renders workspace details and converts hourly rate across currencies', async () => {
        const element = createElement('c-space-card', { is: SpaceCard });
        element.space = SAMPLE_SPACE;
        element.selectedCurrency = 'USD';
        element.fxInfo = SAMPLE_FX;
        document.body.appendChild(element);

        expect(element.shadowRoot.querySelector('.space-title').textContent).toBe('Orion Boardroom');
        expect(element.shadowRoot.querySelectorAll('.amenity-chip').length).toBe(3);
        expect(element.shadowRoot.querySelector('.price-amount').textContent).toBe('$65.00');

        element.selectedCurrency = 'IDR';
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.price-amount').textContent).toBe('Rp 1,040,000');
        expect(element.shadowRoot.querySelector('.price-usd-ref').textContent).toContain('$65.00');

        element.selectedCurrency = 'SGD';
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.price-amount').textContent).toBe('S$87.75');
    });

    it('dispatches selectspace event when booking CTA is clicked', () => {
        const element = createElement('c-space-card', { is: SpaceCard });
        element.space = SAMPLE_SPACE;
        element.selectedCurrency = 'USD';
        element.fxInfo = SAMPLE_FX;
        document.body.appendChild(element);

        const handler = jest.fn();
        element.addEventListener('selectspace', handler);

        element.shadowRoot.querySelector('.book-btn').click();
        expect(handler).toHaveBeenCalledTimes(1);
        expect(handler.mock.calls[0][0].detail.space.spaceCode).toBe('WS-MR-01');
    });
});
