public with sharing class ReturnRequestController {
    public interface BuyerAccountProvider {
        Id getBuyerAccountId();
    }

    private class CurrentUserBuyerAccountProvider implements BuyerAccountProvider {
        public Id getBuyerAccountId() {
            List<User> currentUsers = [
                SELECT ContactId
                FROM User
                WHERE Id = :UserInfo.getUserId()
                LIMIT 1
            ];
            List<SObject> readableUsers = Security.stripInaccessible(
                AccessType.READABLE,
                currentUsers,
                false
            ).getRecords();
            if (readableUsers.isEmpty()) {
                return null;
            }

            User currentUser = (User) readableUsers[0];
            if (currentUser.ContactId == null) {
                return null;
            }

            List<Contact> contacts = [
                SELECT AccountId
                FROM Contact
                WHERE Id = :currentUser.ContactId
                LIMIT 1
            ];
            List<SObject> readableContacts = Security.stripInaccessible(
                AccessType.READABLE,
                contacts,
                false
            ).getRecords();
            if (readableContacts.isEmpty()) {
                return null;
            }

            return accountIdFromContact(currentUser, (Contact) readableContacts[0]);
        }
    }

    public class OrderLineOption {
        @AuraEnabled public Id lineId { get; set; }
        @AuraEnabled public String orderItemNumber { get; set; }
        @AuraEnabled public String productName { get; set; }
        @AuraEnabled public Decimal quantity { get; set; }
        @AuraEnabled public String eligibilityStatus { get; set; }
        @AuraEnabled public String statusLabel { get; set; }
        @AuraEnabled public String eligibilityReason { get; set; }
        @AuraEnabled public String returnMethod { get; set; }
        @AuraEnabled public String destinationName { get; set; }
        @AuraEnabled public Boolean eligibleForOrdinaryReturn { get; set; }
    }

    @TestVisible
    private static BuyerAccountProvider buyerAccountProvider = new CurrentUserBuyerAccountProvider();

    @AuraEnabled
    public static List<OrderLineOption> getOrderLines(Id orderId) {
        assertBuyerCanAccessOrder(orderId);
        List<OrderLineOption> options = new List<OrderLineOption>();
        try {
            for (OrderItem item : [
                SELECT Id, OrderId, OrderItemNumber, Product2.Name, Product2.Hazmat__c, Quantity,
                    Ship_Date__c, Release_Ship_Date__c, Category_Code__c, Return_Condition__c,
                    Order.Return_Order_Type__c, Order.Account.Home_Branch__r.Name,
                    Order.Account.Home_Branch__r.Accepts_Hazmat_Dropoff__c
                FROM OrderItem
                WHERE OrderId = :orderId
                WITH USER_MODE
                ORDER BY OrderItemNumber
            ]) {
                options.add(toOrderLineOption(item));
            }
        } catch (Exception error) {
            throw handled(Label.Return_Request_Load_Error);
        }
        return options;
    }

    @AuraEnabled
    public static Id submitReturn(Id orderId, List<Id> sourceOrderItemIds) {
        assertBuyerCanAccessOrder(orderId);
        if (sourceOrderItemIds == null || sourceOrderItemIds.isEmpty()) {
            throw handled(Label.Return_Request_Select_Line_Error);
        }

        Set<Id> selectedLineIds = new Set<Id>();
        for (Id sourceOrderItemId : sourceOrderItemIds) {
            if (sourceOrderItemId == null) {
                throw handled(Label.Return_Request_Invalid_Line_Error);
            }
            if (!selectedLineIds.add(sourceOrderItemId)) {
                throw handled(Label.Return_Request_Duplicate_Line_Error);
            }
        }

        List<OrderItem> selectedLines;
        try {
            selectedLines = [
                SELECT Id, OrderId, OrderItemNumber, Product2.Name, Product2.Hazmat__c, Quantity,
                    Ship_Date__c, Release_Ship_Date__c, Category_Code__c, Return_Condition__c,
                    Order.Return_Order_Type__c, Order.Account.Home_Branch__r.Name,
                    Order.Account.Home_Branch__r.Accepts_Hazmat_Dropoff__c
                FROM OrderItem
                WHERE Id IN :selectedLineIds
                    AND OrderId = :orderId
                WITH USER_MODE
            ];
        } catch (Exception error) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }
        if (selectedLines.size() != selectedLineIds.size()) {
            throw handled(Label.Return_Request_Invalid_Line_Error);
        }

        for (OrderItem selectedLine : selectedLines) {
            ReturnEligibilityService.Result evaluation = evaluateLine(selectedLine);
            if (evaluation.eligibleForOrdinaryReturn != true) {
                throw handled(String.format(
                    Label.Return_Request_Revalidation_Error,
                    new List<String>{ selectedLine.OrderItemNumber, evaluation.reason }
                ));
            }
        }

        Return_Request__c request = new Return_Request__c(
            Order__c = orderId,
            Status__c = 'Requested'
        );
        Savepoint transactionStart = Database.setSavepoint();
        try {
            // S1-STANDARD-EXCEPTION security.user-mode-dml: Buyers receive class access only, not direct CRUD on the tracking objects. These inserts are the only buyer write path and use only records built after order, line, access, and eligibility checks.
            Database.insert(request, AccessLevel.SYSTEM_MODE);
            List<Return_Request_Line__c> requestLines = new List<Return_Request_Line__c>();
            for (OrderItem selectedLine : selectedLines) {
                requestLines.add(new Return_Request_Line__c(
                    Return_Request__c = request.Id,
                    Source_Order_Item__c = selectedLine.Id
                ));
            }
            Database.insert(requestLines, AccessLevel.SYSTEM_MODE);
        } catch (Exception error) {
            Database.rollback(transactionStart);
            throw handled(Label.Return_Request_Submit_Error);
        }
        return request.Id;
    }

    @TestVisible
    private static void setBuyerAccountProvider(BuyerAccountProvider provider) {
        buyerAccountProvider = provider == null ? new CurrentUserBuyerAccountProvider() : provider;
    }

    @TestVisible
    private static Id resolveBuyerAccountId() {
        return buyerAccountProvider.getBuyerAccountId();
    }

    @TestVisible
    private static Id accountIdFromContact(User currentUser, Contact currentContact) {
        if (currentUser == null || currentUser.ContactId == null || currentContact == null
            || currentContact.Id != currentUser.ContactId) {
            return null;
        }
        return currentContact.AccountId;
    }

    private static OrderLineOption toOrderLineOption(OrderItem item) {
        ReturnEligibilityService.Result evaluation = evaluateLine(item);
        OrderLineOption option = new OrderLineOption();
        option.lineId = item.Id;
        option.orderItemNumber = item.OrderItemNumber;
        option.productName = item.Product2 == null ? null : item.Product2.Name;
        option.quantity = item.Quantity;
        option.eligibilityStatus = evaluation.status;
        option.statusLabel = evaluation.statusLabel;
        option.eligibilityReason = evaluation.reason;
        option.returnMethod = evaluation.returnMethod;
        option.destinationName = evaluation.destinationName;
        option.eligibleForOrdinaryReturn = evaluation.eligibleForOrdinaryReturn;
        return option;
    }

    private static ReturnEligibilityService.Result evaluateLine(OrderItem item) {
        String homeBranchName;
        Boolean homeBranchAcceptsHazmat;
        if (item.Order != null && item.Order.Account != null
            && item.Order.Account.Home_Branch__r != null) {
            homeBranchName = item.Order.Account.Home_Branch__r.Name;
            homeBranchAcceptsHazmat = item.Order.Account.Home_Branch__r.Accepts_Hazmat_Dropoff__c;
        }
        return ReturnEligibilityService.evaluate(
            item.Ship_Date__c,
            item.Release_Ship_Date__c,
            item.Order == null ? null : item.Order.Return_Order_Type__c,
            item.Category_Code__c,
            item.Return_Condition__c,
            item.Product2 == null ? false : item.Product2.Hazmat__c,
            homeBranchName,
            homeBranchAcceptsHazmat
        );
    }

    private static void assertBuyerCanAccessOrder(Id orderId) {
        if (orderId == null) {
            throw handled(Label.Return_Request_Order_Unavailable);
        }

        Id buyerAccountId;
        try {
            buyerAccountId = resolveBuyerAccountId();
        } catch (Exception error) {
            throw handled(Label.Return_Request_Buyer_Context_Error);
        }
        if (buyerAccountId == null) {
            throw handled(Label.Return_Request_Buyer_Context_Error);
        }

        List<Order> orders;
        try {
            orders = [
                SELECT Id, AccountId
                FROM Order
                WHERE Id = :orderId
                WITH USER_MODE
                LIMIT 1
            ];
        } catch (Exception error) {
            throw handled(Label.Return_Request_Order_Unavailable);
        }
        if (orders.isEmpty() || orders[0].AccountId != buyerAccountId) {
            throw handled(Label.Return_Request_Order_Unavailable);
        }
    }

    private static AuraHandledException handled(String message) {
        AuraHandledException handledException = new AuraHandledException(message);
        handledException.setMessage(message);
        return handledException;
    }
}
