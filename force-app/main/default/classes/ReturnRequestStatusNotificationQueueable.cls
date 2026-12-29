public with sharing class ReturnRequestStatusNotificationQueueable implements Queueable {
    // S1-STANDARD-EXCEPTION security.user-mode-dml: the queue is invoked only for one server-created event, resolves its account-matched buyer contact, and records delivery outcome for staff.
    private Id historyId;

    public ReturnRequestStatusNotificationQueueable(Id historyId) {
        this.historyId = historyId;
    }

    public void execute(QueueableContext context) {
        sendNow(historyId);
    }

    public static void sendNow(Id historyId) {
        List<Return_Request_Status_History__c> histories = [
            SELECT Id, To_Status__c, Effective_At__c, Email_Notification_Status__c,
                   Return_Request__c, Return_Request__r.Name, Return_Request__r.Buyer_Contact__c,
                   Return_Request__r.RMA_Number__c, Return_Request__r.Order__r.AccountId
            FROM Return_Request_Status_History__c
            WHERE Id = :historyId
            WITH SYSTEM_MODE
            FOR UPDATE
        ];
        if (histories.isEmpty() || histories[0].Email_Notification_Status__c != 'Queued') {
            return;
        }
        Return_Request_Status_History__c history = histories[0];
        try {
            List<Contact> recipients = history.Return_Request__r.Buyer_Contact__c == null
                ? new List<Contact>()
                : [
                    SELECT Id, Email
                    FROM Contact
                    WHERE Id = :history.Return_Request__r.Buyer_Contact__c
                        AND AccountId = :history.Return_Request__r.Order__r.AccountId
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
            if (recipients.isEmpty() || String.isBlank(recipients[0].Email)) {
                finish(history, 'No Recipient', Label.Return_Status_Notification_No_Recipient);
                return;
            }

            String rmaNumber = history.To_Status__c == 'RMA Issued'
                ? history.Return_Request__r.RMA_Number__c
                : '';
            String statusLabel = history.To_Status__c == 'Requested'
                ? Label.Return_Rma_Simulation_Status_Requested
                : Label.Return_Rma_Simulation_Buyer_Status_Issued;
            Messaging.SingleEmailMessage message = new Messaging.SingleEmailMessage();
            message.setToAddresses(new List<String>{ recipients[0].Email });
            message.setSubject(String.format(
                Label.Return_Status_Email_Subject,
                new List<String>{ history.Return_Request__r.Name, statusLabel }
            ));
            message.setPlainTextBody(Label.Return_Rma_Simulation_Buyer_Disclaimer + '\n' + String.format(
                Label.Return_Status_Email_Body,
                new List<String>{
                    history.Return_Request__r.Name,
                    statusLabel,
                    history.Effective_At__c.format(),
                    rmaNumber
                }
            ));
            message.setSaveAsActivity(false);
            Messaging.SendEmailResult[] results = Messaging.sendEmail(
                new List<Messaging.SingleEmailMessage>{ message },
                false
            );
            if (results.size() == 1 && results[0].isSuccess()) {
                finish(history, 'Sent', null);
            } else {
                finish(history, 'Failed', Label.Return_Status_Notification_Failure);
            }
        } catch (Exception sendFailure) {
            finish(history, 'Failed', Label.Return_Status_Notification_Failure);
        }
    }

    private static void finish(Return_Request_Status_History__c history, String outcome, String detail) {
        Database.update(new Return_Request_Status_History__c(
            Id = history.Id,
            Email_Notification_Status__c = outcome,
            Email_Notification_Error__c = detail
        ), AccessLevel.SYSTEM_MODE);
    }
}
