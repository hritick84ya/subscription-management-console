import { createElement } from 'lwc';
import SubscriptionConsole, { FILTER_DEBOUNCE_MS } from 'c/subscriptionConsole';
import getSubscriptions from '@salesforce/apex/SubscriptionService.getSubscriptions';
import saveSubscriptions from '@salesforce/apex/SubscriptionService.saveSubscriptions';
import bulkUpdateStatus from '@salesforce/apex/SubscriptionService.bulkUpdateStatus';

jest.mock('@salesforce/apex/SubscriptionService.getSubscriptions', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/SubscriptionService.saveSubscriptions', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/SubscriptionService.bulkUpdateStatus', () => ({ default: jest.fn() }), { virtual: true });

const rec = (i, status = 'Active') => ({
    Id: `a00${String(i).padStart(15, '0')}`,
    Name: `SUB-${String(i).padStart(7, '0')}`,
    SubscriberId__c: `SUB-${100000 + i}`,
    Status__c: status,
    PlanType__c: 'Digital',
    StartDate__c: '2026-01-01'
});
const page = (from, n, hasMore, total = 120) => ({
    records: Array.from({ length: n }, (_, i) => rec(from + i)),
    totalCount: total,
    countCapped: false,
    hasMore
});

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

describe('c-subscription-console', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
        jest.useRealTimers();
    });

    async function mount() {
        const element = createElement('c-subscription-console', { is: SubscriptionConsole });
        document.body.appendChild(element);
        await flush();
        return element;
    }
    const table = (el) => el.shadowRoot.querySelector('c-subscription-data-table');

    it('loads page 1 with no cursor and passes rows to the table', async () => {
        getSubscriptions.mockResolvedValue(page(0, 50, true));
        const el = await mount();

        expect(getSubscriptions).toHaveBeenCalledWith(
            expect.objectContaining({ pageSize: 50, sortField: 'Name', sortDirection: 'asc', afterValue: null, afterId: null })
        );
        expect(table(el).records).toHaveLength(50);
        expect(table(el).records[0].statusIcon).toBe('utility:success');
        expect(table(el).hasMore).toBe(true);
    });

    it('requests the next page with the last row as keyset cursor, and reuses it going back', async () => {
        getSubscriptions.mockResolvedValueOnce(page(0, 50, true)).mockResolvedValueOnce(page(50, 50, true));
        const el = await mount();

        table(el).dispatchEvent(new CustomEvent('pagechange', { detail: { direction: 'next' } }));
        await flush();
        expect(getSubscriptions.mock.calls[1][0]).toEqual(
            expect.objectContaining({ afterValue: rec(49).Name, afterId: rec(49).Id })
        );
        expect(table(el).pageNumber).toBe(2);

        getSubscriptions.mockResolvedValueOnce(page(0, 50, true));
        table(el).dispatchEvent(new CustomEvent('pagechange', { detail: { direction: 'previous' } }));
        await flush();
        expect(getSubscriptions.mock.calls[2][0]).toEqual(expect.objectContaining({ afterValue: null, afterId: null }));
        expect(table(el).pageNumber).toBe(1);
    });

    it('does not page past the end', async () => {
        getSubscriptions.mockResolvedValue(page(0, 20, false, 20));
        const el = await mount();
        table(el).dispatchEvent(new CustomEvent('pagechange', { detail: { direction: 'next' } }));
        await flush();
        expect(getSubscriptions).toHaveBeenCalledTimes(1);
    });

    it('sorting resets to page 1 and asks the server to sort', async () => {
        getSubscriptions.mockResolvedValue(page(0, 50, true));
        const el = await mount();
        table(el).dispatchEvent(new CustomEvent('pagechange', { detail: { direction: 'next' } }));
        await flush();

        table(el).dispatchEvent(new CustomEvent('sort', { detail: { fieldName: 'StartDate__c', sortDirection: 'desc' } }));
        await flush();

        expect(getSubscriptions.mock.calls.at(-1)[0]).toEqual(
            expect.objectContaining({ sortField: 'StartDate__c', sortDirection: 'desc', afterId: null })
        );
        expect(table(el).pageNumber).toBe(1);
    });

    it('debounces filter changes into one request', async () => {
        getSubscriptions.mockResolvedValue(page(0, 5, false, 5));
        const el = await mount();
        jest.useFakeTimers();

        const filters = el.shadowRoot.querySelector('c-subscription-filters');
        ['S', 'SU', 'SUB'].forEach((term) =>
            filters.dispatchEvent(new CustomEvent('filterchange', { detail: { searchTerm: term } }))
        );
        jest.advanceTimersByTime(FILTER_DEBOUNCE_MS);
        jest.useRealTimers();
        await flush();

        expect(getSubscriptions).toHaveBeenCalledTimes(2);
        expect(JSON.parse(getSubscriptions.mock.calls[1][0].filterState)).toEqual({ searchTerm: 'SUB' });
    });

    it('enables a bulk action only when every selected row allows it', async () => {
        getSubscriptions.mockResolvedValue(page(0, 3, false, 3));
        const el = await mount();
        const q = (id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);

        table(el).dispatchEvent(
            new CustomEvent('selectionchange', { detail: { selectedRows: [rec(1, 'Active'), rec(2, 'Suspended')] } })
        );
        await flush();
        expect(q('bulk-cancel').disabled).toBe(false); // both can be cancelled
        expect(q('bulk-suspend').disabled).toBe(true); // Suspended cannot be suspended again
        expect(q('bulk-activate').disabled).toBe(true); // Active cannot be activated again

        bulkUpdateStatus.mockResolvedValue();
        q('bulk-cancel').click();
        await flush();
        expect(bulkUpdateStatus).toHaveBeenCalledWith({ recordIds: [rec(1).Id, rec(2).Id], status: 'Cancelled' });
    });

    it('keeps drafts and shows the server message when save fails', async () => {
        getSubscriptions.mockResolvedValue(page(0, 3, false, 3));
        saveSubscriptions.mockRejectedValue({ body: { message: 'Plan Type must be one of: Digital, Print.' } });
        const el = await mount();

        const drafts = [{ Id: rec(1).Id, PlanType__c: 'Gold' }];
        table(el).dispatchEvent(new CustomEvent('save', { detail: { draftValues: drafts } }));
        await flush();

        expect(table(el).draftValues).toEqual(drafts);
        expect(el.shadowRoot.querySelector('[data-id="error"]').textContent).toContain('Plan Type must be one of');
    });

    it('shows a load error', async () => {
        getSubscriptions.mockRejectedValue({ body: { message: 'Insufficient access' } });
        const el = await mount();
        expect(el.shadowRoot.querySelector('[data-id="error"]').textContent).toContain('Insufficient access');
    });
});
