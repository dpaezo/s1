public with sharing class WarrantyClaimExportResult {
    @AuraEnabled public String fileName { get; set; }
    @AuraEnabled public String csvContent { get; set; }
}
