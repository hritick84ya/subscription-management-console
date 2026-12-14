import { createElement } from 'lwc';
import SubscriptionDataTable from 'c/subscriptionDataTable';

const rows = (n, start = 0) =>
    Array.from({ length: n }, (_, i) => ({ Id: `a00${String(start + i).padStart(15, '0')}`, Name: `SUB-${start + i}` }));

describe('c-subscription-data-table', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    function mount(props) {
        const element = createElement('c-subscription-data-table', { is: SubscriptionDataTable });
        Object.assign(element, props);
        document.body.appendChild(element);
        return element;
    }
    const q = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);

    it('shows the row range and a capped total', () => {
        const el = mount({ records: rows(50), pageNumber: 3, pageSize: 50, totalCount: 40000, countCapped: true, hasMore: true });
        expect(q(el, 'range').textContent).toContain('101–150 of 40,000+');
        expect(q(el, 'page').textContent).toBe('Page 3');
    });

    it('disables previous on page 1 and next when there is no next page', () => {
        const el = mount({ records: rows(10), pageNumber: 1, totalCount: 10, hasMore: false });
        expect(q(el, 'previous').disabled).toBe(true);
        expect(q(el, 'first').disabled).toBe(true);
        expect(q(el, 'next').disabled).toBe(true);
    });

    it('emits pagechange with a direction', () => {
        const el = mount({ records: rows(50), pageNumber: 2, totalCount: 500, hasMore: true });
        const handler = jest.fn();
        el.addEventListener('pagechange', handler);

        q(el, 'next').click();
        q(el, 'previous').click();
        q(el, 'first').click();

        expect(handler.mock.calls.map((c) => c[0].detail.direction)).toEqual(['next', 'previous', 'first']);
    });

    it('emits pagesizechange as a number', () => {
        const el = mount({ records: rows(5), totalCount: 5 });
        const handler = jest.fn();
        el.addEventListener('pagesizechange', handler);

        q(el, 'page-size').dispatchEvent(new CustomEvent('change', { detail: { value: '100' } }));

        expect(handler.mock.calls[0][0].detail).toEqual({ pageSize: 100 });
    });

    it('re-emits datatable save, sort and selection for the parent', () => {
        const el = mount({ records: rows(3), totalCount: 3 });
        const save = jest.fn();
        const sort = jest.fn();
        const selection = jest.fn();
        el.addEventListener('save', save);
        el.addEventListener('sort', sort);
        el.addEventListener('selectionchange', selection);

        const table = el.shadowRoot.querySelector('lightning-datatable');
        table.dispatchEvent(new CustomEvent('save', { detail: { draftValues: [{ Id: '1', PlanType__c: 'Print' }] } }));
        table.dispatchEvent(new CustomEvent('sort', { detail: { fieldName: 'Name', sortDirection: 'desc' } }));
        table.dispatchEvent(new CustomEvent('rowselection', { detail: { selectedRows: [{ Id: '1' }] } }));

        expect(save.mock.calls[0][0].detail.draftValues).toHaveLength(1);
        expect(sort.mock.calls[0][0].detail).toEqual({ fieldName: 'Name', sortDirection: 'desc' });
        expect(selection.mock.calls[0][0].detail.selectedRows).toEqual([{ Id: '1' }]);
    });

    it('shows the empty state only when not loading', async () => {
        const el = mount({ records: [], totalCount: 0, isLoading: true });
        expect(q(el, 'empty')).toBeNull();
        el.isLoading = false;
        await Promise.resolve();
        expect(q(el, 'empty')).not.toBeNull();
    });
});
