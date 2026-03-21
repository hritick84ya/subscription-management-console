/**
 * SubscriptionSelector
 *
 * SELECTOR PATTERN: All SOQL for Subscription__c lives here.
 * No ad-hoc queries in service, trigger, or LWC controller classes.
 *
 * CRUD/FLS enforced via WITH SECURITY_ENFORCED on every query.
 * Every consumer of this selector inherits the enforcement automatically.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
public with sharing class SubscriptionSelector {

    // ── Field set — single place to add/remove queried fields ──────────────
    private static final String BASE_FIELDS =
        'Id, Name, SubscriberId__c, Status__c, PlanType__c, ' +
        'StartDate__c, EndDate__c, CreatedDate, LastModifiedDate';

    // ── Paginated query ────────────────────────────────────────────────────

    /**
     * Returns a page of Subscription__c records matching the filter.
     * Uses OFFSET-SOQL pagination.
     *
     * PAGINATION DECISION: OFFSET chosen over cursor-based.
     * Cursor-based requires a stable, unique sort field across pages.
     * At this org's volume (sub-100K active records per status bucket),
     * OFFSET gives predictable behaviour within governor limits.
     */
    public static List<Subscription__c> getPage(
        FilterCriteria criteria,
        Integer pageSize,
        Integer offset
    ) {
        String query = buildQuery(criteria) +
            ' ORDER BY CreatedDate DESC' +
            ' LIMIT :pageSize OFFSET :offset';

        return Database.query(query);
    }

    /**
     * Count query for the same filter — used for total/page calculation.
     * Separate query to avoid hitting LIMIT on count.
     */
    public static Integer getCount(FilterCriteria criteria) {
        String query = 'SELECT COUNT() FROM Subscription__c' +
            buildWhereClause(criteria) +
            ' WITH SECURITY_ENFORCED';

        return Database.countQuery(query);
    }

    /**
     * Fetch by Ids — used by batch and service layer updates.
     */
    public static List<Subscription__c> getByIds(Set<Id> recordIds) {
        return [
            SELECT Id, SubscriberId__c, Status__c, PlanType__c,
                   StartDate__c, EndDate__c
            FROM Subscription__c
            WHERE Id IN :recordIds
            WITH SECURITY_ENFORCED
        ];
    }

    // ── Query builder ──────────────────────────────────────────────────────

    private static String buildQuery(FilterCriteria criteria) {
        return 'SELECT ' + BASE_FIELDS +
               ' FROM Subscription__c' +
               buildWhereClause(criteria) +
               ' WITH SECURITY_ENFORCED';
    }

    private static String buildWhereClause(FilterCriteria criteria) {
        List<String> conditions = new List<String>();

        if (String.isNotBlank(criteria.status)) {
            conditions.add('Status__c = \'' + String.escapeSingleQuotes(criteria.status) + '\'');
        }
        if (String.isNotBlank(criteria.planType)) {
            conditions.add('PlanType__c = \'' + String.escapeSingleQuotes(criteria.planType) + '\'');
        }
        if (String.isNotBlank(criteria.searchTerm)) {
            String escaped = '%' + String.escapeSingleQuotes(criteria.searchTerm) + '%';
            conditions.add('SubscriberId__c LIKE \'' + escaped + '\'');
        }
        // Dates arrive as ISO strings (YYYY-MM-DD) from LWC date inputs
        // Use String fields to avoid locale format issues with Date.format()
        if (String.isNotBlank(criteria.startDateFromStr)) {
            conditions.add('StartDate__c >= ' + criteria.startDateFromStr);
        }
        if (String.isNotBlank(criteria.startDateToStr)) {
            conditions.add('StartDate__c <= ' + criteria.startDateToStr);
        }

        return conditions.isEmpty() ? '' : ' WHERE ' + String.join(conditions, ' AND ');
    }

    // ── Inner class: filter criteria DTO ──────────────────────────────────

    public class FilterCriteria {
        public String status;
        public String planType;
        public String searchTerm;
        public String startDateFromStr;  // ISO string YYYY-MM-DD from LWC
        public String startDateToStr;    // ISO string YYYY-MM-DD from LWC
    }

    /**
     * Deserialise FilterCriteria from JSON string sent by LWC.
     * Moved to top-level static method — Apex does not allow static methods on inner classes.
     */
    public static FilterCriteria criteriaFromJson(String jsonStr) {
        if (String.isBlank(jsonStr)) return new FilterCriteria();
        return (FilterCriteria) JSON.deserialize(jsonStr, FilterCriteria.class);
    }
}
