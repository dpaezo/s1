public with sharing class WarrantyClaimFollowUpOptions {
    @AuraEnabled public List<WarrantyClaimOption> submissionStatuses { get; set; }
    @AuraEnabled public List<WarrantyClaimOption> progressStatuses { get; set; }
    @AuraEnabled public List<WarrantyClaimOption> decisions { get; set; }
}
