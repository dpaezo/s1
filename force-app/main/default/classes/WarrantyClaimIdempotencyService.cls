public without sharing class WarrantyClaimIdempotencyService {
    // S1-STANDARD-EXCEPTION security.apex-without-sharing: Case assignment can remove the buyer's record visibility before a retry. The with-sharing Aura controller derives Contact/Account server-side and supplies the unguessable key plus payload fingerprint. This internal helper queries only that unique key and returns only an exact-match/conflict flag; it exposes no Case data, Id, or AuraEnabled method, and has no buyer class grant.
    public class LookupResult {
        public Boolean exists = false;
        public Boolean matches = false;
    }

    public static LookupResult find(String submissionKey, Id buyerContactId, Id buyerAccountId, String payloadFingerprint) {
        LookupResult result = new LookupResult();
        List<Case> matches = [
            SELECT AccountId, ContactId, Warranty_Submission_Fingerprint__c
            FROM Case
            WHERE Warranty_Submission_Key__c = :submissionKey
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (matches.isEmpty()) {
            return result;
        }
        result.exists = true;
        result.matches = matches[0].ContactId == buyerContactId
            && matches[0].AccountId == buyerAccountId
            && matches[0].Warranty_Submission_Fingerprint__c == payloadFingerprint;
        return result;
    }
}
