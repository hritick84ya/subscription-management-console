/**
 * subscriptionFilters — Filter Bar Child
 *
 * DESIGN: Zero Apex coupling. This component is purely presentational
 * + a CustomEvent emitter. It knows nothing about how data is fetched.
 *
 * On every field change it dispatches a `filterchange` event with the
 * current filter payload. The parent decides when and how to reload.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */

import { LightningElement, track } from 'lwc';

const STATUS_OPTIONS = [
    { label: 'All Statuses', value: '' },
    { label: 'Active',       value: 'Active' },
    { label: 'Suspended',    value: 'Suspended' },
    { label: 'Cancelled',    value: 'Cancelled' },
    { label: 'Pending',      value: 'Pending' }
];

const PLAN_OPTIONS = [
    { label: 'All Plans',   value: '' },
    { label: 'Digital',     value: 'Digital' },
    { label: 'Print',       value: 'Print' },
    { label: 'Combo',       value: 'Combo' },
    { label: 'Premium',     value: 'Premium' }
];

export default class SubscriptionFilters extends LightningElement {

    @track status        = '';
    @track planType      = '';
    @track startDateFrom = '';
    @track startDateTo   = '';
    @track searchTerm    = '';

    statusOptions = STATUS_OPTIONS;
    planOptions   = PLAN_OPTIONS;

    /**
     * Single handler for all filter field changes.
     * Maps input name → internal state property, then dispatches.
     */
    handleChange(event) {
        const { name, value } = event.target;
        this[name] = value;
        this._dispatch();
    }

    handleClear() {
        this.status        = '';
        this.planType      = '';
        this.startDateFrom = '';
        this.startDateTo   = '';
        this.searchTerm    = '';
        this._dispatch();
    }

    /**
     * Dispatch `filterchange` with current filter state as detail.
     * Parent owns the decision of whether to debounce / reset page.
     */
    _dispatch() {
        this.dispatchEvent(
            new CustomEvent('filterchange', {
                detail: {
                    status           : this.status,
                    planType         : this.planType,
                    startDateFromStr : this.startDateFrom,
                    startDateToStr   : this.startDateTo,
                    searchTerm       : this.searchTerm
                }
            })
        );
    }
}
