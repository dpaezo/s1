@IsTest
private class ReturnWorkQueueControllerTest {
    @IsTest
    static void thresholdAndAgingBoundariesAreStrict() {
        Decimal firstLine = 1500.25;
        Decimal secondLine = 499.75;
        Decimal exactThreshold = (firstLine + secondLine).setScale(2);
        System.assertEquals(false, ReturnRequestApprovalService.requiresApproval(1999.99));
        System.assertEquals(false, ReturnRequestApprovalService.requiresApproval(exactThreshold));
        System.assertEquals(true, ReturnRequestApprovalService.requiresApproval(exactThreshold + 0.01));
        System.assertEquals('Approved', ReturnRequestApprovalService.initialApprovalStatus(1999.99));
        System.assertEquals('Approved', ReturnRequestApprovalService.initialApprovalStatus(exactThreshold));
        System.assertEquals('Pending', ReturnRequestApprovalService.initialApprovalStatus(exactThreshold + 0.01));

        Datetime issuedAt = Datetime.newInstance(2026, 1, 1, 12, 0, 0);
        Datetime exactlyTenDays = issuedAt.addDays(10);
        System.assertEquals(false, ReturnRequestApprovalService.isOverdue(issuedAt, exactlyTenDays));
        System.assertEquals(true, ReturnRequestApprovalService.isOverdue(issuedAt, exactlyTenDays.addSeconds(1)));
        System.assertEquals(false, ReturnRequestApprovalService.isOverdue(null, exactlyTenDays.addDays(1)));
    }

    @IsTest
    static void authorizedApproverCanDecideAndAuditReasonActorAndTime() {
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Approver');
        ReturnRequestApprovalService.configuredApproverUsernameOverride = '';
        System.assertEquals(false, ReturnRequestApprovalService.hasConfiguredApprover());
        System.assertEquals(false, ReturnRequestApprovalService.isCurrentApprover());
        ReturnRequestApprovalService.configuredApproverUsernameOverride = UserInfo.getUserName();
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0] }, false, false, 'WRONG ITEM SHIPPED'
        );
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Approval_Requested_Value__c = 2000.01
        ), AccessLevel.SYSTEM_MODE);

        Test.startTest();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            ReturnWorkQueueController.decide(requestRecord.Id, 'Approved', 'Verified high-value return.');
        }
        Test.stopTest();

        Return_Request__c saved = [
            SELECT Approval_Status__c, Approval_Decision_Reason__c, Approval_Decision_By__c,
                   Approval_Decision_At__c, Approval_Requested_Value__c
            FROM Return_Request__c
            WHERE Id = :requestRecord.Id
            WITH SYSTEM_MODE
        ];
        System.assertEquals('Approved', saved.Approval_Status__c);
        System.assertEquals('Verified high-value return.', saved.Approval_Decision_Reason__c);
        System.assertEquals(UserInfo.getUserId(), saved.Approval_Decision_By__c);
        System.assertNotEquals(null, saved.Approval_Decision_At__c);
        System.assertEquals(2000.01, saved.Approval_Requested_Value__c);
    }

    @IsTest
    static void rejectionRequiresReasonAndOnlyConfiguredPermissionCanDecide() {
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Approver');
        ReturnRequestApprovalService.configuredApproverUsernameOverride = UserInfo.getUserName();
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0] }, false, false, 'WRONG ITEM SHIPPED'
        );
        Database.update(new Return_Request__c(Id = requestRecord.Id, Approval_Requested_Value__c = 2400), AccessLevel.SYSTEM_MODE);
        Boolean reasonRequired = false;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            try {
                ReturnWorkQueueController.decide(requestRecord.Id, 'Rejected', '  ');
            } catch (AuraHandledException expected) {
                reasonRequired = true;
            }
        }
        System.assertEquals(true, reasonRequired, 'A rejection without a reason must not be saved.');

        System.runAs(new User(Id = UserInfo.getUserId())) {
            ReturnWorkQueueController.decide(requestRecord.Id, 'Rejected', 'Return documentation is incomplete.');
        }
        Return_Request__c saved = [
            SELECT Approval_Status__c, Approval_Decision_Reason__c, Approval_Decision_By__c
            FROM Return_Request__c WHERE Id = :requestRecord.Id WITH SYSTEM_MODE
        ];
        System.assertEquals('Rejected', saved.Approval_Status__c);
        System.assertEquals('Return documentation is incomplete.', saved.Approval_Decision_Reason__c);
        System.assertEquals(UserInfo.getUserId(), saved.Approval_Decision_By__c);

        Return_Request__c stillPendingRequest = ReturnRequestTestDataFactory.createRmaRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0] }, false, false, 'WRONG ITEM SHIPPED'
        );
        Database.update(new Return_Request__c(Id = stillPendingRequest.Id, Approval_Requested_Value__c = 2500), AccessLevel.SYSTEM_MODE);
        ReturnRequestApprovalService.configuredApproverUsernameOverride = 'not-the-current-user';
        Boolean wrongUserRejected = false;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            try {
                ReturnWorkQueueController.decide(stillPendingRequest.Id, 'Approved', 'Attempt unauthorized decision.');
            } catch (AuraHandledException expected) {
                wrongUserRejected = true;
            }
        }
        System.assertEquals(true, wrongUserRejected, 'A different identity cannot decide an open pending request.');
        Return_Request__c stillPendingSaved = [
            SELECT Approval_Status__c FROM Return_Request__c
            WHERE Id = :stillPendingRequest.Id WITH SYSTEM_MODE
        ];
        System.assertEquals('Pending', stillPendingSaved.Approval_Status__c);
    }

    @IsTest
    static void configuredApproverCannotDecideAnUnsharedReturn() {
        Profile leastPrivilegeProfile = [
            SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1
        ];
        User approverUser = new User(
            Alias = 'retapprv',
            Email = 'return.approver@example.invalid',
            EmailEncodingKey = 'UTF-8',
            LastName = 'Return Approver',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = leastPrivilegeProfile.Id,
            TimeZoneSidKey = 'America/Los_Angeles',
            Username = 'return.approver.' + UserInfo.getUserId() + '@example.invalid',
            CommunityNickname = 'returnappr' + UserInfo.getUserId().substring(0, 5)
        );
        insert approverUser;
        List<PermissionSet> permissionSets = [
            SELECT Id FROM PermissionSet WHERE Name IN ('Return_Request_Staff', 'Return_Request_Approver')
        ];
        List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
        for (PermissionSet permissionSetRecord : permissionSets) {
            assignments.add(new PermissionSetAssignment(AssigneeId = approverUser.Id, PermissionSetId = permissionSetRecord.Id));
        }
        Database.insert(assignments, AccessLevel.SYSTEM_MODE);
        ReturnRequestApprovalService.configuredApproverUsernameOverride = approverUser.Username;

        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0] }, false, false, 'WRONG ITEM SHIPPED'
        );
        Database.update(new Return_Request__c(Id = requestRecord.Id, Approval_Requested_Value__c = 2200), AccessLevel.SYSTEM_MODE);
        Boolean accessDenied = false;
        System.runAs(approverUser) {
            System.assertEquals(true, FeatureManagement.checkPermission('Access_Return_Work_Queue'));
            System.assertEquals(true, FeatureManagement.checkPermission('Approve_High_Value_Returns'));
            System.assertEquals(true, ReturnRequestApprovalService.hasConfiguredApprover());
            System.assertEquals(true, ReturnRequestApprovalService.isCurrentApprover());
            try {
                ReturnWorkQueueController.decide(requestRecord.Id, 'Approved', 'Attempt on unshared record.');
            } catch (AuraHandledException expected) {
                accessDenied = true;
            }
        }
        System.assertEquals(true, accessDenied, 'Configured approver must still have record access.');
        Return_Request__c saved = [
            SELECT Approval_Status__c FROM Return_Request__c
            WHERE Id = :requestRecord.Id WITH SYSTEM_MODE
        ];
        System.assertEquals('Pending', saved.Approval_Status__c);
    }

    @IsTest
    static void workQueueUsesAssignedBranchAndConfirmedRmaIssuedEventForAge() {
        ReturnRequestTestDataFactory.assignPermissionSet('Return_Request_Staff');
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0] }, true, true, 'WRONG ITEM SHIPPED'
        );
        Datetime issuedAt = Datetime.now().addDays(-11);
        Database.update(new Return_Request__c(
            Id = requestRecord.Id,
            Status__c = 'RMA Issued',
            RMA_Number__c = 'TEST-RMA-AGING',
            Current_Status_Effective_At__c = issuedAt,
            Current_Status_Source__c = 'DP5_SIMULATION',
            Current_Status_Source_Reference__c = 'aging-test'
        ), AccessLevel.SYSTEM_MODE);
        ReturnRequestStatusHistoryService.recordTransition(
            requestRecord.Id, 'Requested', 'RMA Issued', 'DP5_SIMULATION', 'aging-test', issuedAt, false
        );

        List<Map<String, Object>> rows;
        List<Map<String, Object>> allOverdueRows;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            rows = ReturnWorkQueueController.getWorkItems(fixture.buyerBranchId, 'OVER_10_DAYS');
            allOverdueRows = ReturnWorkQueueController.getWorkItems(null, 'OVER_10_DAYS');
        }
        System.assertEquals(1, rows.size());
        System.assertEquals(true, rows[0].get('overdue'));
        System.assertEquals(11, rows[0].get('ageDays'));
        System.assertEquals('RMA Issued', rows[0].get('status'));
        System.assertEquals('Approved', rows[0].get('approvalStatus'));
        System.assertEquals(1, ((List<Object>) rows[0].get('branches')).size());
        System.assertEquals(true, allOverdueRows.size() >= rows.size());
    }

    @IsTest
    static void feeSnapshotCannotBeChangedAfterRequestCreation() {
        ReturnRequestTestDataFactory.Fixture fixture = ReturnRequestTestDataFactory.createFixture();
        Return_Request__c requestRecord = ReturnRequestTestDataFactory.createRmaRequest(
            fixture, new List<Id>{ fixture.buyerLineIds[0] }, true, false, 'WRONG ITEM SHIPPED'
        );
        Return_Request_Line__c line = [
            SELECT Id, Restocking_Fee_Amount__c, Restocking_Fee_Basis__c, Restocking_Fee_Rate__c,
                   Restocking_Fee_Outcome__c, Restocking_Fee_Calculated_At__c
            FROM Return_Request_Line__c
            WHERE Return_Request__c = :requestRecord.Id WITH SYSTEM_MODE LIMIT 1
        ];
        List<Return_Request_Line__c> attemptedChanges = new List<Return_Request_Line__c>{
            new Return_Request_Line__c(Id = line.Id, Restocking_Fee_Amount__c = line.Restocking_Fee_Amount__c == null ? 1 : line.Restocking_Fee_Amount__c + 1),
            new Return_Request_Line__c(Id = line.Id, Restocking_Fee_Basis__c = line.Restocking_Fee_Basis__c == null ? 1 : line.Restocking_Fee_Basis__c + 1),
            new Return_Request_Line__c(Id = line.Id, Restocking_Fee_Rate__c = line.Restocking_Fee_Rate__c == null ? 1 : line.Restocking_Fee_Rate__c + 1),
            new Return_Request_Line__c(Id = line.Id, Restocking_Fee_Outcome__c = line.Restocking_Fee_Outcome__c == 'WAIVED' ? 'CHARGED' : 'WAIVED'),
            new Return_Request_Line__c(Id = line.Id, Restocking_Fee_Calculated_At__c = line.Restocking_Fee_Calculated_At__c == null ? Datetime.now() : line.Restocking_Fee_Calculated_At__c.addSeconds(1))
        };
        for (Return_Request_Line__c attemptedChange : attemptedChanges) {
            Database.SaveResult updateResult = Database.update(attemptedChange, false, AccessLevel.SYSTEM_MODE);
            System.assertEquals(false, updateResult.isSuccess(), 'Every fee snapshot field must be immutable after creation.');
            System.assertEquals('FIELD_CUSTOM_VALIDATION_EXCEPTION', String.valueOf(updateResult.getErrors()[0].getStatusCode()));
        }
    }
}
