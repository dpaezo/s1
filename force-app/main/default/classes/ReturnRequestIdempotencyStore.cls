public without sharing class ReturnRequestIdempotencyStore {
    // S1-STANDARD-EXCEPTION security.apex-without-sharing: idempotency state must be visible across buyers
    // on the same authorized order. The with-sharing Aura controller validates the buyer's order access first,
    // and returns a request only after exact order, source-line, quantity, and reason matching. This class is
    // internal Apex only: it exposes no AuraEnabled methods and has no buyer Permission Set class grant.

    public static Return_Request__c findByCorrelationKey(String correlationId) {
        List<Return_Request_Submission_Key__c> keys = [
            SELECT Return_Request__c
            FROM Return_Request_Submission_Key__c
            WHERE Correlation_Key__c = :correlationId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (!keys.isEmpty()) {
            List<Return_Request__c> aliasedRequests = [
                SELECT Id, Order__c, Status__c, Submission_Correlation_Id__c
                FROM Return_Request__c
                WHERE Id = :keys[0].Return_Request__c
                WITH SYSTEM_MODE
                LIMIT 1
            ];
            return aliasedRequests.isEmpty() ? null : aliasedRequests[0];
        }

        List<Return_Request__c> primaryMatches = [
            SELECT Id, Order__c, Status__c, Submission_Correlation_Id__c
            FROM Return_Request__c
            WHERE Submission_Correlation_Id__c = :correlationId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        return primaryMatches.isEmpty() ? null : primaryMatches[0];
    }

    public static Return_Request__c findPendingByFingerprint(String pendingFingerprint) {
        List<Return_Request__c> matches = [
            SELECT Id, Order__c, Status__c, Submission_Correlation_Id__c
            FROM Return_Request__c
            WHERE Pending_Submission_Fingerprint__c = :pendingFingerprint
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        return matches.isEmpty() ? null : matches[0];
    }

    public static Boolean bindCorrelationKey(Id requestId, String correlationId) {
        List<Return_Request_Submission_Key__c> existingKeys = [
            SELECT Return_Request__c
            FROM Return_Request_Submission_Key__c
            WHERE Correlation_Key__c = :correlationId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (!existingKeys.isEmpty()) {
            return existingKeys[0].Return_Request__c == requestId;
        }

        try {
            Database.insert(
                new Return_Request_Submission_Key__c(
                    Return_Request__c = requestId,
                    Correlation_Key__c = correlationId
                ),
                AccessLevel.SYSTEM_MODE
            );
            return true;
        } catch (DmlException error) {
            if (error.getNumDml() > 0
                && String.valueOf(error.getDmlStatusCode(0)) == String.valueOf(StatusCode.DUPLICATE_VALUE)) {
                List<Return_Request_Submission_Key__c> racedKeys = [
                    SELECT Return_Request__c
                    FROM Return_Request_Submission_Key__c
                    WHERE Correlation_Key__c = :correlationId
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
                return !racedKeys.isEmpty() && racedKeys[0].Return_Request__c == requestId;
            }
            throw new AuraHandledException(Label.Return_Request_Submit_Error);
        }
    }

    public static Boolean savedRequestMatches(
        Id requestId,
        Map<Id, Map<String, Object>> submittedByLine
    ) {
        List<Return_Request_Line__c> savedLines = [
            SELECT Source_Order_Item__c, Requested_Quantity__c, Reason_Code__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
            WITH SYSTEM_MODE
        ];
        if (savedLines.size() != submittedByLine.size()) {
            return false;
        }
        for (Return_Request_Line__c savedLine : savedLines) {
            Map<String, Object> submittedLine = submittedByLine.get(savedLine.Source_Order_Item__c);
            if (submittedLine == null
                || normalizeCode(savedLine.Reason_Code__c)
                    != normalizeCode(stringValue(submittedLine.get('reasonCode')))) {
                return false;
            }
            try {
                if (decimalValue(submittedLine.get('quantity')) != savedLine.Requested_Quantity__c) {
                    return false;
                }
            } catch (Exception malformedQuantity) {
                return false;
            }
        }
        return true;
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
}
