import { createElement } from 'lwc';
import SubscriptionFilters from 'c/subscriptionFilters';

describe('c-subscription-filters', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    function mount() {
        const element = createElement('c-subscription-filters', { is: SubscriptionFilters });
        document.body.appendChild(element);
        const handler = jest.fn();
        element.addEventListener('filterchange', handler);
        return { element, handler };
    }

    function change(element, name, value) {
        // name is a property on the base-component stubs, not a DOM attribute
        const field = [...element.shadowRoot.querySelectorAll('lightning-combobox, lightning-input')].find(
            (f) => f.name === name
        );
        field.value = value;
        field.dispatchEvent(new CustomEvent('change'));
    }

    it('emits the full filter state when a field changes', async () => {
        const { element, handler } = mount();
        change(element, 'status', 'Active');
        change(element, 'searchTerm', 'SUB-1');
        await Promise.resolve();

        expect(handler).toHaveBeenCalledTimes(2);
        expect(handler.mock.calls[1][0].detail).toEqual({
            status: 'Active',
            planType: '',
            startDateFromStr: '',
            startDateToStr: '',
            searchTerm: 'SUB-1'
        });
    });

    it('clear resets every field and emits once', async () => {
        const { element, handler } = mount();
        change(element, 'planType', 'Print');
        handler.mockClear();

        element.shadowRoot.querySelector('lightning-button').click();
        await Promise.resolve();

        expect(handler).toHaveBeenCalledTimes(1);
        expect(Object.values(handler.mock.calls[0][0].detail).every((v) => v === '')).toBe(true);
    });
});
