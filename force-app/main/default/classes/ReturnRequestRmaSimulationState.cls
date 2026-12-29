public with sharing class ReturnRequestRmaSimulationState {
    @AuraEnabled public String statusLabel { get; set; }
    @AuraEnabled public String rmaNumber { get; set; }
    @AuraEnabled public String instructionSummary { get; set; }
    @AuraEnabled public String failureDetail { get; set; }
    @AuraEnabled public String reconciliationMessage { get; set; }
    @AuraEnabled public Boolean canSubmit { get; set; }
    @AuraEnabled public Boolean canReconcile { get; set; }
    @AuraEnabled public Boolean canRecover { get; set; }
    @AuraEnabled public String recoveryAttempt { get; set; }
    @AuraEnabled public String reconciliationAttempt { get; set; }
    @AuraEnabled public Datetime currentStatusEffectiveAt { get; set; }
    @AuraEnabled public String currentStatusSource { get; set; }
    @AuraEnabled public String currentStatusSourceReference { get; set; }
    @AuraEnabled public String branchNotificationStatus { get; set; }
    @AuraEnabled public String branchNotificationError { get; set; }
    @AuraEnabled public List<ReturnRequestStatusTimelineEntry> statusTimeline { get; set; }
    @AuraEnabled public List<ReturnRequestIncomingItem> incomingItems { get; set; }
    @AuraEnabled public String erpStatusRefreshStateLabel { get; set; }
    @AuraEnabled public Datetime erpStatusLastAttemptedAt { get; set; }
    @AuraEnabled public Datetime erpStatusLastSuccessfulRefreshAt { get; set; }
    @AuraEnabled public Datetime erpStatusFreshUntil { get; set; }
    @AuraEnabled public String erpStatusRefreshError { get; set; }
    @AuraEnabled public Boolean canSimulateStatusRefresh { get; set; }
    @AuraEnabled public List<ReturnRequestReceiptCreditLineState> receiptCreditLines { get; set; }
}
