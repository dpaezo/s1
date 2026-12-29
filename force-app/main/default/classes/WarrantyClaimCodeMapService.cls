public with sharing class WarrantyClaimCodeMapService {
    public static List<Warranty_Claim_Code_Map__mdt> activeForCategory(String category) {
        List<String> keys = new List<String>();
        Map<String, Warranty_Claim_Code_Map__mdt> allCodes = Warranty_Claim_Code_Map__mdt.getAll();
        for (String key : allCodes.keySet()) {
            Warranty_Claim_Code_Map__mdt code = allCodes.get(key);
            if (code != null && code.Enabled__c == true && code.Code_Category__c == category) {
                keys.add(key);
            }
        }
        keys.sort();
        List<Warranty_Claim_Code_Map__mdt> result = new List<Warranty_Claim_Code_Map__mdt>();
        for (String key : keys) {
            result.add(allCodes.get(key));
        }
        return result;
    }

    public static Boolean isValidCode(String category, String codeValue) {
        if (String.isBlank(codeValue)) {
            return true;
        }
        for (Warranty_Claim_Code_Map__mdt code : activeForCategory(category)) {
            if (code.Code__c == codeValue) {
                return true;
            }
        }
        return false;
    }

    public static Boolean isDecisionValidForProgress(String progressCode, String decisionCode) {
        if (String.isBlank(decisionCode)) {
            return true;
        }
        for (Warranty_Claim_Code_Map__mdt code : activeForCategory('DECISION')) {
            if (code.Code__c == decisionCode && code.Applicable_Progress_Code__c == progressCode) {
                return true;
            }
        }
        return false;
    }

    public static String staffLabel(String category, String codeValue, String fallback) {
        if (String.isBlank(codeValue)) {
            return fallback;
        }
        for (Warranty_Claim_Code_Map__mdt code : activeForCategory(category)) {
            if (code.Code__c == codeValue && !String.isBlank(code.Staff_Label__c)) {
                return code.Staff_Label__c;
            }
        }
        return fallback;
    }

    public static String buyerLabel(String category, String codeValue, String fallback) {
        if (String.isBlank(codeValue)) {
            return fallback;
        }
        for (Warranty_Claim_Code_Map__mdt code : activeForCategory(category)) {
            if (code.Code__c == codeValue && !String.isBlank(code.Buyer_Label__c)) {
                return code.Buyer_Label__c;
            }
        }
        return fallback;
    }

    public static List<WarrantyClaimOption> options(String category) {
        List<WarrantyClaimOption> options = new List<WarrantyClaimOption>();
        for (Warranty_Claim_Code_Map__mdt code : activeForCategory(category)) {
            WarrantyClaimOption option = new WarrantyClaimOption();
            option.label = code.Staff_Label__c;
            option.value = code.Code__c;
            options.add(option);
        }
        return options;
    }
}
