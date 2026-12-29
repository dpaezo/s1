public with sharing class WarrantyClaimController {
    public class BuyerContext {
        public Id accountId;
        public Id contactId;
    }

    public interface BuyerContextProvider {
        BuyerContext getBuyerContext();
    }

    private class CurrentBuyerContextProvider implements BuyerContextProvider {
        public BuyerContext getBuyerContext() {
            List<User> users = [
                SELECT ContactId
                FROM User
                WHERE Id = :UserInfo.getUserId()
                LIMIT 1
            ];
            List<SObject> readableUsers = Security.stripInaccessible(
                AccessType.READABLE,
                users,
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
                SELECT Id, AccountId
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
            Contact buyerContact = (Contact) readableContacts[0];
            if (buyerContact.Id != currentUser.ContactId || buyerContact.AccountId == null) {
                return null;
            }

            BuyerContext context = new BuyerContext();
            context.accountId = buyerContact.AccountId;
            context.contactId = buyerContact.Id;
            return context;
        }
    }

    @TestVisible
    private static BuyerContextProvider buyerContextProvider = new CurrentBuyerContextProvider();

    @AuraEnabled(cacheable=true)
    public static List<WarrantyClaimBuyerStatus> getMyClaimStatuses() {
        BuyerContext buyer = resolveBuyerContext();
        if (buyer == null || buyer.accountId == null) {
            throw handled(Label.Warranty_Claim_Buyer_Context_Error);
        }
        // S1-STANDARD-EXCEPTION security.apex-user-mode: this with-sharing method filters by the Account derived from the signed-in buyer Contact and returns only mapped buyer-safe labels, never internal response notes or staff submission details.
        List<Case> claims = [
            SELECT CaseNumber, Warranty_Claim_Status_Code__c,
                Warranty_Manufacturer_Decision_Code__c
            FROM Case
            WHERE AccountId = :buyer.accountId AND Warranty_Submission_Key__c != null
            WITH SYSTEM_MODE
            ORDER BY LastModifiedDate DESC
            LIMIT 100
        ];
        List<WarrantyClaimBuyerStatus> result = new List<WarrantyClaimBuyerStatus>();
        for (Case claim : claims) {
            WarrantyClaimBuyerStatus status = new WarrantyClaimBuyerStatus();
            status.caseNumber = claim.CaseNumber;
            status.statusLabel = WarrantyClaimCodeMapService.buyerLabel(
                'PROGRESS', claim.Warranty_Claim_Status_Code__c, Label.Warranty_Claim_Tracking_Status_Pending
            );
            status.decisionLabel = WarrantyClaimCodeMapService.buyerLabel(
                'DECISION', claim.Warranty_Manufacturer_Decision_Code__c, ''
            );
            result.add(status);
        }
        return result;
    }

    @AuraEnabled(cacheable=true)
    public static List<WarrantyClaimManufacturerOption> getManufacturerOptions() {
        List<String> keys = new List<String>(Warranty_Manufacturer_Config__mdt.getAll().keySet());
        keys.sort();
        List<WarrantyClaimManufacturerOption> options = new List<WarrantyClaimManufacturerOption>();
        for (String key : keys) {
            Warranty_Manufacturer_Config__mdt config = Warranty_Manufacturer_Config__mdt.getAll().get(key);
            if (config != null && config.Enabled__c == true) {
                WarrantyClaimManufacturerOption option = new WarrantyClaimManufacturerOption();
                option.label = config.MasterLabel;
                option.value = config.DeveloperName;
                options.add(option);
            }
        }
        return options;
    }

    @AuraEnabled
    public static void submitClaim(
        String model,
        String manufacturerKey,
        String serialNumber,
        Date purchaseDate,
        Date inServiceDate,
        String problemDetails,
        String photoFileName,
        String photoBase64,
        String submissionKey,
        Id orderId,
        Id orderItemId
    ) {
        BuyerContext buyer = resolveBuyerContext();
        if (buyer == null || buyer.accountId == null || buyer.contactId == null) {
            throw handled(Label.Warranty_Claim_Buyer_Context_Error);
        }
        validateSubmission(model, manufacturerKey, serialNumber, inServiceDate,
            problemDetails, photoFileName, photoBase64, submissionKey, orderItemId != null);

        String normalizedManufacturer = String.isBlank(manufacturerKey) ? null : manufacturerKey.trim();
        if (normalizedManufacturer != null) {
            Warranty_Manufacturer_Config__mdt manufacturerConfig =
                Warranty_Manufacturer_Config__mdt.getAll().get(normalizedManufacturer);
            if (manufacturerConfig == null || manufacturerConfig.Enabled__c != true) {
                throw handled(Label.Warranty_Claim_Manufacturer_Unavailable);
            }
        }

        String orderNumber;
        String orderItemNumber;
        String persistedModel = String.isBlank(model) ? null : model.trim();
        if (orderItemId != null && orderId == null) {
            throw handled(Label.Warranty_Claim_Order_Unavailable);
        }
        if (orderId != null) {
            List<Order> orders;
            try {
                // S1-STANDARD-EXCEPTION security.apex-user-mode: this bounded lookup runs in the class's sharing context but uses SYSTEM_MODE because the buyer set grants no Order read permission; the account is matched to the signed-in Contact before Case creation.
                orders = [
                    SELECT Id, AccountId, OrderNumber
                    FROM Order
                    WHERE Id = :orderId
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
            } catch (Exception unavailableOrder) {
                throw handled(Label.Warranty_Claim_Order_Unavailable);
            }
            if (orders.isEmpty() || orders[0].AccountId != buyer.accountId) {
                throw handled(Label.Warranty_Claim_Order_Unavailable);
            }
            orderNumber = orders[0].OrderNumber;
            if (orderItemId != null) {
                List<OrderItem> orderItems;
                try {
                    // S1-STANDARD-EXCEPTION security.apex-user-mode: SYSTEM_MODE bypasses buyer OrderItem/Product2 object and field grants while the class's sharing still applies; the item is constrained to the verified Order.
                    orderItems = [
                        SELECT Id, OrderId, OrderItemNumber, Product2.Name
                        FROM OrderItem
                        WHERE Id = :orderItemId AND OrderId = :orderId
                        WITH SYSTEM_MODE
                        LIMIT 1
                    ];
                } catch (Exception unavailableOrderItem) {
                    throw handled(Label.Warranty_Claim_Order_Unavailable);
                }
                if (orderItems.isEmpty() || orderItems[0].Product2 == null
                    || String.isBlank(orderItems[0].Product2.Name)) {
                    throw handled(Label.Warranty_Claim_Order_Unavailable);
                }
                orderItemNumber = orderItems[0].OrderItemNumber;
                // The order line is authoritative when the storefront supplies one.
                persistedModel = orderItems[0].Product2.Name;
                if (persistedModel.length() > 120) {
                    throw handled(Label.Warranty_Claim_Model_Required);
                }
            }
        }

        String safePhotoName = sanitizePhotoName(photoFileName);
        Blob photoBytes;
        try {
            photoBytes = EncodingUtil.base64Decode(photoBase64);
        } catch (Exception invalidPhoto) {
            throw handled(Label.Warranty_Claim_Photo_Invalid);
        }
        if (photoBytes == null || photoBytes.size() == 0) {
            throw handled(Label.Warranty_Claim_Photo_Required);
        }

        String payloadFingerprint = fingerprint(
            persistedModel,
            normalizedManufacturer,
            serialNumber.trim(),
            purchaseDate,
            inServiceDate,
            problemDetails.trim(),
            safePhotoName,
            photoBase64,
            orderNumber,
            orderItemNumber
        );
        WarrantyClaimIdempotencyService.LookupResult priorClaim =
            WarrantyClaimIdempotencyService.find(submissionKey, buyer.contactId, buyer.accountId, payloadFingerprint);
        if (priorClaim.exists) {
            assertSameSubmission(priorClaim);
            return;
        }

        Savepoint transactionStart = Database.setSavepoint();
        try {
            Case claim = new Case(
                AccountId = buyer.accountId,
                ContactId = buyer.contactId,
                Status = 'New',
                Origin = 'Web',
                Subject = String.format(Label.Warranty_Claim_Case_Subject, new List<String>{ persistedModel }),
                Warranty_Model__c = persistedModel,
                Warranty_Manufacturer__c = normalizedManufacturer,
                Warranty_Serial_Number__c = serialNumber.trim(),
                Warranty_Serial_Source__c = Label.Warranty_Claim_Source_Buyer_Entered,
                Warranty_Purchase_Date__c = purchaseDate,
                Warranty_Purchase_Date_Source__c = purchaseDate == null
                    ? null
                    : Label.Warranty_Claim_Purchase_Date_Source_Receipt,
                Warranty_In_Service_Date__c = inServiceDate,
                Warranty_Problem_Details__c = problemDetails.trim(),
                Warranty_Order_Number__c = orderNumber,
                Warranty_Order_Item_Number__c = orderItemNumber,
                Warranty_Eligibility_Review_Required__c = true,
                Warranty_Submission_Key__c = submissionKey,
                Warranty_Submission_Fingerprint__c = payloadFingerprint
            );
            Database.DMLOptions assignmentOptions = new Database.DMLOptions();
            assignmentOptions.assignmentRuleHeader.useDefaultRule = true;
            claim.setOptions(assignmentOptions);
            // S1-STANDARD-EXCEPTION security.apex-user-mode: the caller is a verified buyer, Account/Contact are derived server-side, any supplied order is checked against that account, and internal idempotency fields must be written atomically with the Case. The class remains with sharing and exposes no claim read API.
            Database.insert(claim, AccessLevel.SYSTEM_MODE);
            Database.insert(new ContentVersion(
                Title = safePhotoName,
                PathOnClient = safePhotoName,
                VersionData = photoBytes,
                FirstPublishLocationId = claim.Id
            ), AccessLevel.SYSTEM_MODE);
        } catch (DmlException dmlError) {
            Database.rollback(transactionStart);
            if (isDuplicateKeyError(dmlError)) {
                WarrantyClaimIdempotencyService.LookupResult racedClaim =
                    WarrantyClaimIdempotencyService.find(submissionKey, buyer.contactId, buyer.accountId, payloadFingerprint);
                if (racedClaim.exists) {
                    assertSameSubmission(racedClaim);
                    return;
                }
            }
            throw handled(Label.Warranty_Claim_Submit_Failed);
        } catch (AuraHandledException handledError) {
            Database.rollback(transactionStart);
            throw handledError;
        } catch (Exception unexpectedError) {
            Database.rollback(transactionStart);
            throw handled(Label.Warranty_Claim_Submit_Failed);
        }
    }

    @TestVisible
    private static void setBuyerContextProvider(BuyerContextProvider provider) {
        buyerContextProvider = provider == null ? new CurrentBuyerContextProvider() : provider;
    }

    private static BuyerContext resolveBuyerContext() {
        try {
            return buyerContextProvider == null ? null : buyerContextProvider.getBuyerContext();
        } catch (Exception unavailableContext) {
            return null;
        }
    }

    private static void validateSubmission(
        String model,
        String manufacturerKey,
        String serialNumber,
        Date inServiceDate,
        String problemDetails,
        String photoFileName,
        String photoBase64,
        String submissionKey,
        Boolean modelProvidedByOrderItem
    ) {
        if ((!modelProvidedByOrderItem && String.isBlank(model))
            || (!String.isBlank(model) && model.trim().length() > 120)) {
            throw handled(Label.Warranty_Claim_Model_Required);
        }
        if (String.isBlank(serialNumber) || serialNumber.trim().length() > 100) {
            throw handled(Label.Warranty_Claim_Serial_Required);
        }
        if (inServiceDate == null) {
            throw handled(Label.Warranty_Claim_In_Service_Date_Required);
        }
        if (String.isBlank(problemDetails) || problemDetails.trim().length() > 32768) {
            throw handled(Label.Warranty_Claim_Problem_Required);
        }
        if (manufacturerKey != null && manufacturerKey.trim().length() > 80) {
            throw handled(Label.Warranty_Claim_Manufacturer_Unavailable);
        }
        if (String.isBlank(photoFileName) || String.isBlank(photoBase64)) {
            throw handled(Label.Warranty_Claim_Photo_Required);
        }
        if (!isValidSubmissionKey(submissionKey)) {
            throw handled(Label.Warranty_Claim_Submission_Key_Invalid);
        }
    }

    private static Boolean isValidSubmissionKey(String submissionKey) {
        if (String.isBlank(submissionKey) || submissionKey.length() != 36) {
            return false;
        }
        Set<Integer> separatorPositions = new Set<Integer>{ 8, 13, 18, 23 };
        for (Integer position = 0; position < 36; position++) {
            String character = submissionKey.substring(position, position + 1).toLowerCase();
            if (separatorPositions.contains(position)) {
                if (character != '-') {
                    return false;
                }
            } else if (!'0123456789abcdef'.contains(character)) {
                return false;
            }
        }
        String version = submissionKey.substring(14, 15).toLowerCase();
        String variant = submissionKey.substring(19, 20).toLowerCase();
        return version == '4' && new Set<String>{ '8', '9', 'a', 'b' }.contains(variant);
    }

    private static String sanitizePhotoName(String suppliedName) {
        String normalized = suppliedName == null ? '' : suppliedName.replace('\\', '/');
        Integer separator = normalized.lastIndexOf('/');
        String name = separator < 0 ? normalized : normalized.substring(separator + 1);
        Integer extensionStart = name.lastIndexOf('.');
        String extension = extensionStart < 0 ? '' : name.substring(extensionStart + 1).toLowerCase();
        if (String.isBlank(name) || name.length() > 255
            || !new Set<String>{ 'jpg', 'jpeg', 'png' }.contains(extension)) {
            throw handled(Label.Warranty_Claim_Photo_Invalid);
        }
        return name;
    }

    private static void assertSameSubmission(WarrantyClaimIdempotencyService.LookupResult priorClaim) {
        if (!priorClaim.matches) {
            throw handled(Label.Warranty_Claim_Submission_Key_Conflict);
        }
    }

    private static String fingerprint(
        String model,
        String manufacturerKey,
        String serialNumber,
        Date purchaseDate,
        Date inServiceDate,
        String problemDetails,
        String photoFileName,
        String photoBase64,
        String orderNumber,
        String orderItemNumber
    ) {
        List<String> values = new List<String>{
            model,
            manufacturerKey,
            serialNumber,
            purchaseDate == null ? null : String.valueOf(purchaseDate),
            String.valueOf(inServiceDate),
            problemDetails,
            photoFileName,
            photoBase64,
            orderNumber,
            orderItemNumber
        };
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(JSON.serialize(values))));
    }

    private static Boolean isDuplicateKeyError(DmlException error) {
        for (Integer index = 0; index < error.getNumDml(); index++) {
            if (error.getDmlStatusCode(index) == 'DUPLICATE_VALUE') {
                return true;
            }
        }
        return false;
    }

    private static AuraHandledException handled(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }
}
