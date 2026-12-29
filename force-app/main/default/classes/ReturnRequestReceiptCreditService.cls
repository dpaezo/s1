public with sharing class ReturnRequestReceiptCreditService {
    public class StatusUpdate {
        public String rmaNumber;
        public String erpLineNumber;
        public String receiptStatus;
        public Boolean creditMemoPosted;
        public String creditMemoNumber;
        public Decimal creditMemoAmount;
        public Datetime sourceUpdatedAt;
        public Datetime retrievedAt;
        public String sourceReference;
    }

    public class ApplyResult {
        public Integer appliedCount = 0;
        public Integer duplicateCount = 0;
        public Integer staleCount = 0;
        public Integer unmatchedCount = 0;
        public Integer incompleteCount = 0;
        public Integer persistenceFailureCount = 0;
        public Boolean responseIncomplete = false;
        public List<String> unmatchedKeys = new List<String>();
    }

    public static final String CONTRACT_VERSION = '1.0.0';
    // Dev simulation assumption only. Replace with Pinewick's approved freshness configuration before live integration.
    public static final Integer SIMULATION_FRESHNESS_HOURS = 24;
    private static final String STATE_CONFIRMED = 'CONFIRMED';
    private static final String STATE_PARTIAL = 'PARTIAL';
    private static final String STATE_INCOMPLETE = 'INCOMPLETE';
    private static final String STATE_STALE = 'STALE';

    @TestVisible
    private interface PersistenceWriter {
        List<Boolean> updateLines(List<Return_Request_Line__c> records);
        List<Boolean> updateRequests(List<Return_Request__c> records);
    }

    private class DatabasePersistenceWriter implements PersistenceWriter {
        public List<Boolean> updateLines(List<Return_Request_Line__c> records) {
            List<Boolean> outcomes = new List<Boolean>();
            for (Database.SaveResult saveResult : Database.update(records, false, AccessLevel.SYSTEM_MODE)) {
                outcomes.add(saveResult.isSuccess());
            }
            return outcomes;
        }

        public List<Boolean> updateRequests(List<Return_Request__c> records) {
            List<Boolean> outcomes = new List<Boolean>();
            for (Database.SaveResult saveResult : Database.update(records, false, AccessLevel.SYSTEM_MODE)) {
                outcomes.add(saveResult.isSuccess());
            }
            return outcomes;
        }
    }

    @TestVisible
    private static PersistenceWriter persistenceWriter = new DatabasePersistenceWriter();

    @TestVisible
    private static void setPersistenceWriter(PersistenceWriter writer) {
        persistenceWriter = writer == null ? new DatabasePersistenceWriter() : writer;
    }

    @TestVisible
    private static ApplyResult applyResponse(List<StatusUpdate> updates, Boolean responseComplete) {
        // Test seam for non-empty batch responses. Production callers must use the scoped overload for request-specific refreshes.
        return applyResponse(updates, responseComplete, null);
    }

    public static ApplyResult applyResponse(
        List<StatusUpdate> updates,
        Boolean responseComplete,
        Id intendedRequestId
    ) {
        ApplyResult result = new ApplyResult();
        Boolean missingPayload = updates == null || updates.isEmpty();
        if (updates == null) {
            updates = new List<StatusUpdate>();
        }
        if (missingPayload && intendedRequestId == null) {
            result.incompleteCount = 1;
            result.unmatchedCount = 1;
            result.responseIncomplete = true;
            result.unmatchedKeys.add('EMPTY_RESPONSE_REQUIRES_REQUEST_ID');
            return result;
        }

        Set<String> rmaNumbers = new Set<String>();
        if (intendedRequestId == null) {
            for (StatusUpdate row : updates) {
                if (row != null && !String.isBlank(row.rmaNumber)) {
                    rmaNumbers.add(row.rmaNumber.trim());
                }
            }
        }

        // Internal integration processor, not an Aura action. Staff callers authorize the parent in USER_MODE first; trusted integration jobs may invoke this service directly.
        List<Return_Request__c> requests;
        String intendedRma = null;
        if (intendedRequestId != null) {
            requests = [
                SELECT Id, RMA_Number__c, Status__c, Approval_Status__c
                FROM Return_Request__c
                WHERE Id = :intendedRequestId
                    AND Status__c = 'RMA Issued'
                    AND Approval_Status__c = 'Approved'
                    AND RMA_Number__c != null
                WITH SYSTEM_MODE
                FOR UPDATE
            ];
            if (requests.isEmpty()) {
                result.unmatchedCount = 1;
                result.responseIncomplete = true;
                return result;
            }
            intendedRma = requests[0].RMA_Number__c.trim();
        } else {
            if (rmaNumbers.isEmpty()) {
                result.unmatchedCount = updates.size();
                result.incompleteCount = updates.isEmpty() ? 1 : 0;
                result.responseIncomplete = true;
                for (StatusUpdate row : updates) {
                    result.unmatchedKeys.add(row == null
                        ? 'NULL'
                        : String.valueOf(row.rmaNumber) + '|' + String.valueOf(row.erpLineNumber));
                }
                return result;
            }
            requests = [
                SELECT Id, RMA_Number__c, Status__c, Approval_Status__c
                FROM Return_Request__c
                WHERE RMA_Number__c IN :rmaNumbers
                    AND Status__c = 'RMA Issued'
                    AND Approval_Status__c = 'Approved'
                WITH SYSTEM_MODE
                FOR UPDATE
            ];
        }
        Map<String, List<Return_Request__c>> requestsByRma = new Map<String, List<Return_Request__c>>();
        Set<Id> requestIds = new Set<Id>();
        Map<Id, String> parentStates = new Map<Id, String>();
        Map<Id, String> parentErrors = new Map<Id, String>();
        Map<Id, Boolean> parentHasAcceptedResult = new Map<Id, Boolean>();
        Map<Id, String> parentSourceReferences = new Map<Id, String>();
        Map<Id, Set<String>> expectedKeysByRequest = new Map<Id, Set<String>>();
        Map<Id, Set<String>> receivedKeysByRequest = new Map<Id, Set<String>>();
        Map<Id, Return_Request_Line__c> lineIssueWritesById = new Map<Id, Return_Request_Line__c>();
        for (Return_Request__c requestRecord : requests) {
            requestIds.add(requestRecord.Id);
            String rmaKey = requestRecord.RMA_Number__c.trim();
            if (!requestsByRma.containsKey(rmaKey)) {
                requestsByRma.put(rmaKey, new List<Return_Request__c>());
            }
            requestsByRma.get(rmaKey).add(requestRecord);
            parentStates.put(requestRecord.Id, STATE_CONFIRMED);
            parentHasAcceptedResult.put(requestRecord.Id, false);
            expectedKeysByRequest.put(requestRecord.Id, new Set<String>());
            receivedKeysByRequest.put(requestRecord.Id, new Set<String>());
        }
        if (missingPayload) {
            result.incompleteCount = 1;
            result.responseIncomplete = true;
            for (Id requestId : requestIds) {
                markIssue(parentStates, parentErrors, requestId, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
            }
        }

        Map<String, List<Return_Request_Line__c>> linesByKey = new Map<String, List<Return_Request_Line__c>>();
        if (!requestIds.isEmpty()) {
            for (Return_Request_Line__c line : [
                SELECT Id, Return_Request__c, ERP_Line_Number__c, ERP_Receipt_Status__c,
                       ERP_Credit_Memo_Status__c, ERP_Credit_Memo_Number__c,
                       ERP_Credit_Memo_Amount__c, ERP_Status_Source_Updated_At__c,
                       ERP_Status_Last_Refreshed_At__c, ERP_Status_Source_Reference__c,
                       ERP_Status_Refresh_State__c, ERP_Status_Refresh_Error__c
                FROM Return_Request_Line__c
                WHERE Return_Request__c IN :requestIds
                WITH SYSTEM_MODE
            ]) {
                String lineKey = buildMatchKey(String.valueOf(line.Return_Request__c), line.ERP_Line_Number__c);
                if (!linesByKey.containsKey(lineKey)) {
                    linesByKey.put(lineKey, new List<Return_Request_Line__c>());
                }
                linesByKey.get(lineKey).add(line);
                expectedKeysByRequest.get(line.Return_Request__c).add(lineKey);
            }
        }
        if (missingPayload) {
            for (Id requestId : requestIds) {
                markRequestLineIssues(
                    linesByKey, requestId, lineIssueWritesById, STATE_INCOMPLETE,
                    Label.Return_Dp8_Refresh_Incomplete_Detail
                );
            }
        }

        // Reject every repeated RMA-line key in one response before any writes; payload order cannot pick a winner.
        Map<String, Integer> inputCountByKey = new Map<String, Integer>();
        for (StatusUpdate row : updates) {
            if (row == null || String.isBlank(row.rmaNumber) || String.isBlank(row.erpLineNumber)) {
                continue;
            }
            if (intendedRma != null && row.rmaNumber.trim() != intendedRma) {
                continue;
            }
            List<Return_Request__c> matchingRequests = requestsByRma.get(row.rmaNumber.trim());
            if (matchingRequests == null || matchingRequests.size() != 1) {
                continue;
            }
            String matchKey = buildMatchKey(String.valueOf(matchingRequests[0].Id), row.erpLineNumber);
            List<Return_Request_Line__c> matchingLines = linesByKey.get(matchKey);
            if (matchingLines != null && matchingLines.size() == 1) {
                Integer currentCount = inputCountByKey.containsKey(matchKey) ? inputCountByKey.get(matchKey) : 0;
                inputCountByKey.put(matchKey, currentCount + 1);
            }
        }

        Map<Id, Return_Request_Line__c> lineWritesById = new Map<Id, Return_Request_Line__c>();
        Set<String> alreadyReportedAmbiguousKeys = new Set<String>();
        Datetime processedAt = System.now();
        Long processedMillis = processedAt.getTime();
        Long freshestAllowedMillis = processedAt.addHours(-SIMULATION_FRESHNESS_HOURS).getTime();
        for (StatusUpdate row : updates) {
            if (row != null && intendedRma != null && !String.isBlank(row.rmaNumber) &&
                row.rmaNumber.trim() != intendedRma) {
                result.unmatchedCount++;
                result.responseIncomplete = true;
                result.unmatchedKeys.add(row.rmaNumber.trim() + '|' + String.valueOf(row.erpLineNumber));
                markIssue(parentStates, parentErrors, intendedRequestId, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Unmatched_Detail);
                markRequestLineIssues(
                    linesByKey, intendedRequestId, lineIssueWritesById, STATE_INCOMPLETE,
                    Label.Return_Dp8_Refresh_Incomplete_Detail
                );
                continue;
            }
            if (row == null || String.isBlank(row.rmaNumber) || String.isBlank(row.erpLineNumber)) {
                result.unmatchedCount++;
                result.responseIncomplete = true;
                result.unmatchedKeys.add(row == null
                    ? 'NULL'
                    : String.valueOf(row.rmaNumber) + '|' + String.valueOf(row.erpLineNumber));
                if (intendedRequestId != null) {
                    markIssue(parentStates, parentErrors, intendedRequestId, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                    markRequestLineIssues(
                        linesByKey, intendedRequestId, lineIssueWritesById, STATE_INCOMPLETE,
                        Label.Return_Dp8_Refresh_Incomplete_Detail
                    );
                } else if (row != null && !String.isBlank(row.rmaNumber)) {
                    List<Return_Request__c> unresolvedRequests = requestsByRma.get(row.rmaNumber.trim());
                    if (unresolvedRequests != null && unresolvedRequests.size() == 1) {
                        Id unresolvedRequestId = unresolvedRequests[0].Id;
                        markIssue(parentStates, parentErrors, unresolvedRequestId, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                        markRequestLineIssues(
                            linesByKey, unresolvedRequestId, lineIssueWritesById, STATE_INCOMPLETE,
                            Label.Return_Dp8_Refresh_Incomplete_Detail
                        );
                    }
                } else {
                    for (Id unresolvedRequestId : requestIds) {
                        markIssue(parentStates, parentErrors, unresolvedRequestId, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                        markRequestLineIssues(
                            linesByKey, unresolvedRequestId, lineIssueWritesById, STATE_INCOMPLETE,
                            Label.Return_Dp8_Refresh_Incomplete_Detail
                        );
                    }
                }
                continue;
            }

            String rmaKey = row.rmaNumber.trim();
            String erpLine = row.erpLineNumber.trim();
            List<Return_Request__c> matchingRequests = requestsByRma.get(rmaKey);
            if (matchingRequests == null || matchingRequests.size() != 1) {
                result.unmatchedCount++;
                result.responseIncomplete = true;
                result.unmatchedKeys.add(rmaKey + '|' + erpLine);
                continue;
            }
            Return_Request__c requestRecord = matchingRequests[0];
            String matchKey = buildMatchKey(String.valueOf(requestRecord.Id), erpLine);
            List<Return_Request_Line__c> matchingLines = linesByKey.get(matchKey);
            if (matchingLines == null || matchingLines.size() != 1) {
                result.unmatchedCount++;
                result.responseIncomplete = true;
                result.unmatchedKeys.add(rmaKey + '|' + erpLine);
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Unmatched_Detail);
                markRequestLineIssues(
                    linesByKey, requestRecord.Id, lineIssueWritesById, STATE_INCOMPLETE,
                    Label.Return_Dp8_Refresh_Incomplete_Detail
                );
                continue;
            }

            Return_Request_Line__c currentLine = matchingLines[0];
            receivedKeysByRequest.get(requestRecord.Id).add(matchKey);
            if (inputCountByKey.get(matchKey) > 1) {
                if (!alreadyReportedAmbiguousKeys.contains(matchKey)) {
                    result.incompleteCount++;
                    result.responseIncomplete = true;
                    markIssue(parentStates, parentErrors, requestRecord.Id, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Conflict_Detail);
                    markLineIssue(lineIssueWritesById, currentLine, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Conflict_Detail);
                    alreadyReportedAmbiguousKeys.add(matchKey);
                }
                continue;
            }

            // Validate the complete line snapshot before considering replay/idempotency.
            if (String.isBlank(row.receiptStatus) || row.creditMemoPosted == null || row.sourceUpdatedAt == null) {
                result.incompleteCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                continue;
            }
            if (row.receiptStatus.trim().length() > 80 ||
                (row.creditMemoPosted == true && String.isBlank(row.creditMemoNumber)) ||
                (row.creditMemoPosted == true && row.creditMemoAmount == null) ||
                (row.creditMemoPosted == true && row.creditMemoAmount != null &&
                    (row.creditMemoAmount >= Decimal.valueOf('1E14') ||
                     row.creditMemoAmount <= Decimal.valueOf('-1E14') ||
                     row.creditMemoAmount.setScale(2) != row.creditMemoAmount)) ||
                (row.creditMemoPosted == false && (!String.isBlank(row.creditMemoNumber) || row.creditMemoAmount != null)) ||
                (row.creditMemoPosted == true && row.creditMemoNumber.trim().length() > 80)) {
                result.incompleteCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Memo_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Memo_Detail);
                continue;
            }
            if (row.retrievedAt == null) {
                result.incompleteCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                continue;
            }

            Long retrievedMillis = row.retrievedAt.getTime();
            if (retrievedMillis > processedMillis || retrievedMillis < freshestAllowedMillis) {
                result.staleCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_STALE, Label.Return_Dp8_Refresh_Stale_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_STALE, Label.Return_Dp8_Refresh_Stale_Detail);
                continue;
            }
            Long currentLastRefreshedMillis = currentLine.ERP_Status_Last_Refreshed_At__c == null
                ? null
                : currentLine.ERP_Status_Last_Refreshed_At__c.getTime();
            if (currentLastRefreshedMillis != null && retrievedMillis < currentLastRefreshedMillis) {
                result.staleCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_STALE, Label.Return_Dp8_Refresh_Stale_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_STALE, Label.Return_Dp8_Refresh_Stale_Detail);
                continue;
            }
            Long incomingSourceMillis = row.sourceUpdatedAt == null ? null : row.sourceUpdatedAt.getTime();
            Long currentSourceMillis = currentLine.ERP_Status_Source_Updated_At__c == null
                ? null
                : currentLine.ERP_Status_Source_Updated_At__c.getTime();
            if (incomingSourceMillis != null &&
                (incomingSourceMillis > processedMillis || incomingSourceMillis > retrievedMillis)) {
                result.incompleteCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Incomplete_Detail);
                continue;
            }
            if (incomingSourceMillis != null && currentSourceMillis != null && incomingSourceMillis < currentSourceMillis) {
                result.staleCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_STALE, Label.Return_Dp8_Refresh_Stale_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_STALE, Label.Return_Dp8_Refresh_Stale_Detail);
                continue;
            }

            String incomingSourceReference = effectiveSourceReference(row, rmaKey, erpLine);
            Boolean sameSourceTimestamp = incomingSourceMillis != null && currentSourceMillis != null &&
                incomingSourceMillis == currentSourceMillis;
            Boolean sameCurrentValues = matchesExistingStatus(row, currentLine);
            if (currentLine.ERP_Status_Source_Reference__c == incomingSourceReference && sameCurrentValues) {
                Return_Request_Line__c replayedLine = new Return_Request_Line__c(
                    Id = currentLine.Id,
                    ERP_Status_Last_Refreshed_At__c = row.retrievedAt,
                    ERP_Status_Refresh_State__c = STATE_CONFIRMED,
                    ERP_Status_Refresh_Error__c = null
                );
                if (incomingSourceMillis != null && (currentSourceMillis == null || incomingSourceMillis > currentSourceMillis)) {
                    replayedLine.ERP_Status_Source_Updated_At__c = row.sourceUpdatedAt;
                }
                lineWritesById.put(currentLine.Id, replayedLine);
                parentHasAcceptedResult.put(requestRecord.Id, true);
                parentSourceReferences.put(requestRecord.Id, incomingSourceReference);
                result.duplicateCount++;
                continue;
            }
            if (currentSourceMillis != null && (incomingSourceMillis == null || sameSourceTimestamp)) {
                result.incompleteCount++;
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestRecord.Id, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Conflict_Detail);
                markLineIssue(lineIssueWritesById, currentLine, STATE_INCOMPLETE, Label.Return_Dp8_Refresh_Conflict_Detail);
                continue;
            }

            Return_Request_Line__c lineWrite = new Return_Request_Line__c(Id = currentLine.Id);
            lineWrite.ERP_Receipt_Status__c = row.receiptStatus.trim();
            lineWrite.ERP_Credit_Memo_Status__c = row.creditMemoPosted == true ? 'POSTED' : 'NOT_POSTED';
            if (row.creditMemoPosted == true) {
                lineWrite.ERP_Credit_Memo_Number__c = row.creditMemoNumber.trim();
                lineWrite.ERP_Credit_Memo_Amount__c = row.creditMemoAmount;
            } else {
                lineWrite.ERP_Credit_Memo_Number__c = null;
                lineWrite.ERP_Credit_Memo_Amount__c = null;
            }
            lineWrite.ERP_Status_Source_Updated_At__c = row.sourceUpdatedAt;
            lineWrite.ERP_Status_Last_Refreshed_At__c = row.retrievedAt;
            lineWrite.ERP_Status_Source_Reference__c = incomingSourceReference;
            lineWrite.ERP_Status_Refresh_State__c = STATE_CONFIRMED;
            lineWrite.ERP_Status_Refresh_Error__c = null;
            lineWritesById.put(currentLine.Id, lineWrite);
            parentHasAcceptedResult.put(requestRecord.Id, true);
            parentSourceReferences.put(requestRecord.Id, incomingSourceReference);
            result.appliedCount++;
        }

        if (responseComplete != true) {
            result.responseIncomplete = true;
            for (Id requestId : requestIds) {
                markIssue(parentStates, parentErrors, requestId, STATE_PARTIAL, Label.Return_Dp8_Refresh_Partial_Detail);
                markRequestLineIssues(
                    linesByKey, requestId, lineIssueWritesById, STATE_PARTIAL,
                    Label.Return_Dp8_Refresh_Partial_Detail
                );
            }
        }
        for (Id requestId : requestIds) {
            Set<String> expectedKeys = expectedKeysByRequest.get(requestId);
            Set<String> receivedKeys = receivedKeysByRequest.get(requestId);
            Boolean hasMissingLine = false;
            if (expectedKeys != null && receivedKeys != null) {
                for (String expectedKey : expectedKeys) {
                    if (!receivedKeys.contains(expectedKey)) {
                        hasMissingLine = true;
                        List<Return_Request_Line__c> missingLines = linesByKey.get(expectedKey);
                        if (missingLines != null) {
                            for (Return_Request_Line__c missingLine : missingLines) {
                                markLineIssue(
                                    lineIssueWritesById, missingLine, STATE_PARTIAL,
                                    Label.Return_Dp8_Refresh_Partial_Detail
                                );
                            }
                        }
                    }
                }
            }
            if (hasMissingLine) {
                result.responseIncomplete = true;
                markIssue(parentStates, parentErrors, requestId, STATE_PARTIAL, Label.Return_Dp8_Refresh_Partial_Detail);
                // The refresh is whole-request incomplete, so no line can present this attempt as fully confirmed.
                markRequestLineIssues(
                    linesByKey, requestId, lineIssueWritesById, STATE_PARTIAL,
                    Label.Return_Dp8_Refresh_Partial_Detail
                );
            }
        }
        for (Id requestId : requestIds) {
            String requestRefreshState = parentStates.get(requestId);
            if (requestRefreshState != null && requestRefreshState != STATE_CONFIRMED) {
                // Any request-level failure means no staff line can represent that refresh attempt as fully confirmed.
                String requestLevelError = requestRefreshState == 'FAILED'
                    ? Label.Return_Dp8_Refresh_Failure_Detail
                    : (requestRefreshState == STATE_PARTIAL
                        ? Label.Return_Dp8_Refresh_Partial_Detail
                        : (requestRefreshState == STATE_STALE
                            ? Label.Return_Dp8_Refresh_Stale_Detail
                            : Label.Return_Dp8_Refresh_Incomplete_Detail));
                markRequestLineIssues(
                    linesByKey, requestId, lineIssueWritesById, requestRefreshState,
                    requestLevelError
                );
            }
        }

        List<Return_Request__c> preflightWrites = new List<Return_Request__c>();
        for (Id requestId : requestIds) {
            preflightWrites.add(new Return_Request__c(
                Id = requestId,
                ERP_Status_Refresh_State__c = STATE_PARTIAL,
                ERP_Status_Last_Attempted_At__c = processedAt,
                ERP_Status_Refresh_Error__c = Label.Return_Dp8_Refresh_Partial_Detail
            ));
        }
        Boolean preflightFailed = false;
        try {
            preflightFailed = hasFailedSave(persistenceWriter.updateRequests(preflightWrites));
        } catch (Exception persistenceException) {
            preflightFailed = true;
        }
        if (preflightFailed) {
            result.persistenceFailureCount++;
            result.responseIncomplete = true;
            markPersistenceFailure(requestIds, linesByKey, lineIssueWritesById, parentStates, parentErrors);
            Boolean lineFallbackFailed = true;
            try {
                if (!lineIssueWritesById.isEmpty()) {
                    lineFallbackFailed = hasFailedSave(persistenceWriter.updateLines(lineIssueWritesById.values()));
                }
            } catch (Exception persistenceException) {
                lineFallbackFailed = true;
            }
            Boolean parentFallbackFailed = true;
            try {
                parentFallbackFailed = hasFailedSave(
                    persistenceWriter.updateRequests(failedParentWritesFor(requestIds, processedAt))
                );
            } catch (Exception persistenceException) {
                parentFallbackFailed = true;
            }
            if (lineFallbackFailed && parentFallbackFailed) {
                throw new AuraHandledException(Label.Return_Dp8_Refresh_Failure_Detail);
            }
            return result;
        }

        Boolean payloadWriteFailed = false;
        if (!lineWritesById.isEmpty()) {
            try {
                // Partial DML lets the service detect one rejected line and invalidate the whole request without rolling back other failures.
                payloadWriteFailed = hasFailedSave(persistenceWriter.updateLines(lineWritesById.values()));
            } catch (Exception persistenceException) {
                payloadWriteFailed = true;
            }
        }
        if (payloadWriteFailed) {
            result.persistenceFailureCount++;
            result.responseIncomplete = true;
            markPersistenceFailure(requestIds, linesByKey, lineIssueWritesById, parentStates, parentErrors);
        }

        Boolean issueWriteFailed = false;
        if (!lineIssueWritesById.isEmpty()) {
            try {
                // Failed or partial line refreshes replace staff confirmation without erasing last-confirmed payload values.
                issueWriteFailed = hasFailedSave(persistenceWriter.updateLines(lineIssueWritesById.values()));
            } catch (Exception persistenceException) {
                issueWriteFailed = true;
            }
        }
        if (issueWriteFailed) {
            result.persistenceFailureCount++;
            result.responseIncomplete = true;
            markPersistenceFailure(requestIds, linesByKey, lineIssueWritesById, parentStates, parentErrors);
            try {
                persistenceWriter.updateLines(lineIssueWritesById.values());
            } catch (Exception persistenceException) {
                // Preflight parent state remains the buyer-facing fail-closed guard.
            }
        }

        List<Return_Request__c> parentWrites = new List<Return_Request__c>();
        for (Id requestId : requestIds) {
            Return_Request__c parentWrite = new Return_Request__c(
                Id = requestId,
                ERP_Status_Refresh_State__c = parentStates.get(requestId),
                ERP_Status_Last_Attempted_At__c = processedAt,
                ERP_Status_Refresh_Error__c = parentErrors.get(requestId)
            );
            if (parentSourceReferences.containsKey(requestId)) {
                parentWrite.ERP_Status_Source_Reference__c = parentSourceReferences.get(requestId);
            }
            if (parentHasAcceptedResult.get(requestId) == true && parentStates.get(requestId) == STATE_CONFIRMED) {
                parentWrite.ERP_Status_Last_Successful_Refresh_At__c = processedAt;
            }
            parentWrites.add(parentWrite);
        }
        Set<Id> failedParentIds = new Set<Id>();
        if (!parentWrites.isEmpty()) {
            try {
                List<Boolean> parentSaveResults = persistenceWriter.updateRequests(parentWrites);
                for (Integer index = 0; index < parentSaveResults.size(); index++) {
                    if (parentSaveResults[index] != true) {
                        failedParentIds.add(parentWrites[index].Id);
                    }
                }
            } catch (Exception persistenceException) {
                failedParentIds.addAll(requestIds);
            }
        }
        if (!failedParentIds.isEmpty()) {
            result.persistenceFailureCount++;
            result.responseIncomplete = true;
            for (Id failedParentId : failedParentIds) {
                markIssue(parentStates, parentErrors, failedParentId, 'FAILED', Label.Return_Dp8_Refresh_Failure_Detail);
                markRequestLineIssues(
                    linesByKey, failedParentId, lineIssueWritesById, 'FAILED',
                    Label.Return_Dp8_Refresh_Failure_Detail
                );
            }
            List<Return_Request__c> failedParentWrites = new List<Return_Request__c>();
            for (Id failedParentId : failedParentIds) {
                failedParentWrites.add(new Return_Request__c(
                    Id = failedParentId,
                    ERP_Status_Refresh_State__c = 'FAILED',
                    ERP_Status_Last_Attempted_At__c = processedAt,
                    ERP_Status_Refresh_Error__c = Label.Return_Dp8_Refresh_Failure_Detail
                ));
            }
            try {
                persistenceWriter.updateRequests(failedParentWrites);
            } catch (Exception persistenceException) {
                // The preflight PARTIAL state still hides buyer details if parent persistence is rejected.
            }
            try {
                if (!lineIssueWritesById.isEmpty()) {
                    persistenceWriter.updateLines(lineIssueWritesById.values());
                }
            } catch (Exception persistenceException) {
                // The preflight PARTIAL state remains in place; the failed attempt is returned to staff as an error.
            }
        }
        return result;
    }

    public static void recordQueryFailure(Id requestId, String internalError) {
        recordUnavailableRefresh(requestId, 'FAILED', String.isBlank(internalError)
            ? Label.Return_Dp8_Refresh_Failure_Detail
            : internalError);
    }

    public static void recordIncompleteResponse(Id requestId, String internalError) {
        recordUnavailableRefresh(requestId, STATE_PARTIAL, String.isBlank(internalError)
            ? Label.Return_Dp8_Refresh_Partial_Detail
            : internalError);
    }

    private static void recordUnavailableRefresh(Id requestId, String stateValue, String internalError) {
        if (requestId == null) {
            return;
        }
        List<Return_Request__c> requests = [
            SELECT Id, Status__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            FOR UPDATE
        ];
        if (requests.isEmpty() || requests[0].Status__c != 'RMA Issued' || String.isBlank(requests[0].RMA_Number__c)) {
            return;
        }
        String normalizedError = String.isBlank(internalError)
            ? Label.Return_Dp8_Refresh_Incomplete_Detail
            : internalError.left(255);
        Boolean requestWriteFailed = false;
        try {
            List<Boolean> requestResults = persistenceWriter.updateRequests(
                new List<Return_Request__c>{ new Return_Request__c(
                    Id = requestId,
                    ERP_Status_Refresh_State__c = stateValue,
                    ERP_Status_Last_Attempted_At__c = System.now(),
                    ERP_Status_Refresh_Error__c = normalizedError
                ) }
            );
            requestWriteFailed = hasFailedSave(requestResults);
        } catch (Exception persistenceException) {
            requestWriteFailed = true;
        }

        String lineState = requestWriteFailed ? 'FAILED' : stateValue;
        String lineError = requestWriteFailed ? Label.Return_Dp8_Refresh_Failure_Detail : normalizedError;
        List<Return_Request_Line__c> lineWrites = new List<Return_Request_Line__c>();
        for (Return_Request_Line__c line : [
            SELECT Id
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestId
            WITH SYSTEM_MODE
        ]) {
            lineWrites.add(new Return_Request_Line__c(
                Id = line.Id,
                ERP_Status_Refresh_State__c = lineState,
                ERP_Status_Refresh_Error__c = lineError
            ));
        }
        Boolean lineWriteFailed = false;
        if (!lineWrites.isEmpty()) {
            try {
                lineWriteFailed = hasFailedSave(persistenceWriter.updateLines(lineWrites));
            } catch (Exception persistenceException) {
                lineWriteFailed = true;
            }
        }
        if (lineWriteFailed) {
            Boolean parentRetryFailed = true;
            try {
                parentRetryFailed = hasFailedSave(persistenceWriter.updateRequests(
                    new List<Return_Request__c>{ new Return_Request__c(
                        Id = requestId,
                        ERP_Status_Refresh_State__c = 'FAILED',
                        ERP_Status_Last_Attempted_At__c = System.now(),
                        ERP_Status_Refresh_Error__c = Label.Return_Dp8_Refresh_Failure_Detail
                    ) }
                ));
            } catch (Exception persistenceException) {
                parentRetryFailed = true;
            }
            for (Return_Request_Line__c lineWrite : lineWrites) {
                lineWrite.ERP_Status_Refresh_State__c = 'FAILED';
                lineWrite.ERP_Status_Refresh_Error__c = Label.Return_Dp8_Refresh_Failure_Detail;
            }
            Boolean lineRetryFailed = true;
            try {
                lineRetryFailed = hasFailedSave(persistenceWriter.updateLines(lineWrites));
            } catch (Exception persistenceException) {
                lineRetryFailed = true;
            }
            if (requestWriteFailed && parentRetryFailed && lineRetryFailed) {
                throw new AuraHandledException(Label.Return_Dp8_Refresh_Failure_Detail);
            }
        }
    }

    private static String effectiveSourceReference(StatusUpdate row, String rmaKey, String erpLine) {
        String referenceValue = String.isBlank(row.sourceReference)
            ? (rmaKey + '|' + erpLine)
            : row.sourceReference.trim();
        if (referenceValue.length() <= 80) {
            return referenceValue;
        }
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(referenceValue)));
    }

    private static Boolean matchesExistingStatus(StatusUpdate row, Return_Request_Line__c currentLine) {
        if (row.receiptStatus.trim() != currentLine.ERP_Receipt_Status__c) {
            return false;
        }
        if (row.creditMemoPosted == true) {
            return currentLine.ERP_Credit_Memo_Status__c == 'POSTED' &&
                currentLine.ERP_Credit_Memo_Number__c == row.creditMemoNumber.trim() &&
                currentLine.ERP_Credit_Memo_Amount__c == row.creditMemoAmount;
        }
        return currentLine.ERP_Credit_Memo_Status__c == 'NOT_POSTED' &&
            currentLine.ERP_Credit_Memo_Number__c == null &&
            currentLine.ERP_Credit_Memo_Amount__c == null;
    }

    private static String buildMatchKey(String requestId, String erpLineNumber) {
        return requestId + '|' + (String.isBlank(erpLineNumber) ? '' : erpLineNumber.trim());
    }

    private static Boolean hasFailedSave(List<Boolean> saveOutcomes) {
        for (Boolean saveSucceeded : saveOutcomes) {
            if (saveSucceeded != true) {
                return true;
            }
        }
        return false;
    }

    private static List<Return_Request__c> failedParentWritesFor(Set<Id> requestIds, Datetime attemptedAt) {
        List<Return_Request__c> failedWrites = new List<Return_Request__c>();
        for (Id requestId : requestIds) {
            failedWrites.add(new Return_Request__c(
                Id = requestId,
                ERP_Status_Refresh_State__c = 'FAILED',
                ERP_Status_Last_Attempted_At__c = attemptedAt,
                ERP_Status_Refresh_Error__c = Label.Return_Dp8_Refresh_Failure_Detail
            ));
        }
        return failedWrites;
    }

    private static void markPersistenceFailure(
        Set<Id> requestIds,
        Map<String, List<Return_Request_Line__c>> linesByKey,
        Map<Id, Return_Request_Line__c> lineIssuesById,
        Map<Id, String> parentStates,
        Map<Id, String> parentErrors
    ) {
        for (Id requestId : requestIds) {
            markIssue(parentStates, parentErrors, requestId, 'FAILED', Label.Return_Dp8_Refresh_Failure_Detail);
            markRequestLineIssues(
                linesByKey, requestId, lineIssuesById, 'FAILED', Label.Return_Dp8_Refresh_Failure_Detail
            );
        }
    }

    private static void markLineIssue(
        Map<Id, Return_Request_Line__c> lineIssuesById,
        Return_Request_Line__c line,
        String newState,
        String newError
    ) {
        if (line == null || line.Id == null) {
            return;
        }
        Return_Request_Line__c pending = lineIssuesById.get(line.Id);
        if (pending == null) {
            pending = new Return_Request_Line__c(Id = line.Id);
            lineIssuesById.put(line.Id, pending);
        }
        Integer existingStatePriority = statePriority(pending.ERP_Status_Refresh_State__c);
        Integer newStatePriority = statePriority(newState);
        Integer existingErrorPriority = issueDetailPriority(pending.ERP_Status_Refresh_Error__c);
        Integer newErrorPriority = issueDetailPriority(newError);
        if (newStatePriority > existingStatePriority) {
            pending.ERP_Status_Refresh_State__c = newState;
        }
        if (newErrorPriority > existingErrorPriority) {
            pending.ERP_Status_Refresh_Error__c = String.isBlank(newError) ? null : newError.left(255);
        }
    }

    private static void markRequestLineIssues(
        Map<String, List<Return_Request_Line__c>> linesByKey,
        Id requestId,
        Map<Id, Return_Request_Line__c> lineIssuesById,
        String newState,
        String newError
    ) {
        if (requestId == null) {
            return;
        }
        for (List<Return_Request_Line__c> lines : linesByKey.values()) {
            for (Return_Request_Line__c line : lines) {
                if (line.Return_Request__c == requestId) {
                    markLineIssue(lineIssuesById, line, newState, newError);
                }
            }
        }
    }

    private static void markIssue(
        Map<Id, String> states,
        Map<Id, String> errors,
        Id requestId,
        String newState,
        String newError
    ) {
        if (requestId == null) {
            return;
        }
        Integer existingPriority = statePriority(states.get(requestId));
        Integer newPriority = statePriority(newState);
        if (newPriority > existingPriority) {
            states.put(requestId, newState);
            errors.put(requestId, newError);
        } else if (newPriority == existingPriority &&
            issueDetailPriority(newError) > issueDetailPriority(errors.get(requestId))) {
            states.put(requestId, newState);
            errors.put(requestId, newError);
        }
    }

    private static Integer statePriority(String stateValue) {
        if (stateValue == 'FAILED') {
            return 5;
        }
        if (stateValue == STATE_INCOMPLETE) {
            return 4;
        }
        if (stateValue == STATE_STALE) {
            return 3;
        }
        if (stateValue == STATE_PARTIAL) {
            return 2;
        }
        return 1;
    }

    private static Integer issueDetailPriority(String errorMessage) {
        if (errorMessage == Label.Return_Dp8_Refresh_Unmatched_Detail) {
            return 7;
        }
        if (errorMessage == Label.Return_Dp8_Refresh_Conflict_Detail) {
            return 6;
        }
        if (errorMessage == Label.Return_Dp8_Refresh_Memo_Detail) {
            return 5;
        }
        if (errorMessage == Label.Return_Dp8_Refresh_Stale_Detail) {
            return 4;
        }
        if (errorMessage == Label.Return_Dp8_Refresh_Incomplete_Detail) {
            return 3;
        }
        if (errorMessage == Label.Return_Dp8_Refresh_Partial_Detail) {
            return 2;
        }
        if (errorMessage == Label.Return_Dp8_Refresh_Failure_Detail) {
            return 1;
        }
        return 0;
    }
}
