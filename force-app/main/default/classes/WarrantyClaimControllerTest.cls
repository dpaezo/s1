@IsTest
private class WarrantyClaimControllerTest {
    private static final String STAFF_PERMISSION_SET = 'Warranty_Claim_Staff';

    private class StubBuyerContextProvider implements WarrantyClaimController.BuyerContextProvider {
        private Id accountId;
        private Id contactId;

        private StubBuyerContextProvider(Id accountId, Id contactId) {
            this.accountId = accountId;
            this.contactId = contactId;
        }

        public WarrantyClaimController.BuyerContext getBuyerContext() {
            WarrantyClaimController.BuyerContext context = new WarrantyClaimController.BuyerContext();
            context.accountId = accountId;
            context.contactId = contactId;
            return context;
        }
    }

    private class StubStaffPermissionProvider implements WarrantyClaimCsvService.StaffPermissionProvider {
        private Boolean permitted;

        private StubStaffPermissionProvider(Boolean permitted) {
            this.permitted = permitted;
        }

        public Boolean canPrepareCsv() {
            return permitted;
        }
    }

    @IsTest
    static void rejectsSubmissionWhenRunningUserHasNoBuyerContact() {
        WarrantyClaimController.setBuyerContextProvider(null);
        Boolean rejected = false;
        Test.startTest();
        try {
            WarrantyClaimController.submitClaim(
                'Model', null, 'SERIAL-NO-CONTACT', null, Date.today(), 'Issue', 'photo.jpg',
                EncodingUtil.base64Encode(Blob.valueOf('image')), keyFor('no-buyer-contact'), null, null
            );
        } catch (AuraHandledException expected) {
            rejected = true;
        }
        Test.stopTest();
        System.assertEquals(true, rejected, 'A non-buyer user cannot submit a claim without a Contact account context.');
    }

    @IsTest
    static void rejectsInvalidClaimFieldsAndPhotoEvidence() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        String photoData = EncodingUtil.base64Encode(Blob.valueOf('image'));
        Integer rejectedCount = 0;
        Test.startTest();
        if (submitIsRejected(repeatCharacter('M', 121), null, 'SERIAL-1', Date.today(), 'Issue', 'photo.jpg', photoData, keyFor('model-length'))) rejectedCount++;
        if (submitIsRejected('Model', null, repeatCharacter('S', 101), Date.today(), 'Issue', 'photo.jpg', photoData, keyFor('serial-length'))) rejectedCount++;
        if (submitIsRejected('Model', repeatCharacter('X', 81), 'SERIAL-2', Date.today(), 'Issue', 'photo.jpg', photoData, keyFor('manufacturer-length'))) rejectedCount++;
        if (submitIsRejected('Model', null, 'SERIAL-3', Date.today(), 'Issue', 'photo.jpg', photoData, 'not-a-uuid')) rejectedCount++;
        if (submitIsRejected('Model', null, 'SERIAL-4', Date.today(), 'Issue', 'photo.gif', photoData, keyFor('photo-extension'))) rejectedCount++;
        if (submitIsRejected('Model', null, 'SERIAL-5', Date.today(), 'Issue', 'photo.jpg', '@@@', keyFor('photo-data'))) rejectedCount++;
        Test.stopTest();
        System.assertEquals(6, rejectedCount, 'Invalid claim identifiers, limits, and photo content fail closed.');
        System.assertEquals(0, [SELECT COUNT() FROM Case WHERE Type = 'Warranty' WITH SYSTEM_MODE]);
    }

    @IsTest
    static void submitsWarrantyCaseWithPhotoAndOrderContextIdempotently() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        String submissionKey = keyFor('happy-path');
        String photoData = EncodingUtil.base64Encode(Blob.valueOf('simulated-jpeg-bytes'));

        Test.startTest();
        List<WarrantyClaimManufacturerOption> manufacturerOptions =
            WarrantyClaimController.getManufacturerOptions();
        System.assertEquals(3, manufacturerOptions.size(), 'The Dev simulation exposes exactly three configured manufacturers.');
        WarrantyClaimController.submitClaim(
            null, 'DEV_SIM_A', 'SERIAL-100', Date.today().addDays(-10),
            Date.today().addDays(-3), 'Seal is leaking', 'seal-photo.jpg', photoData,
            submissionKey, fixture.buyerOrderId, fixture.buyerOrderItemId
        );
        WarrantyClaimController.submitClaim(
            null, 'DEV_SIM_A', 'SERIAL-100', Date.today().addDays(-10),
            Date.today().addDays(-3), 'Seal is leaking', 'seal-photo.jpg', photoData,
            submissionKey, fixture.buyerOrderId, fixture.buyerOrderItemId
        );
        Test.stopTest();

        Case saved = [
            SELECT Id, AccountId, ContactId, Type, Status, Origin, Warranty_Model__c,
                Warranty_Manufacturer__c, Warranty_Serial_Number__c, Warranty_Serial_Source__c,
                Warranty_Purchase_Date__c, Warranty_Purchase_Date_Source__c,
                Warranty_In_Service_Date__c, Warranty_Problem_Details__c,
                Warranty_Order_Number__c, Warranty_Order_Item_Number__c,
                Warranty_Eligibility_Review_Required__c, Warranty_Submission_Key__c
            FROM Case
            WHERE Warranty_Submission_Key__c = :submissionKey
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        System.assertEquals(fixture.buyerAccountId, saved.AccountId);
        System.assertEquals(fixture.buyerContactId, saved.ContactId);
        System.assertEquals(null, saved.Type,
            'The warranty claim is identified by its warranty-specific submission key, not an unsupported Case.Type value.');
        System.assertEquals('New', saved.Status);
        System.assertEquals('Web', saved.Origin);
        System.assertEquals('Warranty Test Product', saved.Warranty_Model__c,
            'The server uses the validated order item product name rather than the client model value.');
        System.assertEquals('DEV_SIM_A', saved.Warranty_Manufacturer__c);
        System.assertEquals('SERIAL-100', saved.Warranty_Serial_Number__c);
        System.assertEquals('Buyer-entered', saved.Warranty_Serial_Source__c);
        System.assertEquals(Date.today().addDays(-10), saved.Warranty_Purchase_Date__c);
        System.assertEquals('Buyer-entered; date shown on receipt', saved.Warranty_Purchase_Date_Source__c);
        System.assertEquals(Date.today().addDays(-3), saved.Warranty_In_Service_Date__c);
        System.assertEquals('Seal is leaking', saved.Warranty_Problem_Details__c);
        System.assertNotEquals(null, saved.Warranty_Order_Number__c);
        System.assertNotEquals(null, saved.Warranty_Order_Item_Number__c);
        System.assertEquals(true, saved.Warranty_Eligibility_Review_Required__c);
        System.assertEquals(1, [SELECT COUNT() FROM Case WHERE Warranty_Submission_Key__c = :submissionKey WITH SYSTEM_MODE]);
        System.assertEquals(1, [SELECT COUNT() FROM ContentVersion WHERE FirstPublishLocationId = :saved.Id WITH SYSTEM_MODE]);
    }

    @IsTest
    static void rejectsOrderFromAnotherBuyerAccount() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        Boolean rejected = false;
        Test.startTest();
        try {
            WarrantyClaimController.submitClaim(
                'Model', null, 'SERIAL-200', null, Date.today(), 'Issue', 'photo.png',
                EncodingUtil.base64Encode(Blob.valueOf('image')), keyFor('wrong-account'),
                fixture.otherAccountOrderId, null
            );
        } catch (AuraHandledException expected) {
            rejected = true;
        }
        Test.stopTest();
        System.assertEquals(true, rejected, 'Order context from a different Account must be rejected.');
        System.assertEquals(0, [SELECT COUNT() FROM Case WHERE Type = 'Warranty' WITH SYSTEM_MODE]);
    }

    @IsTest
    static void rejectsMissingSerialServiceDateAndPhoto() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        Integer rejectedCount = 0;
        Test.startTest();
        try {
            WarrantyClaimController.submitClaim(
                'Model', null, null, null, Date.today(), 'Issue', 'photo.png',
                EncodingUtil.base64Encode(Blob.valueOf('image')), keyFor('missing-serial'), null, null
            );
        } catch (AuraHandledException expected) {
            rejectedCount++;
        }
        try {
            WarrantyClaimController.submitClaim(
                'Model', null, 'SERIAL-300', null, null, 'Issue', 'photo.png',
                EncodingUtil.base64Encode(Blob.valueOf('image')), keyFor('missing-service-date'), null, null
            );
        } catch (AuraHandledException expected) {
            rejectedCount++;
        }
        try {
            WarrantyClaimController.submitClaim(
                'Model', null, 'SERIAL-301', null, Date.today(), 'Issue', null, null,
                keyFor('missing-photo'), null, null
            );
        } catch (AuraHandledException expected) {
            rejectedCount++;
        }
        Test.stopTest();
        System.assertEquals(3, rejectedCount, 'Required claim evidence must fail closed.');
        System.assertEquals(0, [SELECT COUNT() FROM Case WHERE Type = 'Warranty' WITH SYSTEM_MODE]);
    }

    @IsTest
    static void rejectsReuseOfSubmissionKeyForChangedPayload() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        String submissionKey = keyFor('conflicting-payload');
        String photoData = EncodingUtil.base64Encode(Blob.valueOf('same-image'));
        Test.startTest();
        WarrantyClaimController.submitClaim(
            'Model', null, 'SERIAL-400', null, Date.today(), 'First problem', 'photo.jpg',
            photoData, submissionKey, null, null
        );
        Boolean rejected = false;
        try {
            WarrantyClaimController.submitClaim(
                'Model', null, 'SERIAL-400', null, Date.today(), 'Changed problem', 'photo.jpg',
                photoData, submissionKey, null, null
            );
        } catch (AuraHandledException expected) {
            rejected = true;
        }
        Test.stopTest();
        System.assertEquals(true, rejected, 'A reused request key cannot silently change claim content.');
        System.assertEquals(1, [SELECT COUNT() FROM Case WHERE Warranty_Submission_Key__c = :submissionKey WITH SYSTEM_MODE]);
    }

    @IsTest
    static void deniesCsvWithoutStaffPermission() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        String submissionKey = keyFor('csv-denied');
        WarrantyClaimController.submitClaim(
            'Model', 'DEV_SIM_A', 'SERIAL-450', null, Date.today(), 'Issue', 'photo.jpg',
            EncodingUtil.base64Encode(Blob.valueOf('image')), submissionKey, null, null
        );
        Case saved = [
            SELECT Id
            FROM Case
            WHERE Warranty_Submission_Key__c = :submissionKey
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        WarrantyClaimCsvService.setStaffPermissionProvider(new StubStaffPermissionProvider(false));
        Boolean denied = false;
        Test.startTest();
        try {
            WarrantyClaimCsvService.prepareCsv(saved.Id);
        } catch (AuraHandledException expected) {
            denied = true;
        }
        Test.stopTest();
        System.assertEquals(true, denied, 'CSV generation requires its dedicated staff permission.');
    }

    @IsTest
    static void exportsConfiguredCsvWithEscapingForAuthorizedStaff() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        String submissionKey = keyFor('csv-export');
        WarrantyClaimController.submitClaim(
            'Model', 'DEV_SIM_B', 'SERIAL-500', null, Date.today(), '=1+1, "bad"', 'photo.jpg',
            EncodingUtil.base64Encode(Blob.valueOf('image')), submissionKey, null, null
        );
        Case saved = [
            SELECT Id, OwnerId
            FROM Case
            WHERE Warranty_Submission_Key__c = :submissionKey
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        User caseOwner = [SELECT Id FROM User WHERE Id = :saved.OwnerId WITH SYSTEM_MODE LIMIT 1];
        System.runAs(caseOwner) {
            WarrantyClaimTestDataFactory.assignPermissionSet(STAFF_PERMISSION_SET, caseOwner.Id);
        }

        Test.startTest();
        WarrantyClaimExportResult result;
        System.runAs(caseOwner) {
            WarrantyClaimCsvService.setStaffPermissionProvider(new StubStaffPermissionProvider(true));
            result = WarrantyClaimCsvService.prepareCsv(saved.Id);
        }
        Test.stopTest();

        System.assert(result.fileName.endsWith('.csv'));
        System.assert(result.csvContent.startsWith('"Manufacturer","Case Number","Serial Number"'));
        System.assert(result.csvContent.contains('"DEV SIM — Manufacturer B"'));
        System.assert(result.csvContent.contains('"\'=1+1, ""bad"""'),
            'CSV values are escaped and spreadsheet formula prefixes are neutralized.');
        Case audit = [
            SELECT Warranty_Csv_Prepared_At__c, Warranty_Csv_Prepared_By__c
            FROM Case WHERE Id = :saved.Id WITH SYSTEM_MODE LIMIT 1
        ];
        System.assertNotEquals(null, audit.Warranty_Csv_Prepared_At__c);
        System.assertEquals(caseOwner.Id, audit.Warranty_Csv_Prepared_By__c);
    }

    private static Boolean submitIsRejected(
        String model,
        String manufacturerKey,
        String serialNumber,
        Date inServiceDate,
        String problemDetails,
        String photoFileName,
        String photoBase64,
        String submissionKey
    ) {
        try {
            WarrantyClaimController.submitClaim(
                model, manufacturerKey, serialNumber, null, inServiceDate, problemDetails,
                photoFileName, photoBase64, submissionKey, null, null
            );
        } catch (AuraHandledException expected) {
            return true;
        }
        return false;
    }

    private static String repeatCharacter(String value, Integer count) {
        String result = '';
        for (Integer index = 0; index < count; index++) {
            result += value;
        }
        return result;
    }

    @IsTest
    static void buyerTrackingReturnsOnlyAccountScopedMappedFields() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        WarrantyClaimController.setBuyerContextProvider(
            new StubBuyerContextProvider(fixture.buyerAccountId, fixture.buyerContactId)
        );
        Order otherOrder = [SELECT AccountId FROM Order WHERE Id = :fixture.otherAccountOrderId WITH SYSTEM_MODE LIMIT 1];
        List<Case> claims = new List<Case>{
            new Case(AccountId = fixture.buyerAccountId, ContactId = fixture.buyerContactId,
                Status = 'New', Origin = 'Web', Subject = 'Tracked warranty claim',
                Warranty_Submission_Key__c = keyFor('buyer-tracking-own'),
                Warranty_Claim_Status_Code__c = 'DEV_SIM_DECISION_RECORDED',
                Warranty_Manufacturer_Decision_Code__c = 'DEV_SIM_APPROVED',
                Warranty_Mfr_Response_Summary__c = 'Internal-only manufacturer note'),
            new Case(AccountId = otherOrder.AccountId, Status = 'New', Origin = 'Web',
                Subject = 'Other account warranty claim',
                Warranty_Submission_Key__c = keyFor('buyer-tracking-other'),
                Warranty_Claim_Status_Code__c = 'DEV_SIM_UNDER_REVIEW')
        };
        Database.insert(claims, AccessLevel.SYSTEM_MODE);

        Test.startTest();
        List<WarrantyClaimBuyerStatus> visible = WarrantyClaimController.getMyClaimStatuses();
        Test.stopTest();

        System.assertEquals(1, visible.size(), 'The buyer receives only warranty claims for the account derived from their Contact.');
        System.assertEquals('Decision recorded', visible[0].statusLabel);
        System.assertEquals('Approved', visible[0].decisionLabel);
        String buyerPayload = JSON.serialize(visible[0]);
        System.assert(!buyerPayload.contains('responseSummary'), 'Internal manufacturer fields are not part of the buyer DTO.');
        System.assert(!buyerPayload.contains('Internal-only manufacturer note'));
    }

    @IsTest
    static void csvRejectsIncompleteRequiredMappingWithoutPreparingAFile() {
        WarrantyClaimTestDataFactory.Fixture fixture = WarrantyClaimTestDataFactory.createFixture();
        Case incomplete = new Case(
            AccountId = fixture.buyerAccountId,
            ContactId = fixture.buyerContactId,
            Status = 'New',
            Origin = 'Web',
            Subject = 'Incomplete warranty CSV claim',
            Warranty_Submission_Key__c = keyFor('csv-incomplete'),
            Warranty_Manufacturer__c = 'DEV_SIM_A',
            Warranty_Model__c = 'Model A',
            Warranty_Problem_Details__c = 'Problem recorded'
        );
        Database.insert(incomplete, AccessLevel.SYSTEM_MODE);
        Case persisted = [SELECT OwnerId FROM Case WHERE Id = :incomplete.Id WITH SYSTEM_MODE LIMIT 1];
        User staffUser = [SELECT Id FROM User WHERE Id = :persisted.OwnerId WITH SYSTEM_MODE LIMIT 1];
        System.runAs(staffUser) {
            WarrantyClaimTestDataFactory.assignPermissionSet(STAFF_PERMISSION_SET, staffUser.Id);
        }
        String errorMessage;

        Test.startTest();
        System.runAs(staffUser) {
            WarrantyClaimCsvService.setStaffPermissionProvider(new StubStaffPermissionProvider(true));
            try {
                WarrantyClaimCsvService.prepareCsv(incomplete.Id);
            } catch (AuraHandledException expected) {
                errorMessage = expected.getMessage();
            }
        }
        Test.stopTest();

        System.assert(errorMessage.contains('Serial Number'), 'The missing mapped serial field is named for staff.');
        System.assert(errorMessage.contains('Date Placed in Service'), 'The missing mapped service date is named for staff.');
        Case unchanged = [SELECT Warranty_Csv_Prepared_At__c, Warranty_Csv_Prepared_By__c FROM Case WHERE Id = :incomplete.Id WITH SYSTEM_MODE];
        System.assertEquals(null, unchanged.Warranty_Csv_Prepared_At__c, 'A partial CSV is not marked prepared.');
        System.assertEquals(null, unchanged.Warranty_Csv_Prepared_By__c);
    }

    private static String keyFor(String seed) {
        String hex = EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(seed))).toLowerCase();
        return hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-4'
            + hex.substring(13, 16) + '-a' + hex.substring(17, 20) + '-' + hex.substring(20, 32);
    }
}
