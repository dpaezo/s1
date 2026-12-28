public with sharing class ReturnRequestReasonOption {
    @AuraEnabled public String value { get; set; }
    @AuraEnabled public String label { get; set; }
    @AuraEnabled public Boolean waivesFee { get; set; }
}
