@IsTest
private class WarrantyClaimFollowUpControllerTest {
    private class StubStaffPermissionProvider implements WarrantyClaimFollowUpController.StaffPermissionProvider {
        private Boolean permitted;

        private StubStaffPermissionProvider(Boolean permitted) {
            this.permitted = permitted;
        }

        public Boolean canManageClaims() {
            return permitted;
        }
    }

    private static Id createWarrantyCase() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        Case claim = new Case(
            AccountId = fixture.buyerAccountId,
            ContactId = fixture.buyerContactId,
            Status = 'New',
            Origin = 'Web',
            Subject = 'Warranty follow-up test claim',
            Warranty_Submission_Key__c = 'FOLLOWUP-TEST-CASE',
            Warranty_Manufacturer__c = 'DEV_SIM_A',
            Warranty_Serial_Number__c = 'SIM-SERIAL-1',
            Warranty_In_Service_Date__c = Date.today().addDays(-5),
            Warranty_Model__c = 'Simulation model'
        );
        Database.insert(claim, AccessLevel.SYSTEM_MODE);
        return claim.Id;
    }

    @IsTest
    static void rejectsStaffActionsWithoutCustomPermission() {
        WarrantyClaimFollowUpController.setStaffPermissionProvider(new StubStaffPermissionProvider(false));
        Boolean denied = false;
        Test.startTest();
        try {
            WarrantyClaimFollowUpController.getOptions();
        } catch (AuraHandledException expected) {
            denied = true;
        }
        Test.stopTest();
        System.assertEquals(true, denied, 'The follow-up service requires its dedicated staff permission.');
    }

    @IsTest
    static void savesMappedSubmissionResponseDecisionAndNextAction() {
        Id caseId = createWarrantyCase();
        WarrantyClaimFollowUpController.setStaffPermissionProvider(new StubStaffPermissionProvider(true));
        Test.startTest();
        WarrantyClaimFollowUpOptions options = WarrantyClaimFollowUpController.getOptions();
        WarrantyClaimFollowUpController.saveFollowUp(
            caseId,
            'DEV_SIM_SUBMITTED',
            'DEV_SIM_DECISION_RECORDED',
            'DEV_SIM_APPROVED',
            Date.today(),
            'Dev simulation reference',
            'Internal submission notes',
            Date.today(),
            'Internal manufacturer response notes',
            Date.today().addDays(7),
            'Staff will follow up by phone'
        );
        WarrantyClaimFollowUpView view = WarrantyClaimFollowUpController.getFollowUp(caseId);
        List<WarrantyClaimFollowUpView> worklist = WarrantyClaimFollowUpController.getClaimWorklist();
        Test.stopTest();

        System.assertEquals(1, worklist.size());
        System.assertEquals(caseId, worklist[0].caseId);
        System.assertEquals(2, options.submissionStatuses.size());
        System.assertEquals(3, options.progressStatuses.size());
        System.assertEquals(3, options.decisions.size());
        System.assertEquals('DEV_SIM_DECISION_RECORDED', view.progressStatusCode);
        System.assertEquals('DEV_SIM_APPROVED', view.decisionCode);
        System.assertEquals('Internal submission notes', view.submissionNotes);
        System.assertEquals('Internal manufacturer response notes', view.responseSummary);
        System.assertEquals('Staff will follow up by phone', view.followUpAction);
        System.assertEquals(Date.today().addDays(7), view.nextFollowUpDate);

        Case saved = [
            SELECT Warranty_Submission_Status_Code__c, Warranty_Claim_Status_Code__c,
                Warranty_Manufacturer_Decision_Code__c, Warranty_Mfr_Response_Summary__c
            FROM Case WHERE Id = :caseId WITH SYSTEM_MODE LIMIT 1
        ];
        System.assertEquals('DEV_SIM_SUBMITTED', saved.Warranty_Submission_Status_Code__c);
        System.assertEquals('DEV_SIM_DECISION_RECORDED', saved.Warranty_Claim_Status_Code__c);
        System.assertEquals('DEV_SIM_APPROVED', saved.Warranty_Manufacturer_Decision_Code__c);
        System.assertEquals('Internal manufacturer response notes', saved.Warranty_Mfr_Response_Summary__c);
    }

    @IsTest
    static void rejectsDecisionNotMappedToTheSelectedProgressStatus() {
        Id caseId = createWarrantyCase();
        WarrantyClaimFollowUpController.setStaffPermissionProvider(new StubStaffPermissionProvider(true));
        Boolean rejected = false;
        Test.startTest();
        try {
            WarrantyClaimFollowUpController.saveFollowUp(
                caseId, null, 'DEV_SIM_UNDER_REVIEW', 'DEV_SIM_APPROVED', null, null, null,
                null, null, null, null
            );
        } catch (AuraHandledException expected) {
            rejected = true;
        }
        Test.stopTest();
        System.assertEquals(true, rejected, 'A manufacturer outcome is accepted only for its mapped final-progress code.');
    }
}
