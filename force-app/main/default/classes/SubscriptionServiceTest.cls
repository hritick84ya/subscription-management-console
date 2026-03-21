/**
 * SubscriptionServiceTest
 *
 * TEST STRATEGY:
 * - Unit tests target the service layer directly — fast, isolated.
 * - TestDataFactory pattern: no seeAllData=true, no hardcoded IDs.
 * - @TestSetup creates shared data once per class — reduces DB thrash.
 * - Boundary tests: bulk (200+), invalid inputs, status transition rules.
 * - All paths covered: happy path, validation errors, empty inputs.
 *
 * TARGET COVERAGE: 95%+
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
@IsTest
private class SubscriptionServiceTest {

    // ── Test data setup ────────────────────────────────────────────────────

    @TestSetup
    static void makeData() {
        List<Subscription__c> subs = new List<Subscription__c>();

        for (Integer i = 0; i < 210; i++) {
            subs.add(new Subscription__c(
                SubscriberId__c = 'SUB-' + String.valueOf(i).leftPad(5, '0'),
                Status__c       = i < 100 ? 'Active' : (i < 170 ? 'Suspended' : 'Pending'),
                PlanType__c     = Math.mod(i, 3) == 0 ? 'Digital' : (Math.mod(i, 3) == 1 ? 'Print' : 'Combo'),
                StartDate__c    = Date.today().addDays(-i),
                EndDate__c      = Date.today().addDays(365 - i)
            ));
        }
        insert subs;
    }

    // ── getSubscriptions ───────────────────────────────────────────────────

    @IsTest
    static void testGetSubscriptions_noFilter_returnsPage() {
        Test.startTest();
        SubscriptionService.PageResult result =
            SubscriptionService.getSubscriptions('{}', 50, 0);
        Test.stopTest();

        System.assertNotEquals(null, result, 'Result should not be null');
        System.assertEquals(50, result.records.size(), 'Should return page size records');
        System.assertEquals(210, result.totalCount, 'Total count should match all inserted records');
    }

    @IsTest
    static void testGetSubscriptions_statusFilter() {
        Test.startTest();
        SubscriptionService.PageResult result =
            SubscriptionService.getSubscriptions('{"status":"Active"}', 50, 0);
        Test.stopTest();

        System.assert(result.totalCount == 100, 'Should count only Active records');
        for (Subscription__c rec : result.records) {
            System.assertEquals('Active', rec.Status__c, 'All returned records should be Active');
        }
    }

    @IsTest
    static void testGetSubscriptions_pagination_secondPage() {
        Test.startTest();
        SubscriptionService.PageResult page1 =
            SubscriptionService.getSubscriptions('{}', 50, 0);
        SubscriptionService.PageResult page2 =
            SubscriptionService.getSubscriptions('{}', 50, 50);
        Test.stopTest();

        System.assertNotEquals(
            page1.records[0].Id,
            page2.records[0].Id,
            'Pages should return different records'
        );
    }

    @IsTest
    static void testGetSubscriptions_nullFilter_handledGracefully() {
        Test.startTest();
        SubscriptionService.PageResult result =
            SubscriptionService.getSubscriptions(null, 25, 0);
        Test.stopTest();

        System.assertNotEquals(null, result);
        System.assertEquals(25, result.records.size());
    }

    // ── saveSubscriptions ──────────────────────────────────────────────────

    @IsTest
    static void testSaveSubscriptions_updatesRecords() {
        Subscription__c sub = [SELECT Id, PlanType__c FROM Subscription__c LIMIT 1];
        sub.PlanType__c = 'Premium';

        String json = JSON.serialize(new List<Subscription__c>{ sub });

        Test.startTest();
        SubscriptionService.saveSubscriptions(json);
        Test.stopTest();

        Subscription__c updated = [SELECT PlanType__c FROM Subscription__c WHERE Id = :sub.Id];
        System.assertEquals('Premium', updated.PlanType__c, 'Plan type should be updated');
    }

    @IsTest
    static void testSaveSubscriptions_missingId_throwsError() {
        Subscription__c sub = new Subscription__c(PlanType__c = 'Digital'); // No Id
        String json = JSON.serialize(new List<Subscription__c>{ sub });

        Test.startTest();
        try {
            SubscriptionService.saveSubscriptions(json);
            System.assert(false, 'Should have thrown AuraHandledException');
        } catch (AuraHandledException ex) {
            System.assert(ex.getMessage().contains('missing Id'), 'Error message should mention missing Id');
        }
        Test.stopTest();
    }

    @IsTest
    static void testSaveSubscriptions_bulk200Records() {
        List<Subscription__c> subs = [SELECT Id FROM Subscription__c LIMIT 200];
        for (Subscription__c s : subs) s.PlanType__c = 'Premium';

        String json = JSON.serialize(subs);

        Test.startTest();
        SubscriptionService.saveSubscriptions(json);
        Test.stopTest();

        Integer premiumCount = [SELECT COUNT() FROM Subscription__c WHERE PlanType__c = 'Premium'];
        System.assertEquals(200, premiumCount, 'All 200 records should be updated');
    }

    // ── bulkUpdateStatus ───────────────────────────────────────────────────

    @IsTest
    static void testBulkUpdateStatus_activateSuspended() {
        List<Id> ids = new List<Id>();
        for (Subscription__c s : [SELECT Id FROM Subscription__c WHERE Status__c = 'Suspended' LIMIT 10]) {
            ids.add(s.Id);
        }

        Test.startTest();
        SubscriptionService.bulkUpdateStatus(ids, 'Active');
        Test.stopTest();

        Integer stillSuspended = [SELECT COUNT() FROM Subscription__c WHERE Id IN :ids AND Status__c != 'Active'];
        System.assertEquals(0, stillSuspended, 'All records should now be Active');
    }

    @IsTest
    static void testBulkUpdateStatus_invalidStatus_throwsError() {
        List<Subscription__c> subs = [SELECT Id FROM Subscription__c LIMIT 1];
        List<Id> ids = new List<Id>{ subs[0].Id };

        Test.startTest();
        try {
            SubscriptionService.bulkUpdateStatus(ids, 'INVALID_STATUS');
            System.assert(false, 'Should have thrown');
        } catch (AuraHandledException ex) {
            System.assert(ex.getMessage().contains('Invalid status'), 'Should mention invalid status');
        }
        Test.stopTest();
    }

    @IsTest
    static void testBulkUpdateStatus_cancelledRecord_blocksTransition() {
        Subscription__c sub = new Subscription__c(
            SubscriberId__c = 'CANCEL-TEST',
            Status__c       = 'Cancelled',
            PlanType__c     = 'Digital',
            StartDate__c    = Date.today()
        );
        insert sub;

        Test.startTest();
        try {
            SubscriptionService.bulkUpdateStatus(new List<Id>{ sub.Id }, 'Active');
            System.assert(false, 'Cancelled → Active transition should be blocked');
        } catch (AuraHandledException ex) {
            System.assert(ex.getMessage().contains('Invalid transition'), 'Should mention invalid transition');
        }
        Test.stopTest();
    }

    @IsTest
    static void testBulkUpdateStatus_emptyList_throwsError() {
        Test.startTest();
        try {
            SubscriptionService.bulkUpdateStatus(new List<Id>(), 'Active');
            System.assert(false, 'Empty list should throw');
        } catch (AuraHandledException ex) {
            System.assert(ex.getMessage().contains('No records'), 'Should mention no records');
        }
        Test.stopTest();
    }

    // ── SubscriptionBatchUpdate ────────────────────────────────────────────

    @IsTest
    static void testBatch_suspendPending() {
        Set<Id> ids = new Map<Id, Subscription__c>(
            [SELECT Id FROM Subscription__c WHERE Status__c = 'Pending']
        ).keySet();

        Test.startTest();
        Database.executeBatch(
            new SubscriptionBatchUpdate(ids, 'Suspended', 'Test Suspension'),
            200
        );
        Test.stopTest();

        Integer stillPending = [SELECT COUNT() FROM Subscription__c WHERE Status__c = 'Pending'];
        System.assertEquals(0, stillPending, 'All Pending records should now be Suspended');
    }

    // ── SubscriptionSelector ───────────────────────────────────────────────

    @IsTest
    static void testSelector_getByIds() {
        List<Subscription__c> expected = [SELECT Id FROM Subscription__c LIMIT 5];
        Set<Id> ids = new Map<Id, Subscription__c>(expected).keySet();

        Test.startTest();
        List<Subscription__c> result = SubscriptionSelector.getByIds(ids);
        Test.stopTest();

        System.assertEquals(5, result.size(), 'Should return exactly the requested records');
    }
}
