import { LightningElement, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

import getSubscriptions  from '@salesforce/apex/SubscriptionService.getSubscriptions';
import saveSubscriptions from '@salesforce/apex/SubscriptionService.saveSubscriptions';
import bulkUpdateStatus  from '@salesforce/apex/SubscriptionService.bulkUpdateStatus';

const STATUS_CONFIG = {
    'Active'    : { label: '● Active',    style: 'color:#1a7d1a; font-weight:600;' },
    'Suspended' : { label: '● Suspended', style: 'color:#b85c00; font-weight:600;' },
    'Cancelled' : { label: '● Cancelled', style: 'color:#c62828; font-weight:600;' },
    'Pending'   : { label: '● Pending',   style: 'color:#0070d2; font-weight:600;' }
};

// Static row actions — all options always present
// Invalid transitions blocked in handleRowAction with a toast
const ROW_ACTIONS = [
    { label: 'View Details', name: 'view'       },
    { label: 'Activate',     name: 'activate'   },
    { label: 'Suspend',      name: 'suspend'    },
    { label: 'Cancel',       name: 'cancel_sub' }
];

const COLUMNS = [
    { label: 'Subscriber ID', fieldName: 'SubscriberId__c', type: 'text', sortable: true },
    { label: 'Status',        fieldName: 'statusLabel',     type: 'text', sortable: true,
      cellAttributes: { style: { fieldName: 'statusStyle' }, alignment: 'left' } },
    { label: 'Plan Type',     fieldName: 'PlanType__c',     type: 'text', sortable: true, editable: true },
    { label: 'Start Date',    fieldName: 'StartDate__c',    type: 'date', sortable: true },
    { label: 'End Date',      fieldName: 'EndDate__c',      type: 'date', sortable: true },
    {
        label: 'Actions', type: 'action', fixedWidth: 100,
        typeAttributes: { rowActions: ROW_ACTIONS }
    }
];

// Valid transitions — Cancelled is terminal
const VALID_TRANSITIONS = {
    'Active'    : ['suspend', 'cancel_sub'],
    'Suspended' : ['activate', 'cancel_sub'],
    'Pending'   : ['activate', 'suspend', 'cancel_sub'],
    'Cancelled' : []
};

export default class SubscriptionConsole extends NavigationMixin(LightningElement) {

    @track subscriptions  = [];
    @track draftValues    = [];
    @track selectedRows   = [];
    @track filterState    = {};
    @track errorMessage   = null;

    totalRecords   = 0;
    currentPage    = 1;
    pageSize       = 50;
    isLoading      = false;
    columns        = COLUMNS;
    selectedRowIds = [];
    sortField      = 'SubscriberId__c';
    sortAsc        = true;

    connectedCallback() { this._load(); }

    // ── Computed ───────────────────────────────────────────────────────────
    get totalPages()     { return Math.max(1, Math.ceil(this.totalRecords / this.pageSize)); }
    get isFirstPage()    { return this.currentPage <= 1; }
    get isLastPage()     { return this.currentPage >= this.totalPages; }
    get hasDraftValues() { return this.draftValues.length > 0; }
    get hasSelectedRows(){ return this.selectedRows.length > 0; }
    get selectedLabel()  { return `Activate (${this.selectedRows.length})`; }
    get rowStart()       { return ((this.currentPage - 1) * this.pageSize) + 1; }
    get rowEnd()         { return Math.min(this.currentPage * this.pageSize, this.totalRecords); }
    get rowOffset()      { return (this.currentPage - 1) * this.pageSize; }
    get sortDirection()  { return this.sortAsc ? 'asc' : 'desc'; }

    // Smart bulk buttons — only show when a specific status is filtered
    // Never show when "All Statuses" selected — mixed records can't be bulk actioned safely
    get showBulkActivate() {
        const s = this.filterState.status;
        return this.hasSelectedRows && (s === 'Suspended' || s === 'Pending');
    }
    get showBulkSuspend() {
        const s = this.filterState.status;
        return this.hasSelectedRows && (s === 'Active' || s === 'Pending');
    }
    get showBulkCancel() {
        const s = this.filterState.status;
        return this.hasSelectedRows && (s === 'Active' || s === 'Suspended' || s === 'Pending');
    }

    // ── Load ───────────────────────────────────────────────────────────────
    _load() {
        this.isLoading = true;
        this.clearError();
        getSubscriptions({
            filterState : JSON.stringify(this.filterState),
            pageSize    : this.pageSize,
            offset      : (this.currentPage - 1) * this.pageSize
        })
        .then(result => {
            let records = result.records.map(r => {
                const cfg = STATUS_CONFIG[r.Status__c] || { label: r.Status__c, style: 'color:#444;font-weight:600;' };
                return { ...r, statusLabel: cfg.label, statusStyle: cfg.style };
            });
            this.subscriptions = this._sort(records);
            this.totalRecords  = result.totalCount;
        })
        .catch(error => { this.errorMessage = error?.body?.message || 'Failed to load records'; })
        .finally(() => { this.isLoading = false; });
    }

    _sort(records) {
        const f = this.sortField, asc = this.sortAsc;
        return [...records].sort((a, b) => {
            const av = a[f] || '', bv = b[f] || '';
            if (av < bv) return asc ? -1 : 1;
            if (av > bv) return asc ? 1 : -1;
            return 0;
        });
    }

    // ── Handlers ───────────────────────────────────────────────────────────
    handleSort(event) {
        this.sortField = event.detail.fieldName;
        this.sortAsc   = event.detail.sortDirection === 'asc';
        this.subscriptions = this._sort(this.subscriptions);
    }

    handleFilterChange(event) {
        this.filterState    = { ...event.detail };
        this.currentPage    = 1;
        this.draftValues    = [];
        this.selectedRows   = [];
        this.selectedRowIds = [];
        this._load();
    }

    handlePrev() { if (!this.isFirstPage) { this.currentPage--; this._load(); } }
    handleNext() { if (!this.isLastPage)  { this.currentPage++; this._load(); } }

    handlePageSizeChange(event) {
        this.pageSize    = Number(event.target.value);
        this.currentPage = 1;
        this._load();
    }

    handleSelectionChange(event) {
        this.selectedRows   = event.detail.selectedRows;
        this.selectedRowIds = this.selectedRows.map(r => r.Id);
    }

    handleSave(event) {
        const drafts = event?.detail?.draftValues || this.draftValues;
        if (!drafts.length) return;
        this.isLoading = true;
        saveSubscriptions({ records: JSON.stringify(drafts) })
        .then(() => { this.draftValues = []; this._toast('Success', 'Saved.', 'success'); this._load(); })
        .catch(error => { this.errorMessage = error?.body?.message || 'Save failed'; })
        .finally(() => { this.isLoading = false; });
    }

    handleCancelDrafts() { this.draftValues = []; }

    handleRowAction(event) {
        const { action, row } = event.detail;
        const statusMap = { activate: 'Active', suspend: 'Suspended', cancel_sub: 'Cancelled' };

        if (action.name === 'view') {
            window.open(`${window.location.origin}/lightning/r/Subscription__c/${row.Id}/view`, '_blank');
            return;
        }

        const allowed = VALID_TRANSITIONS[row.Status__c] || [];
        if (!allowed.includes(action.name)) {
            this._toast('Warning',
                `Cannot ${action.label.toLowerCase()} a ${row.Status__c} subscription.`,
                'warning');
            return;
        }

        this._updateStatus([row.Id], statusMap[action.name]);
    }

    handleBulkActivate() { this._updateStatus(this.selectedRowIds, 'Active');    }
    handleBulkSuspend()  { this._updateStatus(this.selectedRowIds, 'Suspended'); }
    handleBulkCancel()   { this._updateStatus(this.selectedRowIds, 'Cancelled'); }

    _updateStatus(ids, status) {
        if (!ids.length) return;
        this.isLoading = true;
        bulkUpdateStatus({ recordIds: ids, status })
        .then(() => {
            this.selectedRows = []; this.selectedRowIds = [];
            this._toast('Updated', `${ids.length} record(s) → ${status}.`, 'success');
            this._load();
        })
        .catch(error => { this.errorMessage = error?.body?.message || 'Update failed'; })
        .finally(() => { this.isLoading = false; });
    }

    clearError() { this.errorMessage = null; }
    _toast(title, message, variant) { this.dispatchEvent(new ShowToastEvent({ title, message, variant })); }
}
