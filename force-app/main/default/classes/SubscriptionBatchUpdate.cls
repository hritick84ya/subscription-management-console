/**
 * SubscriptionBatchUpdate
 *
 * Batch Apex for status updates larger than the console's synchronous limit
 * (SubscriptionService.MAX_SYNC_UPDATE). Run it from anonymous Apex or a scheduler:
 *
 *   SubscriptionBatchUpdate.launch(recordIds, 'Suspended', 'Campaign suspension run');
 *
 * RULES: uses SubscriptionService.isValidTransition, the same rules as the console.
 * Records that cannot make the transition are skipped and counted, not failed.
 *
 * PARTIAL SUCCESS: each chunk saves with allOrNone = false, so one bad record
 * does not roll back the other 199; failures are counted and the first
 * MAX_LOGGED_ERRORS are kept for the summary.
 *
 * IDEMPOTENT: records already at the target status are skipped, so a re-run
 * only touches what is left.
 *
 * SECURITY: the query and the updates run in user mode as the user who
 * launched the job.
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
public with sharing class SubscriptionBatchUpdate implements Database.Batchable<SObject>, Database.Stateful {

    private static final Integer BATCH_SCOPE       = 200;
    private static final Integer MAX_LOGGED_ERRORS = 100;

    private final Set<Id> recordIds;
    private final String  targetStatus;
    private final String  jobLabel;

    // Stateful counters, kept across chunks
    @TestVisible private Integer successCount = 0;
    @TestVisible private Integer skippedCount = 0;
    @TestVisible private Integer failureCount = 0;
    @TestVisible private List<String> errors  = new List<String>();

    public SubscriptionBatchUpdate(Set<Id> recordIds, String targetStatus, String jobLabel) {
        if (!SubscriptionService.VALID_STATUSES.contains(targetStatus)) {
            throw new IllegalArgumentException('Invalid status value: ' + targetStatus);
        }
        this.recordIds    = recordIds;
        this.targetStatus = targetStatus;
        this.jobLabel     = jobLabel ?? 'SubscriptionBatchUpdate';
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocatorWithBinds(
            'SELECT Id, Status__c, SubscriberId__c FROM Subscription__c WHERE Id IN :recordIds',
            new Map<String, Object>{ 'recordIds' => recordIds },
            AccessLevel.USER_MODE
        );
    }

    public void execute(Database.BatchableContext bc, List<SObject> scope) {
        List<Subscription__c> toUpdate = new List<Subscription__c>();

        for (SObject obj : scope) {
            Subscription__c sub = (Subscription__c) obj;
            if (SubscriptionService.isValidTransition(sub.Status__c, targetStatus)) {
                toUpdate.add(new Subscription__c(Id = sub.Id, Status__c = targetStatus));
            } else {
                skippedCount++;
            }
        }

        if (toUpdate.isEmpty()) {
            return;
        }

        Database.SaveResult[] results = Database.update(toUpdate, false, AccessLevel.USER_MODE);
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                successCount++;
            } else {
                failureCount++;
                if (errors.size() < MAX_LOGGED_ERRORS) {
                    errors.add('Id=' + toUpdate[i].Id + ': ' + results[i].getErrors()[0].getMessage());
                }
            }
        }
    }

    public void finish(Database.BatchableContext bc) {
        System.debug(LoggingLevel.INFO,
            '[' + jobLabel + '] Complete. Updated: ' + successCount +
            ' | Skipped: ' + skippedCount + ' | Failed: ' + failureCount
        );
        if (!errors.isEmpty()) {
            System.debug(LoggingLevel.WARN, '[' + jobLabel + '] Errors:\n' + String.join(errors, '\n'));
        }
    }

    public static Id launch(Set<Id> recordIds, String status, String label) {
        return Database.executeBatch(new SubscriptionBatchUpdate(recordIds, status, label), BATCH_SCOPE);
    }
}
