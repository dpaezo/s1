public with sharing class ReturnRequestReceiptCreditLineState {
    @AuraEnabled public Id id { get; set; }
    @AuraEnabled public String erpLineNumber { get; set; }
    @AuraEnabled public String receiptStatus { get; set; }
    @AuraEnabled public String creditMemoStatus { get; set; }
    @AuraEnabled public String creditMemoNumber { get; set; }
    @AuraEnabled public Decimal creditMemoAmount { get; set; }
    @AuraEnabled public Datetime sourceUpdatedAt { get; set; }
    @AuraEnabled public String sourceReference { get; set; }
    @AuraEnabled public Datetime lastRefreshedAt { get; set; }
    @AuraEnabled public String refreshState { get; set; }
    @AuraEnabled public String refreshError { get; set; }
}
