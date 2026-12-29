public with sharing class ReturnRequestController {
    public interface BuyerAccountProvider {
        Id getBuyerAccountId();
    }

    private class CurrentUserBuyerAccountProvider implements BuyerAccountProvider {
        public Id getBuyerAccountId() {
            List<User> currentUsers = [
                SELECT ContactId
                FROM User
                WHERE Id = :UserInfo.getUserId()
                LIMIT 1
            ];
            List<SObject> readableUsers = Security.stripInaccessible(
                AccessType.READABLE,
                currentUsers,
                false
            ).getRecords();
            if (readableUsers.isEmpty()) {
                return null;
            }

            User currentUser = (User) readableUsers[0];
            if (currentUser.ContactId == null) {
                return null;
            }

            List<Contact> contacts = [
                SELECT AccountId
                FROM Contact
                WHERE Id = :currentUser.ContactId
                LIMIT 1
            ];
            List<SObject> readableContacts = Security.stripInaccessible(
                AccessType.READABLE,
                contacts,
                false
            ).getRecords();
            if (readableContacts.isEmpty()) {
                return null;
            }

            return accountIdFromContact(currentUser, (Contact) readableContacts[0]);
        }
    }

    @TestVisible
    private static BuyerAccountProvider buyerAccountProvider = new CurrentUserBuyerAccountProvider();

    @AuraEnabled
    public static List<ReturnRequestLineOption> getOrderLines(Id orderId) {
        assertBuyerCanAccessOrder(orderId);
        List<ReturnRequestLineOption> options = new List<ReturnRequestLineOption>();
        try {
            List<ReturnRequestReasonOption> reasonOptions = getReturnRequestReasonOptions();
            List<OrderItem> orderLines = [
                SELECT Id, OrderId, OrderItemNumber, Product2.Name, Product2.Hazmat__c, Quantity, TotalPrice,
                    Shipped_Quantity__c,
                    Ship_Date__c, Release_Ship_Date__c, Category_Code__c, Return_Condition__c,
                    Order.Return_Order_Type__c, Order.Account.Home_Branch__c,
                    Order.Account.Home_Branch__r.Name,
                    Order.Account.Home_Branch__r.Accepts_Hazmat_Dropoff__c,
                    Order.Account.Restocking_Fee_Pct__c, Order.Account.Restocking_Fee_Source_Status__c,
                    Order.Account.Restocking_Fee_Source_Last_Synced_At__c
                FROM OrderItem
                WHERE OrderId = :orderId
                WITH USER_MODE
                ORDER BY OrderItemNumber
            ];
            Map<Id, String> erpLineBySourceId = readErpLineMappings(
                new Map<Id, OrderItem>(orderLines).keySet(),
                orderId
            );
            for (OrderItem item : orderLines) {
                options.add(toOrderLineOption(item, reasonOptions, erpLineBySourceId.get(item.Id)));
            }
        } catch (Exception error) {
            throw handled(Label.Return_Request_Load_Error);
        }
        return options;
    }

    @AuraEnabled
    public static ReturnRequestFeePreviewOption getReturnFeePreview(
        Id orderId,
        Id sourceOrderItemId,
        Decimal requestedQuantity,
        String reasonCode
    ) {
        assertBuyerCanAccessOrder(orderId);
        if (sourceOrderItemId == null) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }

        List<OrderItem> sourceLines;
        try {
            sourceLines = [
                SELECT Id, OrderId, OrderItemNumber, Product2.Name, Product2.Hazmat__c, Quantity, TotalPrice,
                    Shipped_Quantity__c,
                    Ship_Date__c, Release_Ship_Date__c, Category_Code__c, Return_Condition__c,
                    Order.Return_Order_Type__c, Order.Account.Home_Branch__r.Name,
                    Order.Account.Home_Branch__r.Accepts_Hazmat_Dropoff__c,
                    Order.Account.Restocking_Fee_Pct__c, Order.Account.Restocking_Fee_Source_Status__c,
                    Order.Account.Restocking_Fee_Source_Last_Synced_At__c
                FROM OrderItem
                WHERE Id = :sourceOrderItemId
                    AND OrderId = :orderId
                WITH USER_MODE
                LIMIT 1
            ];
        } catch (Exception error) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }
        if (sourceLines.isEmpty()) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }

        OrderItem sourceLine = sourceLines[0];
        validateRequestedQuantity(sourceLine, requestedQuantity);
        String erpLineNumber = readErpLineMappings(new Set<Id>{ sourceLine.Id }, orderId).get(sourceLine.Id);
        if (String.isBlank(erpLineNumber)) {
            throw handled(Label.Return_Request_Line_Mapping_Unavailable);
        }
        ReturnEligibilityService.Result evaluation = evaluateLine(sourceLine);
        if (evaluation.eligibleForOrdinaryReturn != true) {
            throw handled(String.format(
                Label.Return_Request_Revalidation_Error,
                new List<String>{ sourceLine.OrderItemNumber, evaluation.reason }
            ));
        }
        if (!String.isBlank(reasonCode) && !ReturnFeeService.isKnownReason(reasonCode)) {
            throw handled(Label.Return_Fee_Invalid_Reason);
        }

        ReturnFeeService.FeeResult fee = calculateFee(
            sourceLine,
            reasonCode,
            requestedQuantity,
            false,
            Datetime.now()
        );
        ReturnRequestFeePreviewOption preview = new ReturnRequestFeePreviewOption();
        preview.feeRate = fee.feeRate;
        preview.feeBasis = fee.feeBasis;
        preview.feeAmount = fee.feeAmount;
        preview.feeOutcome = fee.feeOutcome;
        preview.feeOutcomeLabel = fee.feeOutcomeLabel;
        preview.feeResolved = fee.feeResolved;
        preview.unitReturnValue = unitReturnValue(sourceLine);
        return preview;
    }

    @AuraEnabled
    public static Id submitReturnRequest(Id orderId, String returnLinesJson, String submissionCorrelationId) {
        return submitReturnRequestInternal(orderId, returnLinesJson, submissionCorrelationId).requestId;
    }

    @AuraEnabled
    public static ReturnRequestSubmissionResult submitReturnRequestWithResult(
        Id orderId,
        String returnLinesJson,
        String submissionCorrelationId
    ) {
        return submitReturnRequestInternal(orderId, returnLinesJson, submissionCorrelationId);
    }

    private static ReturnRequestSubmissionResult submitReturnRequestInternal(
        Id orderId,
        String returnLinesJson,
        String submissionCorrelationId
    ) {
        assertBuyerCanAccessOrder(orderId);
        Map<Id, Map<String, Object>> submittedByLine = parseSubmittedReturnLines(returnLinesJson);
        if (submittedByLine.isEmpty()) {
            throw handled(Label.Return_Request_Select_Line_Error);
        }
        if (!isValidCorrelationId(submissionCorrelationId)) {
            throw handled(Label.Return_Request_Submission_Key_Unavailable);
        }

        // This system-mode lookup returns only identity/order/status and saved line keys/quantities.
        // The buyer's order access was verified above; a match is returned only for that same order and payload.
        Return_Request__c priorRequest = ReturnRequestIdempotencyStore.findByCorrelationKey(
            submissionCorrelationId
        );
        if (priorRequest != null) {
            if (priorRequest.Order__c == orderId
                && ReturnRequestIdempotencyStore.savedRequestMatches(priorRequest.Id, submittedByLine)) {
                if (priorRequest.Status__c == 'Requested') {
                    return submissionResult(priorRequest.Id, priorRequest.Submission_Correlation_Id__c);
                }
                throw handled(Label.Return_Request_Submission_Key_Completed);
            }
            throw handled(Label.Return_Request_Submission_Key_Conflict);
        }

        Set<Id> selectedLineIds = submittedByLine.keySet();
        List<OrderItem> selectedLines;
        try {
            selectedLines = [
                SELECT Id, OrderId, OrderItemNumber, Product2.Name, Product2.Hazmat__c, Quantity, TotalPrice,
                    Shipped_Quantity__c,
                    Ship_Date__c, Release_Ship_Date__c, Category_Code__c, Return_Condition__c,
                    Order.Return_Order_Type__c, Order.Account.Home_Branch__c,
                    Order.Account.Home_Branch__r.Name,
                    Order.Account.Home_Branch__r.Accepts_Hazmat_Dropoff__c,
                    Order.Account.Restocking_Fee_Pct__c, Order.Account.Restocking_Fee_Source_Status__c,
                    Order.Account.Restocking_Fee_Source_Last_Synced_At__c
                FROM OrderItem
                WHERE Id IN :selectedLineIds
                    AND OrderId = :orderId
                WITH USER_MODE
            ];
        } catch (Exception error) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }
        if (selectedLines.size() != selectedLineIds.size()) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }
        Map<Id, String> erpLineBySourceId = readErpLineMappings(selectedLineIds, orderId);

        Map<Id, ReturnFeeService.FeeResult> feeByLine = new Map<Id, ReturnFeeService.FeeResult>();
        Map<Id, ReturnEligibilityService.Result> routeByLine =
            new Map<Id, ReturnEligibilityService.Result>();
        Datetime submissionCalculatedAt = Datetime.now();
        for (OrderItem selectedLine : selectedLines) {
            Decimal requestedQuantity;
            try {
                requestedQuantity = decimalValue(submittedByLine.get(selectedLine.Id).get('quantity'));
            } catch (Exception malformedQuantity) {
                throw invalidQuantityError(selectedLine);
            }
            validateRequestedQuantity(selectedLine, requestedQuantity);
            if (String.isBlank(erpLineBySourceId.get(selectedLine.Id))) {
                throw handled(Label.Return_Request_Line_Mapping_Unavailable);
            }

            ReturnEligibilityService.Result evaluation = evaluateLine(selectedLine);
            if (evaluation.eligibleForOrdinaryReturn != true) {
                throw handled(String.format(
                    Label.Return_Request_Revalidation_Error,
                    new List<String>{ selectedLine.OrderItemNumber, evaluation.reason }
                ));
            }
            routeByLine.put(selectedLine.Id, evaluation);

            Map<String, Object> preview = submittedByLine.get(selectedLine.Id);
            String reasonCode = stringValue(preview.get('reasonCode'));
            if (!String.isBlank(reasonCode) && !ReturnFeeService.isKnownReason(reasonCode)) {
                throw handled(Label.Return_Fee_Invalid_Reason);
            }
            ReturnFeeService.FeeResult fee = calculateFee(
                selectedLine,
                reasonCode,
                requestedQuantity,
                false,
                submissionCalculatedAt
            );
            if (!matchesPreview(fee, preview, reasonCode, requestedQuantity, unitReturnValue(selectedLine))) {
                throw handled(Label.Return_Fee_Preview_Changed);
            }
            feeByLine.put(selectedLine.Id, fee);
        }

        String pendingFingerprint = buildPendingSubmissionFingerprint(orderId, submittedByLine, selectedLines);
        Return_Request__c existingFingerprintRequest =
            ReturnRequestIdempotencyStore.findPendingByFingerprint(pendingFingerprint);
        if (existingFingerprintRequest != null) {
            if (existingFingerprintRequest.Order__c == orderId
                && existingFingerprintRequest.Status__c == 'Requested'
                && ReturnRequestIdempotencyStore.savedRequestMatches(
                    existingFingerprintRequest.Id,
                    submittedByLine
                )) {
                if (!ReturnRequestIdempotencyStore.bindCorrelationKey(
                    existingFingerprintRequest.Id,
                    submissionCorrelationId
                )) {
                    throw handled(Label.Return_Request_Submission_Key_Conflict);
                }
                return submissionResult(
                    existingFingerprintRequest.Id,
                    existingFingerprintRequest.Submission_Correlation_Id__c
                );
            }
            throw handled(Label.Return_Request_Submission_Key_Conflict);
        }

        Decimal requestedValue = 0;
        for (OrderItem selectedLine : selectedLines) {
            Decimal requestedQuantity = decimalValue(submittedByLine.get(selectedLine.Id).get('quantity'));
            Decimal lineUnitValue = unitReturnValue(selectedLine);
            if (lineUnitValue == null || lineUnitValue < 0) {
                throw handled(Label.Return_Request_Invalid_Line_Error);
            }
            requestedValue += lineUnitValue * requestedQuantity;
        }
        requestedValue = requestedValue.setScale(2, RoundingMode.HALF_UP);
        Datetime requestedAt = Datetime.now();
        Return_Request__c request = new Return_Request__c(
            Order__c = orderId,
            Buyer_Contact__c = currentBuyerContactId(resolveBuyerAccountId()),
            Status__c = 'Requested',
            Approval_Status__c = ReturnRequestApprovalService.initialApprovalStatus(requestedValue),
            Approval_Requested_Value__c = requestedValue,
            Current_Status_Effective_At__c = requestedAt,
            Current_Status_Source__c = 'DP1',
            Current_Status_Source_Reference__c = submissionCorrelationId,
            Branch_Notification_Status__c = 'Pending',
            Submission_Correlation_Id__c = submissionCorrelationId,
            Pending_Submission_Fingerprint__c = pendingFingerprint
        );
        Savepoint transactionStart = Database.setSavepoint();
        try {
            // S1-STANDARD-EXCEPTION security.user-mode-dml: buyers receive class access only, not direct CRUD on tracking objects. Inserts occur only after order, source-line, quantity, eligibility and fee checks.
            Database.insert(request, AccessLevel.SYSTEM_MODE);
            if (!ReturnRequestIdempotencyStore.bindCorrelationKey(request.Id, submissionCorrelationId)) {
                throw handled(Label.Return_Request_Submission_Key_Conflict);
            }
            List<Return_Request_Line__c> requestLines = new List<Return_Request_Line__c>();
            for (OrderItem selectedLine : selectedLines) {
                ReturnFeeService.FeeResult fee = feeByLine.get(selectedLine.Id);
                ReturnEligibilityService.Result route = routeByLine.get(selectedLine.Id);
                requestLines.add(new Return_Request_Line__c(
                    Return_Request__c = request.Id,
                    Source_Order_Item__c = selectedLine.Id,
                    Requested_Quantity__c = decimalValue(submittedByLine.get(selectedLine.Id).get('quantity')),
                    ERP_Line_Number__c = erpLineBySourceId.get(selectedLine.Id),
                    Return_Route_Code__c = route.routeCode,
                    Return_Route_Destination__c = route.destinationName,
                    Return_Route_Branch__c = route.routeCode == 'HAZMAT_HOME_BRANCH_DROPOFF'
                        ? selectedLine.Order.Account.Home_Branch__c
                        : null,
                    Reason_Code__c = fee.reasonCode,
                    Restocking_Fee_Rate__c = fee.feeRate,
                    Restocking_Fee_Basis__c = fee.feeBasis,
                    Restocking_Fee_Amount__c = fee.feeAmount,
                    Restocking_Fee_Outcome__c = fee.feeOutcome,
                    Restocking_Fee_Calculated_At__c = fee.calculatedAt
                ));
            }
            Database.insert(requestLines, AccessLevel.SYSTEM_MODE);
            ReturnRequestStatusHistoryService.recordTransition(
                request.Id,
                null,
                'Requested',
                'DP1',
                submissionCorrelationId,
                requestedAt
            );
        } catch (AuraHandledException error) {
            Database.rollback(transactionStart);
            throw error;
        } catch (DmlException error) {
            Database.rollback(transactionStart);
            if (error.getNumDml() > 0 && String.valueOf(error.getDmlStatusCode(0)) == 'DUPLICATE_VALUE') {
                Return_Request__c concurrentRequest =
                    ReturnRequestIdempotencyStore.findByCorrelationKey(submissionCorrelationId);
                if (concurrentRequest != null && concurrentRequest.Order__c == orderId
                    && ReturnRequestIdempotencyStore.savedRequestMatches(
                        concurrentRequest.Id,
                        submittedByLine
                    )) {
                    if (concurrentRequest.Status__c == 'Requested') {
                        return submissionResult(
                            concurrentRequest.Id,
                            concurrentRequest.Submission_Correlation_Id__c
                        );
                    }
                    throw handled(Label.Return_Request_Submission_Key_Completed);
                }

                Return_Request__c concurrentFingerprintRequest =
                    ReturnRequestIdempotencyStore.findPendingByFingerprint(pendingFingerprint);
                if (concurrentFingerprintRequest != null
                    && concurrentFingerprintRequest.Order__c == orderId
                    && concurrentFingerprintRequest.Status__c == 'Requested'
                    && ReturnRequestIdempotencyStore.savedRequestMatches(
                        concurrentFingerprintRequest.Id,
                        submittedByLine
                    )) {
                    if (!ReturnRequestIdempotencyStore.bindCorrelationKey(
                        concurrentFingerprintRequest.Id,
                        submissionCorrelationId
                    )) {
                        throw handled(Label.Return_Request_Submission_Key_Conflict);
                    }
                    return submissionResult(
                        concurrentFingerprintRequest.Id,
                        concurrentFingerprintRequest.Submission_Correlation_Id__c
                    );
                }
                throw handled(Label.Return_Request_Submission_Key_Conflict);
            }
            throw handled(Label.Return_Request_Submit_Error);
        } catch (Exception error) {
            Database.rollback(transactionStart);
            throw handled(Label.Return_Request_Submit_Error);
        }
        return submissionResult(request.Id, submissionCorrelationId);
    }

    private static ReturnFeeService.FeeResult calculateFee(
        OrderItem item,
        String reasonCode,
        Boolean warrantyRouted,
        Datetime calculationTime
    ) {
        return calculateFee(item, reasonCode, item == null ? null : item.Quantity, warrantyRouted, calculationTime);
    }

    private static ReturnFeeService.FeeResult calculateFee(
        OrderItem item,
        String reasonCode,
        Decimal requestedQuantity,
        Boolean warrantyRouted,
        Datetime calculationTime
    ) {
        Account accountValue = item.Order == null ? null : item.Order.Account;
        Decimal returnAmount;
        if (item.Quantity != null && item.Quantity > 0 && item.TotalPrice != null && requestedQuantity != null) {
            returnAmount = unitReturnValue(item) * requestedQuantity;
        }
        return ReturnFeeService.calculate(
            accountValue == null ? null : accountValue.Restocking_Fee_Pct__c,
            accountValue == null ? null : accountValue.Restocking_Fee_Source_Status__c,
            accountValue == null ? null : accountValue.Restocking_Fee_Source_Last_Synced_At__c,
            returnAmount,
            reasonCode,
            warrantyRouted,
            calculationTime
        );
    }

    private static Decimal unitReturnValue(OrderItem item) {
        if (item == null || item.Quantity == null || item.Quantity <= 0 || item.TotalPrice == null) {
            return null;
        }
        return (item.TotalPrice / item.Quantity).setScale(8, RoundingMode.HALF_UP);
    }

    private static Map<Id, Map<String, Object>> parseSubmittedReturnLines(String returnLinesJson) {
        Map<Id, Map<String, Object>> result = new Map<Id, Map<String, Object>>();
        if (String.isBlank(returnLinesJson)) {
            throw handled(Label.Return_Request_Select_Line_Error);
        }
        try {
            List<Object> entries = (List<Object>) JSON.deserializeUntyped(returnLinesJson);
            for (Object entryValue : entries) {
                Map<String, Object> entry = (Map<String, Object>) entryValue;
                Id lineId = (Id) stringValue(entry.get('lineId'));
                if (lineId == null) {
                    throw handled(Label.Return_Request_Invalid_Line_Error);
                }
                if (result.containsKey(lineId)) {
                    throw handled(Label.Return_Request_Duplicate_Line_Error);
                }
                result.put(lineId, entry);
            }
        } catch (AuraHandledException handledError) {
            throw handledError;
        } catch (Exception parseError) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }
        return result;
    }

    private static void validateRequestedQuantity(OrderItem sourceLine, Decimal requestedQuantity) {
        if (sourceLine.Shipped_Quantity__c == null || sourceLine.Shipped_Quantity__c <= 0) {
            throw handled(Label.Return_Request_Shipped_Quantity_Unavailable);
        }
        if (requestedQuantity == null || requestedQuantity <= 0 || requestedQuantity > sourceLine.Shipped_Quantity__c) {
            throw invalidQuantityError(sourceLine);
        }
        try {
            requestedQuantity.setScale(3, RoundingMode.UNNECESSARY);
        } catch (Exception excessPrecision) {
            throw invalidQuantityError(sourceLine);
        }
    }

    private static AuraHandledException invalidQuantityError(OrderItem sourceLine) {
        return handled(String.format(
            Label.Return_Request_Invalid_Quantity,
            new List<String>{ sourceLine.OrderItemNumber, String.valueOf(sourceLine.Shipped_Quantity__c) }
        ));
    }

    private static Boolean isValidCorrelationId(String correlationId) {
        if (String.isBlank(correlationId) || correlationId.length() != 36) {
            return false;
        }
        Pattern correlationPattern = Pattern.compile(
            '^[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}$'
        );
        return correlationPattern.matcher(correlationId).matches();
    }

    private static String buildPendingSubmissionFingerprint(
        Id orderId,
        Map<Id, Map<String, Object>> submittedByLine,
        List<OrderItem> selectedLines
    ) {
        List<String> lineParts = new List<String>();
        for (OrderItem selectedLine : selectedLines) {
            Map<String, Object> submittedLine = submittedByLine.get(selectedLine.Id);
            Decimal requestedQuantity = decimalValue(submittedLine.get('quantity')).setScale(3);
            String reasonCode = normalizeCode(stringValue(submittedLine.get('reasonCode')));
            lineParts.add(JSON.serialize(new List<String>{
                String.valueOf(selectedLine.Id),
                String.valueOf(requestedQuantity),
                reasonCode == null ? '' : reasonCode
            }));
        }
        lineParts.sort();
        String canonicalPayload = String.valueOf(orderId) + '\n' + String.join(lineParts, '\n');
        return EncodingUtil.convertToHex(
            Crypto.generateDigest('SHA-256', Blob.valueOf(canonicalPayload))
        ).toLowerCase();
    }

    private static ReturnRequestSubmissionResult submissionResult(Id requestId, String correlationId) {
        ReturnRequestSubmissionResult result = new ReturnRequestSubmissionResult();
        result.requestId = requestId;
        result.submissionCorrelationId = correlationId;
        return result;
    }

    private static Map<Id, Map<String, Object>> parseFeePreview(String feePreviewJson) {
        Map<Id, Map<String, Object>> result = new Map<Id, Map<String, Object>>();
        if (String.isBlank(feePreviewJson)) {
            return result;
        }
        try {
            List<Object> entries = (List<Object>) JSON.deserializeUntyped(feePreviewJson);
            for (Object entryValue : entries) {
                Map<String, Object> entry = (Map<String, Object>) entryValue;
                Id lineId = (Id) stringValue(entry.get('lineId'));
                if (lineId == null || result.containsKey(lineId)) {
                    throw handled(Label.Return_Fee_Preview_Changed);
                }
                result.put(lineId, entry);
            }
        } catch (AuraHandledException handledError) {
            throw handledError;
        } catch (Exception parseError) {
            throw handled(Label.Return_Fee_Preview_Changed);
        }
        return result;
    }

    private static Boolean matchesPreview(
        ReturnFeeService.FeeResult currentFee,
        Map<String, Object> preview,
        String reasonCode,
        Decimal requestedQuantity,
        Decimal currentUnitReturnValue
    ) {
        if (preview == null
            || normalizeCode(stringValue(preview.get('reasonCode'))) != normalizeCode(reasonCode)
            || stringValue(preview.get('feeOutcome')) != currentFee.feeOutcome) {
            return false;
        }
        try {
            return sameDecimal(decimalValue(preview.get('quantity')), requestedQuantity)
                && sameDecimal(decimalValue(preview.get('unitReturnValue')), currentUnitReturnValue)
                && sameDecimal(decimalValue(preview.get('feeRate')), currentFee.feeRate);
        } catch (Exception malformedPreview) {
            return false;
        }
    }

    private static Decimal decimalValue(Object value) {
        return value == null ? null : Decimal.valueOf(String.valueOf(value));
    }

    private static String stringValue(Object value) {
        return value == null ? null : String.valueOf(value);
    }

    private static String normalizeCode(String value) {
        return String.isBlank(value) ? null : value.trim().toUpperCase();
    }

    private static Boolean sameDecimal(Decimal leftValue, Decimal rightValue) {
        return leftValue == rightValue;
    }

    @TestVisible
    private static void setBuyerAccountProvider(BuyerAccountProvider provider) {
        buyerAccountProvider = provider == null ? new CurrentUserBuyerAccountProvider() : provider;
    }

    @TestVisible
    private static Id resolveBuyerAccountId() {
        return buyerAccountProvider.getBuyerAccountId();
    }

    private static Id currentBuyerContactId(Id expectedAccountId) {
        if (expectedAccountId == null) {
            return null;
        }
        try {
            User currentUser = [
                SELECT ContactId
                FROM User
                WHERE Id = :UserInfo.getUserId()
                LIMIT 1
            ];
            if (currentUser.ContactId == null) {
                return null;
            }
            List<Contact> contacts = [
                SELECT Id, AccountId
                FROM Contact
                WHERE Id = :currentUser.ContactId
                WITH USER_MODE
                LIMIT 1
            ];
            return !contacts.isEmpty() && contacts[0].AccountId == expectedAccountId
                ? contacts[0].Id
                : null;
        } catch (Exception unavailableContact) {
            return null;
        }
    }

    @TestVisible
    private static Id accountIdFromContact(User currentUser, Contact currentContact) {
        if (currentUser == null || currentUser.ContactId == null || currentContact == null
            || currentContact.Id != currentUser.ContactId) {
            return null;
        }
        return currentContact.AccountId;
    }

    private static Map<Id, String> readErpLineMappings(Set<Id> sourceLineIds, Id orderId) {
        Map<Id, String> erpLineBySourceId = new Map<Id, String>();
        if (sourceLineIds == null || sourceLineIds.isEmpty() || orderId == null) {
            return erpLineBySourceId;
        }
        for (OrderItem sourceLine : [
            SELECT Id, ERP_Line_Number__c
            FROM OrderItem
            WHERE Id IN :sourceLineIds
                AND OrderId = :orderId
            WITH SYSTEM_MODE
        ]) {
            erpLineBySourceId.put(sourceLine.Id, sourceLine.ERP_Line_Number__c);
        }
        return erpLineBySourceId;
    }

    private static ReturnRequestLineOption toOrderLineOption(
        OrderItem item,
        List<ReturnRequestReasonOption> reasonOptions,
        String erpLineNumber
    ) {
        ReturnEligibilityService.Result evaluation = evaluateLine(item);
        ReturnRequestLineOption option = new ReturnRequestLineOption();
        option.lineId = item.Id;
        option.orderItemNumber = item.OrderItemNumber;
        option.productName = item.Product2 == null ? null : item.Product2.Name;
        option.quantity = item.Quantity;
        option.shippedQuantity = item.Shipped_Quantity__c;
        option.unitReturnValue = unitReturnValue(item);
        Boolean shippedQuantityAvailable = item.Shipped_Quantity__c != null && item.Shipped_Quantity__c > 0;
        Boolean erpLineMappingAvailable = !String.isBlank(erpLineNumber);
        Boolean sourceLineAvailable = shippedQuantityAvailable && erpLineMappingAvailable;
        option.eligibilityStatus = evaluation.status;
        option.statusLabel = evaluation.statusLabel;
        option.eligibilityReason = evaluation.reason;
        option.sourceDataAvailable = sourceLineAvailable;
        option.sourceDataMessage = !shippedQuantityAvailable
            ? Label.Return_Request_Shipped_Quantity_Unavailable
            : erpLineMappingAvailable
                ? null
                : Label.Return_Request_Line_Mapping_Unavailable;
        option.returnMethod = evaluation.returnMethod;
        option.destinationName = evaluation.destinationName;
        option.eligibleForOrdinaryReturn = sourceLineAvailable
            && evaluation.eligibleForOrdinaryReturn == true;
        option.extendedPrice = item.TotalPrice;
        Decimal initialReturnQuantity = sourceLineAvailable
            ? item.Shipped_Quantity__c
            : null;
        ReturnFeeService.FeeResult fee = calculateFee(
            item,
            null,
            initialReturnQuantity,
            evaluation.status == 'WARRANTY_ROUTED',
            Datetime.now()
        );
        option.feeRate = fee.feeRate;
        option.feeBasis = fee.feeBasis;
        option.feeAmount = fee.feeAmount;
        option.feeOutcome = fee.feeOutcome;
        option.feeOutcomeLabel = fee.feeOutcomeLabel;
        option.feeResolved = fee.feeResolved;
        option.returnReasonOptions = reasonOptions;
        return option;
    }

    private static List<ReturnRequestReasonOption> getReturnRequestReasonOptions() {
        List<ReturnRequestReasonOption> options = new List<ReturnRequestReasonOption>();
        for (ReturnFeeService.ReasonOption sourceOption : ReturnFeeService.getReasonOptions()) {
            ReturnRequestReasonOption option = new ReturnRequestReasonOption();
            option.value = sourceOption.value;
            option.label = sourceOption.label;
            option.waivesFee = sourceOption.waivesFee;
            options.add(option);
        }
        return options;
    }

    private static ReturnEligibilityService.Result evaluateLine(OrderItem item) {
        String homeBranchName;
        Boolean homeBranchAcceptsHazmat;
        if (item.Order != null && item.Order.Account != null
            && item.Order.Account.Home_Branch__r != null) {
            homeBranchName = item.Order.Account.Home_Branch__r.Name;
            homeBranchAcceptsHazmat = item.Order.Account.Home_Branch__r.Accepts_Hazmat_Dropoff__c;
        }
        return ReturnEligibilityService.evaluate(
            item.Ship_Date__c,
            item.Release_Ship_Date__c,
            item.Order == null ? null : item.Order.Return_Order_Type__c,
            item.Category_Code__c,
            item.Return_Condition__c,
            item.Product2 == null ? false : item.Product2.Hazmat__c,
            homeBranchName,
            homeBranchAcceptsHazmat
        );
    }

    public static void assertBuyerCanAccessOrder(Id orderId) {
        if (orderId == null) {
            throw handled(Label.Return_Request_Order_Unavailable);
        }

        Id buyerAccountId;
        try {
            buyerAccountId = resolveBuyerAccountId();
        } catch (Exception error) {
            throw handled(Label.Return_Request_Buyer_Context_Error);
        }
        if (buyerAccountId == null) {
            throw handled(Label.Return_Request_Buyer_Context_Error);
        }

        List<Order> orders;
        try {
            orders = [
                SELECT Id, AccountId
                FROM Order
                WHERE Id = :orderId
                WITH USER_MODE
                LIMIT 1
            ];
        } catch (Exception error) {
            throw handled(Label.Return_Request_Order_Unavailable);
        }
        if (orders.isEmpty() || orders[0].AccountId != buyerAccountId) {
            throw handled(Label.Return_Request_Order_Unavailable);
        }
    }

    private static AuraHandledException handled(String message) {
        AuraHandledException handledException = new AuraHandledException(message);
        handledException.setMessage(message);
        return handledException;
    }
}
