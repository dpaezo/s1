public with sharing class ReturnRequestBranchNotificationQueueable implements Queueable {
    // S1-STANDARD-EXCEPTION security.user-mode-dml: this one-record async notification resolves only the branch already persisted from the buyer's home-branch relationship and stores a staff-visible outcome.
    private Id requestId;

    public ReturnRequestBranchNotificationQueueable(Id requestId) {
        this.requestId = requestId;
    }

    public void execute(QueueableContext context) {
        List<Return_Request__c> requests = [
            SELECT Id, Name, Branch_Notification_Status__c
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            FOR UPDATE
        ];
        if (requests.isEmpty() || requests[0].Branch_Notification_Status__c == 'Sent'
            || requests[0].Branch_Notification_Status__c == 'Not Required') {
            return;
        }
        List<Return_Request_Line__c> hazmatLines = [
            SELECT Id, Requested_Quantity__c, Return_Route_Branch__c,
                   Return_Route_Branch__r.Name, Return_Route_Branch__r.Dropoff_Email__c,
                   Source_Order_Item__r.Product2.Name
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
                AND Return_Route_Code__c = 'HAZMAT_HOME_BRANCH_DROPOFF'
            WITH SYSTEM_MODE
            ORDER BY CreatedDate, Id
        ];
        if (hazmatLines.isEmpty()) {
            updateRequest(requestId, 'Not Required', null);
            return;
        }

        Id branchId;
        String branchName;
        String recipient;
        List<String> expectedItems = new List<String>();
        for (Return_Request_Line__c line : hazmatLines) {
            if (line.Return_Route_Branch__c == null
                || (branchId != null && branchId != line.Return_Route_Branch__c)) {
                updateRequest(requestId, 'Failed', Label.Return_Branch_Notification_Mapping_Missing);
                return;
            }
            branchId = line.Return_Route_Branch__c;
            branchName = line.Return_Route_Branch__r.Name;
            recipient = line.Return_Route_Branch__r.Dropoff_Email__c;
            expectedItems.add(String.format(
                Label.Return_Branch_Notification_Item,
                new List<String>{
                    line.Source_Order_Item__r.Product2.Name,
                    String.valueOf(line.Requested_Quantity__c)
                }
            ));
        }
        if (String.isBlank(recipient)) {
            updateRequest(requestId, 'Failed', Label.Return_Branch_Notification_Email_Missing);
            return;
        }

        Messaging.SingleEmailMessage message = new Messaging.SingleEmailMessage();
        message.setToAddresses(new List<String>{ recipient });
        message.setSubject(String.format(
            Label.Return_Branch_Notification_Subject,
            new List<String>{ requests[0].Name }
        ));
        message.setPlainTextBody(Label.Return_Rma_Simulation_Buyer_Disclaimer + '\n' + String.format(
            Label.Return_Branch_Notification_Body,
            new List<String>{ requests[0].Name, branchName, String.join(expectedItems, '\n') }
        ));
        message.setSaveAsActivity(false);
        try {
            Messaging.SendEmailResult[] results = Messaging.sendEmail(
                new List<Messaging.SingleEmailMessage>{ message },
                false
            );
            if (results.size() == 1 && results[0].isSuccess()) {
                updateRequest(requestId, 'Sent', null);
            } else {
                updateRequest(requestId, 'Failed', Label.Return_Branch_Notification_Failure);
            }
        } catch (Exception sendFailure) {
            updateRequest(requestId, 'Failed', Label.Return_Branch_Notification_Failure);
        }
    }

    private static void updateRequest(Id parentId, String outcome, String detail) {
        Database.update(new Return_Request__c(
            Id = parentId,
            Branch_Notification_Status__c = outcome,
            Branch_Notification_Error__c = detail
        ), AccessLevel.SYSTEM_MODE);
    }
}
