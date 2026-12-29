public with sharing class ReturnRequestStatusHistoryService {
    // S1-STANDARD-EXCEPTION security.user-mode-dml: trusted DP-1/DP-5 lifecycle code creates server-generated status events; users receive parent-scoped read-only history and cannot invoke this service directly.
    private static final Set<String> APPROVED_SIMULATION_STATUSES = new Set<String>{ 'Requested', 'RMA Issued' };

    public static Id recordTransition(
        Id requestId,
        String fromStatus,
        String toStatus,
        String sourceName,
        String sourceReference,
        Datetime effectiveAt
    ) {
        return recordTransition(requestId, fromStatus, toStatus, sourceName, sourceReference, effectiveAt, true);
    }

    public static Id recordTransition(
        Id requestId,
        String fromStatus,
        String toStatus,
        String sourceName,
        String sourceReference,
        Datetime effectiveAt,
        Boolean enqueueNotification
    ) {
        if (requestId == null || !APPROVED_SIMULATION_STATUSES.contains(toStatus)
            || String.isBlank(sourceName) || String.isBlank(sourceReference) || effectiveAt == null
            || (toStatus == 'Requested' && !String.isBlank(fromStatus))
            || (toStatus == 'RMA Issued' && fromStatus != 'Requested')) {
            return null;
        }
        List<Return_Request__c> currentRequests = [
            SELECT Status__c, RMA_Number__c
            FROM Return_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (currentRequests.isEmpty() || currentRequests[0].Status__c != toStatus
            || (toStatus == 'RMA Issued' && String.isBlank(currentRequests[0].RMA_Number__c))) {
            return null;
        }
        String eventKey = EncodingUtil.convertToHex(Crypto.generateDigest(
            'SHA-256',
            Blob.valueOf(String.valueOf(requestId) + '|' + toStatus + '|' + sourceName + '|' + sourceReference)
        )).toLowerCase();
        List<Return_Request_Status_History__c> existing = [
            SELECT Id
            FROM Return_Request_Status_History__c
            WHERE Event_Key__c = :eventKey
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (!existing.isEmpty()) {
            return existing[0].Id;
        }

        Return_Request_Status_History__c history = new Return_Request_Status_History__c(
            Return_Request__c = requestId,
            From_Status__c = fromStatus,
            To_Status__c = toStatus,
            Source_Name__c = sourceName,
            Source_Reference__c = sourceReference,
            Event_Key__c = eventKey,
            Effective_At__c = effectiveAt,
            Email_Notification_Status__c = 'Queued'
        );
        try {
            // S1-STANDARD-EXCEPTION security.user-mode-dml: event writes are performed only by the validated DP-1/DP-5 server-side lifecycle paths; the child is private through its parent and clients receive read-only access.
            Database.insert(history, AccessLevel.SYSTEM_MODE);
        } catch (DmlException duplicateEvent) {
            if (duplicateEvent.getNumDml() > 0
                && String.valueOf(duplicateEvent.getDmlStatusCode(0)) == 'DUPLICATE_VALUE') {
                List<Return_Request_Status_History__c> racedEvent = [
                    SELECT Id
                    FROM Return_Request_Status_History__c
                    WHERE Event_Key__c = :eventKey
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
                return racedEvent.isEmpty() ? null : racedEvent[0].Id;
            }
            throw duplicateEvent;
        }
        if (enqueueNotification == true) {
            System.enqueueJob(new ReturnRequestStatusNotificationQueueable(history.Id));
        }
        if (toStatus == 'Requested') {
            System.enqueueJob(new ReturnRequestBranchNotificationQueueable(requestId));
        }
        return history.Id;
    }

    public static List<ReturnRequestStatusTimelineEntry> readTimeline(Id requestId) {
        List<ReturnRequestStatusTimelineEntry> timeline = new List<ReturnRequestStatusTimelineEntry>();
        if (requestId == null) {
            return timeline;
        }
        List<Return_Request_Status_History__c> histories = (List<Return_Request_Status_History__c>) Database.queryWithBinds(
            'SELECT Id, To_Status__c, Effective_At__c FROM Return_Request_Status_History__c ' +
                'WHERE Return_Request__c = :parentRequestId ORDER BY Effective_At__c ASC, CreatedDate ASC',
            new Map<String, Object>{ 'parentRequestId' => requestId },
            AccessLevel.USER_MODE
        );
        for (Return_Request_Status_History__c history : histories) {
            timeline.add(ReturnRequestStatusTimelineEntry.fromHistory(history, false));
        }
        return timeline;
    }

    public static List<ReturnRequestStatusTimelineEntry> readStaffTimeline(Id requestId) {
        List<ReturnRequestStatusTimelineEntry> timeline = new List<ReturnRequestStatusTimelineEntry>();
        if (requestId == null) {
            return timeline;
        }
        List<Return_Request_Status_History__c> histories = (List<Return_Request_Status_History__c>) Database.queryWithBinds(
            'SELECT Id, To_Status__c, Effective_At__c, Source_Name__c, Source_Reference__c, ' +
                'Email_Notification_Status__c, Email_Notification_Error__c ' +
                'FROM Return_Request_Status_History__c WHERE Return_Request__c = :parentRequestId ' +
                'ORDER BY Effective_At__c ASC, CreatedDate ASC',
            new Map<String, Object>{ 'parentRequestId' => requestId },
            AccessLevel.USER_MODE
        );
        for (Return_Request_Status_History__c history : histories) {
            timeline.add(ReturnRequestStatusTimelineEntry.fromHistory(history, true));
        }
        return timeline;
    }
}
