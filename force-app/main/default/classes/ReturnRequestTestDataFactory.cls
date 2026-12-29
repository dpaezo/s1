@IsTest
public class ReturnRequestTestDataFactory {
    public class Fixture {
        public Id buyerAccountId;
        public Id buyerContactId;
        public Id buyerBranchId;
        public Id otherAccountContactId;
        public Id buyerOrderId;
        public Id otherAccountOrderId;
        public Id otherOrderLineId;
        public List<Id> buyerLineIds = new List<Id>();
    }

    public static Fixture createFixture() {
        Fixture fixture = new Fixture();

        Branch__c buyerBranch = new Branch__c(
            Name = 'Buyer Home Branch',
            Accepts_Hazmat_Dropoff__c = true,
            Dropoff_Email__c = 'branch@example.test'
        );
        Database.insert(buyerBranch, AccessLevel.SYSTEM_MODE);

        Account buyerAccount = new Account(
            Name = 'Return Request Buyer Test',
            Home_Branch__c = buyerBranch.Id,
            Restocking_Fee_Source_Status__c = 'VALID',
            Restocking_Fee_Source_Last_Synced_At__c = Datetime.now()
        );
        Account otherAccount = new Account(
            Name = 'Other Return Buyer Test',
            Restocking_Fee_Source_Status__c = 'VALID',
            Restocking_Fee_Source_Last_Synced_At__c = Datetime.now()
        );
        Database.insert(new List<Account>{ buyerAccount, otherAccount }, AccessLevel.SYSTEM_MODE);

        List<Contact> contacts = new List<Contact>{
            new Contact(LastName = 'Return Buyer', AccountId = buyerAccount.Id, Email = 'buyer@example.test'),
            new Contact(LastName = 'Other Return Buyer', AccountId = otherAccount.Id)
        };
        Database.insert(contacts, AccessLevel.SYSTEM_MODE);

        Product2 product = new Product2(
            Name = 'Return Request Test Product',
            IsActive = true,
            Hazmat__c = false
        );
        Database.insert(product, AccessLevel.SYSTEM_MODE);

        Id standardPricebookId = Test.getStandardPricebookId();
        Database.update(new Pricebook2(Id = standardPricebookId, IsActive = true), AccessLevel.SYSTEM_MODE);
        PricebookEntry entry = new PricebookEntry(
            Pricebook2Id = standardPricebookId,
            Product2Id = product.Id,
            UnitPrice = 10,
            IsActive = true,
            UseStandardPrice = false
        );
        Database.insert(entry, AccessLevel.SYSTEM_MODE);

        List<Order> orders = new List<Order>{
            new Order(
                AccountId = buyerAccount.Id,
                EffectiveDate = Date.today(),
                Pricebook2Id = standardPricebookId,
                Status = 'Draft',
                Return_Order_Type__c = 'STANDARD'
            ),
            new Order(
                AccountId = buyerAccount.Id,
                EffectiveDate = Date.today(),
                Pricebook2Id = standardPricebookId,
                Status = 'Draft',
                Return_Order_Type__c = 'STANDARD'
            ),
            new Order(
                AccountId = otherAccount.Id,
                EffectiveDate = Date.today(),
                Pricebook2Id = standardPricebookId,
                Status = 'Draft',
                Return_Order_Type__c = 'STANDARD'
            )
        };
        Database.insert(orders, AccessLevel.SYSTEM_MODE);

        List<OrderItem> lines = new List<OrderItem>{
            new OrderItem(OrderId = orders[0].Id, PricebookEntryId = entry.Id, Quantity = 2, Shipped_Quantity__c = 2, ERP_Line_Number__c = 'ERP-1001', UnitPrice = 10, Ship_Date__c = Date.today(), Category_Code__c = 'FST', Return_Condition__c = 'NEW'),
            new OrderItem(OrderId = orders[0].Id, PricebookEntryId = entry.Id, Quantity = 1, Shipped_Quantity__c = 1, ERP_Line_Number__c = 'ERP-1002', UnitPrice = 10, Ship_Date__c = Date.today(), Category_Code__c = 'FST', Return_Condition__c = 'NEW'),
            new OrderItem(OrderId = orders[1].Id, PricebookEntryId = entry.Id, Quantity = 3, Shipped_Quantity__c = 3, ERP_Line_Number__c = 'ERP-2001', UnitPrice = 10, Ship_Date__c = Date.today(), Category_Code__c = 'FST', Return_Condition__c = 'NEW'),
            new OrderItem(OrderId = orders[2].Id, PricebookEntryId = entry.Id, Quantity = 4, Shipped_Quantity__c = 4, ERP_Line_Number__c = 'ERP-3001', UnitPrice = 10, Ship_Date__c = Date.today(), Category_Code__c = 'FST', Return_Condition__c = 'NEW')
        };
        Database.insert(lines, AccessLevel.SYSTEM_MODE);

        fixture.buyerAccountId = buyerAccount.Id;
        fixture.buyerContactId = contacts[0].Id;
        fixture.buyerBranchId = buyerBranch.Id;
        fixture.otherAccountContactId = contacts[1].Id;
        fixture.buyerOrderId = orders[0].Id;
        fixture.otherAccountOrderId = orders[2].Id;
        fixture.buyerLineIds.add(lines[0].Id);
        fixture.buyerLineIds.add(lines[1].Id);
        fixture.otherOrderLineId = lines[2].Id;
        return fixture;
    }

    public static Return_Request__c createRmaRequest(
        Fixture fixture,
        List<Id> sourceLineIds,
        Boolean approved,
        Boolean hazmat,
        String approvedReasonCode
    ) {
        String correlationValue = 'DP5-' + String.valueOf(Crypto.getRandomLong());
        Datetime requestedAt = Datetime.now();
        Return_Request__c requestRecord = new Return_Request__c(
            Order__c = fixture.buyerOrderId,
            Buyer_Contact__c = fixture.buyerContactId,
            Status__c = 'Requested',
            Current_Status_Effective_At__c = requestedAt,
            Current_Status_Source__c = 'DP1',
            Current_Status_Source_Reference__c = correlationValue.left(36),
            Branch_Notification_Status__c = 'Pending',
            Approval_Status__c = approved == true ? 'Approved' : 'Pending',
            Submission_Correlation_Id__c = correlationValue.left(36),
            Pending_Submission_Fingerprint__c = EncodingUtil.convertToHex(
                Crypto.generateDigest('SHA-256', Blob.valueOf(correlationValue))
            )
        );
        Database.insert(requestRecord, AccessLevel.SYSTEM_MODE);

        List<OrderItem> sourceLines = [
            SELECT Id, ERP_Line_Number__c, Shipped_Quantity__c
            FROM OrderItem
            WHERE Id IN :sourceLineIds AND OrderId = :fixture.buyerOrderId
            WITH SYSTEM_MODE
            ORDER BY OrderItemNumber, Id
        ];
        List<Return_Request_Line__c> requestLines = new List<Return_Request_Line__c>();
        for (OrderItem sourceLine : sourceLines) {
            requestLines.add(new Return_Request_Line__c(
                Return_Request__c = requestRecord.Id,
                Source_Order_Item__c = sourceLine.Id,
                Requested_Quantity__c = sourceLine.Shipped_Quantity__c,
                ERP_Line_Number__c = sourceLine.ERP_Line_Number__c,
                Reason_Code__c = approvedReasonCode,
                Approved_Quantity__c = approved == true ? sourceLine.Shipped_Quantity__c : null,
                Approved_Reason_Code__c = approved == true ? approvedReasonCode : null,
                Return_Route_Code__c = hazmat == true
                    ? 'HAZMAT_HOME_BRANCH_DROPOFF'
                    : 'CARRIER_LABEL_PENDING',
                Return_Route_Destination__c = hazmat == true ? 'Buyer Home Branch' : null,
                Return_Route_Branch__c = hazmat == true ? fixture.buyerBranchId : null
            ));
        }
        Database.insert(requestLines, AccessLevel.SYSTEM_MODE);
        return requestRecord;
    }

    public static void assignPermissionSet(String permissionSetName) {
        List<PermissionSet> permissionSets = [
            SELECT Id
            FROM PermissionSet
            WHERE Name = :permissionSetName
            LIMIT 1
        ];
        System.assertEquals(1, permissionSets.size());
        Database.insert(new PermissionSetAssignment(
            AssigneeId = UserInfo.getUserId(),
            PermissionSetId = permissionSets[0].Id
        ), AccessLevel.SYSTEM_MODE);
    }
}
