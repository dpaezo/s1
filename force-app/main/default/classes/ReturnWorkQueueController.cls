public with sharing class ReturnWorkQueueController {
    private static final Long DAY_MILLISECONDS = 86400000L;

    @AuraEnabled
    public static List<Map<String, Object>> getWorkItems(Id branchId, String ageFilter) {
        requireQueueAccess();
        List<Return_Request__c> requests = [
            SELECT Id, Name, Order__r.OrderNumber, Status__c, Approval_Status__c,
                   Approval_Requested_Value__c, Approval_Decision_Reason__c,
                   Approval_Decision_By__r.Name, Approval_Decision_At__c
            FROM Return_Request__c
            WHERE Status__c IN ('Requested', 'RMA Issued', 'RMA Submission Failed', 'Reconciliation Required')
            WITH USER_MODE
            ORDER BY CreatedDate ASC
        ];
        if (requests.isEmpty()) {
            return new List<Map<String, Object>>();
        }

        Set<Id> requestIds = new Set<Id>();
        for (Return_Request__c requestRecord : requests) {
            requestIds.add(requestRecord.Id);
        }
        Map<Id, List<Return_Request_Line__c>> linesByRequest = new Map<Id, List<Return_Request_Line__c>>();
        for (Return_Request_Line__c line : [
            SELECT Id, Return_Request__c, Return_Route_Branch__c, Return_Route_Branch__r.Name
            FROM Return_Request_Line__c
            WHERE Return_Request__c IN :requestIds
            WITH USER_MODE
            ORDER BY CreatedDate ASC, Id ASC
        ]) {
            if (!linesByRequest.containsKey(line.Return_Request__c)) {
                linesByRequest.put(line.Return_Request__c, new List<Return_Request_Line__c>());
            }
            linesByRequest.get(line.Return_Request__c).add(line);
        }

        Map<Id, Datetime> issuedAtByRequest = new Map<Id, Datetime>();
        for (Return_Request_Status_History__c eventRecord : [
            SELECT Return_Request__c, Effective_At__c
            FROM Return_Request_Status_History__c
            WHERE Return_Request__c IN :requestIds AND To_Status__c = 'RMA Issued'
            WITH USER_MODE
            ORDER BY Effective_At__c DESC
        ]) {
            if (!issuedAtByRequest.containsKey(eventRecord.Return_Request__c)) {
                issuedAtByRequest.put(eventRecord.Return_Request__c, eventRecord.Effective_At__c);
            }
        }

        Datetime nowValue = Datetime.now();
        Boolean canDecide = ReturnRequestApprovalService.isCurrentApprover();
        List<Map<String, Object>> rows = new List<Map<String, Object>>();
        for (Return_Request__c requestRecord : requests) {
            List<Return_Request_Line__c> requestLines = linesByRequest.get(requestRecord.Id);
            Set<Id> branchIds = new Set<Id>();
            Map<Id, String> branchNamesById = new Map<Id, String>();
            if (requestLines != null) {
                for (Return_Request_Line__c line : requestLines) {
                    if (line.Return_Route_Branch__c != null) {
                        branchIds.add(line.Return_Route_Branch__c);
                        if (line.Return_Route_Branch__r != null) {
                            branchNamesById.put(line.Return_Route_Branch__c, line.Return_Route_Branch__r.Name);
                        }
                    }
                }
            }
            if (branchId != null && !branchIds.contains(branchId)) {
                continue;
            }

            Datetime issuedAt = issuedAtByRequest.get(requestRecord.Id);
            Integer ageDays;
            Boolean overdue = false;
            if (issuedAt != null && requestRecord.Status__c == 'RMA Issued') {
                Long elapsed = nowValue.getTime() - issuedAt.getTime();
                if (elapsed >= 0) {
                    ageDays = Integer.valueOf(String.valueOf(elapsed / DAY_MILLISECONDS));
                    overdue = ReturnRequestApprovalService.isOverdue(issuedAt, nowValue);
                }
            }
            if (ageFilter == 'OVER_10_DAYS' && overdue != true) {
                continue;
            }

            Map<String, Object> row = new Map<String, Object>();
            row.put('id', requestRecord.Id);
            row.put('number', requestRecord.Name);
            row.put('orderNumber', requestRecord.Order__r == null ? null : requestRecord.Order__r.OrderNumber);
            row.put('status', requestRecord.Status__c);
            row.put('approvalStatus', requestRecord.Approval_Status__c);
            row.put('requestedValue', requestRecord.Approval_Requested_Value__c);
            row.put('decisionReason', requestRecord.Approval_Decision_Reason__c);
            row.put('decisionBy', requestRecord.Approval_Decision_By__r == null
                ? null : requestRecord.Approval_Decision_By__r.Name);
            row.put('decisionAt', requestRecord.Approval_Decision_At__c);
            List<Map<String, Object>> branchOptions = new List<Map<String, Object>>();
            List<String> displayNames = new List<String>();
            for (Id assignedBranchId : branchIds) {
                String assignedBranchName = branchNamesById.get(assignedBranchId);
                branchOptions.add(new Map<String, Object>{ 'id' => assignedBranchId, 'name' => assignedBranchName });
                if (!String.isBlank(assignedBranchName)) {
                    displayNames.add(assignedBranchName);
                }
            }
            row.put('branches', branchOptions);
            row.put('branchNames', String.join(displayNames, ', '));
            row.put('ageDays', ageDays);
            row.put('overdue', overdue);
            row.put('canDecide', canDecide && requestRecord.Status__c == 'Requested'
                && requestRecord.Approval_Status__c == 'Pending' && requiresDecision(requestRecord));
            rows.add(row);
        }
        return rows;
    }

    @AuraEnabled
    public static void decide(Id requestId, String decision, String reason) {
        requireQueueAccess();
        if (!ReturnRequestApprovalService.hasConfiguredApprover()) {
            throw new AuraHandledException(Label.Return_Work_Queue_Config_Error);
        }
        if (!ReturnRequestApprovalService.isCurrentApprover()) {
            throw new AuraHandledException(Label.Return_Work_Queue_Error);
        }
        if (requestId == null || (decision != 'Approved' && decision != 'Rejected')) {
            throw new AuraHandledException(Label.Return_Work_Queue_Error);
        }
        if (String.isBlank(reason)) {
            throw new AuraHandledException(Label.Return_Work_Queue_Reason_Error);
        }
        String trimmedReason = reason.trim();
        if (trimmedReason.length() > 1000) {
            throw new AuraHandledException(Label.Return_Work_Queue_Reason_Error);
        }
        try {
            List<Return_Request__c> lockedRequests = [
                SELECT Id
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH USER_MODE
                FOR UPDATE
            ];
            if (lockedRequests.isEmpty()) {
                throw new AuraHandledException(Label.Return_Work_Queue_Error);
            }
            Return_Request__c requestRecord = [
                SELECT Id, Status__c, Approval_Status__c, Approval_Requested_Value__c
                FROM Return_Request__c
                WHERE Id = :requestId
                WITH USER_MODE
                LIMIT 1
            ];
            if (requestRecord.Status__c != 'Requested' || requestRecord.Approval_Status__c != 'Pending'
                || !ReturnRequestApprovalService.requiresApproval(requestRecord.Approval_Requested_Value__c)) {
                throw new AuraHandledException(Label.Return_Work_Queue_Error);
            }
            // S1-STANDARD-EXCEPTION security.user-mode-dml: the designated approver is authenticated by a custom permission and environment-specific username; the locked record is re-read in USER_MODE and only four decision audit fields are written.
            Database.update(new Return_Request__c(
                Id = requestRecord.Id,
                Approval_Status__c = decision,
                Approval_Decision_Reason__c = trimmedReason,
                Approval_Decision_By__c = UserInfo.getUserId(),
                Approval_Decision_At__c = Datetime.now()
            ), AccessLevel.SYSTEM_MODE);
        } catch (AuraHandledException handledError) {
            throw handledError;
        } catch (Exception unexpectedError) {
            throw new AuraHandledException(Label.Return_Work_Queue_Error);
        }
    }

    private static Boolean requiresDecision(Return_Request__c requestRecord) {
        return ReturnRequestApprovalService.requiresApproval(requestRecord.Approval_Requested_Value__c);
    }

    private static void requireQueueAccess() {
        if (!FeatureManagement.checkPermission('Access_Return_Work_Queue')) {
            throw new AuraHandledException(Label.Return_Work_Queue_Error);
        }
    }
}
