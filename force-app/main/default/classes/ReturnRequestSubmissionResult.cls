public with sharing class ReturnRequestSubmissionResult {
    @AuraEnabled public Id requestId { get; set; }
    @AuraEnabled public String submissionCorrelationId { get; set; }
}
