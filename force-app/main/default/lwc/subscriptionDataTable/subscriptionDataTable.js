/**
 * subscriptionDataTable — Datatable Child
 *
 * DESIGN DECISIONS:
 *
 * 1. ZERO APEX COUPLING — this component imports no Apex methods.
 *    All data arrives via @api. All intent leaves via CustomEvent.
 *
 * 2. STATE OWNERSHIP — this component holds NO business state.
 *    Selected rows, draft values, pagination are all owned by parent.
 *    This component is a pure renderer + event dispatcher.
 *
 * 3. EVENTS DISPATCHED:
 *    - rowaction       → parent handles action routing
 *    - selectionchange → parent tracks selected rows
 *    - draftvalueschange → parent accumulates drafts for bulk save
 *    - pagechange      → parent triggers new Apex call with new offset
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */

import { LightningElement, api, track } from 'lwc';

const PAGE_SIZE_OPTIONS = [
    { label: '25',  value: '25'  },
    { label: '50',  value: '50'  },
    { label: '100', value: '100' }
];

export default class SubscriptionDataTable extends LightningElement {

    // ── @api inputs (all state owned by parent) ────────────────────────────
    @api data         = [];
    @api columns      = [];
    @api totalRecords = 0;
    @api pageNumber   = 1;
    @api pageSize     = 50;
    @api draftValues  = [];

    // ── Internal only ──────────────────────────────────────────────────────
    @track _selectedIds = [];

    pageSizeOptions = PAGE_SIZE_OPTIONS;

    // ── Computed properties ────────────────────────────────────────────────

    get noData() {
        return !this.data || this.data.length === 0;
    }

    get totalPages() {
        return Math.max(1, Math.ceil(this.totalRecords / this.pageSize));
    }

    get isFirstPage() {
        return this.pageNumber <= 1;
    }

    get isLastPage() {
        return this.pageNumber >= this.totalPages;
    }

    get rowStart() {
        return ((this.pageNumber - 1) * this.pageSize) + 1;
    }

    get rowEnd() {
        return Math.min(this.pageNumber * this.pageSize, this.totalRecords);
    }

    get _pageSizeStr() {
        return String(this.pageSize);
    }

    // ── Event handlers — all dispatch upward, no local state mutation ──────

    /**
     * Row action from lightning-datatable.
     * Re-dispatch as `rowaction` for parent routing.
     */
    handleRowAction(event) {
        this.dispatchEvent(
            new CustomEvent('rowaction', {
                detail: {
                    action : event.detail.action,
                    row    : event.detail.row
                }
            })
        );
    }

    /**
     * Row selection change.
     * Dispatch `selectionchange` with full selected-rows array.
     * Parent tracks; this component holds only IDs for the datatable key.
     */
    handleRowSelection(event) {
        const selectedRows = event.detail.selectedRows;
        this._selectedIds  = selectedRows.map(r => r.Id);

        this.dispatchEvent(
            new CustomEvent('selectionchange', {
                detail: { selectedRows }
            })
        );
    }

    /**
     * Inline edit save from lightning-datatable.
     * Re-dispatch as `draftvalueschange` for parent accumulation.
     *
     * Parent pattern: merge incoming drafts with existing Map<Id, draft>,
     * commit as single bulkified upsert on explicit Save button click.
     */
    handleSave(event) {
        this.dispatchEvent(
            new CustomEvent('draftvalueschange', {
                detail: { draftValues: event.detail.draftValues }
            })
        );
    }

    /**
     * Cancel inline edits — notify parent to clear its draft state.
     */
    handleCancel() {
        this.dispatchEvent(new CustomEvent('draftvalueschange', {
            detail: { draftValues: [] }
        }));
    }

    // ── Pagination ─────────────────────────────────────────────────────────

    handlePrev() {
        if (this.isFirstPage) return;
        this._emitPageChange(this.pageNumber - 1);
    }

    handleNext() {
        if (this.isLastPage) return;
        this._emitPageChange(this.pageNumber + 1);
    }

    handlePageSizeChange(event) {
        this.dispatchEvent(
            new CustomEvent('pagechange', {
                detail: { page: 1, pageSize: Number(event.target.value) }
            })
        );
    }

    _emitPageChange(page) {
        this.dispatchEvent(
            new CustomEvent('pagechange', {
                detail: { page, pageSize: this.pageSize }
            })
        );
    }
}
