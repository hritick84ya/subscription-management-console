/**
 * subscriptionDataTable — datatable + pager (child)
 *
 * 1. NO APEX: imports no Apex methods. Data arrives via @api; intent leaves via CustomEvent.
 * 2. NO BUSINESS STATE: selection, drafts, sort and paging are owned by the parent.
 * 3. EVENTS:
 *    - pagechange      { direction: 'first' | 'previous' | 'next' }
 *    - pagesizechange  { pageSize }
 *    - sort            { fieldName, sortDirection }
 *    - rowaction       { action, row }
 *    - selectionchange { selectedRows }
 *    - save            { draftValues }
 *    - cancel
 *
 * Keyset pagination moves one page at a time, so the pager offers
 * first / previous / next rather than jumping to page N.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
import { LightningElement, api } from 'lwc';

export const PAGE_SIZE_OPTIONS = [
    { label: '25 rows', value: '25' },
    { label: '50 rows', value: '50' },
    { label: '100 rows', value: '100' }
];

const numberFormat = new Intl.NumberFormat();

export default class SubscriptionDataTable extends LightningElement {
    @api records = [];
    @api columns = [];
    @api draftValues = [];
    @api selectedRowIds = [];
    @api sortedBy;
    @api sortedDirection = 'asc';
    @api pageNumber = 1;
    @api pageSize = 50;
    @api totalCount = 0;
    @api countCapped = false;
    @api hasMore = false;
    @api isLoading = false;

    pageSizeOptions = PAGE_SIZE_OPTIONS;

    // ── Computed ───────────────────────────────────────────────────────────

    get hasRecords() {
        return Array.isArray(this.records) && this.records.length > 0;
    }
    get showEmptyState() {
        return !this.hasRecords && !this.isLoading;
    }
    get rowOffset() {
        return (this.pageNumber - 1) * this.pageSize;
    }
    get rowStart() {
        return this.hasRecords ? numberFormat.format(this.rowOffset + 1) : '0';
    }
    get rowEnd() {
        return numberFormat.format(this.rowOffset + (this.hasRecords ? this.records.length : 0));
    }
    get totalLabel() {
        return numberFormat.format(this.totalCount || 0) + (this.countCapped ? '+' : '');
    }
    get pageLabel() {
        return `Page ${numberFormat.format(this.pageNumber)}`;
    }
    get isFirstPage() {
        return this.pageNumber <= 1 || this.isLoading;
    }
    get isLastPage() {
        return !this.hasMore || this.isLoading;
    }
    get pageSizeValue() {
        return String(this.pageSize);
    }

    // ── Datatable events → parent ──────────────────────────────────────────

    handleRowAction(event) {
        this._emit('rowaction', { action: event.detail.action, row: event.detail.row });
    }

    handleRowSelection(event) {
        this._emit('selectionchange', { selectedRows: event.detail.selectedRows });
    }

    handleSort(event) {
        this._emit('sort', { fieldName: event.detail.fieldName, sortDirection: event.detail.sortDirection });
    }

    handleSave(event) {
        this._emit('save', { draftValues: event.detail.draftValues });
    }

    handleCancel() {
        this._emit('cancel', {});
    }

    // ── Pager ──────────────────────────────────────────────────────────────

    handleFirst() {
        this._emit('pagechange', { direction: 'first' });
    }
    handlePrevious() {
        this._emit('pagechange', { direction: 'previous' });
    }
    handleNext() {
        this._emit('pagechange', { direction: 'next' });
    }

    handlePageSizeChange(event) {
        this._emit('pagesizechange', { pageSize: Number(event.detail.value) });
    }

    _emit(name, detail) {
        this.dispatchEvent(new CustomEvent(name, { detail }));
    }
}
