public with sharing class ReturnRequestRmaBuyerStatusController {
    @AuraEnabled
    public static ReturnRequestRmaBuyerStatus getBuyerStatus(Id requestId) {
        if (requestId == null) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        try {
            List<Return_Request__c> requests = [
                SELECT Id, Order__c, Status__c, Approval_Status__c, RMA_Processing_State__c,
                       RMA_Number__c, Return_Instruction_Summary__c
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH USER_MODE
                LIMIT 1
            ];
            if (requests.isEmpty()) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
            Return_Request__c requestRecord = requests[0];
            ReturnRequestController.assertBuyerCanAccessOrder(requestRecord.Order__c);

            ReturnRequestRmaBuyerStatus result = new ReturnRequestRmaBuyerStatus();
            result.isSimulation = true;
            result.simulationNotice = Label.Return_Rma_Simulation_Buyer_Disclaimer;
            result.pending = requestRecord.RMA_Processing_State__c == 'Submitting' ||
                requestRecord.Approval_Status__c == 'Pending' ||
                requestRecord.Approval_Status__c == null;
            result.needsStaffAttention = requestRecord.Status__c == 'RMA Submission Failed' ||
                requestRecord.Status__c == 'Reconciliation Required';
            result.statusLabel = buyerDisplayStatus(requestRecord);
            result.rmaNumber = requestRecord.Status__c == 'RMA Issued'
                ? requestRecord.RMA_Number__c
                : null;
            result.instructionSummary = requestRecord.Status__c == 'RMA Issued'
                ? requestRecord.Return_Instruction_Summary__c
                : null;
            result.statusTimeline = ReturnRequestStatusHistoryService.readTimeline(requestId);
            return result;
        } catch (AuraHandledException caughtError) {
            throw caughtError;
        } catch (Exception caughtError) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
    }

    private static String buyerDisplayStatus(Return_Request__c requestRecord) {
        if (requestRecord.Approval_Status__c == 'Rejected' && requestRecord.Status__c == 'Requested') {
            return Label.Return_Rma_Simulation_Status_Rejected;
        }
        if (requestRecord.Approval_Status__c != 'Approved' && requestRecord.Status__c == 'Requested') {
            return Label.Return_Rma_Simulation_Status_Approval_Pending;
        }
        if (requestRecord.RMA_Processing_State__c == 'Submitting') {
            return Label.Return_Rma_Simulation_Status_Submitting;
        }
        if (requestRecord.Status__c == 'RMA Issued') {
            return Label.Return_Rma_Simulation_Buyer_Status_Issued;
        }
        if (requestRecord.Status__c == 'RMA Submission Failed' ||
            requestRecord.Status__c == 'Reconciliation Required') {
            return Label.Return_Rma_Simulation_Status_Failed;
        }
        return Label.Return_Rma_Simulation_Status_Requested;
    }
}
