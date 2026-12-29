@IsTest
private class ReturnRequestStatusHistoryTest {
    private class StubBuyerAccountProvider implements ReturnRequestController.BuyerAccountProvider {
        private Id accountId;

        StubBuyerAccountProvider(Id accountId) {
            this.accountId = accountId;
        }

        public Id getBuyerAccountId() {
            return accountId;
        }
    }

    @IsTest
    static void acceptedStatusEventsAreOrderedAndDuplicateSourceEventDoesNotDuplicateEmail() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Buyer');
        ReturnRequestController.setBuyerAccountProvider(
            new StubBuyerAccountProvider(fixture.buyerAccountId)
        );
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'DAMAGED IN TRANSIT'
        );
        Datetime requestedAt = Datetime.now().addMinutes(-2);

        Test.startTest();
        Id requestedId = ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, null, 'Requested', 'DP1', 'accepted-correlation', requestedAt
        );
        Id duplicateId = ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, null, 'Requested', 'DP1', 'accepted-correlation', requestedAt
        );
        Datetime issuedAt = requestedAt.addMinutes(1);
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Status__c = 'RMA Issued',
            RMA_Number__c = 'TEST-RMA-1',
            Current_Status_Effective_At__c = issuedAt,
            Current_Status_Source__c = 'DP5_SIMULATION',
            Current_Status_Source_Reference__c = 'attempt-1'
        ), AccessLevel.SYSTEM_MODE);
        Id issuedId = ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, 'Requested', 'RMA Issued', 'DP5_SIMULATION', 'attempt-1', issuedAt
        );
        Test.stopTest();

        System.assertEquals(requestedId, duplicateId, 'A repeated source key resolves to the same event.');
        System.assertNotEquals(requestedId, issuedId, 'A later confirmed status is a separate event.');
        List<Return_Request_Status_History__c> history = [
            SELECT Id, To_Status__c, Effective_At__c, Email_Notification_Status__c,
                   Email_Notification_Error__c
            FROM Return_Request_Status_History__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
            ORDER BY Effective_At__c
        ];
        System.assertEquals(2, history.size(), 'The duplicate Requested event must not create history or a second email.');
        System.assertEquals('Requested', history[0].To_Status__c);
        System.assertEquals('RMA Issued', history[1].To_Status__c);
        System.assertEquals(requestedAt, history[0].Effective_At__c);
        System.assertEquals(issuedAt, history[1].Effective_At__c);
        System.assertEquals('Sent', history[0].Email_Notification_Status__c);
        System.assertEquals('Sent', history[1].Email_Notification_Status__c);

        User buyerUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        List<ReturnRequestStatusTimelineEntry> diagnosticTimeline;
        ReturnRequestRmaBuyerStatus buyerStatus;
        System.runAs(buyerUser) {
            diagnosticTimeline = ReturnRequestStatusHistoryService.readTimeline(requestRecord.Id);
            buyerStatus = ReturnRequestRmaBuyerStatusController.getBuyerStatus(requestRecord.Id);
        }
        System.assertEquals(2, diagnosticTimeline.size());
        System.assertEquals(2, buyerStatus.statusTimeline.size());
        System.assertEquals('Requested', buyerStatus.statusTimeline[0].status);
        System.assertEquals('RMA Issued', buyerStatus.statusTimeline[1].status);
        System.assertEquals('TEST-RMA-1', buyerStatus.rmaNumber);
    }

    @IsTest
    static void unsupportedUnconfirmedStatusesAreNotRecorded() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            false,
            'DAMAGED IN TRANSIT'
        );

        Id rejectedRmaEventId = ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, 'Requested', 'RMA Issued', 'DP5_SIMULATION', 'missing-rma-number', Datetime.now()
        );
        Id rejectedTransitEventId = ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, 'RMA Issued', 'In Transit', 'UNVERIFIED_SOURCE', 'event-1', Datetime.now()
        );

        System.assertEquals(null, rejectedRmaEventId,
            'RMA Issued is not recorded without a persisted confirmed RMA number.');
        System.assertEquals(null, rejectedTransitEventId,
            'In Transit is not recorded until an approved authoritative source is integrated.');
        System.assertEquals(0, [
            SELECT COUNT()
            FROM Return_Request_Status_History__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
        ]);
    }

    @IsTest
    static void hazmatBranchGetsHomeBranchEmailAndIncomingItemsAreRecorded() {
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
        ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, null, 'Requested', 'DP1', 'hazmat-request', Datetime.now()
        );
        Test.stopTest();

        Return_Request__c notifiedRequest = [
            SELECT Branch_Notification_Status__c, Branch_Notification_Error__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Sent', notifiedRequest.Branch_Notification_Status__c);
        System.assertEquals(null, notifiedRequest.Branch_Notification_Error__c);
        User staffUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        ReturnRequestRmaSimulationState staffState;
        System.runAs(staffUser) {
            staffState = ReturnRequestRmaSimulationController.getSimulationState(requestRecord.Id);
        }
        System.assertEquals(1, staffState.incomingItems.size());
        System.assertEquals('Return Request Test Product', staffState.incomingItems[0].productName);
        System.assertEquals(2, staffState.incomingItems[0].quantity);
        System.assertEquals('Buyer Home Branch', staffState.incomingItems[0].destination);
        List<Return_Request_Line__c> incoming = [
            SELECT Return_Route_Branch__c, Return_Route_Code__c, Requested_Quantity__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals(1, incoming.size());
        System.assertEquals(fixture.buyerBranchId, incoming[0].Return_Route_Branch__c);
        System.assertEquals('HAZMAT_HOME_BRANCH_DROPOFF', incoming[0].Return_Route_Code__c);
    }

    @IsTest
    static void missingBuyerEmailAndBranchAddressRemainStaffVisible() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture,
            new List<Id>{ fixture.buyerLineIds[0] },
            true,
            true,
            'DAMAGED IN TRANSIT'
        );
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Buyer_Contact__c = null
        ), AccessLevel.SYSTEM_MODE);
        Database.update(new Branch__c(
            Id = fixture.buyerBranchId,
            Dropoff_Email__c = null
        ), AccessLevel.SYSTEM_MODE);

        Test.startTest();
        ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, null, 'Requested', 'DP1', 'missing-recipient-request', Datetime.now()
        );
        Test.stopTest();

        Return_Request_Status_History__c history = [
            SELECT Email_Notification_Status__c, Email_Notification_Error__c
            FROM Return_Request_Status_History__c
            WHERE Return_Request__c = :requestRecord.Id
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        Return_Request__c failedBranchNotice = [
            SELECT Branch_Notification_Status__c, Branch_Notification_Error__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('No Recipient', history.Email_Notification_Status__c);
        System.assertEquals(Label.Return_Status_Notification_No_Recipient, history.Email_Notification_Error__c);
        System.assertEquals('Failed', failedBranchNotice.Branch_Notification_Status__c);
        System.assertEquals(Label.Return_Branch_Notification_Email_Missing,
            failedBranchNotice.Branch_Notification_Error__c);
    }
}
