public with sharing class ReturnRequestRmaSimulationQueueable implements Queueable {
    private Id requestId;
    private String outcomeCode;
    private String attemptToken;
    private Boolean failAfterInstructionUpdate = false;

    public ReturnRequestRmaSimulationQueueable(Id requestId, String outcomeCode, String attemptToken) {
        this(requestId, outcomeCode, attemptToken, false);
    }

    @TestVisible
    private ReturnRequestRmaSimulationQueueable(
        Id requestId,
        String outcomeCode,
        String attemptToken,
        Boolean failAfterInstructionUpdate
    ) {
        this.requestId = requestId;
        this.outcomeCode = outcomeCode;
        this.attemptToken = attemptToken;
        this.failAfterInstructionUpdate = failAfterInstructionUpdate;
    }

    public void execute(QueueableContext context) {
        Savepoint transactionStart = Database.setSavepoint();
        try {
            List<Return_Request__c> requests = [
                SELECT Id, Name, Order__c, Order__r.OrderNumber, Status__c, Approval_Status__c,
                       RMA_Processing_State__c, RMA_Failure_Type__c, RMA_Failure_Detail__c,
                       RMA_Number__c, RMA_Simulation_Request__c, RMA_Simulation_Outcome__c,
                       RMA_Submission_Started_At__c, RMA_Submission_Completed_At__c,
                       Pending_Submission_Fingerprint__c, Return_Instruction_Summary__c,
                       Submission_Correlation_Id__c, RMA_Submission_Attempt_Token__c
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH SYSTEM_MODE
                FOR UPDATE
            ];
            if (requests.isEmpty()) {
                return;
            }
            Return_Request__c requestRecord = requests[0];
            if (requestRecord.RMA_Submission_Attempt_Token__c != attemptToken) {
                return;
            }
            if (requestRecord.Status__c != 'Requested' ||
                requestRecord.RMA_Processing_State__c != 'Submitting') {
                return;
            }
            if (requestRecord.Approval_Status__c != 'Approved') {
                requestRecord.RMA_Processing_State__c = 'Not Submitted';
                requestRecord.RMA_Failure_Type__c = null;
                requestRecord.RMA_Failure_Detail__c = null;
                requestRecord.RMA_Number__c = null;
                requestRecord.RMA_Simulation_Request__c = null;
                requestRecord.RMA_Simulation_Outcome__c = null;
                requestRecord.RMA_Submission_Started_At__c = null;
                requestRecord.RMA_Submission_Completed_At__c = null;
                requestRecord.Return_Instruction_Summary__c = null;
                Database.update(requestRecord, AccessLevel.SYSTEM_MODE);
                return;
            }

            List<Return_Request_Line__c> requestLines = [
                SELECT Id, Source_Order_Item__c, ERP_Line_Number__c, Requested_Quantity__c,
                       Approved_Quantity__c, Approved_Reason_Code__c, Return_Route_Code__c,
                       Return_Route_Destination__c, Return_Instruction__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c = :requestRecord.Id
                WITH SYSTEM_MODE
                ORDER BY CreatedDate, Id
            ];

            ReturnRequestRmaSimulationService.Plan plan;
            ReturnRequestRmaSimulationService.SimulatedResponse response;
            try {
                plan = ReturnRequestRmaSimulationService.buildPlan(requestRecord, requestLines);
                response = ReturnRequestRmaSimulationService.simulate(outcomeCode, requestRecord.Name, plan);
            } catch (ReturnRequestRmaSimulationService.LegacyRouteException legacyRouteError) {
                applyValidationFailure(
                    requestRecord,
                    Label.Return_Rma_Simulation_Failure_Legacy_Route
                );
                return;
            } catch (Exception validationError) {
                applyValidationFailure(
                    requestRecord,
                    Label.Return_Rma_Simulation_Failure_Validation_Detail
                );
                return;
            }

            requestRecord.Status__c = response.requestStatus;
            requestRecord.RMA_Processing_State__c = response.processingState;
            requestRecord.RMA_Failure_Type__c = response.failureType;
            requestRecord.RMA_Failure_Detail__c = response.failureDetail;
            requestRecord.RMA_Number__c = response.rmaNumber;
            requestRecord.RMA_Simulation_Outcome__c = outcomeCode;
            requestRecord.RMA_Simulation_Request__c = JSON.serialize(plan.envelope);
            Datetime completedAt = Datetime.now();
            requestRecord.RMA_Submission_Completed_At__c = completedAt;
            if (response.requestStatus == 'RMA Issued') {
                requestRecord.Current_Status_Effective_At__c = completedAt;
                requestRecord.Current_Status_Source__c = 'DP5_SIMULATION';
                requestRecord.Current_Status_Source_Reference__c = attemptToken;
            }
            requestRecord.Return_Instruction_Summary__c = response.requestStatus == 'RMA Issued'
                ? Label.Return_Rma_Simulation_Buyer_Disclaimer + '\n' + response.instructionSummary
                : response.instructionSummary;
            if (!response.preserveDuplicateGuard) {
                requestRecord.Pending_Submission_Fingerprint__c = null;
            }

            if (response.requestStatus == 'RMA Issued') {
                Database.update(plan.instructionUpdates, AccessLevel.SYSTEM_MODE);
                if (failAfterInstructionUpdate) {
                    failAfterInstructionUpdate = false;
                    throw new AuraHandledException(Label.Return_Rma_Simulation_Failure_Worker);
                }
            }
            Database.update(requestRecord, AccessLevel.SYSTEM_MODE);
            if (response.requestStatus == 'RMA Issued') {
                Id historyId = ReturnRequestStatusHistoryService.recordTransition(
                    requestRecord.Id,
                    'Requested',
                    'RMA Issued',
                    'DP5_SIMULATION',
                    attemptToken,
                    completedAt,
                    false
                );
                if (historyId != null) {
                    ReturnRequestStatusNotificationQueueable.sendNow(historyId);
                }
            }
        } catch (Exception unexpectedError) {
            try {
                Database.rollback(transactionStart);
            } catch (Exception rollbackError) {
                // The staff recovery action remains available if transaction rollback itself cannot be completed.
            }
            markUnexpectedWorkerFailure(requestId, attemptToken);
        }
    }

    private static void applyValidationFailure(Return_Request__c requestRecord, String failureDetail) {
        requestRecord.Status__c = 'RMA Submission Failed';
        requestRecord.RMA_Processing_State__c = 'Validation Failed';
        requestRecord.RMA_Failure_Type__c = 'Validation';
        requestRecord.RMA_Failure_Detail__c = failureDetail;
        requestRecord.RMA_Number__c = null;
        requestRecord.RMA_Simulation_Outcome__c = 'VALIDATION_ERROR';
        requestRecord.RMA_Submission_Completed_At__c = Datetime.now();
        requestRecord.Return_Instruction_Summary__c = null;
        Database.update(requestRecord, AccessLevel.SYSTEM_MODE);
    }

    @TestVisible
    private static void markUnexpectedWorkerFailure(Id failedRequestId, String failedAttemptToken) {
        try {
            List<Return_Request__c> requests = [
                SELECT Id, Status__c, RMA_Processing_State__c, RMA_Submission_Attempt_Token__c
                FROM Return_Request__c
                WHERE Id = :failedRequestId
                WITH SYSTEM_MODE
                FOR UPDATE
            ];
            if (requests.isEmpty() || requests[0].RMA_Submission_Attempt_Token__c != failedAttemptToken ||
                requests[0].Status__c != 'Requested' || requests[0].RMA_Processing_State__c != 'Submitting') {
                return;
            }
            Database.update(new Return_Request__c(
                Id = requests[0].Id,
                Status__c = 'RMA Submission Failed',
                RMA_Processing_State__c = 'Transport Failed',
                RMA_Failure_Type__c = 'Transport',
                RMA_Failure_Detail__c = Label.Return_Rma_Simulation_Failure_Worker,
                RMA_Number__c = null,
                Return_Instruction_Summary__c = null,
                RMA_Simulation_Outcome__c = 'TRANSPORT_FAILURE',
                RMA_Submission_Completed_At__c = Datetime.now()
            ), AccessLevel.SYSTEM_MODE);
        } catch (Exception recoveryError) {
            // Leave the request visible as Submitting; staff can use the explicit recovery action.
        }
    }
}
