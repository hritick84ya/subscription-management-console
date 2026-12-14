/**
 * subscriptionConsole — parent container
 *
 * Owns all state: filters, sort, keyset page cursors, selection and drafts.
 * The two children are presentational:
 *   subscriptionFilters    → emits `filterchange`
 *   subscriptionDataTable  → emits `pagechange`, `pagesizechange`, `sort`,
 *                            `rowaction`, `selectionchange`, `save`, `cancel`
 * Only this component calls Apex.
 *
 * PAGINATION: keyset. `cursors[n]` is the last row of page n ({ value, id }),
 * so page n + 1 is requested with afterValue/afterId = cursors[n]. Going back
 * reuses a stored cursor, so every page costs one query whatever its number,
 * and there is no 2,000-row OFFSET ceiling.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

import getSubscriptions from '@salesforce/apex/SubscriptionService.getSubscriptions';
import saveSubscriptions from '@salesforce/apex/SubscriptionService.saveSubscriptions';
import bulkUpdateStatus from '@salesforce/apex/SubscriptionService.bulkUpdateStatus';

export const FILTER_DEBOUNCE_MS = 300;

const STATUS_DISPLAY = {
    Active: { icon: 'utility:success', cls: 'slds-text-color_success' },
    Suspended: { icon: 'utility:pause', cls: 'slds-text-color_weak' },
    Cancelled: { icon: 'utility:close', cls: 'slds-text-color_error' },
    Pending: { icon: 'utility:clock', cls: '' }
};

// action name → target status. Cancelled is terminal; Pending must be activated or suspended first.
const ACTION_STATUS = { activate: 'Active', suspend: 'Suspended', cancel_sub: 'Cancelled' };
export const VALID_ACTIONS = {
    Active: ['suspend', 'cancel_sub'],
    Suspended: ['activate', 'cancel_sub'],
    Pending: ['activate', 'suspend'],
    Cancelled: []
};
const ACTION_LABELS = { activate: 'Activate', suspend: 'Suspend', cancel_sub: 'Cancel subscription' };

// Only the actions that are valid for this row's status are offered.
function rowActions(row, doneCallback) {
    const actions = [{ label: 'View details', name: 'view' }];
    (VALID_ACTIONS[row.Status__c] || []).forEach((name) => actions.push({ label: ACTION_LABELS[name], name }));
    doneCallback(actions);
}

const COLUMNS = [
    { label: 'Subscription', fieldName: 'Name', type: 'text', sortable: true, initialWidth: 150 },
    { label: 'Subscriber ID', fieldName: 'SubscriberId__c', type: 'text', sortable: true },
    {
        label: 'Status',
        fieldName: 'Status__c',
        type: 'text',
        cellAttributes: { iconName: { fieldName: 'statusIcon' }, class: { fieldName: 'statusClass' } }
    },
    { label: 'Plan Type', fieldName: 'PlanType__c', type: 'text', editable: true },
    // date-local: Date fields have no time zone, so they must not be shifted by the browser's offset.
    { label: 'Start Date', fieldName: 'StartDate__c', type: 'date-local', sortable: true, editable: true },
    { label: 'End Date', fieldName: 'EndDate__c', type: 'date-local', sortable: true, editable: true },
    { type: 'action', typeAttributes: { rowActions } }
];

export default class SubscriptionConsole extends NavigationMixin(LightningElement) {
    columns = COLUMNS;

    records = [];
    totalCount = 0;
    countCapped = false;
    hasMore = false;

    pageNumber = 1;
    pageSize = 50;
    cursors = [null];

    sortedBy = 'Name';
    sortedDirection = 'asc';
    filterState = {};

    selectedRows = [];
    selectedRowIds = [];
    draftValues = [];

    isLoading = false;
    errorMessage = null;

    _requestId = 0;
    _filterTimer;

    connectedCallback() {
        this.load();
    }

    disconnectedCallback() {
        clearTimeout(this._filterTimer);
    }

    // ── Computed ───────────────────────────────────────────────────────────

    get hasSelection() {
        return this.selectedRows.length > 0;
    }
    get canBulkActivate() {
        return this._allSelectedAllow('activate');
    }
    get canBulkSuspend() {
        return this._allSelectedAllow('suspend');
    }
    get canBulkCancel() {
        return this._allSelectedAllow('cancel_sub');
    }
    get cannotBulkActivate() {
        return !this.canBulkActivate;
    }
    get cannotBulkSuspend() {
        return !this.canBulkSuspend;
    }
    get cannotBulkCancel() {
        return !this.canBulkCancel;
    }
    get selectionLabel() {
        return `${this.selectedRows.length} selected`;
    }

    _allSelectedAllow(action) {
        return this.hasSelection && this.selectedRows.every((r) => (VALID_ACTIONS[r.Status__c] || []).includes(action));
    }

    // ── Data ───────────────────────────────────────────────────────────────

    async load() {
        const requestId = ++this._requestId;
        const cursor = this.cursors[this.pageNumber - 1];
        this.isLoading = true;
        this.errorMessage = null;
        try {
            const result = await getSubscriptions({
                filterState: JSON.stringify(this.filterState),
                pageSize: this.pageSize,
                sortField: this.sortedBy,
                sortDirection: this.sortedDirection,
                afterValue: cursor ? cursor.value : null,
                afterId: cursor ? cursor.id : null
            });
            if (requestId !== this._requestId) {
                return; // a newer request (e.g. faster typing) superseded this one
            }
            this.records = result.records.map((r) => {
                const display = STATUS_DISPLAY[r.Status__c] || { icon: null, cls: '' };
                return { ...r, statusIcon: display.icon, statusClass: display.cls };
            });
            this.totalCount = result.totalCount;
            this.countCapped = result.countCapped;
            this.hasMore = result.hasMore;
            if (result.hasMore && this.records.length) {
                const last = this.records[this.records.length - 1];
                const value = last[this.sortedBy];
                this.cursors[this.pageNumber] = { value: value === undefined ? null : value, id: last.Id };
            }
            this.selectedRows = [];
            this.selectedRowIds = [];
        } catch (error) {
            if (requestId === this._requestId) {
                this.errorMessage = reduceError(error, 'Failed to load subscriptions.');
            }
        } finally {
            if (requestId === this._requestId) {
                this.isLoading = false;
            }
        }
    }

    _resetPaging() {
        this.pageNumber = 1;
        this.cursors = [null];
    }

    reload() {
        this._resetPaging();
        return this.load();
    }

    // ── Filters, sort, paging ──────────────────────────────────────────────

    handleFilterChange(event) {
        this.filterState = { ...event.detail };
        this.draftValues = [];
        clearTimeout(this._filterTimer);
        // Debounced so typing in the search box sends one request, not one per key.
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._filterTimer = setTimeout(() => this.reload(), FILTER_DEBOUNCE_MS);
    }

    handleSort(event) {
        this.sortedBy = event.detail.fieldName;
        this.sortedDirection = event.detail.sortDirection;
        this.reload();
    }

    handlePageChange(event) {
        const { direction } = event.detail;
        if (direction === 'next' && this.hasMore) {
            this.pageNumber += 1;
        } else if (direction === 'previous' && this.pageNumber > 1) {
            this.pageNumber -= 1;
        } else if (direction === 'first') {
            this.pageNumber = 1;
        } else {
            return;
        }
        this.load();
    }

    handlePageSizeChange(event) {
        this.pageSize = event.detail.pageSize;
        this.reload();
    }

    // ── Selection and actions ──────────────────────────────────────────────

    handleSelectionChange(event) {
        this.selectedRows = event.detail.selectedRows;
        this.selectedRowIds = this.selectedRows.map((r) => r.Id);
    }

    handleRowAction(event) {
        const { action, row } = event.detail;
        if (action.name === 'view') {
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: row.Id, objectApiName: 'Subscription__c', actionName: 'view' }
            });
            return;
        }
        this.updateStatus([row.Id], ACTION_STATUS[action.name]);
    }

    handleBulkActivate() {
        this.updateStatus(this.selectedRowIds, 'Active');
    }
    handleBulkSuspend() {
        this.updateStatus(this.selectedRowIds, 'Suspended');
    }
    handleBulkCancel() {
        this.updateStatus(this.selectedRowIds, 'Cancelled');
    }

    async updateStatus(ids, status) {
        if (!ids.length || !status) {
            return;
        }
        this.isLoading = true;
        try {
            await bulkUpdateStatus({ recordIds: ids, status });
            this.toast('Updated', `${ids.length} subscription(s) set to ${status}.`, 'success');
            await this.load(); // stay on the current page
        } catch (error) {
            this.errorMessage = reduceError(error, 'Status update failed.');
            this.isLoading = false;
        }
    }

    // ── Inline edit ────────────────────────────────────────────────────────

    async handleSave(event) {
        const drafts = event.detail.draftValues;
        if (!drafts || !drafts.length) {
            return;
        }
        this.isLoading = true;
        try {
            await saveSubscriptions({ records: JSON.stringify(drafts) });
            this.draftValues = [];
            this.toast('Saved', `${drafts.length} subscription(s) updated.`, 'success');
            await this.load();
        } catch (error) {
            this.draftValues = drafts; // keep the edits so the user can correct them
            this.errorMessage = reduceError(error, 'Save failed.');
            this.isLoading = false;
        }
    }

    handleCancelDrafts() {
        this.draftValues = [];
    }

    clearError() {
        this.errorMessage = null;
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}

function reduceError(error, fallback) {
    if (error && error.body) {
        if (error.body.message) {
            return error.body.message;
        }
        if (Array.isArray(error.body) && error.body.length) {
            return error.body.map((e) => e.message).join(', ');
        }
    }
    return (error && error.message) || fallback;
}
