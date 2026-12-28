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
}
