public with sharing class WarrantyClaimFollowUpView {
    @AuraEnabled public Id caseId { get; set; }
    @AuraEnabled public String caseNumber { get; set; }
    @AuraEnabled public String manufacturerLabel { get; set; }
    @AuraEnabled public String submissionStatusLabel { get; set; }
    @AuraEnabled public String progressStatusLabel { get; set; }
    @AuraEnabled public String decisionLabel { get; set; }
    @AuraEnabled public String submissionStatusCode { get; set; }
    @AuraEnabled public String progressStatusCode { get; set; }
    @AuraEnabled public String decisionCode { get; set; }
    @AuraEnabled public Date submittedOn { get; set; }
    @AuraEnabled public Date responseDate { get; set; }
    @AuraEnabled public Date nextFollowUpDate { get; set; }
    @AuraEnabled public String submissionReference { get; set; }
    @AuraEnabled public String submissionNotes { get; set; }
    @AuraEnabled public String responseSummary { get; set; }
    @AuraEnabled public String followUpAction { get; set; }
}
