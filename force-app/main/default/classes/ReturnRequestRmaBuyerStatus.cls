public with sharing class ReturnRequestRmaBuyerStatus {
    @AuraEnabled public String statusLabel { get; set; }
    @AuraEnabled public Boolean isSimulation { get; set; }
    @AuraEnabled public String simulationNotice { get; set; }
    @AuraEnabled public String rmaNumber { get; set; }
    @AuraEnabled public String instructionSummary { get; set; }
    @AuraEnabled public Boolean pending { get; set; }
    @AuraEnabled public Boolean needsStaffAttention { get; set; }
    @AuraEnabled public List<ReturnRequestStatusTimelineEntry> statusTimeline { get; set; }
    @AuraEnabled public List<ReturnRequestBuyerReceiptCreditLine> receiptCreditLines { get; set; }
    @AuraEnabled public Datetime receiptCreditFreshUntil { get; set; }
}
