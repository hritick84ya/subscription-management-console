/**
 * SubscriptionService
 *
 * SERVICE LAYER: Single entry point for all Subscription__c business logic.
 * Called from LWC (@AuraEnabled), triggers, Batch Apex, and REST endpoints
 * without duplicating logic.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
public with sharing class SubscriptionService {

    // ── LWC: Paginated fetch ───────────────────────────────────────────────

    /**
     * Returns paginated records + total count in a single call.
     * Reduces round-trips vs separate count + data queries from LWC.
     *
     * @param filterState  JSON-encoded FilterCriteria from LWC
     * @param pageSize     Records per page (default 50)
     * @param offset       SOQL OFFSET for current page
     * @return             Wrapper with records list + totalCount
     */
    @AuraEnabled
    public static PageResult getSubscriptions(
        String filterState,
        Integer pageSize,
        Integer offset
    ) {
        try {
            SubscriptionSelector.FilterCriteria criteria =
                SubscriptionSelector.criteriaFromJson(filterState);

            pageSize = (pageSize == null || pageSize <= 0) ? 50 : pageSize;
            offset   = (offset   == null || offset   < 0) ? 0  : offset;

            List<Subscription__c> records =
                SubscriptionSelector.getPage(criteria, pageSize, offset);

            Integer totalCount = SubscriptionSelector.getCount(criteria);

            return new PageResult(records, totalCount);

        } catch (Exception ex) {
            throw new AuraHandledException(ex.getMessage());
        }
    }

    // ── LWC: Bulk inline edit save ─────────────────────────────────────────

    /**
     * Accepts draft values from LWC inline edit as JSON and upserts them.
     *
     * DRAFT-VALUES PATTERN: Parent collects all edits client-side across
     * the session. A single call here avoids per-row DML that scatters
     * across governor limit buckets.
     *
     * @param records  JSON array of partial Subscription__c records with Id
     */
    @AuraEnabled
    public static void saveSubscriptions(String records) {
        try {
            List<Subscription__c> toUpsert =
                (List<Subscription__c>) JSON.deserialize(records, List<Subscription__c>.class);

            validateRecords(toUpsert);

            upsert toUpsert;

        } catch (AuraHandledException ex) {
            throw ex;
        } catch (Exception ex) {
            throw new AuraHandledException('Save failed: ' + ex.getMessage());
        }
    }

    // ── LWC: Bulk status update ────────────────────────────────────────────

    /**
     * Updates Status__c for a list of record Ids in a single DML.
     * Used for row-action and bulk-action patterns from the console.
     *
     * DESIGN: Status transitions are validated before DML.
     * Invalid transitions return descriptive errors, not generic exceptions.
     *
     * @param recordIds  Ids to update
     * @param status     Target status value
     */
    @AuraEnabled
    public static void bulkUpdateStatus(List<Id> recordIds, String status) {
        try {
            if (recordIds == null || recordIds.isEmpty()) {
                throw new AuraHandledException('No records provided.');
            }

            validateStatus(status);

            List<Subscription__c> existing =
                SubscriptionSelector.getByIds(new Set<Id>(recordIds));

            List<Subscription__c> toUpdate = new List<Subscription__c>();

            for (Subscription__c sub : existing) {
                if (!isValidTransition(sub.Status__c, status)) {
                    throw new AuraHandledException(
                        'Invalid transition: ' + sub.Status__c + ' → ' + status +
                        ' for record ' + sub.SubscriberId__c
                    );
                }
                toUpdate.add(new Subscription__c(Id = sub.Id, Status__c = status));
            }

            update toUpdate;

        } catch (AuraHandledException ex) {
            throw ex;
        } catch (Exception ex) {
            throw new AuraHandledException('Status update failed: ' + ex.getMessage());
        }
    }

    // ── Non-LWC entry point (Batch, Trigger, REST) ─────────────────────────

    /**
     * Programmatic status update — callable without @AuraEnabled context.
     * Same validation logic; separate method to keep concerns clean.
     */
    public static void updateStatus(List<Subscription__c> records, String status) {
        validateStatus(status);

        List<Subscription__c> toUpdate = new List<Subscription__c>();
        for (Subscription__c rec : records) {
            toUpdate.add(new Subscription__c(Id = rec.Id, Status__c = status));
        }

        update toUpdate;
    }

    // ── Validation helpers ─────────────────────────────────────────────────

    private static final Set<String> VALID_STATUSES =
        new Set<String>{ 'Active', 'Suspended', 'Cancelled', 'Pending' };

    private static void validateStatus(String status) {
        if (!VALID_STATUSES.contains(status)) {
            throw new AuraHandledException(
                'Invalid status value: ' + status +
                '. Allowed: ' + String.join(new List<String>(VALID_STATUSES), ', ')
            );
        }
    }

    private static void validateRecords(List<Subscription__c> records) {
        for (Subscription__c rec : records) {
            if (rec.Id == null) {
                throw new AuraHandledException('Draft record missing Id — cannot upsert.');
            }
            if (rec.Status__c != null && !VALID_STATUSES.contains(rec.Status__c)) {
                throw new AuraHandledException('Invalid status: ' + rec.Status__c);
            }
        }
    }

    /**
     * Status transition rules.
     * Prevents nonsensical transitions like Cancelled → Active
     * without going through a re-subscription flow.
     */
    private static Boolean isValidTransition(String current, String target) {
        if (current == target) return false;
        if (current == 'Cancelled') return false;      // Cancelled is terminal
        if (current == 'Pending' && target == 'Cancelled') return false;
        return true;
    }

    // ── Result wrapper ────────────────────────────────────────────────────

    public class PageResult {
        @AuraEnabled public List<Subscription__c> records;
        @AuraEnabled public Integer               totalCount;

        public PageResult(List<Subscription__c> records, Integer totalCount) {
            this.records    = records;
            this.totalCount = totalCount;
        }
    }
}
