/**
 * SubscriptionService
 *
 * SERVICE LAYER: single entry point for Subscription__c business logic,
 * called from the LWC console (@AuraEnabled), from SubscriptionBatchUpdate
 * and from anonymous Apex, so the rules live in one place.
 *
 * SECURITY: reads go through SubscriptionSelector (user mode) and every DML
 * statement runs "as user", so a user without edit access on the object or
 * field gets an error instead of a silent system-mode write.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
public with sharing class SubscriptionService {

    public static final Integer DEFAULT_PAGE_SIZE = 50;
    public static final Integer MAX_PAGE_SIZE     = 200;

    /** Largest synchronous status update; above this use SubscriptionBatchUpdate.launch(). */
    public static final Integer MAX_SYNC_UPDATE = 200;

    /** Fields the console may change through inline edit. Status has its own rules. */
    public static final Set<String> INLINE_EDITABLE_FIELDS =
        new Set<String>{ 'PlanType__c', 'StartDate__c', 'EndDate__c' };

    public static final Set<String> VALID_STATUSES =
        new Set<String>{ 'Active', 'Suspended', 'Cancelled', 'Pending' };

    // ── LWC: paginated fetch ───────────────────────────────────────────────

    /**
     * Returns one page plus the (capped) total in a single round trip.
     *
     * @param filterState    JSON-encoded SubscriptionSelector.FilterCriteria
     * @param pageSize       rows per page (1–200, default 50)
     * @param sortField      one of SubscriptionSelector.SORTABLE_FIELDS (default Name)
     * @param sortDirection  'asc' or 'desc' (default asc)
     * @param afterValue     keyset cursor: sort value of the previous page's last row
     * @param afterId        keyset cursor: Id of the previous page's last row; null for page 1
     */
    @AuraEnabled
    public static PageResult getSubscriptions(
        String filterState,
        Integer pageSize,
        String sortField,
        String sortDirection,
        String afterValue,
        Id afterId
    ) {
        try {
            SubscriptionSelector.PageRequest pageRequest = new SubscriptionSelector.PageRequest();
            pageRequest.pageSize = (pageSize == null || pageSize <= 0)
                ? DEFAULT_PAGE_SIZE
                : Math.min(pageSize, MAX_PAGE_SIZE);
            pageRequest.sortField = String.isBlank(sortField) ? 'Name' : sortField;
            if (!SubscriptionSelector.SORTABLE_FIELDS.contains(pageRequest.sortField)) {
                throw new IllegalArgumentException(
                    'Cannot sort by ' + pageRequest.sortField + '. Allowed: ' +
                    String.join(new List<String>(SubscriptionSelector.SORTABLE_FIELDS), ', ')
                );
            }
            pageRequest.ascending  = sortDirection != 'desc';
            pageRequest.afterValue = String.isBlank(afterValue) ? null : afterValue;
            pageRequest.afterId    = afterId;

            SubscriptionSelector.FilterCriteria criteria =
                SubscriptionSelector.criteriaFromJson(filterState);

            List<Subscription__c> rows = SubscriptionSelector.getPage(criteria, pageRequest);
            Boolean hasMore = rows.size() > pageRequest.pageSize;
            if (hasMore) {
                rows.remove(rows.size() - 1);
            }

            Integer totalCount = SubscriptionSelector.getCount(criteria);
            return new PageResult(
                rows,
                totalCount,
                totalCount >= SubscriptionSelector.getCountCap(),
                hasMore
            );
        } catch (Exception ex) {
            throw auraError(ex.getMessage());
        }
    }

    // ── LWC: inline edit save ──────────────────────────────────────────────

    /**
     * Saves the datatable's draft values in one DML statement.
     * Only INLINE_EDITABLE_FIELDS may change; status goes through bulkUpdateStatus.
     *
     * @param records  JSON array of partial Subscription__c records, each with an Id
     */
    @AuraEnabled
    public static void saveSubscriptions(String records) {
        List<Subscription__c> drafts;
        try {
            drafts = (List<Subscription__c>) JSON.deserialize(records, List<Subscription__c>.class);
        } catch (Exception ex) {
            throw auraError('Could not read the changes: ' + ex.getMessage());
        }
        if (drafts == null || drafts.isEmpty()) {
            throw auraError('No changes to save.');
        }

        Set<String> planTypes = picklistValues(Subscription__c.PlanType__c);
        List<Subscription__c> toUpdate = new List<Subscription__c>();

        for (Subscription__c draft : drafts) {
            if (draft.Id == null) {
                throw auraError('Draft record missing Id — cannot save.');
            }
            Subscription__c clean = new Subscription__c(Id = draft.Id);
            for (String field : draft.getPopulatedFieldsAsMap().keySet()) {
                if (field == 'Id') {
                    continue;
                }
                if (!INLINE_EDITABLE_FIELDS.contains(field)) {
                    throw auraError(
                        field + ' cannot be changed here. ' +
                        (field == 'Status__c' ? 'Use the Activate, Suspend or Cancel actions.' : '')
                    );
                }
                clean.put(field, draft.get(field));
            }
            if (clean.PlanType__c != null && !planTypes.contains(clean.PlanType__c)) {
                throw auraError(
                    'Plan Type must be one of: ' + String.join(new List<String>(planTypes), ', ') + '.'
                );
            }
            if (clean.StartDate__c != null && clean.EndDate__c != null
                    && clean.EndDate__c < clean.StartDate__c) {
                throw auraError('End Date cannot be before Start Date.');
            }
            toUpdate.add(clean);
        }

        try {
            update as user toUpdate;
        } catch (DmlException ex) {
            throw auraError('Save failed: ' + ex.getDmlMessage(0));
        } catch (Exception ex) {
            throw auraError('Save failed: ' + ex.getMessage());
        }
    }

    // ── LWC: status change ─────────────────────────────────────────────────

    /**
     * Moves up to MAX_SYNC_UPDATE records to a new status in one DML statement.
     * All-or-nothing: if any record cannot make the transition, nothing changes
     * and the error names the records that blocked it.
     */
    @AuraEnabled
    public static void bulkUpdateStatus(List<Id> recordIds, String status) {
        if (recordIds == null || recordIds.isEmpty()) {
            throw auraError('No records provided.');
        }
        if (recordIds.size() > MAX_SYNC_UPDATE) {
            throw auraError(
                'Select at most ' + MAX_SYNC_UPDATE + ' records. ' +
                'For larger updates run SubscriptionBatchUpdate.launch().'
            );
        }
        if (!VALID_STATUSES.contains(status)) {
            throw auraError(
                'Invalid status value: ' + status + '. Allowed: ' +
                String.join(new List<String>(VALID_STATUSES), ', ')
            );
        }

        List<Subscription__c> toUpdate = new List<Subscription__c>();
        List<String> blocked = new List<String>();

        try {
            for (Subscription__c sub : SubscriptionSelector.getByIds(new Set<Id>(recordIds))) {
                if (isValidTransition(sub.Status__c, status)) {
                    toUpdate.add(new Subscription__c(Id = sub.Id, Status__c = status));
                } else {
                    blocked.add(sub.SubscriberId__c + ' (' + sub.Status__c + ')');
                }
            }
        } catch (Exception ex) {
            throw auraError('Status update failed: ' + ex.getMessage());
        }

        if (!blocked.isEmpty()) {
            throw auraError(
                'Invalid transition to ' + status + ' for ' + blocked.size() + ' record(s): ' +
                String.join(firstN(blocked, 5), ', ') + (blocked.size() > 5 ? ', …' : '')
            );
        }
        if (toUpdate.isEmpty()) {
            throw auraError('None of the selected records could be found.');
        }

        try {
            update as user toUpdate;
        } catch (DmlException ex) {
            throw auraError('Status update failed: ' + ex.getDmlMessage(0));
        } catch (Exception ex) {
            throw auraError('Status update failed: ' + ex.getMessage());
        }
    }

    // ── Rules ──────────────────────────────────────────────────────────────

    /**
     * Status transition rules, shared by the console and the batch job.
     * Cancelled is terminal; a Pending subscription is activated or suspended
     * before it can be cancelled; same-to-same is not a change.
     */
    public static Boolean isValidTransition(String current, String target) {
        if (current == target) return false;
        if (current == 'Cancelled') return false;
        if (current == 'Pending' && target == 'Cancelled') return false;
        return VALID_STATUSES.contains(target);
    }

    // ── Helpers ────────────────────────────────────────────────────────────

    /** AuraHandledException whose message is visible to the LWC and to tests. */
    @TestVisible
    private static AuraHandledException auraError(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }

    private static Set<String> picklistValues(Schema.SObjectField field) {
        Set<String> values = new Set<String>();
        for (Schema.PicklistEntry entry : field.getDescribe().getPicklistValues()) {
            if (entry.isActive()) {
                values.add(entry.getValue());
            }
        }
        return values;
    }

    private static List<String> firstN(List<String> items, Integer n) {
        List<String> result = new List<String>();
        for (Integer i = 0; i < Math.min(n, items.size()); i++) {
            result.add(items[i]);
        }
        return result;
    }

    // ── Result wrapper ─────────────────────────────────────────────────────

    public class PageResult {
        @AuraEnabled public List<Subscription__c> records;
        @AuraEnabled public Integer totalCount;
        @AuraEnabled public Boolean countCapped;  // true: totalCount is a lower bound
        @AuraEnabled public Boolean hasMore;      // true: another page exists

        public PageResult(List<Subscription__c> records, Integer totalCount, Boolean countCapped, Boolean hasMore) {
            this.records     = records;
            this.totalCount  = totalCount;
            this.countCapped = countCapped;
            this.hasMore     = hasMore;
        }
    }
}
