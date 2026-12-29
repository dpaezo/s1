public with sharing class ReturnRequestIncomingItem {
    @AuraEnabled public Id id { get; set; }
    @AuraEnabled public String productName { get; set; }
    @AuraEnabled public Decimal quantity { get; set; }
    @AuraEnabled public String destination { get; set; }
}
