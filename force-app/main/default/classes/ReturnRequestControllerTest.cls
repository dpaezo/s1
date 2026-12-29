@IsTest
private class ReturnRequestControllerTest {
    private static Integer submissionSequence = 0;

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
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        List<ReturnRequestLineOption> options;
        List<Return_Request_Line__c> savedLines;
        Id requestId;

        System.runAs(testUser) {
            Test.startTest();
            options = ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            requestId = submitReturn(
                fixture.buyerOrderId,
                fixture.buyerLineIds,
                feePreviewJson(options, null)
            );
            Test.stopTest();
            savedLines = [
                SELECT Source_Order_Item__c, Source_Order_Item__r.TotalPrice, Reason_Code__c,
                    Restocking_Fee_Rate__c, Restocking_Fee_Basis__c, Restocking_Fee_Amount__c,
                    Restocking_Fee_Outcome__c, Restocking_Fee_Calculated_At__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c = :requestId
                WITH SYSTEM_MODE
            ];
        }

        System.assertEquals(2, options.size(), 'Both source order lines are listed separately.');
        System.assertEquals(options[0].productName, options[1].productName, 'The fixture uses the same product on both lines.');
        System.assertNotEquals(options[0].lineId, options[1].lineId, 'Each source line keeps its own identity.');
        System.assertEquals(true, options[0].eligibleForOrdinaryReturn);
        System.assertEquals('ELIGIBLE', options[0].eligibilityStatus);

        Return_Request__c savedRequest = [
            SELECT Id, Order__c, Status__c
            FROM Return_Request__c
            WHERE Id = :requestId
        ];
        System.assertEquals(fixture.buyerOrderId, savedRequest.Order__c);
        System.assertEquals('Requested', savedRequest.Status__c);

        Set<Id> savedSourceLineIds = new Set<Id>();
        for (Return_Request_Line__c savedLine : savedLines) {
            savedSourceLineIds.add(savedLine.Source_Order_Item__c);
            System.assertEquals(null, savedLine.Reason_Code__c);
            System.assertEquals(15, savedLine.Restocking_Fee_Rate__c);
            System.assertEquals(savedLine.Source_Order_Item__r.TotalPrice, savedLine.Restocking_Fee_Basis__c);
            System.assertEquals(
                (savedLine.Source_Order_Item__r.TotalPrice * 15 / 100).setScale(2, RoundingMode.HALF_UP),
                savedLine.Restocking_Fee_Amount__c
            );
            System.assertEquals('CHARGED', savedLine.Restocking_Fee_Outcome__c);
            System.assertNotEquals(null, savedLine.Restocking_Fee_Calculated_At__c);
        }
        System.assertEquals(2, savedLines.size());
        System.assertEquals(new Set<Id>(fixture.buyerLineIds), savedSourceLineIds);
    }

    @IsTest
    static void submitPersistsExplicitContractZeroSnapshot() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        Database.update(
            new Account(Id = fixture.buyerAccountId, Restocking_Fee_Pct__c = 0),
            AccessLevel.SYSTEM_MODE
        );
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Return_Request_Line__c savedLine;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            System.assertEquals(0, options[0].feeRate, 'The buyer preview must honor the explicit 0% contract rate.');
            System.assertEquals(0.00, options[0].feeAmount, 'The buyer preview must show a $0.00 fee.');
            System.assertEquals('CONTRACT_ZERO', options[0].feeOutcome);
            System.assertEquals(true, options[0].feeResolved);
            Test.startTest();
            Id requestId = submitReturn(
                fixture.buyerOrderId,
                new List<Id>{ fixture.buyerLineIds[0] },
                feePreviewJson(options, null, new Set<Id>{ fixture.buyerLineIds[0] })
            );
            Test.stopTest();

            savedLine = [
                SELECT Reason_Code__c, Restocking_Fee_Rate__c, Restocking_Fee_Basis__c,
                    Restocking_Fee_Amount__c, Restocking_Fee_Outcome__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c = :requestId
                WITH SYSTEM_MODE
                LIMIT 1
            ];
        }
        System.assertEquals(null, savedLine.Reason_Code__c);
        System.assertEquals(0, savedLine.Restocking_Fee_Rate__c);
        System.assertEquals(20, savedLine.Restocking_Fee_Basis__c);
        System.assertEquals(0, savedLine.Restocking_Fee_Amount__c);
        System.assertEquals('CONTRACT_ZERO', savedLine.Restocking_Fee_Outcome__c);
    }

    @IsTest
    static void submitPersistsWaiverForWorkshopApprovedErrorReason() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Return_Request_Line__c savedLine;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            String approvedReasonCode = options[0].returnReasonOptions[0].value;
            System.assertEquals('WRONG ITEM SHIPPED', approvedReasonCode);

            Test.startTest();
            Id requestId = submitReturn(
                fixture.buyerOrderId,
                new List<Id>{ fixture.buyerLineIds[0] },
                feePreviewJson(
                    options,
                    approvedReasonCode,
                    new Set<Id>{ fixture.buyerLineIds[0] }
                )
            );
            Test.stopTest();

            savedLine = [
                SELECT Reason_Code__c, Restocking_Fee_Rate__c, Restocking_Fee_Basis__c,
                    Restocking_Fee_Amount__c, Restocking_Fee_Outcome__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c = :requestId
                WITH SYSTEM_MODE
                LIMIT 1
            ];
        }

        System.assertEquals('WRONG ITEM SHIPPED', savedLine.Reason_Code__c);
        System.assertEquals(0, savedLine.Restocking_Fee_Rate__c);
        System.assertEquals(20, savedLine.Restocking_Fee_Basis__c);
        System.assertEquals(0, savedLine.Restocking_Fee_Amount__c);
        System.assertEquals('WAIVED', savedLine.Restocking_Fee_Outcome__c);
    }

    @IsTest
    static void rejectsSubmissionWhenFeeSourceChangesAfterPreview() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean wasRejected = false;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            String preview = feePreviewJson(options, null, new Set<Id>{ fixture.buyerLineIds[0] });
            Database.update(
                new Account(Id = fixture.buyerAccountId, Restocking_Fee_Pct__c = 0),
                AccessLevel.SYSTEM_MODE
            );

            Test.startTest();
            try {
                submitReturn(
                    fixture.buyerOrderId,
                    new List<Id>{ fixture.buyerLineIds[0] },
                    preview
                );
            } catch (AuraHandledException error) {
                wasRejected = true;
                System.assertEquals(Label.Return_Fee_Preview_Changed, error.getMessage());
            }
            Test.stopTest();
        }

        System.assertEquals(true, wasRejected);
        System.assertEquals(0, [SELECT COUNT() FROM Return_Request__c]);
    }

    @IsTest
    static void rejectsUnapprovedReasonCodeWithoutCreatingReturn() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean wasRejected = false;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            String preview = feePreviewJson(
                options,
                'UNAPPROVED_TEST_REASON',
                new Set<Id>{ fixture.buyerLineIds[0] }
            );

            Test.startTest();
            try {
                submitReturn(
                    fixture.buyerOrderId,
                    new List<Id>{ fixture.buyerLineIds[0] },
                    preview
                );
            } catch (AuraHandledException error) {
                wasRejected = true;
                System.assertEquals(Label.Return_Fee_Invalid_Reason, error.getMessage());
            }
            Test.stopTest();
        }

        System.assertEquals(true, wasRejected);
        System.assertEquals(0, [SELECT COUNT() FROM Return_Request__c]);
    }

    @IsTest
    static void evaluatesStandardWindowFromShipDateAndIncludesDayThirty() {
        ReturnEligibilityService.Result dayThirty = evaluate(
            Date.today().addDays(-30), null, 'STANDARD', 'FST', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result dayThirtyOne = evaluate(
            Date.today().addDays(-31), null, 'STANDARD', 'FST', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result missingShipDate = evaluate(
            null, null, 'STANDARD', 'FST', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result futureShipDate = evaluate(
            Date.today().addDays(1), null, 'STANDARD', 'FST', 'NEW', false, null, false
        );

        System.assertEquals('ELIGIBLE', dayThirty.status, 'The documented simulation assumes day 30 is inclusive.');
        System.assertEquals('INELIGIBLE', dayThirtyOne.status);
        System.assertEquals(Label.Return_Eligibility_Expired, dayThirtyOne.reason);
        System.assertEquals('UNRESOLVED', missingShipDate.status);
        System.assertEquals(Label.Return_Eligibility_Missing_Ship_Date, missingShipDate.reason);
        System.assertEquals('UNRESOLVED', futureShipDate.status);
    }

    @IsTest
    static void appliesNinetyDaysOnlyToExplicitBlanketRelease() {
        ReturnEligibilityService.Result blanketDayNinety = evaluate(
            Date.today().addDays(-120), Date.today().addDays(-90), 'BLANKET', 'FST', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result blanketDayNinetyOne = evaluate(
            Date.today(), Date.today().addDays(-91), 'BLANKET', 'FST', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result missingReleaseDate = evaluate(
            Date.today(), null, 'BLANKET', 'FST', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result standardIgnoresReleaseDate = evaluate(
            Date.today().addDays(-31), Date.today(), 'STANDARD', 'FST', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result unknownOrderType = evaluate(
            Date.today(), Date.today(), 'UNKNOWN', 'FST', 'NEW', false, null, false
        );

        System.assertEquals('ELIGIBLE', blanketDayNinety.status);
        System.assertEquals('INELIGIBLE', blanketDayNinetyOne.status);
        System.assertEquals('UNRESOLVED', missingReleaseDate.status);
        System.assertEquals(Label.Return_Eligibility_Missing_Release_Date, missingReleaseDate.reason);
        System.assertEquals('INELIGIBLE', standardIgnoresReleaseDate.status);
        System.assertEquals('UNRESOLVED', unknownOrderType.status);
    }

    @IsTest
    static void blocksCutLengthHoseAndSpecialOrderCategories() {
        for (String category : new List<String>{ 'CTL', 'HOS', 'SPO' }) {
            ReturnEligibilityService.Result value = evaluate(
                Date.today(), null, 'STANDARD', category, 'NEW', false, null, false
            );
            System.assertEquals('INELIGIBLE', value.status, category);
            System.assertEquals(Label.Return_Eligibility_Nonreturnable, value.reason, category);
        }
    }

    @IsTest
    static void routesDefectiveOpenedSafetyAndUsedPowerToolToWarranty() {
        Map<String, String> categoryByCondition = new Map<String, String>{
            'DEFECTIVE' => 'FST',
            'OPENED_SAFETY_GEAR' => 'SAF',
            'USED_POWER_TOOL' => 'PWR'
        };
        for (String condition : categoryByCondition.keySet()) {
            ReturnEligibilityService.Result value = evaluate(
                Date.today(), null, 'STANDARD', categoryByCondition.get(condition), condition, false, null, false
            );
            System.assertEquals('WARRANTY_ROUTED', value.status, condition);
            System.assertEquals(false, value.eligibleForOrdinaryReturn, condition);
            System.assertEquals(Label.Return_Eligibility_Warranty, value.reason, condition);
        }
    }

    @IsTest
    static void hazmatIsHomeBranchDropoffOnlyAndFailsClosedWithoutDestination() {
        ReturnEligibilityService.Result eligibleHazmat = evaluate(
            Date.today(), null, 'STANDARD', 'CHM', 'NEW', true, 'Buyer Home Branch', true
        );
        ReturnEligibilityService.Result missingHomeBranch = evaluate(
            Date.today(), null, 'STANDARD', 'CHM', 'NEW', true, null, true
        );
        ReturnEligibilityService.Result branchDoesNotAccept = evaluate(
            Date.today(), null, 'STANDARD', 'CHM', 'NEW', true, 'Buyer Home Branch', false
        );

        System.assertEquals('ELIGIBLE', eligibleHazmat.status);
        System.assertEquals(Label.Return_Eligibility_Hazmat_Dropoff, eligibleHazmat.returnMethod);
        System.assertEquals('Buyer Home Branch', eligibleHazmat.destinationName);
        System.assertEquals('UNRESOLVED', missingHomeBranch.status);
        System.assertEquals(null, missingHomeBranch.destinationName);
        System.assertEquals('UNRESOLVED', branchDoesNotAccept.status);
        System.assertEquals(null, branchDoesNotAccept.destinationName);
    }

    @IsTest
    static void unknownCategoryAndConditionAreUnresolved() {
        ReturnEligibilityService.Result unknownCategory = evaluate(
            Date.today(), null, 'STANDARD', 'NEW_CODE', 'NEW', false, null, false
        );
        ReturnEligibilityService.Result unknownCondition = evaluate(
            Date.today(), null, 'STANDARD', 'FST', 'UNKNOWN', false, null, false
        );

        System.assertEquals('UNRESOLVED', unknownCategory.status);
        System.assertEquals('UNRESOLVED', unknownCondition.status);
    }

    @IsTest
    static void controllerUsesOrderItemShipDateInsteadOfOrderEffectiveDate() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Database.update(
            new OrderItem(Id = fixture.buyerLineIds[0], Ship_Date__c = Date.today().addDays(-31)),
            AccessLevel.SYSTEM_MODE
        );
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        List<ReturnRequestLineOption> options;

        System.runAs(testUser) {
            options = ReturnRequestController.getOrderLines(fixture.buyerOrderId);
        }

        System.assertEquals('INELIGIBLE', options[0].eligibilityStatus);
        System.assertEquals(Label.Return_Eligibility_Expired, options[0].eligibilityReason);
    }

    @IsTest
    static void controllerExposesOnlyConfirmedHazmatHomeBranchDestination() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        OrderItem sourceLine = [
            SELECT Product2Id
            FROM OrderItem
            WHERE Id = :fixture.buyerLineIds[0]
        ];
        Branch__c branch = new Branch__c(
            Name = 'Test Home Branch',
            Accepts_Hazmat_Dropoff__c = true
        );
        Database.insert(branch, AccessLevel.SYSTEM_MODE);
        Database.update(
            new Account(Id = fixture.buyerAccountId, Home_Branch__c = branch.Id),
            AccessLevel.SYSTEM_MODE
        );
        Database.update(
            new Product2(Id = sourceLine.Product2Id, Hazmat__c = true),
            AccessLevel.SYSTEM_MODE
        );
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        List<ReturnRequestLineOption> options;
        Id requestId;

        System.runAs(testUser) {
            options = ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            requestId = submitReturn(
                fixture.buyerOrderId,
                new List<Id>{ fixture.buyerLineIds[0] },
                feePreviewJson(
                    options,
                    'WRONG ITEM SHIPPED',
                    new Set<Id>{ fixture.buyerLineIds[0] }
                )
            );
        }

        System.assertEquals('ELIGIBLE', options[0].eligibilityStatus);
        System.assertEquals(Label.Return_Eligibility_Hazmat_Dropoff, options[0].returnMethod);
        System.assertEquals('Test Home Branch', options[0].destinationName);
        Return_Request_Line__c savedLine = [
            SELECT Return_Route_Code__c, Return_Route_Destination__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        System.assertEquals('HAZMAT_HOME_BRANCH_DROPOFF', savedLine.Return_Route_Code__c);
        System.assertEquals('Test Home Branch', savedLine.Return_Route_Destination__c);
    }

    @IsTest
    static void lineResultsAreEvaluatedIndependently() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        Database.update(
            new OrderItem(Id = fixture.buyerLineIds[1], Category_Code__c = 'CTL'),
            AccessLevel.SYSTEM_MODE
        );
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        List<ReturnRequestLineOption> options;

        System.runAs(testUser) {
            options = ReturnRequestController.getOrderLines(fixture.buyerOrderId);
        }

        System.assertEquals(2, options.size());
        System.assertEquals('ELIGIBLE', options[0].eligibilityStatus);
        System.assertEquals(true, options[0].eligibleForOrdinaryReturn);
        System.assertEquals('INELIGIBLE', options[1].eligibilityStatus);
        System.assertEquals(Label.Return_Eligibility_Nonreturnable, options[1].eligibilityReason);
    }

    @IsTest
    static void submitRevalidatesAndDoesNotPersistAStaleEligibleSelection() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean wasRejected = false;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> beforeSubmit =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            System.assertEquals('ELIGIBLE', beforeSubmit[0].eligibilityStatus);

            Database.update(
                new OrderItem(Id = fixture.buyerLineIds[0], Category_Code__c = 'SPO'),
                AccessLevel.SYSTEM_MODE
            );

            try {
                submitReturn(
                    fixture.buyerOrderId,
                    new List<Id>{ fixture.buyerLineIds[0] },
                    null
                );
            } catch (AuraHandledException error) {
                wasRejected = true;
                System.assert(error.getMessage().contains(Label.Return_Eligibility_Nonreturnable));
            }
        }

        System.assertEquals(true, wasRejected, 'Submit must apply fresh server-side eligibility.');
        System.assertEquals(0, [SELECT COUNT() FROM Return_Request__c]);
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

        expectRejected(Label.Return_Request_Order_Unavailable, null, fixture.buyerLineIds);
        expectRejected(Label.Return_Request_Invalid_Line_Error, fixture.buyerOrderId, new List<Id>{ null });
        expectRejected(Label.Return_Request_Select_Line_Error, fixture.buyerOrderId, null);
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

    private static ReturnEligibilityService.Result evaluate(
        Date shipDate,
        Date releaseShipDate,
        String orderType,
        String category,
        String condition,
        Boolean hazmat,
        String homeBranchName,
        Boolean branchAcceptsHazmat
    ) {
        return ReturnEligibilityService.evaluate(
            shipDate,
            releaseShipDate,
            orderType,
            category,
            condition,
            hazmat,
            homeBranchName,
            branchAcceptsHazmat
        );
    }

    private static String feePreviewJson(
        List<ReturnRequestLineOption> options,
        String reasonCode
    ) {
        return feePreviewJson(options, reasonCode, new Set<Id>());
    }

    private static String feePreviewJson(
        List<ReturnRequestLineOption> options,
        String reasonCode,
        Set<Id> selectedLineIds
    ) {
        List<Map<String, Object>> preview = new List<Map<String, Object>>();
        for (ReturnRequestLineOption option : options) {
            if (!selectedLineIds.isEmpty() && !selectedLineIds.contains(option.lineId)) {
                continue;
            }
            Boolean waivesFee = false;
            for (ReturnRequestReasonOption configuredReason : option.returnReasonOptions) {
                if (configuredReason.value == reasonCode && configuredReason.waivesFee == true) {
                    waivesFee = true;
                    break;
                }
            }
            preview.add(new Map<String, Object>{
                'lineId' => option.lineId,
                'quantity' => option.shippedQuantity,
                'unitReturnValue' => option.unitReturnValue,
                'reasonCode' => reasonCode,
                'feeRate' => waivesFee ? 0 : option.feeRate,
                'feeBasis' => option.feeBasis,
                'feeAmount' => waivesFee ? 0 : option.feeAmount,
                'feeOutcome' => waivesFee ? 'WAIVED' : option.feeOutcome
            });
        }
        return JSON.serialize(preview);
    }

    private static Id submitReturn(Id orderId, List<Id> sourceOrderItemIds, String feePreviewJson) {
        Map<Id, Map<String, Object>> previewByLine = new Map<Id, Map<String, Object>>();
        String previewJson = String.isBlank(feePreviewJson) ? '[]' : feePreviewJson;
        List<Object> previewRows = (List<Object>) JSON.deserializeUntyped(previewJson);
        for (Object previewValue : previewRows) {
            Map<String, Object> previewRow = (Map<String, Object>) previewValue;
            Id lineId = (Id) String.valueOf(previewRow.get('lineId'));
            previewByLine.put(lineId, previewRow);
        }

        Set<Id> sourceLineIds = new Set<Id>();
        if (sourceOrderItemIds != null) {
            sourceLineIds.addAll(sourceOrderItemIds);
        }
        Map<Id, OrderItem> sourceById = new Map<Id, OrderItem>();
        if (!sourceLineIds.isEmpty()) {
            sourceById = new Map<Id, OrderItem>([
                SELECT Id, Quantity, TotalPrice, Shipped_Quantity__c
                FROM OrderItem
                WHERE Id IN :sourceLineIds
                WITH SYSTEM_MODE
            ]);
        }

        List<Map<String, Object>> submittedLines = new List<Map<String, Object>>();
        if (sourceOrderItemIds != null) {
            for (Id sourceLineId : sourceOrderItemIds) {
                OrderItem sourceLine = sourceById.get(sourceLineId);
                Map<String, Object> preview = previewByLine.get(sourceLineId);
                Decimal requestedQuantity = preview != null && preview.containsKey('quantity')
                    ? (Decimal) preview.get('quantity')
                    : sourceLine == null ? null : sourceLine.Shipped_Quantity__c;
                Decimal unitValue = preview != null && preview.containsKey('unitReturnValue')
                    ? (Decimal) preview.get('unitReturnValue')
                    : sourceLine == null || sourceLine.Quantity == null || sourceLine.Quantity <= 0
                        ? null
                        : (sourceLine.TotalPrice / sourceLine.Quantity).setScale(8, RoundingMode.HALF_UP);
                Map<String, Object> submittedLine = new Map<String, Object>{
                    'lineId' => sourceLineId,
                    'quantity' => requestedQuantity,
                    'unitReturnValue' => unitValue,
                    'reasonCode' => preview == null ? null : preview.get('reasonCode'),
                    'feeRate' => preview == null ? null : preview.get('feeRate'),
                    'feeOutcome' => preview == null ? null : preview.get('feeOutcome')
                };
                submittedLines.add(submittedLine);
            }
        }
        String sequence = String.valueOf(submissionSequence++);
        while (sequence.length() < 12) {
            sequence = '0' + sequence;
        }
        String correlationId = '20000000-0000-4000-8000-' + sequence;
        return ReturnRequestController.submitReturnRequest(
            orderId,
            JSON.serialize(submittedLines),
            correlationId
        );
    }

    private static void setBuyerAccount(Id accountId) {
        assignEligibilityReadAccessToCurrentTestUser();
        ReturnRequestController.setBuyerAccountProvider(
            new StubBuyerAccountProvider(accountId)
        );
    }

    private static void assignEligibilityReadAccessToCurrentTestUser() {
        List<PermissionSet> buyerPermissionSets = [
            SELECT Id
            FROM PermissionSet
            WHERE Name = 'Return_Request_Buyer'
            LIMIT 1
        ];
        System.assertEquals(1, buyerPermissionSets.size(), 'The DP-2 buyer field grants must be in the validation set.');

        Database.insert(
            new PermissionSetAssignment(
                AssigneeId = UserInfo.getUserId(),
                PermissionSetId = buyerPermissionSets[0].Id
            ),
            AccessLevel.SYSTEM_MODE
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
            submitReturn(orderId, lineIds, null);
        } catch (AuraHandledException error) {
            wasRejected = true;
            System.assertEquals(expectedMessage, error.getMessage());
        }
        System.assert(wasRejected, 'The invalid return selection must be rejected.');
    }
}
