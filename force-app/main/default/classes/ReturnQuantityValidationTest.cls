@IsTest
private class ReturnQuantityValidationTest {
    private class StubBuyerAccountProvider implements ReturnRequestController.BuyerAccountProvider {
        private Id accountId;

        private StubBuyerAccountProvider(Id accountId) {
            this.accountId = accountId;
        }

        public Id getBuyerAccountId() {
            return accountId;
        }
    }

    private static Integer correlationSequence = 0;

    @IsTest
    static void persistsPartialQuantityAndTrustedSourceMapping() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Id requestId;
        List<Return_Request_Line__c> savedLines;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            System.assertEquals(false, JSON.serialize(options).contains('ERP-1001'),
                'The internal ERP mapping must not be serialized to buyer-facing line DTOs.');
            Map<Id, Decimal> requested = new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 };
            String payload = returnLinesJson(options, requested, null, true);
            ReturnRequestFeePreviewOption feePreview =
                ReturnRequestController.getReturnFeePreview(
                    fixture.buyerOrderId,
                    fixture.buyerLineIds[0],
                    1,
                    null
                );
            System.assertEquals(10, feePreview.feeBasis);
            System.assertEquals(1.50, feePreview.feeAmount);
            Test.startTest();
            requestId = ReturnRequestController.submitReturnRequest(
                fixture.buyerOrderId,
                payload,
                nextCorrelationId()
            );
            Test.stopTest();

            savedLines = [
                SELECT Source_Order_Item__c, Requested_Quantity__c, ERP_Line_Number__c,
                    Restocking_Fee_Basis__c, Restocking_Fee_Amount__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c = :requestId
                WITH SYSTEM_MODE
            ];
        }

        System.assertEquals(1, savedLines.size());
        System.assertEquals(fixture.buyerLineIds[0], savedLines[0].Source_Order_Item__c);
        System.assertEquals(1, savedLines[0].Requested_Quantity__c);
        System.assertEquals('ERP-1001', savedLines[0].ERP_Line_Number__c,
            'The server snapshots the source ERP line mapping and ignores the client-supplied value.');
        System.assertEquals(10, savedLines[0].Restocking_Fee_Basis__c,
            'The fee basis is proportional to the requested quantity, not the full order line.');
        System.assertEquals(1.50, savedLines[0].Restocking_Fee_Amount__c);

        Return_Request__c savedRequest = [
            SELECT Order__c, Status__c, Submission_Correlation_Id__c
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
        ];
        System.assertEquals(fixture.buyerOrderId, savedRequest.Order__c);
        System.assertEquals('Requested', savedRequest.Status__c);
        System.assertNotEquals(null, savedRequest.Submission_Correlation_Id__c);
    }

    @IsTest
    static void preservesTwoSameProductLinesWithIndependentQuantities() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        List<Return_Request_Line__c> savedLines;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            System.assertEquals(options[0].productName, options[1].productName);
            Map<Id, Decimal> requested = new Map<Id, Decimal>{
                fixture.buyerLineIds[0] => 1,
                fixture.buyerLineIds[1] => 0.5
            };
            Id requestId = ReturnRequestController.submitReturnRequest(
                fixture.buyerOrderId,
                returnLinesJson(options, requested, null, false),
                nextCorrelationId()
            );
            savedLines = [
                SELECT Source_Order_Item__c, Requested_Quantity__c, ERP_Line_Number__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c = :requestId
                WITH SYSTEM_MODE
            ];
        }

        System.assertEquals(2, savedLines.size());
        Map<Id, Decimal> quantityBySourceLine = new Map<Id, Decimal>();
        Map<Id, String> erpLineBySourceLine = new Map<Id, String>();
        for (Return_Request_Line__c savedLine : savedLines) {
            quantityBySourceLine.put(savedLine.Source_Order_Item__c, savedLine.Requested_Quantity__c);
            erpLineBySourceLine.put(savedLine.Source_Order_Item__c, savedLine.ERP_Line_Number__c);
        }
        System.assertEquals(1, quantityBySourceLine.get(fixture.buyerLineIds[0]));
        System.assertEquals(0.5, quantityBySourceLine.get(fixture.buyerLineIds[1]));
        System.assertEquals('ERP-1001', erpLineBySourceLine.get(fixture.buyerLineIds[0]));
        System.assertEquals('ERP-1002', erpLineBySourceLine.get(fixture.buyerLineIds[1]));
    }

    @IsTest
    static void rejectsZeroNegativeExcessAndExcessPrecisionWithoutCreatingRequests() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            for (Decimal invalidQuantity : new List<Decimal>{ 0, -1, 2.001, 1.0001 }) {
                Map<Id, Decimal> requested = new Map<Id, Decimal>{ fixture.buyerLineIds[0] => invalidQuantity };
                Boolean rejected = false;
                try {
                    ReturnRequestController.submitReturnRequest(
                        fixture.buyerOrderId,
                        returnLinesJson(options, requested, null, false),
                        nextCorrelationId()
                    );
                } catch (AuraHandledException error) {
                    rejected = true;
                    System.assertEquals(
                        String.format(
                            Label.Return_Request_Invalid_Quantity,
                            new List<String>{ options[0].orderItemNumber, String.valueOf(options[0].shippedQuantity) }
                        ),
                        error.getMessage()
                    );
                }
                System.assertEquals(true, rejected, 'Invalid quantity must be rejected: ' + invalidQuantity);
            }
        }
        System.assertEquals(0, [SELECT COUNT() FROM Return_Request__c]);
    }

    @IsTest
    static void idempotentRetryReturnsTheSamePendingRequest() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Id firstRequestId;
        Id retryRequestId;
        String correlationId = nextCorrelationId();

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            Map<Id, Decimal> requested = new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 };
            String payload = returnLinesJson(options, requested, null, false);
            firstRequestId = ReturnRequestController.submitReturnRequest(
                fixture.buyerOrderId,
                payload,
                correlationId
            );
            retryRequestId = ReturnRequestController.submitReturnRequest(
                fixture.buyerOrderId,
                payload,
                correlationId
            );
        }

        System.assertEquals(firstRequestId, retryRequestId);
        System.assertEquals(1, [SELECT COUNT() FROM Return_Request__c]);
        System.assertEquals(1, [SELECT COUNT() FROM Return_Request_Line__c]);
    }

    @IsTest
    static void pendingDuplicatePayloadReturnsCanonicalRequestAcrossCorrelationKeys() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Id firstRequestId;
        String firstCorrelationId = nextCorrelationId();
        String retryCorrelationId = nextCorrelationId();
        ReturnRequestSubmissionResult retryResult;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            String payload = returnLinesJson(
                options,
                new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 },
                null,
                false
            );
            firstRequestId = ReturnRequestController.submitReturnRequest(
                fixture.buyerOrderId,
                payload,
                firstCorrelationId
            );
            retryResult = ReturnRequestController.submitReturnRequestWithResult(
                fixture.buyerOrderId,
                payload,
                retryCorrelationId
            );
            Boolean aliasKeyConflictRejected = false;
            try {
                ReturnRequestController.submitReturnRequest(
                    fixture.buyerOrderId,
                    returnLinesJson(
                        options,
                        new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1.5 },
                        null,
                        false
                    ),
                    retryCorrelationId
                );
            } catch (AuraHandledException error) {
                aliasKeyConflictRejected = true;
                System.assertEquals(Label.Return_Request_Submission_Key_Conflict, error.getMessage());
            }
            System.assertEquals(true, aliasKeyConflictRejected,
                'A key already bound to this request must not be reused for a different payload.');
        }

        System.assertEquals(firstRequestId, retryResult.requestId,
            'A pending duplicate payload must be idempotent even if a second tab has a different correlation key.');
        System.assertEquals(firstCorrelationId, retryResult.submissionCorrelationId,
            'The retry receives the canonical correlation identity persisted on the existing request.');
        List<Return_Request_Submission_Key__c> registeredKeys = [
            SELECT Correlation_Key__c
            FROM Return_Request_Submission_Key__c
            WHERE Return_Request__c = :firstRequestId
            WITH SYSTEM_MODE
        ];
        Set<String> registeredKeyValues = new Set<String>();
        for (Return_Request_Submission_Key__c registeredKey : registeredKeys) {
            registeredKeyValues.add(registeredKey.Correlation_Key__c);
        }
        System.assertEquals(2, registeredKeys.size(),
            'The primary and secondary tab keys must both remain bound to the pending request.');
        System.assertEquals(true, registeredKeyValues.contains(firstCorrelationId));
        System.assertEquals(true, registeredKeyValues.contains(retryCorrelationId));
        System.assertEquals(1, [SELECT COUNT() FROM Return_Request__c]);
        System.assertEquals(1, [SELECT COUNT() FROM Return_Request_Line__c]);
    }

    @IsTest
    static void pendingFingerprintEnforcesAtomicUniqueness() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        String fingerprint = EncodingUtil.convertToHex(
            Crypto.generateDigest('SHA-256', Blob.valueOf('same pending payload'))
        ).toLowerCase();
        Database.insert(
            new Return_Request__c(
                Order__c = fixture.buyerOrderId,
                Status__c = 'Requested',
                Submission_Correlation_Id__c = nextCorrelationId(),
                Pending_Submission_Fingerprint__c = fingerprint
            ),
            AccessLevel.SYSTEM_MODE
        );

        Boolean duplicateRejected = false;
        try {
            Database.insert(
                new Return_Request__c(
                    Order__c = fixture.buyerOrderId,
                    Status__c = 'Requested',
                    Submission_Correlation_Id__c = nextCorrelationId(),
                    Pending_Submission_Fingerprint__c = fingerprint
                ),
                AccessLevel.SYSTEM_MODE
            );
        } catch (DmlException error) {
            duplicateRejected = true;
            System.assertEquals(
                String.valueOf(StatusCode.DUPLICATE_VALUE),
                String.valueOf(error.getDmlStatusCode(0))
            );
        }
        System.assertEquals(true, duplicateRejected,
            'The unique pending fingerprint must close the concurrent insert race.');
    }

    @IsTest
    static void rejectsCorrelationReuseForDifferentLineQuantityPayload() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        String correlationId = nextCorrelationId();
        Boolean quantityConflictRejected = false;
        Boolean reasonConflictRejected = false;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            ReturnRequestController.submitReturnRequest(
                fixture.buyerOrderId,
                returnLinesJson(options, new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 }, null, false),
                correlationId
            );
            try {
                ReturnRequestController.submitReturnRequest(
                    fixture.buyerOrderId,
                    returnLinesJson(options, new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1.5 }, null, false),
                    correlationId
                );
            } catch (AuraHandledException error) {
                quantityConflictRejected = true;
                System.assertEquals(Label.Return_Request_Submission_Key_Conflict, error.getMessage());
            }
            try {
                ReturnRequestController.submitReturnRequest(
                    fixture.buyerOrderId,
                    returnLinesJson(
                        options,
                        new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 },
                        options[0].returnReasonOptions[0].value,
                        false
                    ),
                    correlationId
                );
            } catch (AuraHandledException error) {
                reasonConflictRejected = true;
                System.assertEquals(Label.Return_Request_Submission_Key_Conflict, error.getMessage());
            }
        }

        System.assertEquals(true, quantityConflictRejected,
            'Reusing a correlation key with a different quantity must be rejected.');
        System.assertEquals(true, reasonConflictRejected,
            'Reusing a correlation key with a different reason must be rejected.');
        System.assertEquals(1, [SELECT COUNT() FROM Return_Request__c]);
        System.assertEquals(1, [SELECT COUNT() FROM Return_Request_Line__c]);
    }

    @IsTest
    static void doesNotDeductEarlierReturnUntilCumulativePolicyIsApproved() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        String priorCorrelationId = nextCorrelationId();
        String newCorrelationId = nextCorrelationId();
        Id newRequestId;

        System.runAs(testUser) {
            OrderItem sourceLine = [
                SELECT Id, ERP_Line_Number__c
                FROM OrderItem
                WHERE Id = :fixture.buyerLineIds[0]
                WITH SYSTEM_MODE
            ];
            Return_Request__c earlierRequest = new Return_Request__c(
                Order__c = fixture.buyerOrderId,
                Status__c = 'Requested',
                Submission_Correlation_Id__c = priorCorrelationId
            );
            Database.insert(earlierRequest, AccessLevel.SYSTEM_MODE);
            Database.insert(
                new Return_Request_Line__c(
                    Return_Request__c = earlierRequest.Id,
                    Source_Order_Item__c = sourceLine.Id,
                    Requested_Quantity__c = 1,
                    ERP_Line_Number__c = sourceLine.ERP_Line_Number__c
                ),
                AccessLevel.SYSTEM_MODE
            );

            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            newRequestId = ReturnRequestController.submitReturnRequest(
                fixture.buyerOrderId,
                returnLinesJson(options, new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1.5 }, null, false),
                newCorrelationId
            );
        }

        System.assertNotEquals(null, newRequestId);
        System.assertEquals(2, [SELECT COUNT() FROM Return_Request__c]);
        Decimal totalRequestedQuantity = 0;
        for (Return_Request_Line__c savedLine : [
            SELECT Requested_Quantity__c
            FROM Return_Request_Line__c
            WITH SYSTEM_MODE
        ]) {
            totalRequestedQuantity += savedLine.Requested_Quantity__c;
        }
        System.assertEquals(Decimal.valueOf('2.5'), totalRequestedQuantity);
    }

    @IsTest
    static void rejectsSubmissionWithoutAuthoritativeErpLineMapping() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean rejected = false;

        System.runAs(testUser) {
            Database.update(
                new OrderItem(Id = fixture.buyerLineIds[0], ERP_Line_Number__c = null),
                AccessLevel.SYSTEM_MODE
            );
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            System.assertEquals(false, options[0].eligibleForOrdinaryReturn);
            System.assertEquals(false, options[0].sourceDataAvailable);
            System.assertEquals(Label.Return_Request_Line_Mapping_Unavailable, options[0].sourceDataMessage);
            System.assertEquals('ELIGIBLE', options[0].eligibilityStatus,
                'Missing ERP mapping must not overwrite the actual return-eligibility outcome.');
            System.assertNotEquals(Label.Return_Request_Line_Mapping_Unavailable, options[0].eligibilityReason,
                'Submission-data readiness must be reported separately from eligibility.');
            try {
                ReturnRequestController.submitReturnRequest(
                    fixture.buyerOrderId,
                    returnLinesJson(
                        options,
                        new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 },
                        null,
                        false
                    ),
                    nextCorrelationId()
                );
            } catch (AuraHandledException error) {
                rejected = true;
                System.assertEquals(Label.Return_Request_Line_Mapping_Unavailable, error.getMessage());
            }
        }

        System.assertEquals(true, rejected);
        System.assertEquals(0, [SELECT COUNT() FROM Return_Request__c]);
    }

    @IsTest
    static void missingShippedQuantityPreservesEligibilityAndBlocksSubmission() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean rejected = false;

        System.runAs(testUser) {
            Database.update(
                new OrderItem(Id = fixture.buyerLineIds[0], Shipped_Quantity__c = null),
                AccessLevel.SYSTEM_MODE
            );
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            System.assertEquals('ELIGIBLE', options[0].eligibilityStatus,
                'Missing shipped data must not mask the actual eligibility result.');
            System.assertEquals(false, options[0].sourceDataAvailable);
            System.assertEquals(
                Label.Return_Request_Shipped_Quantity_Unavailable,
                options[0].sourceDataMessage
            );
            System.assertEquals(false, options[0].eligibleForOrdinaryReturn);
            try {
                ReturnRequestController.submitReturnRequest(
                    fixture.buyerOrderId,
                    returnLinesJson(
                        options,
                        new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 },
                        null,
                        false
                    ),
                    nextCorrelationId()
                );
            } catch (AuraHandledException error) {
                rejected = true;
                System.assertEquals(Label.Return_Request_Shipped_Quantity_Unavailable, error.getMessage());
            }
        }

        System.assertEquals(true, rejected);
        System.assertEquals(0, [SELECT COUNT() FROM Return_Request__c]);
    }

    @IsTest
    static void rejectsChangedUnitValueSinceFeePreview() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        setBuyerAccount(fixture.buyerAccountId);
        User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Boolean rejected = false;

        System.runAs(testUser) {
            List<ReturnRequestLineOption> options =
                ReturnRequestController.getOrderLines(fixture.buyerOrderId);
            String stalePreview = returnLinesJson(
                options,
                new Map<Id, Decimal>{ fixture.buyerLineIds[0] => 1 },
                null,
                false
            );
            Database.update(
                new OrderItem(Id = fixture.buyerLineIds[0], UnitPrice = 12),
                AccessLevel.SYSTEM_MODE
            );
            try {
                ReturnRequestController.submitReturnRequest(
                    fixture.buyerOrderId,
                    stalePreview,
                    nextCorrelationId()
                );
            } catch (AuraHandledException error) {
                rejected = true;
                System.assertEquals(Label.Return_Fee_Preview_Changed, error.getMessage());
            }
        }

        System.assertEquals(true, rejected);
        System.assertEquals(0, [SELECT COUNT() FROM Return_Request__c]);
    }

    private static String returnLinesJson(
        List<ReturnRequestLineOption> options,
        Map<Id, Decimal> requestedQuantities,
        String reasonCode,
        Boolean spoofSourceFields
    ) {
        List<Map<String, Object>> payload = new List<Map<String, Object>>();
        for (ReturnRequestLineOption option : options) {
            if (!requestedQuantities.containsKey(option.lineId)) {
                continue;
            }
            Boolean waived = false;
            if (!String.isBlank(reasonCode)) {
                for (ReturnRequestReasonOption configuredReason : option.returnReasonOptions) {
                    if (configuredReason.value == reasonCode && configuredReason.waivesFee == true) {
                        waived = true;
                        break;
                    }
                }
            }
            Map<String, Object> row = new Map<String, Object>{
                'lineId' => option.lineId,
                'quantity' => requestedQuantities.get(option.lineId),
                'unitReturnValue' => option.unitReturnValue,
                'reasonCode' => reasonCode,
                'feeRate' => waived ? 0 : option.feeRate,
                'feeOutcome' => waived ? 'WAIVED' : option.feeOutcome
            };
            if (spoofSourceFields) {
                row.put('shippedQuantity', 999);
                row.put('erpLineNumber', 'CLIENT-SUPPLIED-ERP-LINE');
            }
            payload.add(row);
        }
        return JSON.serialize(payload);
    }

    private static String nextCorrelationId() {
        String sequence = String.valueOf(correlationSequence++);
        while (sequence.length() < 12) {
            sequence = '0' + sequence;
        }
        return '10000000-0000-4000-8000-' + sequence;
    }

    private static void setBuyerAccount(Id accountId) {
        List<PermissionSet> buyerPermissionSets = [
            SELECT Id
            FROM PermissionSet
            WHERE Name = 'Return_Request_Buyer'
            LIMIT 1
        ];
        System.assertEquals(1, buyerPermissionSets.size());
        Database.insert(
            new PermissionSetAssignment(
                AssigneeId = UserInfo.getUserId(),
                PermissionSetId = buyerPermissionSets[0].Id
            ),
            AccessLevel.SYSTEM_MODE
        );
        ReturnRequestController.setBuyerAccountProvider(new StubBuyerAccountProvider(accountId));
    }
}
