public with sharing class ReturnRequestFeePreviewOption {
    @AuraEnabled public Decimal feeRate { get; set; }
    @AuraEnabled public Decimal feeBasis { get; set; }
    @AuraEnabled public Decimal feeAmount { get; set; }
    @AuraEnabled public String feeOutcome { get; set; }
    @AuraEnabled public String feeOutcomeLabel { get; set; }
    @AuraEnabled public Boolean feeResolved { get; set; }
    @AuraEnabled public Decimal unitReturnValue { get; set; }
}
