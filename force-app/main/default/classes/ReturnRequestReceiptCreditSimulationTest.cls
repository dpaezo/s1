@IsTest
private class ReturnRequestReceiptCreditSimulationTest {
    @IsTest
    static void rmaIssuanceAloneDoesNotConfirmReceiptOrCredit() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        System.assertEquals('RMA Issued', requestRecord.Status__c);
        System.assertEquals(2, lines.size());
        for (Return_Request_Line__c line : lines) {
            System.assertEquals(null, line.ERP_Receipt_Status__c);
            System.assertEquals(null, line.ERP_Credit_Memo_Status__c);
            System.assertEquals(null, line.ERP_Credit_Memo_Number__c);
            System.assertEquals(null, line.ERP_Credit_Memo_Amount__c);
        }
    }

    @IsTest
    static void receiptAndMemoArePersistedIndependentlyPerLineAndZeroIsValid() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime sourceTime = System.now().addMinutes(-1);
        List<ReturnRequestReceiptCreditService.StatusUpdate> updates = new List<ReturnRequestReceiptCreditService.StatusUpdate>{
            makeUpdate(requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'PARTIALLY_RECEIVED', false, null, null, sourceTime, System.now(), 'ERP-EVENT-1'),
            makeUpdate(requestRecord.RMA_Number__c, lines[1].ERP_Line_Number__c, 'NOT_RECEIVED', true, 'ERP-CM-ZERO', 0, sourceTime, System.now(), 'ERP-EVENT-2')
        };

        Test.startTest();
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(updates, true);
        Test.stopTest();

        List<Return_Request_Line__c> savedLines = readLines(requestRecord.Id);
        Return_Request__c savedRequest = readRequest(requestRecord.Id);
        System.assertEquals(2, result.appliedCount);
        System.assertEquals('PARTIALLY_RECEIVED', savedLines[0].ERP_Receipt_Status__c);
        System.assertEquals('NOT_POSTED', savedLines[0].ERP_Credit_Memo_Status__c);
        System.assertEquals('NOT_RECEIVED', savedLines[1].ERP_Receipt_Status__c);
        System.assertEquals('POSTED', savedLines[1].ERP_Credit_Memo_Status__c);
        System.assertEquals('ERP-CM-ZERO', savedLines[1].ERP_Credit_Memo_Number__c);
        System.assertEquals(Decimal.valueOf('0'), savedLines[1].ERP_Credit_Memo_Amount__c);
        System.assertEquals('RMA Issued', savedRequest.Status__c,
            'Receipt and credit remain separate from the DP-5/DP-6 lifecycle status.');
        System.assertEquals('CONFIRMED', savedRequest.ERP_Status_Refresh_State__c);
        System.assertNotEquals(null, savedRequest.ERP_Status_Last_Successful_Refresh_At__c);
    }

    @IsTest
    static void duplicateReplayIsIdempotentAndOlderSourceCannotRegressLine() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime sourceTime = System.now().addMinutes(-10);
        Datetime firstRetrievedAt = System.now().addMinutes(-5);
        Datetime replayRetrievedAt = System.now().addMinutes(-1);
        ReturnRequestReceiptCreditService.StatusUpdate firstLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            sourceTime, firstRetrievedAt, 'ERP-EVENT-CURRENT-1'
        );
        ReturnRequestReceiptCreditService.StatusUpdate secondLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[1].ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            sourceTime, firstRetrievedAt, 'ERP-EVENT-CURRENT-2'
        );
        List<ReturnRequestReceiptCreditService.StatusUpdate> completeResponse =
            new List<ReturnRequestReceiptCreditService.StatusUpdate>{ firstLine, secondLine };
        ReturnRequestReceiptCreditService.ApplyResult firstResult =
            ReturnRequestReceiptCreditService.applyResponse(completeResponse, true);
        Datetime firstSuccessfulRefreshMarker = System.now().addDays(-1);
        Database.update(
            new Return_Request__c(
                Id = requestRecord.Id,
                ERP_Status_Last_Successful_Refresh_At__c = firstSuccessfulRefreshMarker
            ),
            AccessLevel.SYSTEM_MODE
        );

        ReturnRequestReceiptCreditService.StatusUpdate replayFirstLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            sourceTime, replayRetrievedAt, 'ERP-EVENT-CURRENT-1'
        );
        ReturnRequestReceiptCreditService.StatusUpdate replaySecondLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[1].ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            sourceTime, replayRetrievedAt, 'ERP-EVENT-CURRENT-2'
        );
        ReturnRequestReceiptCreditService.ApplyResult replay =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ replayFirstLine, replaySecondLine }, true
            );
        Return_Request_Line__c replayedLine = readLines(requestRecord.Id)[0];
        Return_Request__c replayedRequest = readRequest(requestRecord.Id);
        Datetime replaySuccessfulRefresh = replayedRequest.ERP_Status_Last_Successful_Refresh_At__c;
        String replayState = replayedRequest.ERP_Status_Refresh_State__c;

        ReturnRequestReceiptCreditService.StatusUpdate outOfOrderRetrieval = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            sourceTime.addMinutes(1), firstRetrievedAt, 'ERP-EVENT-NEWER-SOURCE-OLDER-RETRIEVAL'
        );
        ReturnRequestReceiptCreditService.ApplyResult outOfOrderRetrievalResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ outOfOrderRetrieval }, true
            );
        ReturnRequestReceiptCreditService.StatusUpdate stale = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            sourceTime.addSeconds(-1), System.now(), 'ERP-EVENT-OLDER'
        );
        ReturnRequestReceiptCreditService.ApplyResult staleResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ stale }, true
            );
        ReturnRequestReceiptCreditService.StatusUpdate staleRetrieval = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            System.now(), System.now().addHours(-25), 'ERP-STALE-RETRIEVAL'
        );
        ReturnRequestReceiptCreditService.ApplyResult staleRetrievalResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ staleRetrieval }, true
            );

        Return_Request_Line__c savedLine = readLines(requestRecord.Id)[0];
        System.assertEquals(2, firstResult.appliedCount);
        System.assertEquals(false, firstResult.responseIncomplete);
        System.assertEquals(2, replay.duplicateCount);
        System.assertEquals(0, replay.appliedCount, 'A complete replay does not reapply receipt/credit payload fields.');
        System.assertEquals(false, replay.responseIncomplete);
        System.assertEquals('CONFIRMED', replayState);
        System.assert(replaySuccessfulRefresh > firstSuccessfulRefreshMarker,
            'A successful replay advances the request last-successful-refresh timestamp.');
        System.assertEquals(replayRetrievedAt, replayedLine.ERP_Status_Last_Refreshed_At__c,
            'A successful replay advances the line last-refreshed timestamp.');
        System.assertEquals(1, outOfOrderRetrievalResult.staleCount);
        System.assertEquals(1, staleResult.staleCount);
        System.assertEquals(1, staleRetrievalResult.staleCount);
        System.assertEquals(replayRetrievedAt, savedLine.ERP_Status_Last_Refreshed_At__c);
        System.assertEquals('RECEIVED', savedLine.ERP_Receipt_Status__c);
        System.assertEquals('ERP-EVENT-CURRENT-1', savedLine.ERP_Status_Source_Reference__c);
    }

    @IsTest
    static void partialAndUnmatchedResultsDoNotAttachToAnotherLine() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        ReturnRequestReceiptCreditService.StatusUpdate firstLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            System.now().addMinutes(-1), System.now(), 'ERP-PARTIAL-1'
        );
        ReturnRequestReceiptCreditService.ApplyResult partial =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ firstLine }, false
            );
        ReturnRequestReceiptCreditService.StatusUpdate unmatched = makeUpdate(
            requestRecord.RMA_Number__c, 'ERP-LINE-NOT-IN-RETURN', 'RECEIVED', false, null, null,
            System.now(), System.now(), 'ERP-UNMATCHED'
        );
        ReturnRequestReceiptCreditService.ApplyResult unmatchedResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ unmatched }, true
            );
        List<Return_Request_Line__c> savedLines = readLines(requestRecord.Id);
        Return_Request__c savedRequest = readRequest(requestRecord.Id);

        System.assertEquals(1, partial.appliedCount);
        System.assertEquals(true, partial.responseIncomplete);
        System.assertEquals(1, unmatchedResult.unmatchedCount);
        System.assertEquals(1, unmatchedResult.unmatchedKeys.size());
        System.assertEquals('RECEIVED', savedLines[0].ERP_Receipt_Status__c);
        System.assertEquals(null, savedLines[1].ERP_Receipt_Status__c);
        System.assertEquals('INCOMPLETE', savedRequest.ERP_Status_Refresh_State__c,
            'The unmatched ERP line leaves the latest request refresh unresolved.');
        for (Return_Request_Line__c savedLine : savedLines) {
            System.assertEquals('INCOMPLETE', savedLine.ERP_Status_Refresh_State__c);
        }
    }

    @IsTest
    static void incompleteMemoAndFailedQueryPreserveLastConfirmedValues() {
        Return_Request__c requestRecord = createIssuedRequest();
        Return_Request_Line__c line = readLines(requestRecord.Id)[0];
        Return_Request_Line__c secondLine = readLines(requestRecord.Id)[1];
        Datetime confirmedSourceTime = System.now().addMinutes(-2);
        Datetime confirmedRetrievedAt = System.now();
        ReturnRequestReceiptCreditService.StatusUpdate posted = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', true, 'ERP-CM-100', 18.25,
            confirmedSourceTime, confirmedRetrievedAt, 'ERP-CM-VALID'
        );
        ReturnRequestReceiptCreditService.StatusUpdate notPosted = makeUpdate(
            requestRecord.RMA_Number__c, secondLine.ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            confirmedSourceTime, confirmedRetrievedAt, 'ERP-CM-NOT-POSTED'
        );
        ReturnRequestReceiptCreditService.applyResponse(
            new List<ReturnRequestReceiptCreditService.StatusUpdate>{ posted, notPosted }, true
        );
        ReturnRequestReceiptCreditService.StatusUpdate missingDetails = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', true, null, null,
            System.now(), System.now(), 'ERP-CM-INCOMPLETE'
        );
        ReturnRequestReceiptCreditService.ApplyResult incomplete =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ missingDetails }, true
            );
        ReturnRequestReceiptCreditService.StatusUpdate excessiveAmount = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', true,
            'ERP-CM-OVER-PRECISION', Decimal.valueOf('1E14'), System.now(), System.now(), 'ERP-CM-OVER-PRECISION'
        );
        ReturnRequestReceiptCreditService.ApplyResult amountRejected =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ excessiveAmount }, true
            );
        ReturnRequestReceiptCreditService.recordQueryFailure(requestRecord.Id, null);

        Return_Request_Line__c savedLine = readLines(requestRecord.Id)[0];
        Return_Request__c savedRequest = readRequest(requestRecord.Id);
        System.assertEquals(1, incomplete.incompleteCount);
        System.assertEquals(1, amountRejected.incompleteCount,
            'Currency values outside the 16,2 storage range are rejected before DML.');
        System.assertEquals('POSTED', savedLine.ERP_Credit_Memo_Status__c);
        System.assertEquals('ERP-CM-100', savedLine.ERP_Credit_Memo_Number__c);
        System.assertEquals(18.25, savedLine.ERP_Credit_Memo_Amount__c);
        System.assertEquals('FAILED', savedRequest.ERP_Status_Refresh_State__c);
        System.assertEquals('FAILED', savedLine.ERP_Status_Refresh_State__c,
            'A failed refresh must not leave the staff-facing line state confirmed.');
        for (Return_Request_Line__c failedLine : readLines(requestRecord.Id)) {
            System.assertEquals('FAILED', failedLine.ERP_Status_Refresh_State__c);
        }
        System.assertNotEquals(null, savedRequest.ERP_Status_Last_Successful_Refresh_At__c);
    }

    @IsTest
    static void staffSimulationWritesOnlyAfterRmaIssuedAndKeepsBuyerStatusSeparate() {
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = createIssuedRequest();
        Integer historiesBefore = countStatusHistory(requestRecord.Id);
        User staffUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        String message;
        Test.startTest();
        System.runAs(staffUser) {
            message = ReturnRequestRmaSimulationController.simulateStatusRefresh(
                requestRecord.Id,
                'CREDIT_ZERO'
            );
        }
        Test.stopTest();

        List<Return_Request_Line__c> savedLines = readLines(requestRecord.Id);
        Return_Request__c savedRequest = readRequest(requestRecord.Id);
        System.assertEquals(Label.Return_Dp8_Refresh_Simulation_Complete, message);
        System.assertEquals('RMA Issued', savedRequest.Status__c);
        System.assertEquals('RECEIVED', savedLines[0].ERP_Receipt_Status__c);
        System.assertEquals('POSTED', savedLines[0].ERP_Credit_Memo_Status__c);
        System.assertEquals(Decimal.valueOf('0'), savedLines[0].ERP_Credit_Memo_Amount__c);
        System.assertEquals('NOT_POSTED', savedLines[1].ERP_Credit_Memo_Status__c);
        System.assertEquals(historiesBefore, countStatusHistory(requestRecord.Id));

        String partialMessage;
        System.runAs(staffUser) {
            partialMessage = ReturnRequestRmaSimulationController.simulateStatusRefresh(
                requestRecord.Id,
                'MISSING_LINE'
            );
        }
        List<Return_Request_Line__c> partialLines = readLines(requestRecord.Id);
        Integer confirmedLineCount = 0;
        Integer partialLineCount = 0;
        for (Return_Request_Line__c partialLine : partialLines) {
            if (partialLine.ERP_Status_Refresh_State__c == 'CONFIRMED') {
                confirmedLineCount++;
            } else if (partialLine.ERP_Status_Refresh_State__c == 'PARTIAL') {
                partialLineCount++;
            }
        }
        System.assertEquals(Label.Return_Dp8_Refresh_Partial_Detail, partialMessage);
        System.assertEquals('PARTIAL', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        System.assertEquals(0, confirmedLineCount,
            'An incomplete request response must not leave any staff line marked confirmed.');
        System.assertEquals(2, partialLineCount,
            'Every line belongs to an incomplete request response and must show that state to staff.');
    }

    @IsTest
    static void staffReadModelLabelsAgedConfirmationAsStale() {
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = createIssuedRequest();
        Datetime staleAt = System.now().addHours(-ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS - 1);
        List<Return_Request_Line__c> staleLineWrites = new List<Return_Request_Line__c>();
        Integer lineIndex = 0;
        for (Return_Request_Line__c line : readLines(requestRecord.Id)) {
            staleLineWrites.add(new Return_Request_Line__c(
                Id = line.Id,
                ERP_Receipt_Status__c = 'RECEIVED',
                ERP_Credit_Memo_Status__c = 'NOT_POSTED',
                ERP_Status_Last_Refreshed_At__c = lineIndex == 0 ? staleAt : System.now(),
                ERP_Status_Refresh_State__c = 'CONFIRMED'
            ));
            lineIndex += 1;
        }
        Database.update(staleLineWrites, AccessLevel.SYSTEM_MODE);
        Datetime freshHeaderRefreshAt = System.now();
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            ERP_Status_Last_Attempted_At__c = freshHeaderRefreshAt,
            ERP_Status_Last_Successful_Refresh_At__c = freshHeaderRefreshAt,
            ERP_Status_Refresh_State__c = 'CONFIRMED',
            ERP_Status_Refresh_Error__c = null
        ), AccessLevel.SYSTEM_MODE);
        User staffUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaSimulationState state;
        System.runAs(staffUser) {
            state = ReturnRequestRmaSimulationController.getSimulationState(requestRecord.Id);
        }

        System.assertEquals(Label.Return_Dp8_Refresh_Stale, state.erpStatusRefreshStateLabel);
        System.assertEquals(Label.Return_Dp8_Refresh_Stale_Detail, state.erpStatusRefreshError);
        System.assertEquals(2, state.receiptCreditLines.size());
        for (ReturnRequestReceiptCreditLineState lineState : state.receiptCreditLines) {
            System.assertEquals('STALE', lineState.refreshState);
            System.assertEquals(Label.Return_Dp8_Refresh_Stale_Detail, lineState.refreshError);
        }
    }

    @IsTest
    static void staleLineDiagnosticSurvivesRequestFailureInEitherPayloadOrder() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = createIssuedRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime staleAt = System.now().addHours(-ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS - 1);
        ReturnRequestReceiptCreditService.StatusUpdate unmatchedLine = makeUpdate(
            requestRecord.RMA_Number__c, 'ERP-STALE-DIAGNOSTIC-UNMATCHED', 'RECEIVED', false, null, null,
            System.now(), System.now(), 'ERP-STALE-DIAGNOSTIC-UNMATCHED'
        );
        ReturnRequestReceiptCreditService.StatusUpdate staleLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            staleAt, staleAt, 'ERP-STALE-DIAGNOSTIC-LINE-FIRST'
        );
        ReturnRequestReceiptCreditService.StatusUpdate unmatchedLineReplay = makeUpdate(
            requestRecord.RMA_Number__c, 'ERP-STALE-DIAGNOSTIC-UNMATCHED', 'RECEIVED', false, null, null,
            System.now(), System.now(), 'ERP-STALE-DIAGNOSTIC-UNMATCHED-SECOND'
        );
        ReturnRequestReceiptCreditService.StatusUpdate staleLineReplay = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            staleAt, staleAt, 'ERP-STALE-DIAGNOSTIC-LINE-SECOND'
        );

        ReturnRequestReceiptCreditService.ApplyResult unmatchedFirst =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ unmatchedLine, staleLine },
                true, requestRecord.Id
            );
        List<Return_Request_Line__c> firstPassLines = readLines(requestRecord.Id);
        System.assertEquals(1, unmatchedFirst.unmatchedCount);
        System.assertEquals(1, unmatchedFirst.staleCount);
        System.assertEquals('INCOMPLETE', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        System.assertEquals('INCOMPLETE', firstPassLines[0].ERP_Status_Refresh_State__c,
            'Line state follows the request-wide failure state.');
        System.assertEquals(Label.Return_Dp8_Refresh_Stale_Detail,
            firstPassLines[0].ERP_Status_Refresh_Error__c,
            'Keep the line-specific stale diagnostic independent from request-wide state.');

        ReturnRequestReceiptCreditService.ApplyResult staleFirst =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ staleLineReplay, unmatchedLineReplay },
                true, requestRecord.Id
            );
        List<Return_Request_Line__c> secondPassLines = readLines(requestRecord.Id);
        System.assertEquals(1, staleFirst.unmatchedCount);
        System.assertEquals(1, staleFirst.staleCount);
        System.assertEquals('INCOMPLETE', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        System.assertEquals('INCOMPLETE', secondPassLines[0].ERP_Status_Refresh_State__c,
            'Line state remains aligned with the request-wide failure after replay.');
        System.assertEquals(Label.Return_Dp8_Refresh_Stale_Detail,
            secondPassLines[0].ERP_Status_Refresh_Error__c,
            'The stale line diagnostic remains specific after replay.');
    }

    @IsTest
    static void buyerReadModelExposesOnlyFreshConfirmedMemoDetails() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = createIssuedRequest(fixture, new List<Id>{ fixture.buyerLineIds[0] });
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(fixture.buyerAccountId));
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaBuyerStatus beforeStatus;
        System.runAs(buyerUser) {
            beforeStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(0, beforeStatus.receiptCreditLines.size());

        Return_Request_Line__c line = readLines(requestRecord.Id)[0];
        ReturnRequestReceiptCreditService.StatusUpdate receiptOnly = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
            System.now().addMinutes(-1), System.now(), 'ERP-RECEIPT-ONLY'
        );
        ReturnRequestReceiptCreditService.applyResponse(
            new List<ReturnRequestReceiptCreditService.StatusUpdate>{ receiptOnly }, true
        );
        ReturnRequestRmaBuyerStatus receiptOnlyStatus;
        System.runAs(buyerUser) {
            receiptOnlyStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(1, receiptOnlyStatus.receiptCreditLines.size());
        System.assertEquals(true, receiptOnlyStatus.receiptCreditLines[0].creditMemoReported);
        System.assertEquals(false, receiptOnlyStatus.receiptCreditLines[0].creditMemoPosted);
        System.assertEquals(null, receiptOnlyStatus.receiptCreditLines[0].creditMemoNumber);

        ReturnRequestReceiptCreditService.StatusUpdate posted = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', true, 'ERP-CM-BUYER-0', 0,
            System.now(), System.now(), 'ERP-CM-BUYER-0'
        );
        ReturnRequestReceiptCreditService.applyResponse(
            new List<ReturnRequestReceiptCreditService.StatusUpdate>{ posted }, true
        );
        ReturnRequestRmaBuyerStatus afterStatus;
        System.runAs(buyerUser) {
            afterStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(1, afterStatus.receiptCreditLines.size());
        System.assertEquals(true, afterStatus.receiptCreditLines[0].creditMemoReported);
        System.assertEquals(true, afterStatus.receiptCreditLines[0].creditMemoPosted);
        System.assertEquals('ERP-CM-BUYER-0', afterStatus.receiptCreditLines[0].creditMemoNumber);
        System.assertEquals(Decimal.valueOf('0'), afterStatus.receiptCreditLines[0].creditMemoAmount);
        System.assertEquals(Label.Return_Rma_Simulation_Buyer_Status_Issued, afterStatus.statusLabel);
        System.assertNotEquals(null, afterStatus.receiptCreditFreshUntil,
            'The buyer model exposes the earliest server-validated freshness expiry for its line set.');

        Return_Request_Line__c confirmedLine = readLines(requestRecord.Id)[0];
        ReturnRequestReceiptCreditService.StatusUpdate stale = makeUpdate(
            requestRecord.RMA_Number__c, confirmedLine.ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            confirmedLine.ERP_Status_Source_Updated_At__c.addSeconds(-1), System.now(), 'ERP-STALE-BUYER'
        );
        ReturnRequestReceiptCreditService.ApplyResult staleResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ stale }, true
            );
        System.assertEquals(1, staleResult.staleCount);
        ReturnRequestRmaBuyerStatus staleStatus;
        System.runAs(buyerUser) {
            staleStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(0, staleStatus.receiptCreditLines.size());

        ReturnRequestReceiptCreditService.recordIncompleteResponse(
            requestRecord.Id,
            Label.Return_Dp8_Refresh_Partial_Detail
        );
        ReturnRequestRmaBuyerStatus partialStatus;
        System.runAs(buyerUser) {
            partialStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(0, partialStatus.receiptCreditLines.size());

        ReturnRequestReceiptCreditService.recordQueryFailure(
            requestRecord.Id,
            Label.Return_Dp8_Refresh_Failure_Detail
        );
        ReturnRequestRmaBuyerStatus failedStatus;
        System.runAs(buyerUser) {
            failedStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(0, failedStatus.receiptCreditLines.size());
    }

    @IsTest
    static void incompleteResponseMarksEveryReturnedLinePartial() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime retrievedAt = System.now();
        List<ReturnRequestReceiptCreditService.StatusUpdate> updates = new List<ReturnRequestReceiptCreditService.StatusUpdate>();
        for (Return_Request_Line__c line : lines) {
            updates.add(makeUpdate(
                requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
                retrievedAt.addSeconds(-1), retrievedAt, 'ERP-INCOMPLETE-ALL-LINES-' + line.Id
            ));
        }
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(updates, false, requestRecord.Id);

        System.assertEquals(2, result.appliedCount);
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals('PARTIAL', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        for (Return_Request_Line__c line : readLines(requestRecord.Id)) {
            System.assertEquals('PARTIAL', line.ERP_Status_Refresh_State__c,
                'A valid row inside an incomplete response cannot make the request line look fully confirmed.');
            System.assertEquals('RECEIVED', line.ERP_Receipt_Status__c,
                'Keep the line payload, but show the refresh as partial.');
        }
    }

    @IsTest
    static void staleAndMissingLineUseConsistentStaleStateAndMessage() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime staleRetrievedAt = System.now().addHours(-ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS - 1);
        ReturnRequestReceiptCreditService.StatusUpdate staleLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            staleRetrievedAt, staleRetrievedAt, 'ERP-STALE-ONE-LINE'
        );
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ staleLine }, true,
                requestRecord.Id
            );

        System.assertEquals(Label.Return_Dp8_Refresh_Stale_Detail,
            ReturnRequestRmaSimulationController.statusRefreshMessage(result, null));
        System.assertEquals('STALE', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        for (Return_Request_Line__c savedLine : readLines(requestRecord.Id)) {
            System.assertEquals('STALE', savedLine.ERP_Status_Refresh_State__c);
            System.assertEquals(Label.Return_Dp8_Refresh_Stale_Detail, savedLine.ERP_Status_Refresh_Error__c,
                'State and line detail must agree for a stale row plus a missing row.');
        }
    }

    @IsTest
    static void completeFlagWithMissingLineMarksEveryLinePartial() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        ReturnRequestReceiptCreditService.StatusUpdate returnedLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            System.now().addSeconds(-1), System.now(), 'ERP-ONE-OF-TWO-LINES'
        );
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ returnedLine }, true,
                requestRecord.Id
            );

        System.assertEquals(1, result.appliedCount);
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals('PARTIAL', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        List<Return_Request_Line__c> savedLines = readLines(requestRecord.Id);
        System.assertEquals('RECEIVED', savedLines[0].ERP_Receipt_Status__c);
        System.assertEquals(null, savedLines[1].ERP_Receipt_Status__c);
        for (Return_Request_Line__c savedLine : savedLines) {
            System.assertEquals('PARTIAL', savedLine.ERP_Status_Refresh_State__c,
                'A request with a missing line cannot leave any line marked fully confirmed.');
        }
    }

    @IsTest
    static void invalidLineKeepsEveryLineUnconfirmedForStaff() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime retrievedAt = System.now();
        ReturnRequestReceiptCreditService.StatusUpdate acceptedLine = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            retrievedAt.addSeconds(-1), retrievedAt, 'ERP-ACCEPTED-SIBLING'
        );
        ReturnRequestReceiptCreditService.StatusUpdate incompletePostedMemo = makeUpdate(
            requestRecord.RMA_Number__c, lines[1].ERP_Line_Number__c, 'RECEIVED', true, null, null,
            retrievedAt.addSeconds(-1), retrievedAt, 'ERP-INCOMPLETE-MEMO-SIBLING'
        );
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ acceptedLine, incompletePostedMemo },
                true, requestRecord.Id
            );

        System.assertEquals(1, result.appliedCount);
        System.assertEquals(1, result.incompleteCount);
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals('INCOMPLETE', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        List<Return_Request_Line__c> savedLines = readLines(requestRecord.Id);
        System.assertEquals('RECEIVED', savedLines[0].ERP_Receipt_Status__c,
            'Keep the valid line payload but mark the request refresh unresolved.');
        System.assertEquals(null, savedLines[1].ERP_Credit_Memo_Number__c);
        for (Return_Request_Line__c savedLine : savedLines) {
            System.assertEquals('INCOMPLETE', savedLine.ERP_Status_Refresh_State__c,
                'A complete response with one invalid line must not leave a sibling confirmed for staff.');
        }
    }

    @IsTest
    static void requestWideIncompleteStatePreservesLineSpecificDiagnostics() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = createIssuedRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime retrievedAt = System.now();
        ReturnRequestReceiptCreditService.StatusUpdate unmatchedLine = makeUpdate(
            requestRecord.RMA_Number__c, 'ERP-DIAGNOSTIC-UNMATCHED-LINE', 'RECEIVED', false, null, null,
            retrievedAt.addSeconds(-1), retrievedAt, 'ERP-DIAGNOSTIC-UNMATCHED'
        );
        ReturnRequestReceiptCreditService.StatusUpdate conflictOne = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            retrievedAt.addSeconds(-1), retrievedAt, 'ERP-DIAGNOSTIC-CONFLICT'
        );
        ReturnRequestReceiptCreditService.StatusUpdate conflictTwo = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            retrievedAt.addSeconds(-1), retrievedAt, 'ERP-DIAGNOSTIC-CONFLICT'
        );
        ReturnRequestReceiptCreditService.StatusUpdate incompleteMemo = makeUpdate(
            requestRecord.RMA_Number__c, lines[1].ERP_Line_Number__c, 'RECEIVED', true, null, null,
            retrievedAt.addSeconds(-1), retrievedAt, 'ERP-DIAGNOSTIC-MEMO'
        );
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{
                    unmatchedLine, conflictOne, conflictTwo, incompleteMemo
                },
                true, requestRecord.Id
            );

        List<Return_Request_Line__c> savedLines = readLines(requestRecord.Id);
        System.assertEquals(1, result.unmatchedCount);
        System.assertEquals('INCOMPLETE', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        System.assertEquals('INCOMPLETE', savedLines[0].ERP_Status_Refresh_State__c);
        System.assertEquals(Label.Return_Dp8_Refresh_Conflict_Detail,
            savedLines[0].ERP_Status_Refresh_Error__c,
            'Request-wide propagation must keep the duplicate-key diagnostic on its line.');
        System.assertEquals('INCOMPLETE', savedLines[1].ERP_Status_Refresh_State__c);
        System.assertEquals(Label.Return_Dp8_Refresh_Memo_Detail, savedLines[1].ERP_Status_Refresh_Error__c);
    }

    @IsTest
    static void unscopedEmptyResponseIsRejectedWithoutGuessingARequest() {
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>(), true, null
            );
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals(1, result.incompleteCount);
        System.assertEquals(1, result.unmatchedCount);
        System.assertEquals('EMPTY_RESPONSE_REQUIRES_REQUEST_ID', result.unmatchedKeys[0]);
    }

    @IsTest
    static void emptyResponseWithRequestIdInvalidatesPriorBuyerConfirmations() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(fixture.buyerAccountId));
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime retrievedAt = System.now();
        List<ReturnRequestReceiptCreditService.StatusUpdate> completeUpdates = new List<ReturnRequestReceiptCreditService.StatusUpdate>();
        for (Return_Request_Line__c line : lines) {
            completeUpdates.add(makeUpdate(
                requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
                retrievedAt.addSeconds(-1), retrievedAt, 'ERP-EMPTY-RESPONSE-' + line.Id
            ));
        }
        ReturnRequestReceiptCreditService.applyResponse(completeUpdates, true, requestRecord.Id);
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaBuyerStatus beforeEmptyResponse;
        System.runAs(buyerUser) {
            beforeEmptyResponse = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(2, beforeEmptyResponse.receiptCreditLines.size());

        ReturnRequestReceiptCreditService.ApplyResult emptyResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>(), true, requestRecord.Id
            );
        Return_Request__c savedRequest = readRequest(requestRecord.Id);
        List<Return_Request_Line__c> savedLines = readLines(requestRecord.Id);
        ReturnRequestRmaBuyerStatus afterEmptyResponse;
        System.runAs(buyerUser) {
            afterEmptyResponse = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }

        System.assertEquals(true, emptyResult.responseIncomplete);
        System.assertEquals(1, emptyResult.incompleteCount);
        System.assertEquals('INCOMPLETE', savedRequest.ERP_Status_Refresh_State__c);
        System.assertEquals(0, afterEmptyResponse.receiptCreditLines.size());
        for (Return_Request_Line__c savedLine : savedLines) {
            System.assertEquals('INCOMPLETE', savedLine.ERP_Status_Refresh_State__c);
            System.assertEquals('RECEIVED', savedLine.ERP_Receipt_Status__c,
                'Retain the last confirmed payload while invalidating its current freshness state.');
        }
    }

    @IsTest
    static void buyerHidesFreshSubsetWhenAnyReturnLineIsStale() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(fixture.buyerAccountId));
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime nowValue = System.now();
        List<Return_Request_Line__c> statusWrites = new List<Return_Request_Line__c>();
        for (Integer index = 0; index < lines.size(); index++) {
            statusWrites.add(new Return_Request_Line__c(
                Id = lines[index].Id,
                ERP_Receipt_Status__c = 'RECEIVED',
                ERP_Credit_Memo_Status__c = 'NOT_POSTED',
                ERP_Status_Last_Refreshed_At__c = index == 0 ? nowValue : nowValue.addHours(-25),
                ERP_Status_Refresh_State__c = 'CONFIRMED'
            ));
        }
        Database.update(statusWrites, AccessLevel.SYSTEM_MODE);
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            ERP_Status_Refresh_State__c = 'CONFIRMED',
            ERP_Status_Last_Successful_Refresh_At__c = nowValue
        ), AccessLevel.SYSTEM_MODE);
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaBuyerStatus buyerStatus;
        System.runAs(buyerUser) {
            buyerStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(0, buyerStatus.receiptCreditLines.size(),
            'Do not return the fresh line as a confirmed subset while another return line is stale.');
    }

    @IsTest
    static void buyerHidesFreshLinesWhenParentRefreshIsStale() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = createIssuedRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(fixture.buyerAccountId));
        Datetime freshAt = System.now();
        List<Return_Request_Line__c> lineWrites = new List<Return_Request_Line__c>();
        for (Return_Request_Line__c line : readLines(requestRecord.Id)) {
            lineWrites.add(new Return_Request_Line__c(
                Id = line.Id,
                ERP_Receipt_Status__c = 'RECEIVED',
                ERP_Credit_Memo_Status__c = 'NOT_POSTED',
                ERP_Status_Last_Refreshed_At__c = freshAt,
                ERP_Status_Refresh_State__c = 'CONFIRMED'
            ));
        }
        Database.update(lineWrites, AccessLevel.SYSTEM_MODE);
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            ERP_Status_Refresh_State__c = 'CONFIRMED',
            ERP_Status_Last_Successful_Refresh_At__c = freshAt.addHours(-ReturnRequestReceiptCreditService.SIMULATION_FRESHNESS_HOURS - 1)
        ), AccessLevel.SYSTEM_MODE);
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaBuyerStatus buyerStatus;
        System.runAs(buyerUser) {
            buyerStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(0, buyerStatus.receiptCreditLines.size(),
            'Fresh-looking lines must not be confirmed when the parent refresh is stale.');
    }

    @IsTest
    static void requestIdScopesMismatchedResponseAndFailsEveryLineClosed() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = createIssuedRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0] }
        );
        Return_Request__c otherRequestRecord = createIssuedRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[1] }
        );
        Return_Request_Line__c line = readLines(otherRequestRecord.Id)[0];
        ReturnRequestReceiptCreditService.StatusUpdate wrongRmaUpdate = makeUpdate(
            otherRequestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
            System.now(), System.now(), 'ERP-WRONG-RMA'
        );
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ wrongRmaUpdate }, true,
                requestRecord.Id
            );
        System.assertEquals(1, result.unmatchedCount);
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals('INCOMPLETE', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        for (Return_Request_Line__c failedLine : readLines(requestRecord.Id)) {
            System.assertEquals('INCOMPLETE', failedLine.ERP_Status_Refresh_State__c);
            System.assertEquals(null, failedLine.ERP_Receipt_Status__c,
                'A mismatched RMA response cannot attach receipt data to the intended request.');
        }
        System.assertEquals(null, readRequest(otherRequestRecord.Id).ERP_Status_Refresh_State__c,
            'A response scoped to another request must not update the unrelated request.');
        for (Return_Request_Line__c untouchedLine : readLines(otherRequestRecord.Id)) {
            System.assertEquals(null, untouchedLine.ERP_Status_Refresh_State__c);
            System.assertEquals(null, untouchedLine.ERP_Receipt_Status__c);
        }
    }

    @IsTest
    static void rejectedAndThrownPayloadWritesFailClosedForBuyerAndStaff() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(fixture.buyerAccountId));
        Return_Request__c rejectedRequest = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        Return_Request__c thrownRequest = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestReceiptCreditService.applyResponse(confirmedUpdatesFor(rejectedRequest), true, rejectedRequest.Id);
        ReturnRequestReceiptCreditService.applyResponse(confirmedUpdatesFor(thrownRequest), true, thrownRequest.Id);

        ReturnRequestReceiptCreditService.ApplyResult rejectedResult;
        ReturnRequestReceiptCreditService.ApplyResult thrownResult;
        Test.startTest();
        try {
            ReturnRequestReceiptCreditService.setPersistenceWriter(new InjectedPersistenceWriter(false, false, false, false));
            rejectedResult = ReturnRequestReceiptCreditService.applyResponse(
                newerUpdatesFor(rejectedRequest), true, rejectedRequest.Id
            );
        } finally {
            ReturnRequestReceiptCreditService.setPersistenceWriter(null);
        }
        try {
            ReturnRequestReceiptCreditService.setPersistenceWriter(new InjectedPersistenceWriter(true, false, false, false));
            thrownResult = ReturnRequestReceiptCreditService.applyResponse(
                newerUpdatesFor(thrownRequest), true, thrownRequest.Id
            );
        } finally {
            ReturnRequestReceiptCreditService.setPersistenceWriter(null);
        }
        Test.stopTest();

        System.assertEquals(1, rejectedResult.persistenceFailureCount);
        System.assertEquals(1, thrownResult.persistenceFailureCount);
        for (Return_Request__c failedRequest : new List<Return_Request__c>{ rejectedRequest, thrownRequest }) {
            System.assertEquals('FAILED', readRequest(failedRequest.Id).ERP_Status_Refresh_State__c);
            for (Return_Request_Line__c failedLine : readLines(failedRequest.Id)) {
                System.assertEquals('FAILED', failedLine.ERP_Status_Refresh_State__c,
                    'A partial or thrown payload write must not leave staff lines confirmed.');
            }
        }
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        System.runAs(buyerUser) {
            System.assertEquals(0,
                ReturnRequestRmaBuyerStatusController.getBuyerStatus(rejectedRequest.Id).receiptCreditLines.size());
            System.assertEquals(0,
                ReturnRequestRmaBuyerStatusController.getBuyerStatus(thrownRequest.Id).receiptCreditLines.size());
        }
    }

    @IsTest
    static void partiallyCommittedPayloadIsHiddenAfterLineFailure() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(fixture.buyerAccountId));
        Return_Request__c requestRecord = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestReceiptCreditService.applyResponse(confirmedUpdatesFor(requestRecord), true, requestRecord.Id);
        ReturnRequestReceiptCreditService.ApplyResult partialWriteResult;
        Test.startTest();
        try {
            ReturnRequestReceiptCreditService.setPersistenceWriter(
                new InjectedPersistenceWriter(false, false, true, false)
            );
            partialWriteResult = ReturnRequestReceiptCreditService.applyResponse(
                newerUpdatesFor(requestRecord), true, requestRecord.Id
            );
        } finally {
            ReturnRequestReceiptCreditService.setPersistenceWriter(null);
        }
        Test.stopTest();

        System.assertEquals(1, partialWriteResult.persistenceFailureCount);
        System.assertEquals('FAILED', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
        Integer changedPayloadCount = 0;
        for (Return_Request_Line__c line : readLines(requestRecord.Id)) {
            System.assertEquals('FAILED', line.ERP_Status_Refresh_State__c);
            if (line.ERP_Receipt_Status__c == 'NOT_RECEIVED') {
                changedPayloadCount++;
            }
        }
        System.assertEquals(1, changedPayloadCount,
            'One successful row in a partial DML batch must not expose any request line as confirmed.');
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        System.runAs(buyerUser) {
            System.assertEquals(0,
                ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id).receiptCreditLines.size());
        }
    }

    @IsTest
    static void preflightMarkerHidesBuyerAndStaffWhenFollowupWritesFail() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(fixture.buyerAccountId));
        Return_Request__c requestRecord = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestReceiptCreditService.applyResponse(confirmedUpdatesFor(requestRecord), true, requestRecord.Id);
        ReturnRequestReceiptCreditService.ApplyResult failedResult;
        Test.startTest();
        try {
            ReturnRequestReceiptCreditService.setPersistenceWriter(
                new InjectedPersistenceWriter(false, false, false, true)
            );
            failedResult = ReturnRequestReceiptCreditService.applyResponse(
                newerUpdatesFor(requestRecord), true, requestRecord.Id
            );
        } finally {
            ReturnRequestReceiptCreditService.setPersistenceWriter(null);
        }
        Test.stopTest();

        System.assert(failedResult.persistenceFailureCount > 0);
        System.assertEquals('PARTIAL', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c,
            'A persisted preflight marker must survive failure of all subsequent status writes.');
        for (Return_Request_Line__c line : readLines(requestRecord.Id)) {
            System.assertEquals('CONFIRMED', line.ERP_Status_Refresh_State__c,
                'The injected line-state writes failed, leaving only the parent preflight marker durable.');
        }
        User staffUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaSimulationState staffState;
        ReturnRequestRmaBuyerStatus buyerState;
        System.runAs(staffUser) {
            staffState = ReturnRequestRmaSimulationController.getSimulationState(requestRecord.Id);
            buyerState = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(0, buyerState.receiptCreditLines.size());
        for (ReturnRequestReceiptCreditLineState lineState : staffState.receiptCreditLines) {
            System.assertEquals('PARTIAL', lineState.refreshState,
                'Staff read-model must downgrade persisted confirmed lines under an unconfirmed parent.');
        }
    }

    @IsTest
    static void unavailablePersistenceIsPropagatedInsteadOfSilentlyAccepted() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestReceiptCreditService.applyResponse(confirmedUpdatesFor(requestRecord), true, requestRecord.Id);
        Boolean responseFailureThrown = false;
        Boolean queryFailureThrown = false;
        Test.startTest();
        try {
            ReturnRequestReceiptCreditService.setPersistenceWriter(new InjectedPersistenceWriter(false, true, false, false));
            ReturnRequestReceiptCreditService.applyResponse(
                newerUpdatesFor(requestRecord), true, requestRecord.Id
            );
        } catch (AuraHandledException expectedFailure) {
            responseFailureThrown = true;
        } finally {
            ReturnRequestReceiptCreditService.setPersistenceWriter(null);
        }
        try {
            ReturnRequestReceiptCreditService.setPersistenceWriter(new InjectedPersistenceWriter(false, true, false, false));
            ReturnRequestReceiptCreditService.recordQueryFailure(requestRecord.Id, null);
        } catch (AuraHandledException expectedFailure) {
            queryFailureThrown = true;
        } finally {
            ReturnRequestReceiptCreditService.setPersistenceWriter(null);
        }
        Test.stopTest();
        System.assertEquals(true, responseFailureThrown,
            'A failed preflight and failed invalidation retries must be surfaced to the caller.');
        System.assertEquals(true, queryFailureThrown,
            'A query failure with no durable invalidation path must not return as though it were recorded.');
        System.assertEquals('CONFIRMED', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c,
            'When Salesforce rejects every parent and line write, the prior state cannot be changed in this transaction.');
    }

    @IsTest
    static void staffReadModelDowngradesConfirmedLinesWhenParentIsUnconfirmed() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = createIssuedRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] }
        );
        ReturnRequestReceiptCreditService.applyResponse(confirmedUpdatesFor(requestRecord), true, requestRecord.Id);
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            ERP_Status_Refresh_State__c = 'PARTIAL',
            ERP_Status_Refresh_Error__c = Label.Return_Dp8_Refresh_Partial_Detail
        ), AccessLevel.SYSTEM_MODE);

        User staffUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaSimulationState staffState;
        System.runAs(staffUser) {
            staffState = ReturnRequestRmaSimulationController.getSimulationState(requestRecord.Id);
        }
        System.assertEquals(Label.Return_Dp8_Refresh_Partial, staffState.erpStatusRefreshStateLabel);
        for (ReturnRequestReceiptCreditLineState lineState : staffState.receiptCreditLines) {
            System.assertEquals('PARTIAL', lineState.refreshState,
                'Staff must not see a line as confirmed while the parent refresh is unconfirmed.');
        }
    }

    @IsTest
    static void duplicateReplayCannotMaskRefreshErrors() {
        ReturnRequestReceiptCreditService.ApplyResult initial =
            new ReturnRequestReceiptCreditService.ApplyResult();
        ReturnRequestReceiptCreditService.ApplyResult replay =
            new ReturnRequestReceiptCreditService.ApplyResult();
        replay.duplicateCount = 1;
        initial.persistenceFailureCount = 1;
        System.assertEquals(
            Label.Return_Dp8_Refresh_Failure_Detail,
            ReturnRequestRmaSimulationController.statusRefreshMessage(initial, replay)
        );
        initial.persistenceFailureCount = 0;

        replay.unmatchedCount = 1;
        replay.responseIncomplete = true;
        System.assertEquals(
            Label.Return_Dp8_Refresh_Unmatched_Result,
            ReturnRequestRmaSimulationController.statusRefreshMessage(initial, replay)
        );
        replay.unmatchedCount = 0;
        replay.incompleteCount = 1;
        System.assertEquals(
            Label.Return_Dp8_Refresh_Incomplete_Detail,
            ReturnRequestRmaSimulationController.statusRefreshMessage(initial, replay)
        );
        replay.incompleteCount = 0;
        replay.staleCount = 1;
        System.assertEquals(
            Label.Return_Dp8_Refresh_Stale_Detail,
            ReturnRequestRmaSimulationController.statusRefreshMessage(initial, replay)
        );
        replay.staleCount = 0;
        System.assertEquals(
            Label.Return_Dp8_Refresh_Partial_Detail,
            ReturnRequestRmaSimulationController.statusRefreshMessage(initial, replay)
        );
        replay.responseIncomplete = false;
        System.assertEquals(
            Label.Return_Dp8_Refresh_Duplicate_Only,
            ReturnRequestRmaSimulationController.statusRefreshMessage(initial, replay)
        );
        initial.responseIncomplete = true;
        System.assertEquals(
            Label.Return_Dp8_Refresh_Partial_Detail,
            ReturnRequestRmaSimulationController.statusRefreshMessage(initial, replay)
        );
    }

    @IsTest
    static void conflictingDuplicateLineRowsAreQuarantined() {
        Return_Request__c requestRecord = createIssuedRequest();
        Return_Request_Line__c line = readLines(requestRecord.Id)[0];
        Datetime sourceTime = System.now().addMinutes(-1);
        ReturnRequestReceiptCreditService.StatusUpdate first = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
            sourceTime, System.now(), 'ERP-CONFLICTING-BATCH'
        );
        ReturnRequestReceiptCreditService.StatusUpdate second = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            sourceTime, System.now(), 'ERP-CONFLICTING-BATCH'
        );

        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ first, second }, true
            );
        Return_Request_Line__c savedLine = readLines(requestRecord.Id)[0];
        Return_Request__c savedRequest = readRequest(requestRecord.Id);
        System.assertEquals(0, result.appliedCount);
        System.assertEquals(1, result.incompleteCount);
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals(null, savedLine.ERP_Receipt_Status__c);
        System.assertEquals('INCOMPLETE', savedRequest.ERP_Status_Refresh_State__c);
    }

    @IsTest
    static void malformedSnapshotsAreRejectedBeforeReplay() {
        Return_Request__c requestRecord = createIssuedRequest();
        Return_Request_Line__c line = readLines(requestRecord.Id)[0];
        Datetime sourceTime = System.now().addMinutes(-2);
        Datetime retrievedAt = System.now();
        String sourceReference = 'ERP-VALID-THEN-MALFORMED';
        ReturnRequestReceiptCreditService.StatusUpdate valid = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
            sourceTime, retrievedAt, sourceReference
        );
        ReturnRequestReceiptCreditService.applyResponse(
            new List<ReturnRequestReceiptCreditService.StatusUpdate>{ valid }, true
        );

        ReturnRequestReceiptCreditService.StatusUpdate blank = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, null, null, null, null,
            sourceTime, retrievedAt, sourceReference
        );
        ReturnRequestReceiptCreditService.ApplyResult blankResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ blank }, true
            );
        ReturnRequestReceiptCreditService.StatusUpdate missingMemo = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', true, null, null,
            sourceTime, retrievedAt, sourceReference
        );
        ReturnRequestReceiptCreditService.ApplyResult memoResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ missingMemo }, true
            );
        ReturnRequestReceiptCreditService.StatusUpdate missingSourceTimestamp = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
            null, retrievedAt, sourceReference
        );
        ReturnRequestReceiptCreditService.ApplyResult timestampResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ missingSourceTimestamp }, true
            );
        ReturnRequestReceiptCreditService.StatusUpdate sourceUpdatedAfterRetrieval = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            retrievedAt.addSeconds(1), retrievedAt, sourceReference
        );
        ReturnRequestReceiptCreditService.ApplyResult futureTimestampResult =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ sourceUpdatedAfterRetrieval }, true
            );

        Return_Request_Line__c savedLine = readLines(requestRecord.Id)[0];
        System.assertEquals(1, blankResult.incompleteCount);
        System.assertEquals(1, memoResult.incompleteCount);
        System.assertEquals(1, timestampResult.incompleteCount);
        System.assertEquals(1, futureTimestampResult.incompleteCount,
            'A source update later than retrieval cannot be accepted as a confirmed snapshot.');
        System.assertEquals('RECEIVED', savedLine.ERP_Receipt_Status__c);
        System.assertEquals('NOT_POSTED', savedLine.ERP_Credit_Memo_Status__c);
        System.assertEquals('INCOMPLETE', savedLine.ERP_Status_Refresh_State__c,
            'Malformed status responses must not remain confirmed for staff.');
    }

    @IsTest
    static void initialSnapshotRequiresSourceTimestamp() {
        Return_Request__c requestRecord = createIssuedRequest();
        Return_Request_Line__c line = readLines(requestRecord.Id)[0];
        ReturnRequestReceiptCreditService.StatusUpdate missingTimestamp = makeUpdate(
            requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
            null, System.now(), 'ERP-MISSING-SOURCE-TIMESTAMP'
        );
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ missingTimestamp }, true
            );
        System.assertEquals(0, result.appliedCount);
        System.assertEquals(1, result.incompleteCount);
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals(null, readLines(requestRecord.Id)[0].ERP_Receipt_Status__c);
        System.assertEquals('INCOMPLETE', readRequest(requestRecord.Id).ERP_Status_Refresh_State__c);
    }

    @IsTest
    static void blankLineEntryMakesIdentifiableParentIncomplete() {
        Return_Request__c requestRecord = createIssuedRequest();
        List<Return_Request_Line__c> lines = readLines(requestRecord.Id);
        Datetime sourceTime = System.now().addMinutes(-1);
        Datetime retrievedAt = System.now();
        ReturnRequestReceiptCreditService.StatusUpdate first = makeUpdate(
            requestRecord.RMA_Number__c, lines[0].ERP_Line_Number__c, 'RECEIVED', false, null, null,
            sourceTime, retrievedAt, 'ERP-BLANK-LINE-1'
        );
        ReturnRequestReceiptCreditService.StatusUpdate second = makeUpdate(
            requestRecord.RMA_Number__c, lines[1].ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
            sourceTime, retrievedAt, 'ERP-BLANK-LINE-2'
        );
        ReturnRequestReceiptCreditService.StatusUpdate blankLine = makeUpdate(
            requestRecord.RMA_Number__c, null, 'RECEIVED', false, null, null,
            sourceTime, retrievedAt, 'ERP-BLANK-LINE-UNKNOWN'
        );
        ReturnRequestReceiptCreditService.ApplyResult result =
            ReturnRequestReceiptCreditService.applyResponse(
                new List<ReturnRequestReceiptCreditService.StatusUpdate>{ first, second, blankLine }, true
            );
        Return_Request__c savedRequest = readRequest(requestRecord.Id);
        System.assertEquals(2, result.appliedCount);
        System.assertEquals(1, result.unmatchedCount);
        System.assertEquals(true, result.responseIncomplete);
        System.assertEquals('INCOMPLETE', savedRequest.ERP_Status_Refresh_State__c);
        System.assertEquals(null, savedRequest.ERP_Status_Last_Successful_Refresh_At__c);
    }

    @IsTest
    static void buyerAccessRejectsWrongAccountContext() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        Return_Request__c requestRecord = createIssuedRequest(fixture, new List<Id>{ fixture.buyerLineIds[0] });
        Contact otherContact = [
            SELECT AccountId
            FROM Contact
            WHERE Id = :fixture.otherAccountContactId
            WITH SYSTEM_MODE
        ];
        ReturnRequestController.setBuyerAccountProvider(new TestBuyerAccountProvider(otherContact.AccountId));
        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean denied = false;
        System.runAs(buyerUser) {
            try {
                ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
            } catch (AuraHandledException expected) {
                denied = true;
            }
        }
        System.assertEquals(true, denied);
    }

    @IsTest
    static void staffSimulationRequiresCustomPermission() {
        Return_Request__c requestRecord = createIssuedRequest();
        User staffUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean readDenied = false;
        Boolean refreshDenied = false;
        Boolean submitDenied = false;
        Boolean reconcileDenied = false;
        Boolean workerDenied = false;
        System.runAs(staffUser) {
            try {
                ReturnRequestRmaSimulationController.getSimulationState(requestRecord.Id);
            } catch (AuraHandledException expected) {
                readDenied = true;
            }
            try {
                ReturnRequestRmaSimulationController.simulateStatusRefresh(requestRecord.Id, 'CREDIT_ZERO');
            } catch (AuraHandledException expected) {
                refreshDenied = true;
            }
            try {
                ReturnRequestRmaSimulationController.submitSimulation(requestRecord.Id, 'SUCCESS');
            } catch (AuraHandledException expected) {
                submitDenied = true;
            }
            try {
                ReturnRequestRmaSimulationController.reconcileTimeout(requestRecord.Id, 'NO_RMA_FOUND', 'TEST-TOKEN');
            } catch (AuraHandledException expected) {
                reconcileDenied = true;
            }
            try {
                ReturnRequestRmaSimulationController.markSimulationWorkerFailed(requestRecord.Id, 'TEST-TOKEN');
            } catch (AuraHandledException expected) {
                workerDenied = true;
            }
        }
        System.assertEquals(true, readDenied);
        System.assertEquals(true, refreshDenied);
        System.assertEquals(true, submitDenied);
        System.assertEquals(true, reconcileDenied);
        System.assertEquals(true, workerDenied);
        System.assertEquals(null, readLines(requestRecord.Id)[0].ERP_Receipt_Status__c);
    }

    private static Return_Request__c createIssuedRequest() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        return createIssuedRequest(fixture, new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[1] });
    }

    private static Return_Request__c createIssuedRequest(
        ReturnRequestTestDataFactory.Fixture fixture,
        List<Id> sourceLineIds
    ) {
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            sourceLineIds,
            true,
            false,
            'WRONG ITEM SHIPPED'
        );
        requestRecord = new Return_Request__c(
            Id = requestRecord.Id,
            Status__c = 'RMA Issued',
            RMA_Processing_State__c = 'RMA Issued',
            RMA_Number__c = ('SIM-RMA-DP8-' + requestRecord.Id).left(80)
        );
        Database.update(requestRecord, AccessLevel.SYSTEM_MODE);
        return [
            SELECT Id, Name, Status__c, Approval_Status__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
    }

    private static List<ReturnRequestReceiptCreditService.StatusUpdate> confirmedUpdatesFor(
        Return_Request__c requestRecord
    ) {
        List<ReturnRequestReceiptCreditService.StatusUpdate> updates =
            new List<ReturnRequestReceiptCreditService.StatusUpdate>();
        Datetime sourceTime = System.now().addMinutes(-2);
        Datetime retrievedAt = System.now().addMinutes(-1);
        for (Return_Request_Line__c line : readLines(requestRecord.Id)) {
            updates.add(makeUpdate(
                requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'RECEIVED', false, null, null,
                sourceTime, retrievedAt, 'ERP-BASE-' + line.ERP_Line_Number__c
            ));
        }
        return updates;
    }

    private static List<ReturnRequestReceiptCreditService.StatusUpdate> newerUpdatesFor(
        Return_Request__c requestRecord
    ) {
        List<ReturnRequestReceiptCreditService.StatusUpdate> updates =
            new List<ReturnRequestReceiptCreditService.StatusUpdate>();
        Datetime sourceTime = System.now().addSeconds(-2);
        Datetime retrievedAt = System.now().addSeconds(-1);
        for (Return_Request_Line__c line : readLines(requestRecord.Id)) {
            updates.add(makeUpdate(
                requestRecord.RMA_Number__c, line.ERP_Line_Number__c, 'NOT_RECEIVED', false, null, null,
                sourceTime, retrievedAt, 'ERP-REFRESH-' + line.ERP_Line_Number__c
            ));
        }
        return updates;
    }

    private static ReturnRequestReceiptCreditService.StatusUpdate makeUpdate(
        String rmaNumber,
        String erpLineNumber,
        String receiptStatus,
        Boolean creditMemoPosted,
        String creditMemoNumber,
        Decimal creditMemoAmount,
        Datetime sourceUpdatedAt,
        Datetime retrievedAt,
        String sourceReference
    ) {
        ReturnRequestReceiptCreditService.StatusUpdate statusUpdate = new ReturnRequestReceiptCreditService.StatusUpdate();
        statusUpdate.rmaNumber = rmaNumber;
        statusUpdate.erpLineNumber = erpLineNumber;
        statusUpdate.receiptStatus = receiptStatus;
        statusUpdate.creditMemoPosted = creditMemoPosted;
        statusUpdate.creditMemoNumber = creditMemoNumber;
        statusUpdate.creditMemoAmount = creditMemoAmount;
        statusUpdate.sourceUpdatedAt = sourceUpdatedAt;
        statusUpdate.retrievedAt = retrievedAt;
        statusUpdate.sourceReference = sourceReference;
        return statusUpdate;
    }

    private static List<Return_Request_Line__c> readLines(Id requestId) {
        return [
            SELECT Id, ERP_Line_Number__c, ERP_Receipt_Status__c, ERP_Credit_Memo_Status__c,
                   ERP_Credit_Memo_Number__c, ERP_Credit_Memo_Amount__c,
                   ERP_Status_Source_Updated_At__c, ERP_Status_Last_Refreshed_At__c,
                   ERP_Status_Source_Reference__c, ERP_Status_Refresh_State__c,
                   ERP_Status_Refresh_Error__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
            WITH SYSTEM_MODE
            ORDER BY ERP_Line_Number__c, Id
        ];
    }

    private static Return_Request__c readRequest(Id requestId) {
        return [
            SELECT Id, Status__c, ERP_Status_Refresh_State__c,
                   ERP_Status_Last_Attempted_At__c, ERP_Status_Last_Successful_Refresh_At__c,
                   ERP_Status_Refresh_Error__c
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
        ];
    }

    private static Integer countStatusHistory(Id requestId) {
        return [
            SELECT COUNT()
            FROM Return_Request_Status_History__c
            WHERE Return_Request__c = :requestId
            WITH SYSTEM_MODE
        ];
    }

    private class InjectedPersistenceWriter implements ReturnRequestReceiptCreditService.PersistenceWriter {
        private Boolean throwOnPayload;
        private Boolean failEveryWrite;
        private Boolean mixedPayloadFailure;
        private Boolean failAfterPreflight;
        private Boolean payloadFailureUsed = false;
        private Boolean preflightPersisted = false;

        private InjectedPersistenceWriter(
            Boolean throwOnPayload,
            Boolean failEveryWrite,
            Boolean mixedPayloadFailure,
            Boolean failAfterPreflight
        ) {
            this.throwOnPayload = throwOnPayload;
            this.failEveryWrite = failEveryWrite;
            this.mixedPayloadFailure = mixedPayloadFailure;
            this.failAfterPreflight = failAfterPreflight;
        }

        public List<Boolean> updateLines(List<Return_Request_Line__c> records) {
            if (failEveryWrite || (failAfterPreflight && preflightPersisted)) {
                return falseResults(records.size());
            }
            Boolean containsPayload = false;
            for (Return_Request_Line__c line : records) {
                if (line.ERP_Receipt_Status__c != null || line.ERP_Credit_Memo_Status__c != null) {
                    containsPayload = true;
                    break;
                }
            }
            if (containsPayload && !payloadFailureUsed) {
                payloadFailureUsed = true;
                if (throwOnPayload) {
                    throw new AuraHandledException(Label.Return_Dp8_Refresh_Failure_Detail);
                }
                if (mixedPayloadFailure) {
                    List<Boolean> outcomes = falseResults(records.size());
                    List<Database.SaveResult> firstResult = Database.update(
                        new List<Return_Request_Line__c>{ records[0] }, false, AccessLevel.SYSTEM_MODE
                    );
                    outcomes[0] = firstResult[0].isSuccess();
                    return outcomes;
                }
                return falseResults(records.size());
            }
            return saveLines(records);
        }

        public List<Boolean> updateRequests(List<Return_Request__c> records) {
            if (failEveryWrite) {
                return falseResults(records.size());
            }
            Boolean isPreflight = records.size() == 1 &&
                records[0].ERP_Status_Refresh_State__c == 'PARTIAL' &&
                records[0].ERP_Status_Refresh_Error__c == Label.Return_Dp8_Refresh_Partial_Detail;
            if (failAfterPreflight) {
                if (isPreflight && !preflightPersisted) {
                    preflightPersisted = true;
                    return saveRequests(records);
                }
                return falseResults(records.size());
            }
            return saveRequests(records);
        }

        private List<Boolean> saveLines(List<Return_Request_Line__c> records) {
            List<Boolean> outcomes = new List<Boolean>();
            for (Database.SaveResult saveResult : Database.update(records, false, AccessLevel.SYSTEM_MODE)) {
                outcomes.add(saveResult.isSuccess());
            }
            return outcomes;
        }

        private List<Boolean> saveRequests(List<Return_Request__c> records) {
            List<Boolean> outcomes = new List<Boolean>();
            for (Database.SaveResult saveResult : Database.update(records, false, AccessLevel.SYSTEM_MODE)) {
                outcomes.add(saveResult.isSuccess());
            }
            return outcomes;
        }

        private List<Boolean> falseResults(Integer count) {
            List<Boolean> outcomes = new List<Boolean>();
            for (Integer index = 0; index < count; index++) {
                outcomes.add(false);
            }
            return outcomes;
        }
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
}
