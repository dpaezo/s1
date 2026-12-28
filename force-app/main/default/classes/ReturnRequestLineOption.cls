public with sharing class ReturnRequestLineOption {
    @AuraEnabled public Id lineId { get; set; }
    @AuraEnabled public String orderItemNumber { get; set; }
    @AuraEnabled public String productName { get; set; }
    @AuraEnabled public Decimal quantity { get; set; }
    @AuraEnabled public Decimal shippedQuantity { get; set; }
    @AuraEnabled public Decimal unitReturnValue { get; set; }
    @AuraEnabled public String eligibilityStatus { get; set; }
    @AuraEnabled public String statusLabel { get; set; }
    @AuraEnabled public String eligibilityReason { get; set; }
    @AuraEnabled public Boolean sourceDataAvailable { get; set; }
    @AuraEnabled public String sourceDataMessage { get; set; }
    @AuraEnabled public String returnMethod { get; set; }
    @AuraEnabled public String destinationName { get; set; }
    @AuraEnabled public Boolean eligibleForOrdinaryReturn { get; set; }
    @AuraEnabled public Decimal extendedPrice { get; set; }
    @AuraEnabled public Decimal feeRate { get; set; }
    @AuraEnabled public Decimal feeBasis { get; set; }
    @AuraEnabled public Decimal feeAmount { get; set; }
    @AuraEnabled public String feeOutcome { get; set; }
    @AuraEnabled public String feeOutcomeLabel { get; set; }
    @AuraEnabled public Boolean feeResolved { get; set; }
    @AuraEnabled public List<ReturnRequestReasonOption> returnReasonOptions { get; set; }
}
