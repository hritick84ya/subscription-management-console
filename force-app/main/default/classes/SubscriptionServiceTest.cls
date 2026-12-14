/**
 * SubscriptionServiceTest
 *
 * - No seeAllData, no hard-coded Ids: data is built here.
 * - Keyset pagination is checked by walking every page and asserting that
 *   each record appears exactly once, including a walk past row 2,000
 *   (where SOQL OFFSET would fail) and walks over fields with null values.
 * - Security is checked with a user who has no access and one who has the
 *   Subscription_Console_Access permission set.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
@IsTest
private class SubscriptionServiceTest {

    private static final Integer BASE_ROWS = 210;
    private static final String  CONSOLE_ALIAS = 'smccons';

    @TestSetup
    static void makeData() {
        // Queries and DML run in user mode, so tests run as a user with the same
        // permission set a real console user gets. runAs keeps the user setup
        // apart from the Subscription__c inserts (no mixed-DML error).
        System.runAs(new User(Id = UserInfo.getUserId())) {
            User consoleUser = newStandardUser(CONSOLE_ALIAS);
            insert new PermissionSetAssignment(
                AssigneeId = consoleUser.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'Subscription_Console_Access'].Id
            );
        }
        insert buildSubscriptions(0, BASE_ROWS);
    }

    private static User consoleUser() {
        return [SELECT Id FROM User WHERE Alias = :CONSOLE_ALIAS ORDER BY CreatedDate DESC LIMIT 1];
    }

    /** 100 Active, 70 Suspended, 40 Pending; plan types rotate; every 10th row has no End Date. */
    private static List<Subscription__c> buildSubscriptions(Integer start, Integer count) {
        List<Subscription__c> subs = new List<Subscription__c>();
        for (Integer i = start; i < start + count; i++) {
            Integer n = Math.mod(i, BASE_ROWS);
            subs.add(new Subscription__c(
                SubscriberId__c = 'SUB-' + String.valueOf(i).leftPad(5, '0'),
                Status__c       = n < 100 ? 'Active' : (n < 170 ? 'Suspended' : 'Pending'),
                PlanType__c     = Math.mod(i, 3) == 0 ? 'Digital' : (Math.mod(i, 3) == 1 ? 'Print' : 'Combo'),
                StartDate__c    = Date.today().addDays(-Math.mod(i, 30)),  // many ties on purpose
                EndDate__c      = Math.mod(i, 10) == 0 ? null : Date.today().addDays(365 - i)
            ));
        }
        return subs;
    }

    /** Pages through everything with the keyset cursor and returns the Ids in order. */
    private static List<Id> walkAllPages(String filter, Integer pageSize, String sortField, String direction) {
        List<Id> seen = new List<Id>();
        String afterValue = null;
        Id afterId = null;
        Integer guard = 0;
        while (true) {
            SubscriptionService.PageResult page = SubscriptionService.getSubscriptions(
                filter, pageSize, sortField, direction, afterValue, afterId
            );
            for (Subscription__c sub : page.records) {
                seen.add(sub.Id);
            }
            if (!page.hasMore) {
                break;
            }
            Subscription__c last = page.records[page.records.size() - 1];
            Object value = last.get(sortField);
            afterValue = value == null ? null : (value instanceof Date ? String.valueOf((Date) value) : String.valueOf(value));
            afterId = last.Id;
            Assert.isTrue(++guard < 100, 'Pagination did not terminate');
        }
        return seen;
    }

    private static void assertEachOnce(List<Id> ids, Integer expected) {
        Assert.areEqual(expected, ids.size(), 'Every record should be returned');
        Assert.areEqual(expected, new Set<Id>(ids).size(), 'No record should be returned twice');
    }

    // ── getSubscriptions: first page, filters ──────────────────────────────

    @IsTest
    static void firstPage_returnsPageSizeAndTotals() {
        System.runAs(consoleUser()) {
            SubscriptionService.PageResult result =
                SubscriptionService.getSubscriptions('{}', 50, null, null, null, null);

            Assert.areEqual(50, result.records.size());
            Assert.areEqual(BASE_ROWS, result.totalCount);
            Assert.isTrue(result.hasMore, 'More pages should exist');
            Assert.isFalse(result.countCapped);
        }
    }

    @IsTest
    static void defaults_whenArgumentsMissing() {
        System.runAs(consoleUser()) {
            SubscriptionService.PageResult result =
                SubscriptionService.getSubscriptions(null, null, null, null, null, null);
            Assert.areEqual(SubscriptionService.DEFAULT_PAGE_SIZE, result.records.size());

            SubscriptionService.PageResult capped =
                SubscriptionService.getSubscriptions(null, 5000, null, null, null, null);
            Assert.areEqual(SubscriptionService.MAX_PAGE_SIZE, capped.records.size(), 'Page size is capped');
        }
    }

    @IsTest
    static void statusFilter_countsAndReturnsOnlyMatches() {
        System.runAs(consoleUser()) {
            SubscriptionService.PageResult result =
                SubscriptionService.getSubscriptions('{"status":"Active"}', 200, null, null, null, null);

            Assert.areEqual(100, result.totalCount);
            Assert.areEqual(100, result.records.size());
            Assert.isFalse(result.hasMore);
            for (Subscription__c rec : result.records) {
                Assert.areEqual('Active', rec.Status__c);
            }
        }
    }

    @IsTest
    static void planAndDateFilters_combine() {
        System.runAs(consoleUser()) {
            Date fromDate = Date.today().addDays(-10);
            Date toDate   = Date.today().addDays(-4);
            SubscriptionService.PageResult result = SubscriptionService.getSubscriptions(
                '{"planType":"Digital","startDateFromStr":"' + String.valueOf(fromDate) +
                '","startDateToStr":"' + String.valueOf(toDate) + '"}',
                200, null, null, null, null
            );

            Integer expected = [
                SELECT COUNT() FROM Subscription__c
                WHERE PlanType__c = 'Digital' AND StartDate__c >= :fromDate AND StartDate__c <= :toDate
            ];
            Assert.areEqual(expected, result.totalCount);
            Assert.isTrue(expected > 0, 'Test data should match the filter');
        }
    }

    @IsTest
    static void search_matchesSubscriberId_andTreatsWildcardsLiterally() {
        System.runAs(consoleUser()) {
            SubscriptionService.PageResult hit =
                SubscriptionService.getSubscriptions('{"searchTerm":"SUB-0000"}', 50, null, null, null, null);
            Assert.areEqual(10, hit.totalCount, 'SUB-00000 to SUB-00009');

            SubscriptionService.PageResult wildcard =
                SubscriptionService.getSubscriptions('{"searchTerm":"%"}', 50, null, null, null, null);
            Assert.areEqual(0, wildcard.totalCount, '% is matched literally, not as a wildcard');
        }
    }

    @IsTest
    static void invalidDate_isRejected_notConcatenated() {
        System.runAs(consoleUser()) {
            try {
                SubscriptionService.getSubscriptions(
                    '{"startDateFromStr":"2025-01-01 OR Name != null"}', 50, null, null, null, null
                );
                Assert.fail('Expected an error');
            } catch (AuraHandledException ex) {
                Assert.isTrue(ex.getMessage().contains('YYYY-MM-DD'), ex.getMessage());
            }
        }
    }

    @IsTest
    static void unknownSortField_isRejected() {
        System.runAs(consoleUser()) {
            try {
                SubscriptionService.getSubscriptions('{}', 50, 'Status__c', 'asc', null, null);
                Assert.fail('Expected an error');
            } catch (AuraHandledException ex) {
                Assert.isTrue(ex.getMessage().contains('Cannot sort by'), ex.getMessage());
            }
        }
    }

    @IsTest
    static void totalCount_isCapped() {
        System.runAs(consoleUser()) {
            SubscriptionSelector.countCap = 100;
            SubscriptionService.PageResult result =
                SubscriptionService.getSubscriptions('{}', 50, null, null, null, null);
            Assert.areEqual(100, result.totalCount);
            Assert.isTrue(result.countCapped, 'Count above the cap is flagged');
        }
    }

    // ── Keyset pagination ──────────────────────────────────────────────────

    @IsTest
    static void keyset_byName_visitsEveryRecordOnce() {
        System.runAs(consoleUser()) {
            Test.startTest();
            List<Id> ids = walkAllPages('{}', 50, 'Name', 'asc');
            Test.stopTest();
            assertEachOnce(ids, BASE_ROWS);
        }
    }

    @IsTest
    static void keyset_byStartDateDesc_handlesTies() {
        System.runAs(consoleUser()) {
            // 210 rows share only 30 distinct start dates, so the Id tie-breaker does the work.
            Test.startTest();
            List<Id> ids = walkAllPages('{}', 25, 'StartDate__c', 'desc');
            Test.stopTest();
            assertEachOnce(ids, BASE_ROWS);
        }
    }

    @IsTest
    static void keyset_byEndDate_handlesNullsInBothDirections() {
        System.runAs(consoleUser()) {
            // 21 rows have no End Date; they sort last and may span page boundaries.
            Test.startTest();
            List<Id> ascIds  = walkAllPages('{}', 15, 'EndDate__c', 'asc');
            List<Id> descIds = walkAllPages('{}', 15, 'EndDate__c', 'desc');
            Test.stopTest();
            assertEachOnce(ascIds, BASE_ROWS);
            assertEachOnce(descIds, BASE_ROWS);
        }
    }

    @IsTest
    static void keyset_withFilter_staysInsideFilter() {
        System.runAs(consoleUser()) {
            List<Id> ids = walkAllPages('{"status":"Suspended"}', 20, 'SubscriberId__c', 'desc');
            assertEachOnce(ids, 70);
        }
    }

    @IsTest
    static void keyset_pagesPastRow2000_whereOffsetWouldFail() {
        System.runAs(consoleUser()) {
            insert buildSubscriptions(BASE_ROWS, 2000);

            Test.startTest();
            List<Id> ids = walkAllPages('{}', 200, 'SubscriberId__c', 'asc');
            Test.stopTest();

            assertEachOnce(ids, BASE_ROWS + 2000);
        }
    }

    // ── saveSubscriptions ──────────────────────────────────────────────────

    @IsTest
    static void save_updatesPlanType() {
        System.runAs(consoleUser()) {
            Subscription__c sub = [SELECT Id FROM Subscription__c LIMIT 1];
            SubscriptionService.saveSubscriptions(
                JSON.serialize(new List<Subscription__c>{ new Subscription__c(Id = sub.Id, PlanType__c = 'Premium') })
            );
            Assert.areEqual('Premium', [SELECT PlanType__c FROM Subscription__c WHERE Id = :sub.Id].PlanType__c);
        }
    }

    @IsTest
    static void save_bulk200InOneStatement() {
        System.runAs(consoleUser()) {
            List<Subscription__c> drafts = new List<Subscription__c>();
            for (Subscription__c s : [SELECT Id FROM Subscription__c LIMIT 200]) {
                drafts.add(new Subscription__c(Id = s.Id, PlanType__c = 'Premium'));
            }
            Test.startTest();
            SubscriptionService.saveSubscriptions(JSON.serialize(drafts));
            Assert.areEqual(1, Limits.getDmlStatements(), 'One DML statement for all drafts');
            Test.stopTest();
            Assert.areEqual(200, [SELECT COUNT() FROM Subscription__c WHERE PlanType__c = 'Premium']);
        }
    }

    @IsTest
    static void save_rejectsBadInput() {
        System.runAs(consoleUser()) {
            Id anyId = [SELECT Id FROM Subscription__c LIMIT 1].Id;
            Map<String, String> cases = new Map<String, String>{
                '[{"PlanType__c":"Digital"}]'                                 => 'missing Id',
                '[{"Id":"' + anyId + '","Status__c":"Active"}]'               => 'Use the Activate',
                '[{"Id":"' + anyId + '","PlanType__c":"Gold"}]'               => 'Plan Type must be one of',
                '[{"Id":"' + anyId + '","StartDate__c":"2026-05-01","EndDate__c":"2026-04-01"}]' => 'End Date cannot be before',
                '[]'                                                          => 'No changes',
                'not json'                                                    => 'Could not read'
            };
            for (String payload : cases.keySet()) {
                try {
                    SubscriptionService.saveSubscriptions(payload);
                    Assert.fail('Expected an error for ' + payload);
                } catch (AuraHandledException ex) {
                    Assert.isTrue(ex.getMessage().contains(cases.get(payload)), payload + ' -> ' + ex.getMessage());
                }
            }
        }
    }

    // ── bulkUpdateStatus ───────────────────────────────────────────────────

    @IsTest
    static void status_activatesSuspended() {
        System.runAs(consoleUser()) {
            List<Id> ids = new List<Id>(new Map<Id, Subscription__c>(
                [SELECT Id FROM Subscription__c WHERE Status__c = 'Suspended' LIMIT 10]
            ).keySet());

            SubscriptionService.bulkUpdateStatus(ids, 'Active');

            Assert.areEqual(0, [SELECT COUNT() FROM Subscription__c WHERE Id IN :ids AND Status__c != 'Active']);
        }
    }

    @IsTest
    static void status_isAllOrNothing_whenOneRecordIsBlocked() {
        System.runAs(consoleUser()) {
            Subscription__c cancelled = new Subscription__c(
                SubscriberId__c = 'CANCEL-TEST', Status__c = 'Cancelled', PlanType__c = 'Digital'
            );
            insert cancelled;
            Subscription__c suspended = [SELECT Id FROM Subscription__c WHERE Status__c = 'Suspended' LIMIT 1];

            try {
                SubscriptionService.bulkUpdateStatus(new List<Id>{ cancelled.Id, suspended.Id }, 'Active');
                Assert.fail('Cancelled -> Active should be blocked');
            } catch (AuraHandledException ex) {
                Assert.isTrue(ex.getMessage().contains('CANCEL-TEST (Cancelled)'), ex.getMessage());
            }
            Assert.areEqual('Suspended', [SELECT Status__c FROM Subscription__c WHERE Id = :suspended.Id].Status__c,
                'Nothing changes when one record is blocked');
        }
    }

    @IsTest
    static void status_rejectsBadInput() {
        System.runAs(consoleUser()) {
            Id anyId = [SELECT Id FROM Subscription__c LIMIT 1].Id;
            List<Id> tooMany = new List<Id>();
            for (Integer i = 0; i <= SubscriptionService.MAX_SYNC_UPDATE; i++) {
                tooMany.add(anyId);
            }
            Map<String, List<Object>> cases = new Map<String, List<Object>>{
                'No records'      => new List<Object>{ new List<Id>(), 'Active' },
                'Invalid status'  => new List<Object>{ new List<Id>{ anyId }, 'INVALID' },
                'Select at most'  => new List<Object>{ tooMany, 'Active' }
            };
            for (String expected : cases.keySet()) {
                try {
                    SubscriptionService.bulkUpdateStatus((List<Id>) cases.get(expected)[0], (String) cases.get(expected)[1]);
                    Assert.fail('Expected: ' + expected);
                } catch (AuraHandledException ex) {
                    Assert.isTrue(ex.getMessage().contains(expected), ex.getMessage());
                }
            }
        }
    }

    @IsTest
    static void transitionRules() {
        Assert.isTrue(SubscriptionService.isValidTransition('Active', 'Suspended'));
        Assert.isTrue(SubscriptionService.isValidTransition('Suspended', 'Active'));
        Assert.isTrue(SubscriptionService.isValidTransition('Pending', 'Active'));
        Assert.isFalse(SubscriptionService.isValidTransition('Cancelled', 'Active'), 'Cancelled is terminal');
        Assert.isFalse(SubscriptionService.isValidTransition('Pending', 'Cancelled'));
        Assert.isFalse(SubscriptionService.isValidTransition('Active', 'Active'));
        Assert.isFalse(SubscriptionService.isValidTransition('Active', 'Gone'));
    }

    // ── Security ───────────────────────────────────────────────────────────

    private static User newStandardUser(String alias) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        String unique = alias + Crypto.getRandomInteger() + '@example.com.smc';
        User u = new User(
            Alias = alias, Email = unique, Username = unique, LastName = 'Tester',
            ProfileId = p.Id, TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        insert u;
        return u;
    }

    @IsTest
    static void userWithoutAccess_cannotRead() {
        User noAccess = newStandardUser('noacc');
        System.runAs(noAccess) {
            try {
                SubscriptionService.getSubscriptions('{}', 50, null, null, null, null);
                Assert.fail('User mode should block a user without object access');
            } catch (AuraHandledException ex) {
                Assert.isNotNull(ex.getMessage());
            }
        }
    }

    @IsTest
    static void userWithPermissionSet_canReadAndEdit() {
        User consoleUser = newStandardUser('smcuser');
        insert new PermissionSetAssignment(
            AssigneeId = consoleUser.Id,
            PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'Subscription_Console_Access'].Id
        );
        Id target = [SELECT Id FROM Subscription__c WHERE Status__c = 'Active' LIMIT 1].Id;

        System.runAs(consoleUser) {
            SubscriptionService.PageResult result =
                SubscriptionService.getSubscriptions('{}', 50, null, null, null, null);
            Assert.areEqual(BASE_ROWS, result.totalCount);
            SubscriptionService.bulkUpdateStatus(new List<Id>{ target }, 'Suspended');
        }
        Assert.areEqual('Suspended', [SELECT Status__c FROM Subscription__c WHERE Id = :target].Status__c);
    }

    // ── SubscriptionBatchUpdate ────────────────────────────────────────────

    @IsTest
    static void batch_suspendsPending() {
        System.runAs(consoleUser()) {
            Set<Id> ids = new Map<Id, Subscription__c>(
                [SELECT Id FROM Subscription__c WHERE Status__c = 'Pending']
            ).keySet();

            Test.startTest();
            SubscriptionBatchUpdate.launch(ids, 'Suspended', 'Test suspension');
            Test.stopTest();

            Assert.areEqual(0, [SELECT COUNT() FROM Subscription__c WHERE Status__c = 'Pending']);
        }
    }

    @IsTest
    static void batch_skipsInvalidTransitions_andCounts() {
        System.runAs(consoleUser()) {
            insert new Subscription__c(SubscriberId__c = 'CANCEL-B', Status__c = 'Cancelled', PlanType__c = 'Print');
            List<Subscription__c> scope = [
                SELECT Id, Status__c, SubscriberId__c FROM Subscription__c
                WHERE Status__c = 'Cancelled' OR (Status__c = 'Active' AND SubscriberId__c LIKE 'SUB-0000%')
            ];

            SubscriptionBatchUpdate job = new SubscriptionBatchUpdate(
                new Map<Id, Subscription__c>(scope).keySet(), 'Suspended', null
            );
            job.execute(null, scope);
            job.finish(null);

            Assert.areEqual(10, job.successCount, 'Active -> Suspended');
            Assert.areEqual(1, job.skippedCount, 'Cancelled is skipped, not failed');
            Assert.areEqual(0, job.failureCount);
            Assert.areEqual('Cancelled', [SELECT Status__c FROM Subscription__c WHERE SubscriberId__c = 'CANCEL-B'].Status__c);
        }
    }

    @IsTest
    static void batch_rejectsInvalidStatus() {
        try {
            new SubscriptionBatchUpdate(new Set<Id>(), 'Gone', null);
            Assert.fail('Expected an error');
        } catch (IllegalArgumentException ex) {
            Assert.isTrue(ex.getMessage().contains('Invalid status'));
        }
    }

    @IsTest
    static void selector_getByIds() {
        System.runAs(consoleUser()) {
            Set<Id> ids = new Map<Id, Subscription__c>([SELECT Id FROM Subscription__c LIMIT 5]).keySet();
            Assert.areEqual(5, SubscriptionSelector.getByIds(ids).size());
        }
    }
}
