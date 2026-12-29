public with sharing class ReturnRequestApprovalService {
    private static final Decimal HIGH_VALUE_THRESHOLD = 2000.00;
    private static final Long DAY_MILLISECONDS = 86400000L;
    @TestVisible private static String configuredApproverUsernameOverride;

    public static Boolean requiresApproval(Decimal requestedValue) {
        return requestedValue != null && requestedValue > HIGH_VALUE_THRESHOLD;
    }

    public static String initialApprovalStatus(Decimal requestedValue) {
        return requiresApproval(requestedValue) ? 'Pending' : 'Approved';
    }

    public static Boolean isOverdue(Datetime issuedAt, Datetime asOf) {
        return issuedAt != null && asOf != null
            && asOf.getTime() - issuedAt.getTime() > 10L * DAY_MILLISECONDS;
    }

    public static Boolean hasConfiguredApprover() {
        return !String.isBlank(configuredApproverUsername());
    }

    public static Boolean isCurrentApprover() {
        if (!FeatureManagement.checkPermission('Approve_High_Value_Returns')) {
            return false;
        }
        String configuredUsername = configuredApproverUsername();
        return !String.isBlank(configuredUsername)
            && configuredUsername.equalsIgnoreCase(UserInfo.getUserName());
    }

    private static String configuredApproverUsername() {
        if (Test.isRunningTest() && configuredApproverUsernameOverride != null) {
            return configuredApproverUsernameOverride;
        }
        Return_Approval_Config__mdt configRecord = Return_Approval_Config__mdt.getInstance('Default');
        return configRecord == null ? null : configRecord.Approver_Username__c;
    }
}
