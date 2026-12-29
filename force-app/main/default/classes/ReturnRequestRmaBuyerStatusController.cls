public with sharing class ReturnRequestRmaBuyerStatusController {
    @AuraEnabled
    public static ReturnRequestRmaBuyerStatus getBuyerStatus(Id requestId) {
        if (requestId == null) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        try {
            List<Return_Request__c> accessibleRequests = [
                SELECT Id
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH USER_MODE
                LIMIT 1
            ];
            if (accessibleRequests.isEmpty()) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
            // Status__c is a required field and Salesforce rejects a standalone PermissionSet fieldPermissions entry for it.
            // First prove record-level access in USER_MODE, then enforce the buyer's account-to-order boundary before reading the DTO fields in SYSTEM_MODE.
            Return_Request__c requestHeader = [
                SELECT Order__c
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH SYSTEM_MODE
                LIMIT 1
            ];
            ReturnRequestController.assertBuyerCanAccessOrder(requestHeader.Order__c);
            Return_Request__c requestRecord = [
                SELECT Id, Status__c, Approval_Status__c, RMA_Processing_State__c,
                       RMA_Number__c, Return_Instruction_Summary__c
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH SYSTEM_MODE
                LIMIT 1
            ];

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
            result.receiptCreditLines = loadBuyerReceiptCreditLines(requestId, result);
            return result;
        } catch (AuraHandledException caughtError) {
            throw caughtError;
        } catch (Exception caughtError) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
    }

    private static List<ReturnRequestBuyerReceiptCreditLine> loadBuyerReceiptCreditLines(
        Id requestId,
        ReturnRequestRmaBuyerStatus buyerStatus
    ) {
        List<ReturnRequestBuyerReceiptCreditLine> result = new List<ReturnRequestBuyerReceiptCreditLine>();
        // Parent access and the buyer-to-order account guard run in USER_MODE above. Keep direct Return_Request_Line__c object access ungranted; return only these buyer-safe fields for this authorized parent.
        Return_Request__c refreshHeader = [
            SELECT ERP_Status_Refresh_State__c, ERP_Status_Last_Successful_Refresh_At__c
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        Datetime freshAfter = System.now().addHours(-ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS);
        if (refreshHeader.ERP_Status_Refresh_State__c != 'CONFIRMED' ||
            refreshHeader.ERP_Status_Last_Successful_Refresh_At__c == null ||
            refreshHeader.ERP_Status_Last_Successful_Refresh_At__c < freshAfter) {
            return result;
        }
        Datetime freshnessExpiresAt = refreshHeader.ERP_Status_Last_Successful_Refresh_At__c
            .addHours(ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS);
        List<Return_Request_Line__c> lines = [
            SELECT Id, Source_Order_Item__r.Product2.Name, ERP_Receipt_Status__c,
                   ERP_Credit_Memo_Status__c, ERP_Credit_Memo_Number__c,
                   ERP_Credit_Memo_Amount__c, ERP_Status_Last_Refreshed_At__c,
                   ERP_Status_Refresh_State__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
            WITH SYSTEM_MODE
            ORDER BY CreatedDate, Id
        ];
        if (lines.isEmpty()) {
            return result;
        }
        for (Return_Request_Line__c line : lines) {
            Boolean freshConfirmed = line.ERP_Status_Refresh_State__c == 'CONFIRMED' &&
                line.ERP_Status_Last_Refreshed_At__c != null &&
                line.ERP_Status_Last_Refreshed_At__c >= freshAfter;
            Boolean postedWithDetails = line.ERP_Credit_Memo_Status__c == 'POSTED' &&
                !String.isBlank(line.ERP_Credit_Memo_Number__c) && line.ERP_Credit_Memo_Amount__c != null;
            Boolean hasConfirmedReceipt = !String.isBlank(line.ERP_Receipt_Status__c);
            Boolean hasConfirmedCredit = postedWithDetails || line.ERP_Credit_Memo_Status__c == 'NOT_POSTED';
            if (!freshConfirmed || !hasConfirmedReceipt || !hasConfirmedCredit) {
                // A buyer must not see a confirmed subset when any return line is stale, incomplete, or unconfirmed.
                return new List<ReturnRequestBuyerReceiptCreditLine>();
            }
            Datetime lineFreshUntil = line.ERP_Status_Last_Refreshed_At__c
                .addHours(ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS);
            if (lineFreshUntil < freshnessExpiresAt) {
                freshnessExpiresAt = lineFreshUntil;
            }
            ReturnRequestBuyerReceiptCreditLine buyerLine = new ReturnRequestBuyerReceiptCreditLine();
            buyerLine.id = line.Id;
            buyerLine.productName = line.Source_Order_Item__r.Product2.Name;
            buyerLine.receiptStatus = line.ERP_Receipt_Status__c;
            buyerLine.creditMemoReported = postedWithDetails ||
                line.ERP_Credit_Memo_Status__c == 'NOT_POSTED';
            buyerLine.creditMemoPosted = postedWithDetails;
            buyerLine.creditMemoNumber = postedWithDetails ? line.ERP_Credit_Memo_Number__c : null;
            buyerLine.creditMemoAmount = postedWithDetails ? line.ERP_Credit_Memo_Amount__c : null;
            buyerLine.lastConfirmedAt = line.ERP_Status_Last_Refreshed_At__c;
            result.add(buyerLine);
        }
        buyerStatus.receiptCreditFreshUntil = freshnessExpiresAt;
        return result;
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
