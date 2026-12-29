public with sharing class WarrantyClaimBuyerStatus {
    @AuraEnabled public String caseNumber { get; set; }
    @AuraEnabled public String statusLabel { get; set; }
    @AuraEnabled public String decisionLabel { get; set; }
}
