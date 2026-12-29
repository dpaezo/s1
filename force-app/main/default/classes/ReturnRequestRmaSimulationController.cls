public with sharing class ReturnRequestRmaSimulationController {
    private static final Set<String> ALLOWED_OUTCOMES = new Set<String>{
        'SUCCESS',
        'VALIDATION_ERROR',
        'TRANSPORT_FAILURE',
        'TIMEOUT'
    };

    @AuraEnabled
    public static ReturnRequestRmaSimulationState getSimulationState(Id requestId) {
        if (!FeatureManagement.checkPermission('Access_Return_Work_Queue')) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Staff_Only);
        }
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
        state.canSimulateStatusRefresh = requestRecord.Status__c == 'RMA Issued' &&
            requestRecord.Approval_Status__c == 'Approved' && !String.isBlank(requestRecord.RMA_Number__c) &&
            FeatureManagement.checkPermission('Access_Return_Work_Queue');
        Return_Request__c refreshHeader = loadStatusRefreshHeader(requestId);
        state.receiptCreditLines = loadReceiptCreditLines(requestId);
        Datetime freshAfter = System.now().addHours(-ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS);
        Boolean hasStaleLine = false;
        for (ReturnRequestReceiptCreditLineState lineState : state.receiptCreditLines) {
            if (lineState.refreshState != 'CONFIRMED' || lineState.lastRefreshedAt == null ||
                lineState.lastRefreshedAt < freshAfter) {
                hasStaleLine = true;
                break;
            }
        }
        String persistedHeaderState = refreshHeader.ERP_Status_Refresh_State__c;
        Boolean headerIsStale = persistedHeaderState == 'STALE' ||
            (persistedHeaderState == 'CONFIRMED' &&
             (hasStaleLine || refreshHeader.ERP_Status_Last_Successful_Refresh_At__c == null ||
              refreshHeader.ERP_Status_Last_Successful_Refresh_At__c < freshAfter));
        Boolean headerIsUnconfirmed = persistedHeaderState != 'CONFIRMED';
        String effectiveHeaderState = headerIsStale ? 'STALE' : persistedHeaderState;
        if (headerIsUnconfirmed &&
            effectiveHeaderState != 'PARTIAL' && effectiveHeaderState != 'INCOMPLETE' && effectiveHeaderState != 'FAILED') {
            effectiveHeaderState = 'INCOMPLETE';
        }
        String headerRefreshError = refreshHeader.ERP_Status_Refresh_Error__c;
        if (headerIsStale && String.isBlank(headerRefreshError)) {
            headerRefreshError = Label.Return_Dp8_Refresh_Stale_Detail;
        } else if (headerIsUnconfirmed && String.isBlank(headerRefreshError)) {
            headerRefreshError = effectiveHeaderState == 'FAILED'
                ? Label.Return_Dp8_Refresh_Failure_Detail
                : (effectiveHeaderState == 'INCOMPLETE'
                    ? Label.Return_Dp8_Refresh_Incomplete_Detail
                    : Label.Return_Dp8_Refresh_Partial_Detail);
        }
        if (headerIsStale || headerIsUnconfirmed) {
            for (ReturnRequestReceiptCreditLineState lineState : state.receiptCreditLines) {
                if (lineState.refreshState == 'CONFIRMED') {
                    lineState.refreshState = effectiveHeaderState;
                    if (String.isBlank(lineState.refreshError)) {
                        lineState.refreshError = headerRefreshError;
                    }
                }
            }
        }
        state.erpStatusRefreshStateLabel = refreshStateLabel(effectiveHeaderState);
        state.erpStatusLastAttemptedAt = refreshHeader.ERP_Status_Last_Attempted_At__c;
        state.erpStatusLastSuccessfulRefreshAt = refreshHeader.ERP_Status_Last_Successful_Refresh_At__c;
        state.erpStatusRefreshError = headerRefreshError;
        if (!headerIsStale && refreshHeader.ERP_Status_Refresh_State__c == 'CONFIRMED' &&
            refreshHeader.ERP_Status_Last_Successful_Refresh_At__c != null &&
            !state.receiptCreditLines.isEmpty()) {
            Datetime freshnessExpiresAt = refreshHeader.ERP_Status_Last_Successful_Refresh_At__c
                .addHours(ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS);
            Boolean allLinesFresh = true;
            for (ReturnRequestReceiptCreditLineState lineState : state.receiptCreditLines) {
                if (lineState.refreshState != 'CONFIRMED' || lineState.lastRefreshedAt == null) {
                    allLinesFresh = false;
                    break;
                }
                Datetime lineFreshUntil = lineState.lastRefreshedAt
                    .addHours(ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS);
                if (lineFreshUntil < freshnessExpiresAt) {
                    freshnessExpiresAt = lineFreshUntil;
                }
            }
            if (allLinesFresh) {
                state.erpStatusFreshUntil = freshnessExpiresAt;
            }
        }
        return state;
    }

    @AuraEnabled
    public static String simulateStatusRefresh(Id requestId, String scenarioCode) {
        Set<String> allowedScenarios = new Set<String>{
            'RECEIPT_CONFIRMED', 'PARTIAL_RECEIPT', 'NO_CREDIT', 'CREDIT_POSTED',
            'CREDIT_ZERO', 'MISSING_MEMO_DETAILS', 'QUERY_FAILURE', 'UNMATCHED_LINE',
            'STALE_RESPONSE', 'MISSING_LINE', 'DUPLICATE_RESPONSE'
        };
        if (requestId == null || !allowedScenarios.contains(scenarioCode)) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Error);
        }
        if (!FeatureManagement.checkPermission('Access_Return_Work_Queue')) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Staff_Only);
        }
        lockRequestForUpdate(requestId);
        Return_Request__c requestRecord = loadRequest(requestId);
        if (requestRecord.Status__c != 'RMA Issued' || requestRecord.Approval_Status__c != 'Approved' ||
            String.isBlank(requestRecord.RMA_Number__c)) {
            throw new AuraHandledException(Label.Return_Dp8_Refresh_Not_Rma_Issued);
        }
        if (scenarioCode == 'QUERY_FAILURE') {
            ReturnRequestReceiptCreditService.recordQueryFailure(
                requestId,
                Label.Return_Dp8_Refresh_Failure_Detail
            );
            return Label.Return_Dp8_Refresh_Failure_Detail;
        }

        List<ReturnRequestReceiptCreditLineState> requestLines = loadReceiptCreditLines(requestId);
        List<ReturnRequestReceiptCreditService.StatusUpdate> statusUpdates =
            new List<ReturnRequestReceiptCreditService.StatusUpdate>();
        Datetime retrievedAt = System.now();
        Boolean responseComplete = scenarioCode != 'MISSING_LINE';
        for (Integer index = 0; index < requestLines.size(); index++) {
            if (scenarioCode == 'MISSING_LINE' && index == requestLines.size() - 1) {
                continue;
            }
            ReturnRequestReceiptCreditLineState sourceLine = requestLines[index];
            ReturnRequestReceiptCreditService.StatusUpdate statusUpdate = new ReturnRequestReceiptCreditService.StatusUpdate();
            statusUpdate.rmaNumber = requestRecord.RMA_Number__c;
            statusUpdate.erpLineNumber = sourceLine.erpLineNumber;
            statusUpdate.receiptStatus = 'NOT_RECEIVED';
            statusUpdate.creditMemoPosted = false;
            statusUpdate.retrievedAt = scenarioCode == 'STALE_RESPONSE' ? retrievedAt.addHours(-25) : retrievedAt;
            statusUpdate.sourceUpdatedAt = retrievedAt;
            statusUpdate.sourceReference = ('SIM-DP8-' + scenarioCode + '-' + sourceLine.id).left(80);
            if (scenarioCode == 'RECEIPT_CONFIRMED') {
                statusUpdate.receiptStatus = 'RECEIVED';
            } else if (scenarioCode == 'PARTIAL_RECEIPT') {
                statusUpdate.receiptStatus = index == 0 ? 'PARTIALLY_RECEIVED' : 'NOT_RECEIVED';
            } else if (scenarioCode == 'NO_CREDIT') {
                statusUpdate.receiptStatus = index == 0 ? 'RECEIVED' : 'NOT_RECEIVED';
            } else if (scenarioCode == 'CREDIT_POSTED' || scenarioCode == 'CREDIT_ZERO') {
                if (index == 0) {
                    statusUpdate.receiptStatus = 'RECEIVED';
                    statusUpdate.creditMemoPosted = true;
                    statusUpdate.creditMemoNumber = ('SIM-CM-' + requestRecord.Name).left(80);
                    statusUpdate.creditMemoAmount = scenarioCode == 'CREDIT_ZERO' ? 0 : 12.50;
                }
            } else if (scenarioCode == 'MISSING_MEMO_DETAILS') {
                statusUpdate.receiptStatus = 'RECEIVED';
                statusUpdate.creditMemoPosted = true;
            } else if (scenarioCode == 'UNMATCHED_LINE' && index == 0) {
                statusUpdate.erpLineNumber = 'UNMATCHED-LINE';
                statusUpdate.receiptStatus = 'RECEIVED';
            } else if (scenarioCode == 'STALE_RESPONSE' || scenarioCode == 'MISSING_LINE' ||
                scenarioCode == 'DUPLICATE_RESPONSE') {
                statusUpdate.receiptStatus = 'RECEIVED';
            }
            statusUpdates.add(statusUpdate);
        }
        if (statusUpdates.isEmpty()) {
            ReturnRequestReceiptCreditService.recordIncompleteResponse(
                requestId,
                Label.Return_Dp8_Refresh_Partial_Detail
            );
            return Label.Return_Dp8_Refresh_Partial_Detail;
        }
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(statusUpdates, responseComplete, requestId);
        ReturnRequestReceiptCreditService.ApplyResult replay = null;
        if (scenarioCode == 'DUPLICATE_RESPONSE') {
            replay = ReturnRequestReceiptCreditService.applyResponse(statusUpdates, responseComplete, requestId);
        }
        return statusRefreshMessage(result, replay);
    }

    @TestVisible
    private static String statusRefreshMessage(
        ReturnRequestReceiptCreditService.ApplyResult result,
        ReturnRequestReceiptCreditService.ApplyResult replay
    ) {
        if (result.persistenceFailureCount > 0 ||
            (replay != null && replay.persistenceFailureCount > 0)) {
            return Label.Return_Dp8_Refresh_Failure_Detail;
        }
        if (result.unmatchedCount > 0 || (replay != null && replay.unmatchedCount > 0)) {
            return Label.Return_Dp8_Refresh_Unmatched_Result;
        }
        if (result.incompleteCount > 0 || (replay != null && replay.incompleteCount > 0)) {
            return Label.Return_Dp8_Refresh_Incomplete_Detail;
        }
        if (result.staleCount > 0 || (replay != null && replay.staleCount > 0)) {
            return Label.Return_Dp8_Refresh_Stale_Detail;
        }
        if (result.responseIncomplete || (replay != null && replay.responseIncomplete)) {
            return Label.Return_Dp8_Refresh_Partial_Detail;
        }
        if ((replay != null && replay.duplicateCount > 0 && replay.appliedCount == 0) ||
            (result.appliedCount == 0 && result.duplicateCount > 0)) {
            return Label.Return_Dp8_Refresh_Duplicate_Only;
        }
        return Label.Return_Dp8_Refresh_Simulation_Complete;
    }

    @AuraEnabled
    public static void submitSimulation(Id requestId, String outcomeCode) {
        if (!FeatureManagement.checkPermission('Access_Return_Work_Queue')) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Staff_Only);
        }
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
        if (!FeatureManagement.checkPermission('Access_Return_Work_Queue')) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Staff_Only);
        }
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
        if (!FeatureManagement.checkPermission('Access_Return_Work_Queue')) {
            throw new AuraHandledException(Label.Return_Rma_Simulation_Staff_Only);
        }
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

    private static Return_Request__c loadStatusRefreshHeader(Id requestId) {
        return [
            SELECT ERP_Status_Refresh_State__c, ERP_Status_Last_Attempted_At__c,
                   ERP_Status_Last_Successful_Refresh_At__c, ERP_Status_Refresh_Error__c
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
    }

    private static List<ReturnRequestReceiptCreditLineState> loadReceiptCreditLines(Id requestId) {
        List<ReturnRequestReceiptCreditLineState> result = new List<ReturnRequestReceiptCreditLineState>();
        Datetime freshAfter = System.now().addHours(-ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS);
        for (Return_Request_Line__c line : [
            SELECT Id, ERP_Line_Number__c, ERP_Receipt_Status__c, ERP_Credit_Memo_Status__c,
                   ERP_Credit_Memo_Number__c, ERP_Credit_Memo_Amount__c,
                   ERP_Status_Source_Updated_At__c, ERP_Status_Last_Refreshed_At__c,
                   ERP_Status_Source_Reference__c, ERP_Status_Refresh_State__c,
                   ERP_Status_Refresh_Error__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
            WITH SYSTEM_MODE
            ORDER BY CreatedDate, Id
        ]) {
            ReturnRequestReceiptCreditLineState lineState = new ReturnRequestReceiptCreditLineState();
            lineState.id = line.Id;
            lineState.erpLineNumber = line.ERP_Line_Number__c;
            lineState.receiptStatus = line.ERP_Receipt_Status__c;
            lineState.creditMemoStatus = line.ERP_Credit_Memo_Status__c;
            lineState.creditMemoNumber = line.ERP_Credit_Memo_Number__c;
            lineState.creditMemoAmount = line.ERP_Credit_Memo_Amount__c;
            lineState.sourceUpdatedAt = line.ERP_Status_Source_Updated_At__c;
            lineState.lastRefreshedAt = line.ERP_Status_Last_Refreshed_At__c;
            lineState.sourceReference = line.ERP_Status_Source_Reference__c;
            Boolean lineIsStale = line.ERP_Status_Refresh_State__c == 'CONFIRMED' &&
                (line.ERP_Status_Last_Refreshed_At__c == null || line.ERP_Status_Last_Refreshed_At__c < freshAfter);
            lineState.refreshState = lineIsStale ? 'STALE' : line.ERP_Status_Refresh_State__c;
            lineState.refreshError = lineIsStale
                ? Label.Return_Dp8_Refresh_Stale_Detail
                : line.ERP_Status_Refresh_Error__c;
            result.add(lineState);
        }
        return result;
    }

    private static String refreshStateLabel(String stateValue) {
        if (stateValue == 'CONFIRMED') {
            return Label.Return_Dp8_Refresh_Confirmed;
        }
        if (stateValue == 'PARTIAL') {
            return Label.Return_Dp8_Refresh_Partial;
        }
        if (stateValue == 'INCOMPLETE') {
            return Label.Return_Dp8_Refresh_Incomplete;
        }
        if (stateValue == 'STALE') {
            return Label.Return_Dp8_Refresh_Stale;
        }
        if (stateValue == 'FAILED') {
            return Label.Return_Dp8_Refresh_Failed;
        }
        return Label.Return_Dp8_No_Confirmed_Status;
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
