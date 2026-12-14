/**
 * SubscriptionSelector
 *
 * SELECTOR PATTERN: all SOQL for Subscription__c lives here.
 *
 * SECURITY: every query runs in user mode (WITH USER_MODE / AccessLevel.USER_MODE),
 * so object, field and sharing access are enforced for whoever is signed in.
 * Every filter value is a bind variable; nothing typed by the user is
 * concatenated into SOQL.
 *
 * PAGINATION: keyset ("seek") pagination, not OFFSET.
 * SOQL OFFSET stops at 2,000 rows (NUMBER_OUTSIDE_VALID_RANGE), so a console
 * that pages through 10K+ records cannot use it. Each page instead asks for
 * the rows that sort after the last row of the previous page:
 *
 *   ORDER BY <field> ASC NULLS LAST, Id ASC
 *   WHERE (<field> > :lastValue) OR (<field> = :lastValue AND Id > :lastId)
 *         OR <field> = null
 *
 * Id is the tie-breaker, so the order is total and no row is skipped or
 * repeated, however many rows share a value. Every page costs the same,
 * whether it is page 1 or page 400.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
public with sharing class SubscriptionSelector {

    /** Fields the console may sort by. Picklists are excluded: SOQL cannot use < or > on them. */
    public static final Set<String> SORTABLE_FIELDS =
        new Set<String>{ 'Name', 'SubscriberId__c', 'StartDate__c', 'EndDate__c' };

    private static final Set<String> DATE_FIELDS = new Set<String>{ 'StartDate__c', 'EndDate__c' };

    private static final String BASE_FIELDS =
        'Id, Name, SubscriberId__c, Status__c, PlanType__c, StartDate__c, EndDate__c';

    /**
     * COUNT() rows count toward the 50,000 query-row limit, so the total is
     * counted up to this cap and shown as "40,000+" beyond it.
     */
    @TestVisible
    private static Integer countCap = 40000;

    // ── Paginated query ────────────────────────────────────────────────────

    /**
     * Returns up to pageRequest.pageSize + 1 rows. The extra row only tells
     * the caller whether another page exists; the service trims it off.
     */
    public static List<Subscription__c> getPage(FilterCriteria criteria, PageRequest pageRequest) {
        Map<String, Object> binds = new Map<String, Object>();
        List<String> conditions = filterConditions(criteria, binds);

        String field = pageRequest.sortField;
        Boolean ascending = pageRequest.ascending;
        String seek = ascending ? '>' : '<';

        if (pageRequest.afterId != null) {
            binds.put('afterId', pageRequest.afterId);
            if (pageRequest.afterValue == null) {
                // The previous page ended inside the null block, which sorts last.
                conditions.add('(' + field + ' = null AND Id ' + seek + ' :afterId)');
            } else {
                binds.put('afterValue', typedValue(field, pageRequest.afterValue));
                conditions.add(
                    '(' + field + ' ' + seek + ' :afterValue' +
                    ' OR (' + field + ' = :afterValue AND Id ' + seek + ' :afterId)' +
                    ' OR ' + field + ' = null)'
                );
            }
        }

        binds.put('rowLimit', pageRequest.pageSize + 1);
        String direction = ascending ? 'ASC' : 'DESC';
        String query =
            'SELECT ' + BASE_FIELDS + ' FROM Subscription__c' +
            whereClause(conditions) +
            ' ORDER BY ' + field + ' ' + direction + ' NULLS LAST, Id ' + direction +
            ' LIMIT :rowLimit';

        return Database.queryWithBinds(query, binds, AccessLevel.USER_MODE);
    }

    /** Count for the same filter, capped at countCap. */
    public static Integer getCount(FilterCriteria criteria) {
        Map<String, Object> binds = new Map<String, Object>();
        String query =
            'SELECT COUNT() FROM Subscription__c' +
            whereClause(filterConditions(criteria, binds)) +
            ' LIMIT :countCap';
        binds.put('countCap', countCap);
        return Database.countQueryWithBinds(query, binds, AccessLevel.USER_MODE);
    }

    public static Integer getCountCap() {
        return countCap;
    }

    /** Fetch by Ids, used before status changes. */
    public static List<Subscription__c> getByIds(Set<Id> recordIds) {
        return [
            SELECT Id, SubscriberId__c, Status__c, PlanType__c, StartDate__c, EndDate__c
            FROM Subscription__c
            WHERE Id IN :recordIds
            WITH USER_MODE
        ];
    }

    // ── Query building ─────────────────────────────────────────────────────

    private static List<String> filterConditions(FilterCriteria criteria, Map<String, Object> binds) {
        List<String> conditions = new List<String>();
        if (criteria == null) {
            return conditions;
        }
        if (String.isNotBlank(criteria.status)) {
            binds.put('status', criteria.status);
            conditions.add('Status__c = :status');
        }
        if (String.isNotBlank(criteria.planType)) {
            binds.put('planType', criteria.planType);
            conditions.add('PlanType__c = :planType');
        }
        if (String.isNotBlank(criteria.searchTerm)) {
            binds.put('searchTerm', '%' + escapeLike(criteria.searchTerm.trim()) + '%');
            conditions.add('SubscriberId__c LIKE :searchTerm');
        }
        if (String.isNotBlank(criteria.startDateFromStr)) {
            binds.put('startFrom', parseDate(criteria.startDateFromStr, 'Start From'));
            conditions.add('StartDate__c >= :startFrom');
        }
        if (String.isNotBlank(criteria.startDateToStr)) {
            binds.put('startTo', parseDate(criteria.startDateToStr, 'Start To'));
            conditions.add('StartDate__c <= :startTo');
        }
        return conditions;
    }

    private static String whereClause(List<String> conditions) {
        return conditions.isEmpty() ? '' : ' WHERE ' + String.join(conditions, ' AND ');
    }

    /** % and _ typed by the user are matched literally, not as wildcards. */
    private static String escapeLike(String value) {
        return value.replace('\\', '\\\\').replace('%', '\\%').replace('_', '\\_');
    }

    private static Object typedValue(String field, String value) {
        return DATE_FIELDS.contains(field) ? (Object) parseDate(value, field) : (Object) value;
    }

    /** Dates arrive from lightning-input as ISO strings (YYYY-MM-DD). */
    private static Date parseDate(String value, String label) {
        if (!Pattern.matches('\\d{4}-\\d{2}-\\d{2}', value)) {
            throw new IllegalArgumentException(label + ' must be a date in YYYY-MM-DD format.');
        }
        try {
            return Date.valueOf(value);
        } catch (Exception ex) {
            throw new IllegalArgumentException(label + ' is not a valid date: ' + value);
        }
    }

    // ── DTOs ───────────────────────────────────────────────────────────────

    public class FilterCriteria {
        public String status;
        public String planType;
        public String searchTerm;
        public String startDateFromStr;  // YYYY-MM-DD
        public String startDateToStr;    // YYYY-MM-DD
    }

    /** One page request: sort, size and the keyset cursor (last row of the previous page). */
    public class PageRequest {
        public Integer pageSize;
        public String  sortField;
        public Boolean ascending;
        public String  afterValue;  // sort value of the previous page's last row (null = row had no value)
        public Id      afterId;     // Id of the previous page's last row (null = first page)
    }

    public static FilterCriteria criteriaFromJson(String jsonStr) {
        if (String.isBlank(jsonStr)) {
            return new FilterCriteria();
        }
        return (FilterCriteria) JSON.deserialize(jsonStr, FilterCriteria.class);
    }
}
