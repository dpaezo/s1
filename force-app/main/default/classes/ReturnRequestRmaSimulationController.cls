public with sharing class ReturnRequestRmaSimulationController {
    private static final Set<String> ALLOWED_OUTCOMES = new Set<String>{
        'SUCCESS',
        'VALIDATION_ERROR',
        'TRANSPORT_FAILURE',
        'TIMEOUT'
    };

    @AuraEnabled
    public static ReturnRequestRmaSimulationState getSimulationState(Id requestId) {
        Return_Request__c requestRecord = loadRequest(requestId);
        ReturnRequestRmaSimulationState state = new ReturnRequestRmaSimulationState();
        state.rmaNumber = requestRecord.Status__c == 'RMA Issued' ? requestRecord.RMA_Number__c : null;
        state.instructionSummary = requestRecord.Return_Instruction_Summary__c;
        state.failureDetail = requestRecord.RMA_Failure_Detail__c;
        state.reconciliationMessage = requestRecord.RMA_Processing_State__c == 'Reconciliation Required'
            ? Label.Return_Rma_Simulation_Reconciliation_Message
            : null;
        state.canReconcile = requestRecord.RMA_Processing_State__c == 'Reconciliation Required' &&
            requestRecord.Status__c == 'Reconciliation Required';
        state.canRecover = requestRecord.Status__c == 'Requested' &&
            requestRecord.RMA_Processing_State__c == 'Submitting';
        String currentAttemptToken = requestRecord.RMA_Submission_Attempt_Token__c;
        if (String.isBlank(currentAttemptToken)) {
            state.canRecover = false;
            state.canReconcile = false;
        } else {
            state.recoveryAttempt = state.canRecover ? currentAttemptToken : null;
            state.reconciliationAttempt = state.canReconcile ? currentAttemptToken : null;
        }
        state.canSubmit = requestRecord.Approval_Status__c == 'Approved' && (
            (requestRecord.Status__c == 'Requested' &&
                (requestRecord.RMA_Processing_State__c == 'Not Submitted' ||
                 requestRecord.RMA_Processing_State__c == null)) ||
            (requestRecord.Status__c == 'RMA Submission Failed' &&
                (requestRecord.RMA_Processing_State__c == 'Validation Failed' ||
                 requestRecord.RMA_Processing_State__c == 'Transport Failed'))
        );
        state.statusLabel = getDisplayStatus(requestRecord);
        state.currentStatusEffectiveAt = requestRecord.Current_Status_Effective_At__c;
        state.currentStatusSource = requestRecord.Current_Status_Source__c;
        state.currentStatusSourceReference = requestRecord.Current_Status_Source_Reference__c;
        state.branchNotificationStatus = requestRecord.Branch_Notification_Status__c;
        state.branchNotificationError = requestRecord.Branch_Notification_Error__c;
        state.statusTimeline = ReturnRequestStatusHistoryService.readStaffTimeline(requestId);
        state.incomingItems = loadHazmatIncomingItems(requestId);
        return state;
    }

    @AuraEnabled
    public static void submitSimulation(Id requestId, String outcomeCode) {
        if (requestId == null || !ALLOWED_OUTCOMES.contains(outcomeCode)) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }

        lockRequestForUpdate(requestId);
        Return_Request__c requestRecord = loadRequest(requestId);
        if (requestRecord.Approval_Status__c != 'Approved') {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Not_Approved);
        }
        Boolean canStart = requestRecord.Status__c == 'Requested' &&
            (requestRecord.RMA_Processing_State__c == 'Not Submitted' ||
             requestRecord.RMA_Processing_State__c == null);
        Boolean isExplicitRetry = requestRecord.Status__c == 'RMA Submission Failed' &&
            (requestRecord.RMA_Processing_State__c == 'Validation Failed' ||
             requestRecord.RMA_Processing_State__c == 'Transport Failed');
        if (!canStart && !isExplicitRetry) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }

        List<Return_Request_Line__c> requestLines = loadLines(requestId);
        ReturnRequestRmaSimulationService.Plan plan;
        try {
            plan = ReturnRequestRmaSimulationService.buildPlan(requestRecord, requestLines);
        } catch (ReturnRequestRmaSimulationService.LegacyRouteException legacyRouteError) {
            persistPreDispatchValidationFailure(
                requestRecord.Id,
                Label.Return_Rma_Simulation_Failure_Legacy_Route
            );
            return;
        } catch (Exception validationError) {
            persistPreDispatchValidationFailure(
                requestRecord.Id,
                Label.Return_Rma_Simulation_Failure_Validation_Detail
            );
            return;
        }

        String attemptToken = EncodingUtil.convertToHex(Crypto.generateAesKey(256));
        Return_Request__c pendingUpdate = new Return_Request__c(
            Id = requestRecord.Id,
            RMA_Submission_Attempt_Token__c = attemptToken,
            Status__c = 'Requested',
            RMA_Processing_State__c = 'Submitting',
            RMA_Simulation_Outcome__c = outcomeCode,
            RMA_Simulation_Request__c = JSON.serialize(plan.envelope),
            RMA_Submission_Started_At__c = Datetime.now(),
            RMA_Submission_Completed_At__c = null,
            RMA_Failure_Type__c = null,
            RMA_Failure_Detail__c = null,
            RMA_Number__c = null,
            Return_Instruction_Summary__c = null
        );
        // The staff permission set grants read-only access; this bounded update is performed only after USER_MODE reads and approval/state validation.
        Database.update(pendingUpdate, AccessLevel.SYSTEM_MODE);
        System.enqueueJob(new ReturnRequestRmaSimulationQueueable(requestRecord.Id, outcomeCode, attemptToken));
    }

    @AuraEnabled
    public static void reconcileTimeout(
        Id requestId,
        String resolutionCode,
        String expectedAttemptToken
    ) {
        if (requestId == null || String.isBlank(expectedAttemptToken) ||
            (resolutionCode != 'NO_RMA_FOUND' && resolutionCode != 'RMA_FOUND')) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        lockRequestForUpdate(requestId);
        Return_Request__c requestRecord = loadRequest(requestId);
        if (requestRecord.RMA_Submission_Attempt_Token__c != expectedAttemptToken ||
            requestRecord.Status__c != 'Reconciliation Required' ||
            requestRecord.RMA_Processing_State__c != 'Reconciliation Required') {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }

        Datetime resolvedAt = Datetime.now();
        Return_Request__c resolutionUpdate = new Return_Request__c(
            Id = requestRecord.Id,
            RMA_Failure_Type__c = null,
            RMA_Failure_Detail__c = null,
            RMA_Submission_Completed_At__c = resolvedAt
        );
        List<Return_Request_Line__c> instructionUpdates = new List<Return_Request_Line__c>();
        if (resolutionCode == 'NO_RMA_FOUND') {
            resolutionUpdate.Status__c = 'Requested';
            resolutionUpdate.RMA_Processing_State__c = 'Not Submitted';
            resolutionUpdate.RMA_Number__c = null;
            resolutionUpdate.Return_Instruction_Summary__c = null;
            resolutionUpdate.RMA_Simulation_Outcome__c = 'RECONCILED_NO_RMA_FOUND';
        } else {
            List<Return_Request_Line__c> requestLines = loadLines(requestId);
            ReturnRequestRmaSimulationService.Plan plan =
                ReturnRequestRmaSimulationService.buildPlan(requestRecord, requestLines);
            resolutionUpdate.Status__c = 'RMA Issued';
            resolutionUpdate.RMA_Processing_State__c = 'RMA Issued';
            resolutionUpdate.Current_Status_Effective_At__c = resolvedAt;
            resolutionUpdate.Current_Status_Source__c = 'DP5_SIMULATION_RECONCILIATION';
            resolutionUpdate.Current_Status_Source_Reference__c = expectedAttemptToken;
            resolutionUpdate.RMA_Number__c = 'SIM-RMA-RECONCILED-' + requestRecord.Name;
            resolutionUpdate.Return_Instruction_Summary__c =
                Label.Return_Rma_Simulation_Buyer_Disclaimer + '\n' + plan.instructionSummary;
            resolutionUpdate.RMA_Simulation_Outcome__c = 'RECONCILED_RMA_FOUND';
            resolutionUpdate.Pending_Submission_Fingerprint__c = null;
            instructionUpdates = plan.instructionUpdates;
        }
        if (!instructionUpdates.isEmpty()) {
            Database.update(instructionUpdates, AccessLevel.SYSTEM_MODE);
        }
        Database.update(resolutionUpdate, AccessLevel.SYSTEM_MODE);
        if (resolutionCode == 'RMA_FOUND') {
            ReturnRequestStatusHistoryService.recordTransition(
                requestRecord.Id,
                'Requested',
                'RMA Issued',
                'DP5_SIMULATION_RECONCILIATION',
                expectedAttemptToken,
                resolvedAt
            );
        }
    }

    @AuraEnabled
    public static void markSimulationWorkerFailed(Id requestId, String expectedAttemptToken) {
        if (requestId == null || String.isBlank(expectedAttemptToken)) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        lockRequestForUpdate(requestId);
        Return_Request__c requestRecord = loadRequest(requestId);
        if (requestRecord.RMA_Submission_Attempt_Token__c != expectedAttemptToken ||
            requestRecord.Status__c != 'Requested' ||
            requestRecord.RMA_Processing_State__c != 'Submitting') {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Status__c = 'RMA Submission Failed',
            RMA_Processing_State__c = 'Transport Failed',
            RMA_Failure_Type__c = 'Transport',
            RMA_Failure_Detail__c = Label.Return_Rma_Simulation_Failure_Worker,
            RMA_Number__c = null,
            Return_Instruction_Summary__c = null,
            RMA_Simulation_Outcome__c = 'TRANSPORT_FAILURE',
            RMA_Submission_Completed_At__c = Datetime.now()
        ), AccessLevel.SYSTEM_MODE);
    }

    private static void persistPreDispatchValidationFailure(Id requestId, String failureDetail) {
        Database.update(new Return_Request__c(
            Id = requestId,
            Status__c = 'RMA Submission Failed',
            RMA_Processing_State__c = 'Validation Failed',
            RMA_Failure_Type__c = 'Validation',
            RMA_Failure_Detail__c = failureDetail,
            RMA_Number__c = null,
            RMA_Simulation_Request__c = null,
            RMA_Simulation_Outcome__c = 'VALIDATION_ERROR',
            RMA_Submission_Completed_At__c = Datetime.now(),
            Return_Instruction_Summary__c = null
        ), AccessLevel.SYSTEM_MODE);
    }

    private static void lockRequestForUpdate(Id requestId) {
        try {
            List<Return_Request__c> lockedRequests = [
                SELECT Id
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH USER_MODE
                FOR UPDATE
            ];
            if (lockedRequests.isEmpty()) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
        } catch (AuraHandledException caughtError) {
            throw caughtError;
        } catch (Exception caughtError) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
    }

    private static Return_Request__c loadRequest(Id requestId) {
        if (requestId == null) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        try {
            List<Return_Request__c> requests = [
                SELECT Id, Name, Order__c, Order__r.OrderNumber, Status__c, Approval_Status__c,
                       Current_Status_Effective_At__c, Current_Status_Source__c,
                       Current_Status_Source_Reference__c, Branch_Notification_Status__c,
                       Branch_Notification_Error__c,
                       RMA_Processing_State__c, RMA_Failure_Type__c, RMA_Failure_Detail__c,
                       RMA_Number__c, RMA_Simulation_Request__c, RMA_Simulation_Outcome__c,
                       RMA_Submission_Started_At__c, RMA_Submission_Completed_At__c,
                       Return_Instruction_Summary__c, Submission_Correlation_Id__c,
                       Pending_Submission_Fingerprint__c, RMA_Submission_Attempt_Token__c
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH USER_MODE
                LIMIT 1
            ];
            if (requests.isEmpty()) {
                throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
            }
            return requests[0];
        } catch (AuraHandledException caughtError) {
            throw caughtError;
        } catch (Exception caughtError) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
    }

    private static List<Return_Request_Line__c> loadLines(Id requestId) {
        try {
            return [
                SELECT Id, Source_Order_Item__c, ERP_Line_Number__c, Requested_Quantity__c,
                       Approved_Quantity__c, Approved_Reason_Code__c, Return_Route_Code__c,
                       Return_Route_Destination__c, Return_Instruction__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c = :requestId
                WITH USER_MODE
                ORDER BY CreatedDate, Id
            ];
        } catch (Exception caughtError) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
    }

    private static List<ReturnRequestIncomingItem> loadHazmatIncomingItems(Id requestId) {
        List<ReturnRequestIncomingItem> items = new List<ReturnRequestIncomingItem>();
        for (Return_Request_Line__c line : [
            SELECT Id, Requested_Quantity__c, Return_Route_Destination__c,
                   Source_Order_Item__r.Product2.Name
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
                AND Return_Route_Code__c = 'HAZMAT_HOME_BRANCH_DROPOFF'
            WITH USER_MODE
            ORDER BY CreatedDate, Id
        ]) {
            ReturnRequestIncomingItem item = new ReturnRequestIncomingItem();
            item.id = line.Id;
            item.productName = line.Source_Order_Item__r.Product2.Name;
            item.quantity = line.Requested_Quantity__c;
            item.destination = line.Return_Route_Destination__c;
            items.add(item);
        }
        return items;
    }

    private static String getDisplayStatus(Return_Request__c requestRecord) {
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
            return Label.Return_Rma_Simulation_Status_Issued;
        }
        if (requestRecord.RMA_Processing_State__c == 'Reconciliation Required') {
            return Label.Return_Rma_Simulation_Status_Reconciliation;
        }
        if (requestRecord.Status__c == 'RMA Submission Failed') {
            return Label.Return_Rma_Simulation_Status_Failed;
        }
        return Label.Return_Rma_Simulation_Status_Requested;
    }
}
