/**
 * SubscriptionBatchUpdate
 *
 * Batch Apex for high-volume status updates that exceed synchronous limits.
 * Dispatched from SubscriptionService when record count exceeds threshold.
 *
 * SCOPE DECISION: Default scope 200. Calibrated against heap profile
 * at expected data volume — adjust BATCH_SCOPE if org has large field
 * history or formula fields that inflate heap per record.
 *
 * IDEMPOTENCY: Each batch execution is safe to re-run.
 * Re-running with the same status on already-updated records is a no-op
 * (status transition validation in SubscriptionService catches same→same).
 *
 * @author  Hritick Chourasia
 * @github  https://github.com/hritick84ya
 */
public class SubscriptionBatchUpdate implements Database.Batchable<SObject>, Database.Stateful {

    private static final Integer BATCH_SCOPE = 200;

    private final Set<Id> recordIds;
    private final String  targetStatus;
    private final String  jobLabel;

    // Stateful counters — persisted across batch chunks
    private Integer successCount = 0;
    private Integer failureCount = 0;
    private List<String> errors  = new List<String>();

    // ── Constructor ────────────────────────────────────────────────────────

    public SubscriptionBatchUpdate(Set<Id> recordIds, String targetStatus, String jobLabel) {
        this.recordIds    = recordIds;
        this.targetStatus = targetStatus;
        this.jobLabel     = jobLabel ?? 'SubscriptionBatchUpdate';
    }

    // ── Batchable interface ────────────────────────────────────────────────

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocator([
            SELECT Id, Status__c, SubscriberId__c
            FROM Subscription__c
            WHERE Id IN :recordIds
            WITH SECURITY_ENFORCED
        ]);
    }

    public void execute(Database.BatchableContext bc, List<SObject> scope) {
        List<Subscription__c> toUpdate = new List<Subscription__c>();

        for (SObject obj : scope) {
            Subscription__c sub = (Subscription__c) obj;
            if (sub.Status__c != targetStatus) {
                toUpdate.add(new Subscription__c(
                    Id       = sub.Id,
                    Status__c = targetStatus
                ));
            }
        }

        if (toUpdate.isEmpty()) return;

        Database.SaveResult[] results = Database.update(toUpdate, false);

        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                successCount++;
            } else {
                failureCount++;
                String errMsg = results[i].getErrors()[0].getMessage();
                errors.add('Id=' + toUpdate[i].Id + ': ' + errMsg);
            }
        }
    }

    public void finish(Database.BatchableContext bc) {
        // Log summary — replace with platform event / custom log object as needed
        System.debug(
            '[' + jobLabel + '] Complete. ' +
            'Success: ' + successCount + ' | ' +
            'Failed: '  + failureCount
        );

        if (!errors.isEmpty()) {
            System.debug('[' + jobLabel + '] Errors: ' + String.join(errors, '\n'));
        }

        // Optionally: send email to admin, publish Platform Event, update Job_Log__c
    }

    // ── Static launcher ────────────────────────────────────────────────────

    /**
     * Launch the batch from SubscriptionService or anonymous Apex.
     *
     * Usage:
     *   SubscriptionBatchUpdate.launch(recordIds, 'Suspended', 'Campaign Suspension Run');
     */
    public static Id launch(Set<Id> recordIds, String status, String label) {
        return Database.executeBatch(
            new SubscriptionBatchUpdate(recordIds, status, label),
            BATCH_SCOPE
        );
    }
}
