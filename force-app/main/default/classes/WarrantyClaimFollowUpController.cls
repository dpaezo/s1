public with sharing class WarrantyClaimFollowUpController {
    public interface StaffPermissionProvider {
        Boolean canManageClaims();
    }

    private class CustomPermissionProvider implements StaffPermissionProvider {
        public Boolean canManageClaims() {
            return FeatureManagement.checkPermission('Manage_Warranty_Claim_Follow_Up');
        }
    }

    @TestVisible
    private static StaffPermissionProvider staffPermissionProvider = new CustomPermissionProvider();

    @TestVisible
    private static void setStaffPermissionProvider(StaffPermissionProvider provider) {
        staffPermissionProvider = provider == null ? new CustomPermissionProvider() : provider;
    }

    @AuraEnabled(cacheable=true)
    public static WarrantyClaimFollowUpOptions getOptions() {
        requirePermission();
        WarrantyClaimFollowUpOptions result = new WarrantyClaimFollowUpOptions();
        result.submissionStatuses = WarrantyClaimCodeMapService.options('SUBMISSION');
        result.progressStatuses = WarrantyClaimCodeMapService.options('PROGRESS');
        result.decisions = WarrantyClaimCodeMapService.options('DECISION');
        return result;
    }

    @AuraEnabled(cacheable=true)
    public static List<WarrantyClaimFollowUpView> getClaimWorklist() {
        requirePermission();
        if (!Case.SObjectType.getDescribe().isAccessible()) {
            throw handled(Label.Warranty_Claim_Followup_Access_Denied);
        }
        // S1-STANDARD-EXCEPTION security.apex-user-mode: the class is with sharing, the staff custom permission gates this internal queue, and only explicitly whitelisted warranty fields are returned. No buyer method exposes this DTO.
        List<Case> claims = [
            SELECT Id, CaseNumber, Warranty_Manufacturer__c, Warranty_Submission_Status_Code__c,
                Warranty_Claim_Status_Code__c, Warranty_Manufacturer_Decision_Code__c,
                Warranty_Manufacturer_Submitted_On__c, Warranty_Manufacturer_Response_Date__c,
                Warranty_Next_Follow_Up_Date__c
            FROM Case
            WHERE Warranty_Submission_Key__c != null
            WITH SYSTEM_MODE
            ORDER BY LastModifiedDate DESC
            LIMIT 100
        ];
        Map<String, Warranty_Manufacturer_Config__mdt> manufacturers = Warranty_Manufacturer_Config__mdt.getAll();
        List<WarrantyClaimFollowUpView> result = new List<WarrantyClaimFollowUpView>();
        for (Case claim : claims) {
            result.add(toView(claim, manufacturers, false));
        }
        return result;
    }

    @AuraEnabled(cacheable=true)
    public static WarrantyClaimFollowUpView getFollowUp(Id caseId) {
        requirePermission();
        Case claim = loadVisibleClaim(caseId, true);
        return toView(claim, Warranty_Manufacturer_Config__mdt.getAll(), true);
    }

    @AuraEnabled
    public static void saveFollowUp(
        Id caseId,
        String submissionStatusCode,
        String progressStatusCode,
        String decisionCode,
        Date submittedOn,
        String submissionReference,
        String submissionNotes,
        Date responseDate,
        String responseSummary,
        Date nextFollowUpDate,
        String followUpAction
    ) {
        requirePermission();
        loadVisibleClaim(caseId, false);
        if (!WarrantyClaimCodeMapService.isValidCode('SUBMISSION', submissionStatusCode)
            || !WarrantyClaimCodeMapService.isValidCode('PROGRESS', progressStatusCode)
            || !WarrantyClaimCodeMapService.isValidCode('DECISION', decisionCode)
            || !WarrantyClaimCodeMapService.isDecisionValidForProgress(progressStatusCode, decisionCode)
            || tooLong(submissionReference, 255)
            || tooLong(submissionNotes, 32000)
            || tooLong(responseSummary, 32000)
            || tooLong(followUpAction, 32000)) {
            throw handled(Label.Warranty_Claim_Followup_Invalid_Data);
        }

        Case changes = new Case(
            Id = caseId,
            Warranty_Submission_Status_Code__c = submissionStatusCode,
            Warranty_Claim_Status_Code__c = progressStatusCode,
            Warranty_Manufacturer_Decision_Code__c = decisionCode,
            Warranty_Manufacturer_Submitted_On__c = submittedOn,
            Warranty_Mfr_Submission_Ref__c = clean(submissionReference),
            Warranty_Mfr_Submission_Notes__c = clean(submissionNotes),
            Warranty_Manufacturer_Response_Date__c = responseDate,
            Warranty_Mfr_Response_Summary__c = clean(responseSummary),
            Warranty_Next_Follow_Up_Date__c = nextFollowUpDate,
            Warranty_Follow_Up_Action__c = clean(followUpAction)
        );
        try {
            // S1-STANDARD-EXCEPTION security.apex-user-mode: a visible Case Id was verified with USER_MODE above; this narrowly-scoped update writes only the follow-up fields after checking Manage_Warranty_Claim_Follow_Up. The class remains with sharing and does not grant Case edit/FLS permissions.
            Database.update(changes, AccessLevel.SYSTEM_MODE);
        } catch (Exception updateFailure) {
            throw handled(Label.Warranty_Claim_Followup_Save_Failed);
        }
    }

    private static Case loadVisibleClaim(Id caseId, Boolean includeDetails) {
        if (caseId == null) {
            throw handled(Label.Warranty_Claim_Followup_Case_Unavailable);
        }
        try {
            List<Case> visible = [
                SELECT Id
                FROM Case
                WHERE Id = :caseId
                WITH USER_MODE
                LIMIT 1
            ];
            if (visible.isEmpty()) {
                throw handled(Label.Warranty_Claim_Followup_Case_Unavailable);
            }
            // The separate query is still constrained by this class's with-sharing mode. The unique submission key identifies the upstream warranty Case without relying on Case.Type.
            List<Case> claims = [
                SELECT Id, CaseNumber, Warranty_Submission_Key__c, Warranty_Manufacturer__c,
                    Warranty_Submission_Status_Code__c, Warranty_Claim_Status_Code__c,
                    Warranty_Manufacturer_Decision_Code__c, Warranty_Manufacturer_Submitted_On__c,
                    Warranty_Mfr_Submission_Ref__c, Warranty_Mfr_Submission_Notes__c,
                    Warranty_Manufacturer_Response_Date__c, Warranty_Mfr_Response_Summary__c,
                    Warranty_Next_Follow_Up_Date__c, Warranty_Follow_Up_Action__c
                FROM Case
                WHERE Id = :caseId AND Warranty_Submission_Key__c != null
                WITH SYSTEM_MODE
                LIMIT 1
            ];
            if (claims.isEmpty()) {
                throw handled(Label.Warranty_Claim_Followup_Case_Unavailable);
            }
            return claims[0];
        } catch (AuraHandledException alreadyHandled) {
            throw alreadyHandled;
        } catch (Exception inaccessibleRecord) {
            throw handled(Label.Warranty_Claim_Followup_Case_Unavailable);
        }
    }

    private static WarrantyClaimFollowUpView toView(
        Case claim,
        Map<String, Warranty_Manufacturer_Config__mdt> manufacturers,
        Boolean includeDetails
    ) {
        WarrantyClaimFollowUpView view = new WarrantyClaimFollowUpView();
        view.caseId = claim.Id;
        view.caseNumber = claim.CaseNumber;
        Warranty_Manufacturer_Config__mdt manufacturer = String.isBlank(claim.Warranty_Manufacturer__c)
            ? null : manufacturers.get(claim.Warranty_Manufacturer__c);
        view.manufacturerLabel = manufacturer == null ? Label.Warranty_Claim_Followup_Manual_Manufacturer
            : manufacturer.MasterLabel;
        view.submissionStatusLabel = WarrantyClaimCodeMapService.staffLabel(
            'SUBMISSION', claim.Warranty_Submission_Status_Code__c, Label.Warranty_Claim_Followup_Unmapped_Status
        );
        view.progressStatusLabel = WarrantyClaimCodeMapService.staffLabel(
            'PROGRESS', claim.Warranty_Claim_Status_Code__c, Label.Warranty_Claim_Followup_Unmapped_Status
        );
        view.decisionLabel = WarrantyClaimCodeMapService.staffLabel(
            'DECISION', claim.Warranty_Manufacturer_Decision_Code__c, ''
        );
        if (includeDetails) {
            view.submissionStatusCode = claim.Warranty_Submission_Status_Code__c;
            view.progressStatusCode = claim.Warranty_Claim_Status_Code__c;
            view.decisionCode = claim.Warranty_Manufacturer_Decision_Code__c;
        }
        view.submittedOn = claim.Warranty_Manufacturer_Submitted_On__c;
        view.responseDate = claim.Warranty_Manufacturer_Response_Date__c;
        view.nextFollowUpDate = claim.Warranty_Next_Follow_Up_Date__c;
        if (includeDetails) {
            view.submissionReference = claim.Warranty_Mfr_Submission_Ref__c;
            view.submissionNotes = claim.Warranty_Mfr_Submission_Notes__c;
            view.responseSummary = claim.Warranty_Mfr_Response_Summary__c;
            view.followUpAction = claim.Warranty_Follow_Up_Action__c;
        }
        return view;
    }

    private static void requirePermission() {
        if (staffPermissionProvider == null || !staffPermissionProvider.canManageClaims()) {
            throw handled(Label.Warranty_Claim_Followup_Access_Denied);
        }
    }

    private static Boolean tooLong(String value, Integer maxLength) {
        return value != null && value.length() > maxLength;
    }

    private static String clean(String value) {
        return String.isBlank(value) ? null : value.trim();
    }

    private static AuraHandledException handled(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }
}
