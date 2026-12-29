public with sharing class ReturnRequestStatusTimelineEntry {
    @AuraEnabled public Id historyId { get; set; }
    @AuraEnabled public String status { get; set; }
    @AuraEnabled public String statusLabel { get; set; }
    @AuraEnabled public Datetime effectiveAt { get; set; }
    @AuraEnabled public String sourceName { get; set; }
    @AuraEnabled public String sourceReference { get; set; }
    @AuraEnabled public String emailNotificationStatus { get; set; }
    @AuraEnabled public String emailNotificationError { get; set; }

    public static ReturnRequestStatusTimelineEntry fromHistory(
        Return_Request_Status_History__c history,
        Boolean includeStaffDetails
    ) {
        ReturnRequestStatusTimelineEntry entry = new ReturnRequestStatusTimelineEntry();
        entry.historyId = history.Id;
        entry.status = history.To_Status__c;
        entry.effectiveAt = history.Effective_At__c;
        if (history.To_Status__c == 'Requested') {
            entry.statusLabel = Label.Return_Rma_Simulation_Status_Requested;
        } else if (history.To_Status__c == 'RMA Issued') {
            entry.statusLabel = Label.Return_Rma_Simulation_Buyer_Status_Issued;
        } else {
            entry.statusLabel = history.To_Status__c;
        }
        if (includeStaffDetails == true) {
            entry.sourceName = history.Source_Name__c;
            entry.sourceReference = history.Source_Reference__c;
            entry.emailNotificationStatus = history.Email_Notification_Status__c;
            entry.emailNotificationError = history.Email_Notification_Error__c;
        }
        return entry;
    }
}
