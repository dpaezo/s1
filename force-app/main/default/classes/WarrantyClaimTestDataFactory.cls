@IsTest
public class WarrantyClaimTestDataFactory {
    public class Fixture {
        public Id buyerAccountId;
        public Id buyerContactId;
        public Id buyerOrderId;
        public Id buyerOrderItemId;
        public Id otherAccountOrderId;
    }

    public static Fixture createFixture() {
        List<Account> accounts = new List<Account>{
            new Account(Name = 'Warranty test buyer'),
            new Account(Name = 'Different warranty test buyer')
        };
        insert accounts;
        List<Contact> contacts = new List<Contact>{
            new Contact(LastName = 'Buyer', AccountId = accounts[0].Id),
            new Contact(LastName = 'Other Buyer', AccountId = accounts[1].Id)
        };
        insert contacts;

        Id standardPricebookId = Test.getStandardPricebookId();
        update new Pricebook2(Id = standardPricebookId, IsActive = true);
        Product2 product = new Product2(Name = 'Warranty Test Product', IsActive = true);
        insert product;
        PricebookEntry pricebookEntry = new PricebookEntry(
            Pricebook2Id = standardPricebookId,
            Product2Id = product.Id,
            UnitPrice = 100,
            IsActive = true
        );
        insert pricebookEntry;

        List<Order> orders = new List<Order>{
            new Order(AccountId = accounts[0].Id, EffectiveDate = Date.today(),
                Pricebook2Id = standardPricebookId, Status = 'Draft'),
            new Order(AccountId = accounts[1].Id, EffectiveDate = Date.today(),
                Pricebook2Id = standardPricebookId, Status = 'Draft')
        };
        insert orders;
        OrderItem buyerLine = new OrderItem(
            OrderId = orders[0].Id,
            PricebookEntryId = pricebookEntry.Id,
            Quantity = 1,
            UnitPrice = 100
        );
        insert buyerLine;

        Fixture fixture = new Fixture();
        fixture.buyerAccountId = accounts[0].Id;
        fixture.buyerContactId = contacts[0].Id;
        fixture.buyerOrderId = orders[0].Id;
        fixture.buyerOrderItemId = buyerLine.Id;
        fixture.otherAccountOrderId = orders[1].Id;
        return fixture;
    }

    public static void assignPermissionSet(String permissionSetName, Id assigneeId) {
        List<PermissionSet> matches = [
            SELECT Id
            FROM PermissionSet
            WHERE Name = :permissionSetName
            LIMIT 1
        ];
        System.assertEquals(1, matches.size(), 'The named permission set must be part of the current validation change set.');
        insert new PermissionSetAssignment(
            AssigneeId = assigneeId,
            PermissionSetId = matches[0].Id
        );
    }

}
