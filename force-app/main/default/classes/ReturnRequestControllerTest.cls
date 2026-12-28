@IsTest
private class ReturnRequestControllerTest {
    private class StubBuyerAccountProvider implements ReturnRequestController.BuyerAccountProvider {
        private Id accountId;

        private StubBuyerAccountProvider(Id accountId) {
            this.accountId = accountId;
        }

        public Id getBuyerAccountId() {
            return accountId;
        }
    }

    @IsTest
    static void submitPreservesDistinctLinesForSameProduct() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);

        Test.startTest();
        List<ReturnRequestController.OrderLineOption> options =
            ReturnRequestController.getOrderLines(fixture.buyerOrderId);
        Id requestId = ReturnRequestController.submitReturn(
            fixture.buyerOrderId,
            fixture.buyerLineIds
        );
        Test.stopTest();

        System.assertEquals(2, options.size(), 'Both source order lines are listed separately.');
        System.assertEquals(options[0].productName, options[1].productName, 'The fixture uses the same product on both lines.');
        System.assertNotEquals(options[0].lineId, options[1].lineId, 'Each source line keeps its own identity.');

        Return_Request__c savedRequest = [
            SELECT Id, Order__c, Status__c
            FROM Return_Request__c
            WHERE Id = :requestId
        ];
        System.assertEquals(fixture.buyerOrderId, savedRequest.Order__c);
        System.assertEquals('Requested', savedRequest.Status__c);

        List<Return_Request_Line__c> savedLines = [
            SELECT Source_Order_Item__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
        ];
        Set<Id> savedSourceLineIds = new Set<Id>();
        for (Return_Request_Line__c savedLine : savedLines) {
            savedSourceLineIds.add(savedLine.Source_Order_Item__c);
        }
        System.assertEquals(2, savedLines.size());
        System.assertEquals(new Set<Id>(fixture.buyerLineIds), savedSourceLineIds);
    }

    @IsTest
    static void rejectsOrderOutsideBuyerAccount() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);

        expectRejected(
            Label.Return_Request_Order_Unavailable,
            fixture.otherAccountOrderId,
            fixture.buyerLineIds
        );
    }

    @IsTest
    static void rejectsLineFromAnotherOrderAndDuplicateSelections() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);

        expectRejected(
            Label.Return_Request_Invalid_Line_Error,
            fixture.buyerOrderId,
            new List<Id>{ fixture.otherOrderLineId }
        );
        expectRejected(
            Label.Return_Request_Duplicate_Line_Error,
            fixture.buyerOrderId,
            new List<Id>{ fixture.buyerLineIds[0], fixture.buyerLineIds[0] }
        );
        expectRejected(
            Label.Return_Request_Select_Line_Error,
            fixture.buyerOrderId,
            new List<Id>()
        );
    }

    @IsTest
    static void failsClosedWithoutBuyerAccount() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(null);

        expectRejected(
            Label.Return_Request_Buyer_Context_Error,
            fixture.buyerOrderId,
            fixture.buyerLineIds
        );
    }

    @IsTest
    static void rejectsCrossAccountOrderWhenLoadingLines() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);

        expectLoadRejected(Label.Return_Request_Order_Unavailable, fixture.otherAccountOrderId);
    }

    @IsTest
    static void rejectsNullOrderAndNullLineIdentifiers() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);

        expectRejected(
            Label.Return_Request_Order_Unavailable,
            null,
            fixture.buyerLineIds
        );
        expectRejected(
            Label.Return_Request_Invalid_Line_Error,
            fixture.buyerOrderId,
            new List<Id>{ null }
        );
        expectRejected(
            Label.Return_Request_Select_Line_Error,
            fixture.buyerOrderId,
            null
        );
    }

    @IsTest
    static void buyerContactMapsToItsOwnAccountOnly() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Contact buyerContact = [
            SELECT Id, AccountId
            FROM Contact
            WHERE Id = :fixture.buyerContactId
        ];
        Contact otherContact = [
            SELECT Id, AccountId
            FROM Contact
            WHERE Id = :fixture.otherAccountContactId
        ];

        System.assertEquals(
            fixture.buyerAccountId,
            ReturnRequestController.accountIdFromContact(
                new User(ContactId = buyerContact.Id),
                buyerContact
            )
        );
        System.assertEquals(
            null,
            ReturnRequestController.accountIdFromContact(
                new User(ContactId = otherContact.Id),
                buyerContact
            ),
            'A contact other than the current user contact must not supply the buyer account.'
        );
    }

    @IsTest
    static void currentUserAccountResolutionMatchesContactAccount() {
        User currentUser = [
            SELECT ContactId
            FROM User
            WHERE Id = :UserInfo.getUserId()
        ];
        Id expectedAccountId;
        if (currentUser.ContactId != null) {
            Contact currentContact = [
                SELECT AccountId
                FROM Contact
                WHERE Id = :currentUser.ContactId
            ];
            expectedAccountId = currentContact.AccountId;
        }

        ReturnRequestController.setBuyerAccountProvider(null);
        System.assertEquals(
            expectedAccountId,
            ReturnRequestController.resolveBuyerAccountId(),
            'The buyer account comes from the current user contact.'
        );
    }

    private static void setBuyerAccount(Id accountId) {
        ReturnRequestController.setBuyerAccountProvider(
            new StubBuyerAccountProvider(accountId)
        );
    }

    private static void expectLoadRejected(String expectedMessage, Id orderId) {
        Boolean wasRejected = false;
        try {
            ReturnRequestController.getOrderLines(orderId);
        } catch (AuraHandledException error) {
            wasRejected = true;
            System.assertEquals(expectedMessage, error.getMessage());
        }
        System.assert(wasRejected, 'The order line read must be rejected for an unauthorized account.');
    }

    private static void expectRejected(String expectedMessage, Id orderId, List<Id> lineIds) {
        Boolean wasRejected = false;
        try {
            ReturnRequestController.submitReturn(orderId, lineIds);
        } catch (AuraHandledException error) {
            wasRejected = true;
            System.assertEquals(expectedMessage, error.getMessage());
        }
        System.assert(wasRejected, 'The invalid return selection must be rejected.');
    }
}
