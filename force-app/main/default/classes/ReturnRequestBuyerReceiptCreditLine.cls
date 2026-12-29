public with sharing class ReturnRequestBuyerReceiptCreditLine {
    @AuraEnabled public Id id { get; set; }
    @AuraEnabled public String productName { get; set; }
    @AuraEnabled public String receiptStatus { get; set; }
    @AuraEnabled public Boolean creditMemoReported { get; set; }
    @AuraEnabled public Boolean creditMemoPosted { get; set; }
    @AuraEnabled public String creditMemoNumber { get; set; }
    @AuraEnabled public Decimal creditMemoAmount { get; set; }
    @AuraEnabled public Datetime lastConfirmedAt { get; set; }
}
