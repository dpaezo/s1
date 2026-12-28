@IsTest
private class ReturnRequestRmaSimulationTest {
    @IsTest
    static void limitedStaffComponentPermissionSetCanLoadAndSubmit() {
        User staffUser = createLeastPrivilegeUser();
        assertProfileDoesNotGrantReturnAccess(staffUser.ProfileId);
        ReturnRequestTestDataFactory.Fixture fixture;
        Return_Request__c requestRecord;
        System.runAs(staffUser) {
            ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
            fixture = ReturnRequestTestDataFactory.createFixture();
            requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
                fixture,
                new List<Id>{ fixture.buyerLineIds[0] },
                true,
                false,
                'WRONG ITEM SHIPPED'
            );
        }

        Test.startTest();
        System.runAs(staffUser) {
            ReturnRequestRmaSimulationState initialState =
                ReturnRequestRmaSimulationController.getSimulationState(requestRecord.Id);
            System.assertEquals(true, initialState.canSubmit);
            Boolean directEditDenied = false;
            try {
                Database.update(new Return_Request__c(
                    Id = requestRecord.Id,
                    RMA_Failure_Detail__c = 'Direct user-mode update must be denied.'
                ), AccessLevel.USER_MODE);
            } catch (TypeException expected) {
                directEditDenied = expected.getMessage().contains(
                    'DML operation UPDATE not allowed on Return_Request__c'
                );
            }
            System.assertEquals(true, directEditDenied,
                'The component Permission Set exposes read-only return access; the controller owns status writes.');
            ReturnRequestRmaSimulationController.submitSimulation(requestRecord.Id, 'SUCCESS');
        }
        Test.stopTest();

        Return_Request__c completedRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Issued', completedRequest.Status__c);
        System.assertEquals('RMA Issued', completedRequest.RMA_Processing_State__c);
        System.assert(completedRequest.RMA_Number__c.startsWith('SIM-RMA-'));
    }

    @IsTest
    static void rejectsUnapprovedRequestBeforeQueueing() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            false,
            false,
            'WRONG ITEM SHIPPED'
        );

        Boolean rejected = false;
        Test.startTest();
        try {
            submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        } catch (AuraHandledException expected) {
            rejected = true;
        }
        Test.stopTest();

        System.assert(rejected, 'An unapproved request must not be queued.');
        Return_Request__c savedRequest = [
            SELECT Status__c, Approval_Status__c, RMA_Processing_State__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Requested', savedRequest.Status__c);
        System.assertEquals('Pending', savedRequest.Approval_Status__c);
        System.assertEquals('Not Submitted', savedRequest.RMA_Processing_State__c);
        System.assertEquals(null, savedRequest.RMA_Number__c);
        ReturnRequestRmaBuyerStatus pendingBuyerStatus = getBuyerStatusAsAssignedUser(requestRecord.Id);
        System.assertEquals(true, pendingBuyerStatus.pending);
        System.assertEquals(Label.Return_Rma_Simulation_Status_Approval_Pending, pendingBuyerStatus.statusLabel);

        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Approval_Status__c = 'Rejected'
        ), AccessLevel.SYSTEM_MODE);
        ReturnRequestRmaSimulationState rejectedState = getStateAsAssignedUser(requestRecord.Id);
        ReturnRequestRmaBuyerStatus rejectedBuyerStatus = getBuyerStatusAsAssignedUser(requestRecord.Id);
        System.assertEquals(Label.Return_Rma_Simulation_Status_Rejected, rejectedState.statusLabel);
        System.assertEquals(false, rejectedState.canSubmit);
        System.assertEquals(false, rejectedBuyerStatus.pending);
        System.assertEquals(Label.Return_Rma_Simulation_Status_Rejected, rejectedBuyerStatus.statusLabel);
    }

    @IsTest
    static void successPersistsRequestedBeforeAsyncAndMapsSeparateLines() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            fixture.buyerLineIds,
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        ReturnRequestRmaBuyerStatus pendingBuyerStatus = getBuyerStatusAsAssignedUser(requestRecord.Id);
        System.assertEquals(true, pendingBuyerStatus.pending);
        System.assertEquals(Label.Return_Rma_Simulation_Status_Submitting, pendingBuyerStatus.statusLabel);
        System.assertEquals(null, pendingBuyerStatus.rmaNumber);
        System.assertEquals(null, pendingBuyerStatus.instructionSummary);
        Return_Request__c pendingRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Requested', pendingRequest.Status__c);
        System.assertEquals('Submitting', pendingRequest.RMA_Processing_State__c);
        System.assertEquals(null, pendingRequest.RMA_Number__c);

        Boolean duplicateRejected = false;
        try {
            submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        } catch (AuraHandledException expected) {
            duplicateRejected = true;
        }
        System.assert(duplicateRejected, 'A pending RMA submission must not enqueue a second job.');
        Test.stopTest();

        Return_Request__c completedRequest = [
            SELECT Name, Status__c, RMA_Processing_State__c, RMA_Number__c,
                   RMA_Simulation_Request__c, Return_Instruction_Summary__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Issued', completedRequest.Status__c);
        System.assertEquals('RMA Issued', completedRequest.RMA_Processing_State__c);
        System.assert(completedRequest.RMA_Number__c.startsWith('SIM-RMA-'));
        System.assert(!String.isBlank(completedRequest.RMA_Simulation_Request__c));
        System.assert(completedRequest.Return_Instruction_Summary__c.startsWith(
            Label.Return_Rma_Simulation_Buyer_Disclaimer
        ));
        System.assert(completedRequest.Return_Instruction_Summary__c.contains('Carrier-label source is not confirmed'));
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Return_Request__c buyerDirectRead;
        System.runAs(buyerUser) {
            buyerDirectRead = [
                SELECT RMA_Number__c, Return_Instruction_Summary__c
                FROM Return_Request__c
                WHERE Id = :requestRecord.Id
                WITH USER_MODE
            ];
        }
        System.assert(buyerDirectRead.RMA_Number__c.startsWith('SIM-RMA-'));
        System.assert(buyerDirectRead.Return_Instruction_Summary__c.startsWith(
            Label.Return_Rma_Simulation_Buyer_Disclaimer
        ));
        ReturnRequestRmaBuyerStatus issuedBuyerStatus = getBuyerStatusAsAssignedUser(requestRecord.Id);
        System.assertEquals(false, issuedBuyerStatus.pending);
        System.assertEquals(true, issuedBuyerStatus.isSimulation);
        System.assertEquals(Label.Return_Rma_Simulation_Buyer_Disclaimer, issuedBuyerStatus.simulationNotice);
        System.assertEquals(Label.Return_Rma_Simulation_Buyer_Status_Issued, issuedBuyerStatus.statusLabel);
        System.assertEquals(1, issuedBuyerStatus.statusTimeline.size());
        System.assertEquals('RMA Issued', issuedBuyerStatus.statusTimeline[0].status);
        System.assertNotEquals(null, issuedBuyerStatus.statusTimeline[0].effectiveAt);
        System.assertEquals(completedRequest.RMA_Number__c, issuedBuyerStatus.rmaNumber);
        System.assert(issuedBuyerStatus.instructionSummary.startsWith(
            Label.Return_Rma_Simulation_Buyer_Disclaimer
        ));
        System.assert(issuedBuyerStatus.instructionSummary.contains(
            completedRequest.Return_Instruction_Summary__c
        ));

        Map<String, Object> envelope = (Map<String, Object>) JSON.deserializeUntyped(
            completedRequest.RMA_Simulation_Request__c
        );
        Order sourceOrder = [
            SELECT OrderNumber
            FROM Order
            WHERE Id = :fixture.buyerOrderId
            WITH SYSTEM_MODE
        ];
        System.assertEquals(sourceOrder.OrderNumber, envelope.get('orderNumber'));
        List<Object> mappedLines = (List<Object>) envelope.get('lines');
        System.assertEquals(2, mappedLines.size(), 'Matching products remain separate order lines.');
        Set<String> sourceIds = new Set<String>();
        Set<String> erpLineNumbers = new Set<String>();
        for (Object mappedLineValue : mappedLines) {
            Map<String, Object> mappedLine = (Map<String, Object>) mappedLineValue;
            sourceIds.add((String) mappedLine.get('sourceOrderLineId'));
            erpLineNumbers.add((String) mappedLine.get('erpLineNumber'));
            System.assertEquals('SIM_WRONG_ITEM_SHIPPED', mappedLine.get('erpReasonCode'));
            System.assert(Decimal.valueOf(String.valueOf(mappedLine.get('approvedQuantity'))) > 0);
        }
        System.assertEquals(2, sourceIds.size());
        System.assertEquals(new Set<String>{ 'ERP-1001', 'ERP-1002' }, erpLineNumbers);
    }

    @IsTest
    static void limitedBuyerPermissionSetReadsOnlySimulationMarkedStatus() {
        User buyerUser = createLeastPrivilegeUser();
        ReturnRequestTestDataFactory.Fixture fixture;
        Return_Request__c requestRecord;
        System.runAs(buyerUser) {
            ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
            fixture = ReturnRequestTestDataFactory.createFixture();
            requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
                fixture,
                new List<Id>{ fixture.buyerLineIds[0] },
                true,
                false,
                'WRONG ITEM SHIPPED'
            );
        }
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Status__c = 'RMA Issued',
            Approval_Status__c = 'Approved',
            RMA_Processing_State__c = 'RMA Issued',
            RMA_Number__c = 'SIM-RMA-TEST-001',
            Return_Instruction_Summary__c = Label.Return_Rma_Simulation_Buyer_Disclaimer +
                '\nTraining-only instructions; do not use.'
        ), AccessLevel.SYSTEM_MODE);

        ReturnRequestController.setBuyerAccountProvider(
            new TestBuyerAccountProvider(fixture.buyerAccountId)
        );
        ReturnRequestRmaBuyerStatus buyerStatus;
        Return_Request__c directRead;
        System.runAs(buyerUser) {
            buyerStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
            directRead = [
                SELECT RMA_Number__c, Return_Instruction_Summary__c
                FROM Return_Request__c
                WHERE Id = :requestRecord.Id
                WITH USER_MODE
            ];
        }
        System.assertEquals(true, buyerStatus.isSimulation);
        System.assertEquals('SIM-RMA-TEST-001', buyerStatus.rmaNumber);
        System.assert(buyerStatus.instructionSummary.startsWith(
            Label.Return_Rma_Simulation_Buyer_Disclaimer
        ));
        System.assertEquals('SIM-RMA-TEST-001', directRead.RMA_Number__c);
        System.assert(directRead.Return_Instruction_Summary__c.startsWith(
            Label.Return_Rma_Simulation_Buyer_Disclaimer
        ));
    }

    @IsTest
    static void buyerStatusRejectsRequestsOutsideTheCurrentBuyerAccount() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Order__c = fixture.otherAccountOrderId
        ), AccessLevel.SYSTEM_MODE);

        Boolean rejected = false;
        try {
            getBuyerStatusAsAssignedUser(requestRecord.Id, fixture.buyerAccountId);
        } catch (AuraHandledException expected) {
            rejected = true;
        }
        System.assertEquals(true, rejected,
            'A buyer must not receive status for a request linked to a different account order.');
    }

    @IsTest
    static void validationAndTransportFailuresAreDistinctAndBuyerSafe() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c validationRequest = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        Return_Request__c transportRequest = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[1] },
            true,
            false,
            'DAMAGED IN TRANSIT'
        );

        Test.startTest();
        submitAsAssignedUser(validationRequest.Id, 'VALIDATION_ERROR');
        submitAsAssignedUser(transportRequest.Id, 'TRANSPORT_FAILURE');
        Test.stopTest();

        Return_Request__c validationResult = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Failure_Detail__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :validationRequest.Id
            WITH SYSTEM_MODE
        ];
        Return_Request__c transportResult = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Failure_Detail__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :transportRequest.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Submission Failed', validationResult.Status__c);
        System.assertEquals('Validation Failed', validationResult.RMA_Processing_State__c);
        System.assertEquals('Validation', validationResult.RMA_Failure_Type__c);
        System.assert(!String.isBlank(validationResult.RMA_Failure_Detail__c));
        System.assertEquals(null, validationResult.RMA_Number__c);
        System.assertEquals('RMA Submission Failed', transportResult.Status__c);
        System.assertEquals('Transport Failed', transportResult.RMA_Processing_State__c);
        System.assertEquals('Transport', transportResult.RMA_Failure_Type__c);
        System.assert(!String.isBlank(transportResult.RMA_Failure_Detail__c));
        System.assertEquals(null, transportResult.RMA_Number__c);

        ReturnRequestRmaBuyerStatus buyerStatus = getBuyerStatusAsAssignedUser(validationRequest.Id);
        System.assertEquals(true, buyerStatus.needsStaffAttention);
        System.assertEquals(null, buyerStatus.rmaNumber);
        System.assertEquals(Label.Return_Rma_Simulation_Status_Failed, buyerStatus.statusLabel);
    }

    @IsTest
    static void timeoutBlocksUntilManualNoRmaReconciliation() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        String pendingFingerprint = requestRecord.Pending_Submission_Fingerprint__c;

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'TIMEOUT');
        Test.stopTest();

        Return_Request__c timedOut = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Number__c, Pending_Submission_Fingerprint__c, RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Reconciliation Required', timedOut.Status__c);
        System.assertEquals('Reconciliation Required', timedOut.RMA_Processing_State__c);
        System.assertEquals('Timeout', timedOut.RMA_Failure_Type__c);
        System.assertEquals(null, timedOut.RMA_Number__c);
        System.assertEquals(pendingFingerprint, timedOut.Pending_Submission_Fingerprint__c,
            'Timeout must keep the fingerprint while the result is unknown.');

        Boolean resubmitBlocked = false;
        try {
            submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        } catch (AuraHandledException expected) {
            resubmitBlocked = true;
        }
        System.assert(resubmitBlocked, 'A timeout cannot be retried before reconciliation.');
        ReturnRequestRmaSimulationState timedOutState = getStateAsAssignedUser(requestRecord.Id);
        System.assertEquals(timedOut.RMA_Submission_Attempt_Token__c,
            timedOutState.reconciliationAttempt);

        reconcileAsAssignedUser(
            requestRecord.Id,
            'NO_RMA_FOUND',
            timedOut.RMA_Submission_Attempt_Token__c
        );
        Return_Request__c clearedForExplicitRetry = [
            SELECT Status__c, RMA_Processing_State__c, Pending_Submission_Fingerprint__c,
                   RMA_Simulation_Outcome__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Requested', clearedForExplicitRetry.Status__c);
        System.assertEquals('Not Submitted', clearedForExplicitRetry.RMA_Processing_State__c);
        System.assertEquals(pendingFingerprint, clearedForExplicitRetry.Pending_Submission_Fingerprint__c,
            'A no-RMA reconciliation must preserve the duplicate-submission guard.');
        System.assertEquals('RECONCILED_NO_RMA_FOUND', clearedForExplicitRetry.RMA_Simulation_Outcome__c);
        ReturnRequestRmaSimulationState retryState = getStateAsAssignedUser(requestRecord.Id);
        System.assertEquals(true, retryState.canSubmit);
        System.assertEquals(false, retryState.canReconcile);
        System.assertEquals(Label.Return_Rma_Simulation_Status_Requested, retryState.statusLabel);
        System.assertEquals(null, retryState.rmaNumber);
        System.assertEquals(null, retryState.failureDetail);
    }

    @IsTest
    static void queueableNoOpsWhenTheRequestWasDeletedBeforeWorkerStarts() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Database.delete(new Return_Request__c(Id = requestRecord.Id), AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        System.assertEquals(0, [
            SELECT COUNT()
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ], 'A queued worker must safely no-op when its source request no longer exists.');
    }

    @IsTest
    static void unexpectedWorkerFailureFallbackPersistsTransportState() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Status__c = 'Requested',
            RMA_Processing_State__c = 'Submitting',
            RMA_Submission_Attempt_Token__c = 'UNIT-TEST-ATTEMPT'
        ), AccessLevel.SYSTEM_MODE);

        Test.startTest();
        ReturnRequestRmaSimulationQueueable.markUnexpectedWorkerFailure(
            requestRecord.Id,
            'UNIT-TEST-ATTEMPT'
        );
        Test.stopTest();

        Return_Request__c recoveredRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Failure_Detail__c, RMA_Number__c, RMA_Simulation_Outcome__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Submission Failed', recoveredRequest.Status__c);
        System.assertEquals('Transport Failed', recoveredRequest.RMA_Processing_State__c);
        System.assertEquals('Transport', recoveredRequest.RMA_Failure_Type__c);
        System.assertEquals(Label.Return_Rma_Simulation_Failure_Worker, recoveredRequest.RMA_Failure_Detail__c);
        System.assertEquals(null, recoveredRequest.RMA_Number__c);
        System.assertEquals('TRANSPORT_FAILURE', recoveredRequest.RMA_Simulation_Outcome__c);
    }

    @IsTest
    static void workerFailureRollsBackInstructionsBeforePersistingTransportFailure() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        Return_Request_Line__c requestLine = [
            SELECT Id, Return_Instruction__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        String originalFingerprint = requestRecord.Pending_Submission_Fingerprint__c;
        String attemptToken = 'forced-worker-failure-attempt';
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Status__c = 'Requested',
            RMA_Processing_State__c = 'Submitting',
            RMA_Simulation_Outcome__c = 'SUCCESS',
            RMA_Simulation_Request__c = '{}',
            RMA_Submission_Started_At__c = Datetime.now(),
            RMA_Submission_Completed_At__c = null,
            RMA_Submission_Attempt_Token__c = attemptToken
        ), AccessLevel.SYSTEM_MODE);

        Test.startTest();
        System.enqueueJob(new ReturnRequestRmaSimulationQueueable(
            requestRecord.Id,
            'SUCCESS',
            attemptToken,
            true
        ));
        Test.stopTest();

        Return_Request__c failedRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Number__c, Return_Instruction_Summary__c, Pending_Submission_Fingerprint__c,
                   RMA_Simulation_Outcome__c, RMA_Submission_Completed_At__c,
                   RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        Return_Request_Line__c rolledBackLine = [
            SELECT Return_Instruction__c
            FROM Return_Request_Line__c
            WHERE Id = :requestLine.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Submission Failed', failedRequest.Status__c);
        System.assertEquals('Transport Failed', failedRequest.RMA_Processing_State__c);
        System.assertEquals('Transport', failedRequest.RMA_Failure_Type__c);
        System.assertEquals('TRANSPORT_FAILURE', failedRequest.RMA_Simulation_Outcome__c);
        System.assertNotEquals(null, failedRequest.RMA_Submission_Completed_At__c);
        System.assertEquals(attemptToken, failedRequest.RMA_Submission_Attempt_Token__c);
        System.assertEquals(null, failedRequest.RMA_Number__c);
        System.assertEquals(null, failedRequest.Return_Instruction_Summary__c);
        System.assertEquals(originalFingerprint, failedRequest.Pending_Submission_Fingerprint__c);
        System.assertEquals(null, rolledBackLine.Return_Instruction__c,
            'Instruction DML must roll back when a later worker step fails.');
    }

    @IsTest
    static void staffCanRecoverSubmittingAttemptAfterApprovalIsRevoked() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Return_Request__c pendingAttempt = [
            SELECT RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Approval_Status__c = 'Rejected'
        ), AccessLevel.SYSTEM_MODE);
        ReturnRequestRmaSimulationState stuckState = getStateAsAssignedUser(requestRecord.Id);
        System.assertEquals(true, stuckState.canRecover);
        System.assertEquals(false, stuckState.canSubmit);
        recoverWorkerAsAssignedUser(requestRecord.Id, pendingAttempt.RMA_Submission_Attempt_Token__c);
        Boolean retryBlocked = false;
        try {
            submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        } catch (AuraHandledException expected) {
            retryBlocked = true;
        }
        System.assertEquals(true, retryBlocked,
            'A recovered request cannot be retried while its approval is revoked.');
        Test.stopTest();

        Return_Request__c recoveredRequest = [
            SELECT Status__c, Approval_Status__c, RMA_Processing_State__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Rejected', recoveredRequest.Approval_Status__c);
        System.assertEquals('RMA Submission Failed', recoveredRequest.Status__c);
        System.assertEquals('Transport Failed', recoveredRequest.RMA_Processing_State__c);
        System.assertEquals(null, recoveredRequest.RMA_Number__c);
    }

    @IsTest
    static void staffRecoveryAndRetryIgnoreTheStaleQueueableAttempt() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        String originalFingerprint = requestRecord.Pending_Submission_Fingerprint__c;

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Return_Request__c firstAttempt = [
            SELECT RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        ReturnRequestRmaSimulationState stuckState = getStateAsAssignedUser(requestRecord.Id);
        System.assertEquals(true, stuckState.canRecover);
        System.assertEquals(false, stuckState.canSubmit);
        System.assertEquals(firstAttempt.RMA_Submission_Attempt_Token__c, stuckState.recoveryAttempt);
        recoverWorkerAsAssignedUser(requestRecord.Id, firstAttempt.RMA_Submission_Attempt_Token__c);

        submitAsAssignedUser(requestRecord.Id, 'TIMEOUT');
        Return_Request__c retryAttempt = [
            SELECT RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertNotEquals(firstAttempt.RMA_Submission_Attempt_Token__c,
            retryAttempt.RMA_Submission_Attempt_Token__c,
            'Every explicit retry receives a different worker attempt token.');
        ReturnRequestRmaSimulationState retryState = getStateAsAssignedUser(requestRecord.Id);
        System.assertEquals(true, retryState.canRecover);
        System.assertEquals(retryAttempt.RMA_Submission_Attempt_Token__c, retryState.recoveryAttempt);

        Boolean staleRecoveryRejected = false;
        try {
            recoverWorkerAsAssignedUser(requestRecord.Id, firstAttempt.RMA_Submission_Attempt_Token__c);
        } catch (AuraHandledException expected) {
            staleRecoveryRejected = true;
        }
        System.assertEquals(true, staleRecoveryRejected,
            'A stale confirmation token cannot recover a newer worker attempt.');
        ReturnRequestRmaSimulationQueueable.markUnexpectedWorkerFailure(
            requestRecord.Id,
            firstAttempt.RMA_Submission_Attempt_Token__c
        );
        new ReturnRequestRmaSimulationQueueable(
            requestRecord.Id,
            'SUCCESS',
            firstAttempt.RMA_Submission_Attempt_Token__c
        ).execute(null);
        Return_Request__c stillPending = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Requested', stillPending.Status__c);
        System.assertEquals('Submitting', stillPending.RMA_Processing_State__c,
            'A stale recovery, failure fallback, or worker cannot finalize the new attempt.');
        System.assertEquals(retryAttempt.RMA_Submission_Attempt_Token__c,
            stillPending.RMA_Submission_Attempt_Token__c);
        Test.stopTest();

        Return_Request__c reconciledRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Failure_Detail__c, RMA_Number__c, RMA_Simulation_Outcome__c,
                   Pending_Submission_Fingerprint__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Reconciliation Required', reconciledRequest.Status__c);
        System.assertEquals('Reconciliation Required', reconciledRequest.RMA_Processing_State__c);
        System.assertEquals('TIMEOUT', reconciledRequest.RMA_Simulation_Outcome__c);
        System.assertEquals(null, reconciledRequest.RMA_Number__c);
        System.assertEquals(originalFingerprint, reconciledRequest.Pending_Submission_Fingerprint__c);
    }

    @IsTest
    static void workerRevalidationKeepsSpecificLegacyRouteFailureDetail() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Return_Request_Line__c lineRecord = [
            SELECT Id
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        Database.update(new Return_Request_Line__c(
            Id = lineRecord.Id,
            Return_Route_Code__c = null,
            Return_Route_Destination__c = null
        ), AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Return_Request__c failedRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c, RMA_Failure_Detail__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Submission Failed', failedRequest.Status__c);
        System.assertEquals('Validation Failed', failedRequest.RMA_Processing_State__c);
        System.assertEquals('Validation', failedRequest.RMA_Failure_Type__c);
        System.assertEquals(Label.Return_Rma_Simulation_Failure_Legacy_Route,
            failedRequest.RMA_Failure_Detail__c);
    }

    @IsTest
    static void reconciliationWithRmaFoundUsesSyntheticNumber() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[1] },
            true,
            false,
            'DAMAGED IN TRANSIT'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'TIMEOUT');
        Test.stopTest();
        Return_Request__c timedOutRequest = [
            SELECT RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        reconcileAsAssignedUser(
            requestRecord.Id,
            'RMA_FOUND',
            timedOutRequest.RMA_Submission_Attempt_Token__c
        );

        Return_Request__c reconciledRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Number__c,
                   RMA_Simulation_Outcome__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Issued', reconciledRequest.Status__c);
        System.assertEquals('RMA Issued', reconciledRequest.RMA_Processing_State__c);
        System.assert(reconciledRequest.RMA_Number__c.startsWith('SIM-RMA-RECONCILED-'));
        System.assertEquals('RECONCILED_RMA_FOUND', reconciledRequest.RMA_Simulation_Outcome__c);
    }

    @IsTest
    static void staleTimeoutDecisionCannotResolveANewerAttempt() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'TIMEOUT');
        Test.stopTest();
        Return_Request__c firstAttempt = [
            SELECT RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        reconcileAsAssignedUser(
            requestRecord.Id,
            'NO_RMA_FOUND',
            firstAttempt.RMA_Submission_Attempt_Token__c
        );

        submitAsAssignedUser(requestRecord.Id, 'TIMEOUT');
        Return_Request__c secondAttempt = [
            SELECT RMA_Submission_Attempt_Token__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertNotEquals(firstAttempt.RMA_Submission_Attempt_Token__c,
            secondAttempt.RMA_Submission_Attempt_Token__c,
            'A retry must receive a new attempt token.');
        new ReturnRequestRmaSimulationQueueable(
            requestRecord.Id,
            'TIMEOUT',
            secondAttempt.RMA_Submission_Attempt_Token__c
        ).execute(null);
        ReturnRequestRmaSimulationState newerState = getStateAsAssignedUser(requestRecord.Id);
        System.assertEquals(true, newerState.canReconcile);
        System.assertEquals(secondAttempt.RMA_Submission_Attempt_Token__c,
            newerState.reconciliationAttempt,
            'The reconciliation token must belong to the same active state snapshot.');

        Boolean staleDecisionRejected = false;
        try {
            reconcileAsAssignedUser(
                requestRecord.Id,
                'NO_RMA_FOUND',
                firstAttempt.RMA_Submission_Attempt_Token__c
            );
        } catch (AuraHandledException expected) {
            staleDecisionRejected = true;
        }
        System.assertEquals(true, staleDecisionRejected,
            'A stale timeout decision cannot resolve a newer attempt.');
        Return_Request__c stillReconciling = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Submission_Attempt_Token__c,
                   Pending_Submission_Fingerprint__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Reconciliation Required', stillReconciling.Status__c);
        System.assertEquals('Reconciliation Required', stillReconciling.RMA_Processing_State__c);
        System.assertEquals(secondAttempt.RMA_Submission_Attempt_Token__c,
            stillReconciling.RMA_Submission_Attempt_Token__c);
        System.assertNotEquals(null, stillReconciling.Pending_Submission_Fingerprint__c);
    }

    @IsTest
    static void workerRollsBackLineInstructionsWhenParentSummaryOverflows() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        OrderItem templateLine = [
            SELECT PricebookEntryId, UnitPrice
            FROM OrderItem
            WHERE Id = :fixture.buyerLineIds[0]
            WITH SYSTEM_MODE
        ];
        List<OrderItem> additionalOrderLines = new List<OrderItem>();
        for (Integer indexValue = 0; indexValue < 110; indexValue++) {
            additionalOrderLines.add(new OrderItem(
                OrderId = fixture.buyerOrderId,
                PricebookEntryId = templateLine.PricebookEntryId,
                Quantity = 1,
                Shipped_Quantity__c = 1,
                ERP_Line_Number__c = 'ROLLBACK-' + String.valueOf(indexValue),
                UnitPrice = templateLine.UnitPrice,
                Ship_Date__c = Date.today(),
                Category_Code__c = 'FST',
                Return_Condition__c = 'NEW'
            ));
        }
        Database.insert(additionalOrderLines, AccessLevel.SYSTEM_MODE);

        String longDestination = 'X'.leftPad(255, 'X');
        List<Return_Request_Line__c> additionalRequestLines = new List<Return_Request_Line__c>();
        for (OrderItem sourceLine : additionalOrderLines) {
            additionalRequestLines.add(new Return_Request_Line__c(
                Return_Request__c = requestRecord.Id,
                Source_Order_Item__c = sourceLine.Id,
                Requested_Quantity__c = 1,
                ERP_Line_Number__c = sourceLine.ERP_Line_Number__c,
                Reason_Code__c = 'WRONG ITEM SHIPPED',
                Approved_Quantity__c = 1,
                Approved_Reason_Code__c = 'WRONG ITEM SHIPPED',
                Return_Route_Code__c = 'HAZMAT_HOME_BRANCH_DROPOFF',
                Return_Route_Destination__c = longDestination
            ));
        }
        Database.insert(additionalRequestLines, AccessLevel.SYSTEM_MODE);

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Test.stopTest();

        Return_Request__c failedRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Number__c, Return_Instruction_Summary__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Submission Failed', failedRequest.Status__c);
        System.assertEquals('Transport Failed', failedRequest.RMA_Processing_State__c);
        System.assertEquals('Transport', failedRequest.RMA_Failure_Type__c);
        System.assertEquals(null, failedRequest.RMA_Number__c);
        System.assertEquals(null, failedRequest.Return_Instruction_Summary__c);

        List<Return_Request_Line__c> requestLines = [
            SELECT Return_Instruction__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals(111, requestLines.size());
        for (Return_Request_Line__c lineRecord : requestLines) {
            System.assert(String.isBlank(lineRecord.Return_Instruction__c),
                'Instructions written before the parent failure must be rolled back.');
        }
    }

    @IsTest
    static void invalidApprovedDataPersistsStaffVisibleValidationFailures() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c unmappedReasonRequest = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'UNMAPPED TRAINING REASON'
        );
        Return_Request__c missingQuantityRequest = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[1] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        Return_Request__c wrongOrderLineRequest = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[1] },
            true,
            false,
            'DAMAGED IN TRANSIT'
        );
        Return_Request__c legacyRouteRequest = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Set<Id> requestIdsToCorrupt = new Set<Id>{
            missingQuantityRequest.Id,
            wrongOrderLineRequest.Id,
            legacyRouteRequest.Id
        };
        List<Return_Request_Line__c> invalidLineUpdates = [
            SELECT Id, Return_Request__c, ERP_Line_Number__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c IN :requestIdsToCorrupt
            WITH SYSTEM_MODE
        ];
        for (Return_Request_Line__c lineUpdate : invalidLineUpdates) {
            System.assert(!String.isBlank(lineUpdate.ERP_Line_Number__c),
                'The required ERP line identifier is present on every persisted line.');
            if (lineUpdate.Return_Request__c == missingQuantityRequest.Id) {
                lineUpdate.Approved_Quantity__c = null;
            } else if (lineUpdate.Return_Request__c == wrongOrderLineRequest.Id) {
                lineUpdate.Source_Order_Item__c = fixture.otherOrderLineId;
            } else if (lineUpdate.Return_Request__c == legacyRouteRequest.Id) {
                lineUpdate.Return_Route_Code__c = null;
                lineUpdate.Return_Route_Destination__c = null;
            }
        }
        Database.update(invalidLineUpdates, AccessLevel.SYSTEM_MODE);

        Test.startTest();
        submitAsAssignedUser(unmappedReasonRequest.Id, 'SUCCESS');
        submitAsAssignedUser(missingQuantityRequest.Id, 'SUCCESS');
        submitAsAssignedUser(wrongOrderLineRequest.Id, 'SUCCESS');
        submitAsAssignedUser(legacyRouteRequest.Id, 'SUCCESS');
        Test.stopTest();

        Set<Id> invalidRequestIds = new Set<Id>{
            unmappedReasonRequest.Id,
            missingQuantityRequest.Id,
            wrongOrderLineRequest.Id,
            legacyRouteRequest.Id
        };
        Map<Id, Return_Request__c> failuresById = new Map<Id, Return_Request__c>([
            SELECT Id, Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Failure_Detail__c, RMA_Number__c, RMA_Simulation_Outcome__c
            FROM Return_Request__c
            WHERE Id IN :invalidRequestIds
            WITH SYSTEM_MODE
        ]);
        System.assertEquals(4, failuresById.size());
        for (Return_Request__c failedRequest : failuresById.values()) {
            System.assertEquals('RMA Submission Failed', failedRequest.Status__c);
            System.assertEquals('Validation Failed', failedRequest.RMA_Processing_State__c);
            System.assertEquals('Validation', failedRequest.RMA_Failure_Type__c);
            System.assertEquals('VALIDATION_ERROR', failedRequest.RMA_Simulation_Outcome__c);
            System.assert(!String.isBlank(failedRequest.RMA_Failure_Detail__c));
            System.assertEquals(null, failedRequest.RMA_Number__c);
        }
        System.assertEquals(Label.Return_Rma_Simulation_Failure_Legacy_Route,
            failuresById.get(legacyRouteRequest.Id).RMA_Failure_Detail__c);
        System.assertEquals(true, getStateAsAssignedUser(missingQuantityRequest.Id).canSubmit,
            'A persisted validation failure remains available for an explicit staff retry.');
    }

    @IsTest
    static void workerRevalidatesLineDataAfterAcceptedSubmission() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Return_Request_Line__c requestLine = [
            SELECT Id
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        Database.update(new Return_Request_Line__c(
            Id = requestLine.Id,
            Approved_Reason_Code__c = 'UNMAPPED TRAINING REASON'
        ), AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Return_Request__c failedRequest = [
            SELECT Status__c, RMA_Processing_State__c, RMA_Failure_Type__c,
                   RMA_Failure_Detail__c, RMA_Number__c, Return_Instruction_Summary__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Submission Failed', failedRequest.Status__c);
        System.assertEquals('Validation Failed', failedRequest.RMA_Processing_State__c);
        System.assertEquals('Validation', failedRequest.RMA_Failure_Type__c);
        System.assert(!String.isBlank(failedRequest.RMA_Failure_Detail__c));
        System.assertEquals(null, failedRequest.RMA_Number__c);
        System.assertEquals(null, failedRequest.Return_Instruction_Summary__c);
    }

    @IsTest
    static void hazmatInstructionsAreHomeBranchOnly() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            true,
            'DAMAGED IN TRANSIT'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Test.stopTest();

        Return_Request__c completedRequest = [
            SELECT Status__c, Return_Instruction_Summary__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('RMA Issued', completedRequest.Status__c);
        System.assert(completedRequest.Return_Instruction_Summary__c.contains('Buyer Home Branch'));
        System.assert(completedRequest.Return_Instruction_Summary__c.contains('Do not ship this item.'));
        System.assert(!completedRequest.Return_Instruction_Summary__c.contains('Carrier-label'));
    }

    @IsTest
    static void approvalRevokedBeforeWorkerDoesNotProduceAnRma() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'WRONG ITEM SHIPPED'
        );

        Test.startTest();
        submitAsAssignedUser(requestRecord.Id, 'SUCCESS');
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Approval_Status__c = 'Rejected'
        ), AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Return_Request__c savedRequest = [
            SELECT Status__c, Approval_Status__c, RMA_Processing_State__c,
                   RMA_Number__c, RMA_Simulation_Request__c, RMA_Simulation_Outcome__c,
                   RMA_Submission_Started_At__c, RMA_Submission_Completed_At__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Requested', savedRequest.Status__c);
        System.assertEquals('Rejected', savedRequest.Approval_Status__c);
        System.assertEquals('Not Submitted', savedRequest.RMA_Processing_State__c);
        System.assertEquals(null, savedRequest.RMA_Number__c);
        System.assertEquals(null, savedRequest.RMA_Simulation_Request__c);
        System.assertEquals(null, savedRequest.RMA_Simulation_Outcome__c);
        System.assertEquals(null, savedRequest.RMA_Submission_Started_At__c);
        System.assertEquals(null, savedRequest.RMA_Submission_Completed_At__c);
    }

    private static void submitAsAssignedUser(Id requestId, String outcomeCode) {
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        System.runAs(testUser) {
            ReturnRequestRmaSimulationController.submitSimulation(requestId, outcomeCode);
        }
    }

    private static void reconcileAsAssignedUser(
        Id requestId,
        String resolutionCode,
        String expectedAttemptToken
    ) {
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        System.runAs(testUser) {
            ReturnRequestRmaSimulationController.reconcileTimeout(
                requestId,
                resolutionCode,
                expectedAttemptToken
            );
        }
    }

    private static ReturnRequestRmaSimulationState getStateAsAssignedUser(Id requestId) {
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaSimulationState result;
        System.runAs(testUser) {
            result = ReturnRequestRmaSimulationController.getSimulationState(requestId);
        }
        return result;
    }

    private static User createLeastPrivilegeUser() {
        Profile leastPrivilegeProfile = findProfileWithoutReturnAccess();
        System.assertNotEquals(null, leastPrivilegeProfile,
            'A standard profile with no Return Request object or field grants must be available.');
        String usernameSuffix = EncodingUtil.convertToHex(Crypto.generateAesKey(128));
        String username = 'dp5.' + usernameSuffix + '@example.invalid';
        User testUser = new User(
            ProfileId = leastPrivilegeProfile.Id,
            Alias = 'dp5qa',
            Email = username,
            EmailEncodingKey = 'UTF-8',
            LastName = 'DP5 QA',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/Bogota',
            Username = username
        );
        Database.insert(testUser, AccessLevel.SYSTEM_MODE);
        return testUser;
    }

    private static Profile findProfileWithoutReturnAccess() {
        List<Profile> candidateProfiles = [
            SELECT Id
            FROM Profile
            WHERE UserType = 'Standard'
                AND PermissionsModifyAllData = false
                AND PermissionsViewAllData = false
            ORDER BY Id
        ];
        System.assert(!candidateProfiles.isEmpty(),
            'At least one standard profile is needed for the least-privilege access test.');
        Set<Id> profileIds = new Set<Id>();
        for (Profile candidate : candidateProfiles) {
            profileIds.add(candidate.Id);
        }
        Map<Id, PermissionSet> profileSetsByProfileId = new Map<Id, PermissionSet>();
        Set<Id> profileSetIds = new Set<Id>();
        for (PermissionSet profileSet : [
            SELECT Id, ProfileId
            FROM PermissionSet
            WHERE ProfileId IN :profileIds
        ]) {
            profileSetsByProfileId.put(profileSet.ProfileId, profileSet);
            profileSetIds.add(profileSet.Id);
        }
        Set<Id> blockedProfileSetIds = new Set<Id>();
        Set<String> returnObjects = new Set<String>{ 'Return_Request__c', 'Return_Request_Line__c' };
        for (ObjectPermissions objectPermission : [
            SELECT ParentId, PermissionsRead, PermissionsCreate, PermissionsEdit, PermissionsDelete,
                   PermissionsViewAllRecords, PermissionsModifyAllRecords
            FROM ObjectPermissions
            WHERE ParentId IN :profileSetIds
                AND SobjectType IN :returnObjects
        ]) {
            if (objectPermission.PermissionsRead == true || objectPermission.PermissionsCreate == true ||
                objectPermission.PermissionsEdit == true || objectPermission.PermissionsDelete == true ||
                objectPermission.PermissionsViewAllRecords == true ||
                objectPermission.PermissionsModifyAllRecords == true) {
                blockedProfileSetIds.add(objectPermission.ParentId);
            }
        }
        Set<String> returnFields = getReturnRequestFieldNames();
        for (FieldPermissions fieldPermission : [
            SELECT ParentId, PermissionsRead, PermissionsEdit
            FROM FieldPermissions
            WHERE ParentId IN :profileSetIds
                AND Field IN :returnFields
        ]) {
            if (fieldPermission.PermissionsRead == true || fieldPermission.PermissionsEdit == true) {
                blockedProfileSetIds.add(fieldPermission.ParentId);
            }
        }
        for (Profile candidate : candidateProfiles) {
            PermissionSet profileSet = profileSetsByProfileId.get(candidate.Id);
            if (profileSet != null && !blockedProfileSetIds.contains(profileSet.Id)) {
                return candidate;
            }
        }
        System.assert(false,
            'No standard profile without Return Request object and field grants was found.');
        return candidateProfiles[0];
    }

    private static void assertProfileDoesNotGrantReturnAccess(Id profileId) {
        PermissionSet profilePermissionSet = [
            SELECT Id
            FROM PermissionSet
            WHERE ProfileId = :profileId
            LIMIT 1
        ];
        Set<String> returnObjects = new Set<String>{ 'Return_Request__c', 'Return_Request_Line__c' };
        for (ObjectPermissions objectPermission : [
            SELECT PermissionsRead, PermissionsCreate, PermissionsEdit, PermissionsDelete,
                   PermissionsViewAllRecords, PermissionsModifyAllRecords
            FROM ObjectPermissions
            WHERE ParentId = :profilePermissionSet.Id
                AND SobjectType IN :returnObjects
        ]) {
            System.assert(objectPermission.PermissionsRead != true &&
                objectPermission.PermissionsCreate != true &&
                objectPermission.PermissionsEdit != true &&
                objectPermission.PermissionsDelete != true &&
                objectPermission.PermissionsViewAllRecords != true &&
                objectPermission.PermissionsModifyAllRecords != true,
                'The selected profile must not grant Return Request object access.');
        }
        Set<String> returnFields = getReturnRequestFieldNames();
        for (FieldPermissions fieldPermission : [
            SELECT Field, PermissionsRead, PermissionsEdit
            FROM FieldPermissions
            WHERE ParentId = :profilePermissionSet.Id
                AND Field IN :returnFields
        ]) {
            System.assert(fieldPermission.PermissionsRead != true && fieldPermission.PermissionsEdit != true,
                'The selected profile must not grant Return Request field access.');
        }
    }

    private static Set<String> getReturnRequestFieldNames() {
        Set<String> returnFields = new Set<String>();
        Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();
        for (String objectName : new List<String>{ 'Return_Request__c', 'Return_Request_Line__c' }) {
            Schema.SObjectType returnObject = globalDescribe.get(objectName);
            System.assertNotEquals(null, returnObject,
                'Both Return Request metadata objects must be in the test schema.');
            for (String fieldName : returnObject.getDescribe().fields.getMap().keySet()) {
                returnFields.add(objectName + '.' + fieldName);
            }
        }
        return returnFields;
    }

    private class TestBuyerAccountProvider implements ReturnRequestController.BuyerAccountProvider {
        private Id accountId;

        private TestBuyerAccountProvider(Id accountId) {
            this.accountId = accountId;
        }

        public Id getBuyerAccountId() {
            return accountId;
        }
    }

    private static ReturnRequestRmaBuyerStatus getBuyerStatusAsAssignedUser(Id requestId) {
        Return_Request__c requestRecord = [
            SELECT Order__r.AccountId
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
        ];
        return getBuyerStatusAsAssignedUser(requestId, requestRecord.Order__r.AccountId);
    }

    private static ReturnRequestRmaBuyerStatus getBuyerStatusAsAssignedUser(
        Id requestId,
        Id buyerAccountId
    ) {
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(buyerAccountId));
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaBuyerStatus result;
        System.runAs(testUser) {
            result = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestId);
        }
        return result;
    }

    private static void recoverWorkerAsAssignedUser(Id requestId, String expectedAttemptToken) {
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        System.runAs(testUser) {
            ReturnRequestRmaSimulationController.markSimulationWorkerFailed(
                requestId,
                expectedAttemptToken
            );
        }
    }
}
